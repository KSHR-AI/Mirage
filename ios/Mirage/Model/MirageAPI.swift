import Foundation

/// Mirage's own server: the feed, posting, and reports.
struct MirageAPI {
    var token: String?

    struct Account: Codable, Equatable {
        let id: String
        var name: String?
    }
    struct Challenge: Decodable { let nonce: String }
    struct Session: Decodable { let token: String; let account: Account }
    struct Page: Decodable { let apps: [PostedApp]; let next: Double? }
    struct Mine: Decodable { let account: Account; let apps: [PostedApp] }
    private struct Empty: Decodable {}
    private struct Problem: Decodable { let error: String; let message: String }

    struct Failure: LocalizedError, Equatable {
        let code: String
        let message: String
        var errorDescription: String? { message }

        static let offline = Failure(code: "offline", message: "You’re offline. Check your connection and try again.")
        static let unreachable = Failure(code: "unreachable", message: "Mirage can’t be reached right now. Try again soon.")
    }

    func challenge(verifierHash: String) async throws -> Challenge {
        try await send("POST", "challenge", ["verifierHash": verifierHash])
    }

    func openSession(idToken: String, verifier: String) async throws -> Session {
        try await send("POST", "session", ["idToken": idToken, "verifier": verifier])
    }

    func closeSession() async throws { let _: Empty = try await send("DELETE", "session") }
    func deleteAccount() async throws { let _: Empty = try await send("DELETE", "me") }
    func mine() async throws -> Mine { try await send("GET", "me") }

    func setName(_ name: String) async throws -> Account {
        struct Reply: Decodable { let account: Account }
        let reply: Reply = try await send("PATCH", "me", ["name": name])
        return reply.account
    }

    func feed(before: Double? = nil) async throws -> Page {
        try await send("GET", "apps", query: before.map { [URLQueryItem(name: "before", value: String(Int($0)))] } ?? [])
    }

    /// Those that are still up.
    func apps(_ ids: [String]) async throws -> [PostedApp] {
        var found: [PostedApp] = []
        // The server answers for this many at a time.
        for start in stride(from: 0, to: ids.count, by: 60) {
            let some = ids[start..<min(start + 60, ids.count)].joined(separator: ",")
            let page: Page = try await send("GET", "apps", query: [URLQueryItem(name: "ids", value: some)])
            found += page.apps
        }
        return found
    }

    func open(_ id: String) async throws -> (app: PostedApp, code: String) {
        struct Code: Decodable { let code: String }
        struct Reply: Decodable {
            let app: PostedApp
            let code: String
            enum Keys: CodingKey { case app }
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: Keys.self)
                app = try container.decode(PostedApp.self, forKey: .app)
                code = try container.decode(Code.self, forKey: .app).code
            }
        }
        let reply: Reply = try await send("GET", "apps/\(id)")
        return (reply.app, reply.code)
    }

    /// Posts a new app, or replaces the one with `id`.
    func post(_ app: AppVersion, replacing id: String?, remixOf: String?) async throws -> PostedApp {
        struct Reply: Decodable { let app: PostedApp }
        var body = [
            "name": app.details.name, "tagline": app.details.tagline, "symbol": app.details.symbol,
            "color": app.details.color, "ageRating": app.details.ageRating, "code": app.code,
        ]
        if id == nil, let remixOf { body["remixOf"] = remixOf }
        func submit() async throws -> PostedApp {
            let reply: Reply = if let id {
                try await send("PUT", "apps/\(id)", body)
            } else {
                try await send("POST", "apps", body)
            }
            return reply.app
        }
        do {
            return try await submit()
        } catch let failure as Failure where failure.code == "bad-icon" {
            // The server is older than this app and doesn't know the icon.
            body["symbol"] = "sparkles"
            body["color"] = "blue"
            return try await submit()
        }
    }

    func delete(_ id: String) async throws { let _: Empty = try await send("DELETE", "apps/\(id)") }

    func report(_ id: String, reason: String) async throws {
        let _: Empty = try await send("POST", "apps/\(id)/report", ["reason": reason])
    }

    private func send<Reply: Decodable>(
        _ method: String, _ path: String, _ body: [String: String]? = nil, query: [URLQueryItem] = []
    ) async throws -> Reply {
        var request = URLRequest(url: Config.api.appending(path: path).appending(queryItems: query))
        request.httpMethod = method
        request.timeoutInterval = 30
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw error.code == .notConnectedToInternet ? Failure.offline : .unreachable
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode, 200..<300 ~= status else {
            let problem = try? JSONDecoder().decode(Problem.self, from: data)
            throw problem.map { Failure(code: $0.error, message: $0.message) } ?? .unreachable
        }
        do { return try JSONDecoder().decode(Reply.self, from: data) } catch { throw Failure.unreachable }
    }
}
