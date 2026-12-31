import Foundation

struct AIModel: Decodable, Identifiable, Hashable {
    let slug: String
    let display_name: String
    let visibility: String?
    var id: String { slug }
}

/// Requests to OpenAI on the person's own ChatGPT plan. The route's limits:
/// https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations
struct Responses {
    let chatGPT: ChatGPT

    func models() async throws -> [AIModel] {
        struct List: Decodable { let models: [AIModel] }
        var request = URLRequest(url: Config.openAI.api.appending(path: "models"))
        request.setValue("Bearer \(try await chatGPT.accessToken())", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        try AIFailure.check(response, body: data)
        let models = try JSONDecoder().decode(List.self, from: data).models.filter { $0.visibility == "list" }
        guard !models.isEmpty else { throw AIFailure.notEligible }
        return models
    }

    /// Streams text until OpenAI says the response completed. A stream that
    /// just stops throws, so a half-written app is never taken as finished.
    func stream(
        model: String, instructions: String, input: String, onText: (String) -> Void
    ) async throws {
        var request = URLRequest(url: Config.openAI.api.appending(path: "responses"))
        request.httpMethod = "POST"
        // Models can think silently for minutes before the first word.
        request.timeoutInterval = 600
        request.setValue("Bearer \(try await chatGPT.accessToken())", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try Self.body(model: model, instructions: instructions, input: input)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if (response as? HTTPURLResponse)?.statusCode != 200 {
            var body = Data()
            for try await byte in bytes.prefix(16_384) { body.append(byte) }
            try AIFailure.check(response, body: body)
        }
        for try await line in bytes.lines {
            switch try ResponseEvent(line: line) {
            case .text(let text): onText(text)
            case .completed: return
            case nil: continue
            }
        }
        try Task.checkCancellation()
        throw AIFailure.interrupted
    }

    static func body(model: String, instructions: String, input: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "model": model,
            "instructions": instructions,
            "input": [["role": "user", "content": input]],
            "store": false,
            "stream": true,
        ])
    }
}

enum ResponseEvent: Equatable {
    case text(String)
    case completed

    /// Nil for lines and events that carry nothing to act on.
    init?(line: String) throws {
        guard line.hasPrefix("data:"),
              let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any]
        else { return nil }
        switch event["type"] as? String {
        case "response.output_text.delta": self = .text(event["delta"] as? String ?? "")
        // A refusal is shown to the person like any other reply without an app.
        case "response.refusal.delta": self = .text(event["delta"] as? String ?? "")
        case "response.completed": self = .completed
        case "response.failed":
            let response = event["response"] as? [String: Any]
            throw AIFailure(code: (response?["error"] as? [String: Any])?["code"] as? String, status: nil)
        case "error":
            throw AIFailure(code: event["code"] as? String, status: nil)
        case "response.incomplete": throw AIFailure.interrupted
        default: return nil
        }
    }
}

/// Everything that can go wrong with a request to OpenAI, by what to do next.
enum AIFailure: Error, Equatable {
    case signedOut, planNotShared, notEligible, usageLimit, unavailable, interrupted, offline
    /// From outside Mirage, by the person or by iOS.
    case stopped
    /// The model answered with words instead of an app.
    case declined(String)
    case other(String?)

    init(code: String?, status: Int?) {
        self = switch (code, status) {
        case ("subscription_sharing_user_not_eligible", _): .notEligible
        case ("subscription_sharing_usage_limit_exceeded", _): .usageLimit
        case ("subscription_sharing_usage_unavailable", _), ("subscription_sharing_user_unavailable", _): .unavailable
        case ("subscription_sharing_invalid_user", _): .signedOut
        case ("chatpass_v2_scope_not_authorized", _), ("chatpass_v2_invalid_authorization_context", _): .planNotShared
        case (_, 401?): .signedOut
        case (_, 429?): .usageLimit
        case (_, let status?) where status >= 500: .unavailable
        default: .other(code)
        }
    }

    init(_ error: Error) {
        self = switch error {
        case let failure as AIFailure: failure
        case let error as URLError where error.code == .notConnectedToInternet: .offline
        case is URLError: .interrupted
        default: .other(nil)
        }
    }

    static func check(_ response: URLResponse, body: Data) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode, status != 200 else { return }
        let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        throw AIFailure(code: (json?["error"] as? [String: Any])?["code"] as? String, status: status)
    }
}
