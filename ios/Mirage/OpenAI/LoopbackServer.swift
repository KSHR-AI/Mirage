import Foundation
import Network

/// Receives the sign-in callback at `http://127.0.0.1:<port>/auth/callback`,
/// the only redirect OpenAI accepts from a self-registered client. It listens
/// on this device's loopback address alone, and only while the sheet is open.
final class LoopbackServer {
    static let path = "/auth/callback"

    private let state: String
    private let onCallback: ([String: String]) -> Void
    private var listener: NWListener?
    private(set) var port: UInt16 = 0

    init(state: String, onCallback: @escaping ([String: String]) -> Void) {
        self.state = state
        self.onCallback = onCallback
    }

    var redirectURI: String { "http://127.0.0.1:\(port)\(Self.path)" }

    func start() async throws {
        let endpoint = port == 0 ? NWEndpoint.Port.any : NWEndpoint.Port(rawValue: port)!
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: endpoint)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.receive(on: connection) }
        }
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            var pending: CheckedContinuation<Void, Error>? = ready
            listener.stateUpdateHandler = { state in
                MainActor.assumeIsolated {
                    switch state {
                    case .ready: pending?.resume()
                    case .failed(let error), .waiting(let error): pending?.resume(throwing: error)
                    case .cancelled: pending?.resume(throwing: CancellationError())
                    default: return
                    }
                    pending = nil
                }
            }
            listener.start(queue: .main)
        }
        port = listener.port?.rawValue ?? 0
    }

    /// iOS closes sockets while an app is suspended, for example when someone
    /// leaves to copy a code from Mail. Reopen the same port on return.
    func restart() async {
        if let old = listener {
            listener = nil
            // Until it has closed, the old socket could still take the callback.
            await withCheckedContinuation { (closed: CheckedContinuation<Void, Never>) in
                if case .cancelled = old.state { return closed.resume() }
                old.stateUpdateHandler = { if case .cancelled = $0 { closed.resume() } }
                old.cancel()
            }
        }
        try? await start()
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func receive(on connection: NWConnection, buffer: Data = Data()) {
        if buffer.isEmpty { connection.start(queue: .main) }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, let data, error == nil else { return connection.cancel() }
                let buffer = buffer + data
                if buffer.range(of: Data("\r\n\r\n".utf8)) != nil {
                    self.answer(String(decoding: buffer, as: UTF8.self), on: connection)
                } else if isComplete || buffer.count > 32_768 {
                    connection.cancel()
                } else {
                    self.receive(on: connection, buffer: buffer)
                }
            }
        }
    }

    private func answer(_ request: String, on connection: NWConnection) {
        let callback = Self.callback(in: request, port: port, state: state)
        let (status, message) = callback == nil
            ? ("404 Not Found", "Nothing here.")
            : ("200 OK", "You can return to \(Config.appName).")
        let page = """
        <!doctype html><meta name="viewport" content="width=device-width"><title>\(Config.appName)</title>\
        <style>body{font:17px -apple-system,sans-serif;text-align:center;padding:35vh 24px 0;color-scheme:light dark}</style>\
        <p>\(message)</p>
        """
        let response = """
        HTTP/1.1 \(status)\r
        Content-Type: text/html; charset=utf-8\r
        Content-Length: \(page.utf8.count)\r
        Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'\r
        Referrer-Policy: no-referrer\r
        Cache-Control: no-store\r
        Connection: close\r
        \r
        \(page)
        """
        connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in
            MainActor.assumeIsolated {
                connection.cancel()
                if let callback { self?.onCallback(callback) }
            }
        })
    }

    /// The callback's parameters, or nil for anything that isn't this
    /// sign-in's callback. Stray requests don't end the sign-in.
    static func callback(in request: String, port: UInt16, state: String) -> [String: String]? {
        let lines = request.components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        let isForUs = lines.contains { $0.lowercased() == "host: 127.0.0.1:\(port)" }
        guard start.count == 3, start[0] == "GET", isForUs,
              // Forms encode a space as "+", so convert before percent-decoding.
              let url = URLComponents(string: String(start[1]).replacing("+", with: "%20")), url.path == path
        else { return nil }
        var values: [String: String] = [:]
        for item in url.queryItems ?? [] {
            guard values[item.name] == nil else { return nil }
            values[item.name] = item.value
        }
        return values["state"] == state ? values : nil
    }
}
