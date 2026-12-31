import AuthenticationServices
import Foundation
import UIKit

/// Sign in with ChatGPT, following
/// https://developers.openai.com/siwc/token-sharing-open-source/sign-in
///
/// Tokens stay in this device's Keychain. Mirage's server only ever receives
/// the ID token, which proves who signed in and can't spend their plan.
final class ChatGPT {
    static let planScope = "chatgpt.tokens.use.direct"
    private static let scopes = "openid profile email offline_access resource.invoke \(planScope)"

    struct Credentials: Codable {
        var clientID: String
        var subject: String
        var email: String?
        var idToken: String
        var accessToken: String
        var refreshToken: String?
        var expiresAt: Date
        var scopes: [String]

        var sharesPlan: Bool { scopes.contains(ChatGPT.planScope) }
    }

    /// The client ID OpenAI issued to this person for Mirage. It isn't secret.
    /// Keeping it lets them return to the same Mirage account after signing
    /// out or moving to a new iPhone.
    struct Registration: Codable {
        var clientID: String
        var subject: String?
        var email: String?
    }

    private let stored = KeychainItem<Credentials>(name: "chatgpt")
    /// Everyone who signed in here, the latest first. Losing one of these
    /// would lose its Mirage account for good.
    private let savedRegistrations = KeychainItem<[Registration]>(name: "chatgpt-registrations", isSynced: true)
    private(set) var credentials: Credentials?
    private var refreshing: Task<String, Error>?

    init() {
        credentials = stored.read()
    }

    private var registrations: [Registration] { savedRegistrations.read() ?? [] }
    var registration: Registration? { registrations.first }

    /// For an account that no longer exists. Without an ID, forgets them all.
    func forgetRegistration(_ clientID: String? = nil) {
        let rest = registrations.filter { clientID != nil && $0.clientID != clientID }
        try? savedRegistrations.write(rest.isEmpty ? nil : rest)
    }

    // MARK: Signing in

    /// Runs the browser sign-in. `nonce` comes from Mirage's server, which
    /// looks for it in the ID token. Nothing is saved until `keep` is called.
    /// - Parameter asNew: Lets someone choose another ChatGPT account.
    func signIn(nonce: String, askAgain: Bool, asNew: Bool = false) async throws -> Credentials {
        let new = try await signIn(nonce: nonce, askAgain: askAgain, as: asNew ? nil : registration)
        // OpenAI gives a new client ID each time someone signs in as new. If
        // they were here before, go back to the one their account belongs to.
        guard asNew, let known = registrations.first(where: { $0.subject == new.subject }), known.clientID != new.clientID
        else { return new }
        return try await signIn(nonce: nonce, askAgain: false, as: known)
    }

    private func signIn(nonce: String, askAgain: Bool, as saved: Registration?) async throws -> Credentials {
        let openAI = Config.openAI
        let state = Secrets.random()
        let verifier = Secrets.random()

        let browser = SignInBrowser()
        let server = LoopbackServer(state: state) { browser.finish(with: .success($0)) }
        do { try await server.start() } catch { throw SignInError.couldNotStart }
        defer { server.stop() }

        var query = [
            "client_id": saved?.clientID ?? "dynamic_agent_client",
            "ext_agent_host_id": Self.hostID,
            "response_type": "code",
            "redirect_uri": server.redirectURI,
            "scope": Self.scopes,
            "resource": openAI.resource,
            "state": state,
            "nonce": nonce,
            "code_challenge_method": "S256",
            "code_challenge": Secrets.sha256(verifier),
        ]
        if saved == nil { query["agent_name_hint"] = Config.appName }
        if let email = saved?.email { query["login_hint"] = email }
        if askAgain { query["prompt"] = "consent" }

        let callback = try await browser.open(
            URL(string: "\(openAI.authorize)?\(Self.form(query))")!,
            onReturn: { await server.restart() }
        )
        if let issuer = callback["iss"], issuer != openAI.issuer { throw SignInError.rejected }
        if let error = callback["error"] {
            throw error == "access_denied" ? SignInError.declined : SignInError.rejected
        }
        guard let code = callback["code"], let clientID = callback["client_id"] ?? saved?.clientID,
              clientID != "dynamic_agent_client", saved == nil || saved?.clientID == clientID
        else { throw SignInError.rejected }

        // The registration exists from this point, even if a later step fails.
        if registrations.isEmpty { try? savedRegistrations.write([Registration(clientID: clientID)]) }

        let response = try await requestTokens([
            "grant_type": "authorization_code",
            "client_id": clientID,
            "code": code,
            "code_verifier": verifier,
            "redirect_uri": server.redirectURI,
            "resource": openAI.resource,
        ])
        guard let idToken = response.id_token else { throw SignInError.rejected }
        // The token arrives straight from OpenAI over TLS, so OpenID Connect
        // lets the client skip the signature. Mirage's server checks it.
        let claims = try IDClaims(token: idToken)
        guard claims.iss == openAI.issuer, claims.aud.values == [clientID],
              claims.nonce == nonce, claims.exp > Date.now.timeIntervalSince1970
        else { throw SignInError.rejected }
        if let expected = saved?.subject, expected != claims.sub { throw SignInError.differentAccount }

        return Credentials(
            clientID: clientID,
            subject: claims.sub,
            email: claims.email,
            idToken: idToken,
            accessToken: response.access_token ?? "",
            refreshToken: response.refresh_token,
            expiresAt: .now + (response.expires_in ?? 0),
            scopes: (response.scope ?? "").split(separator: " ").map(String.init)
        )
    }

    func keep(_ credentials: Credentials) throws {
        try stored.write(credentials)
        let current = Registration(clientID: credentials.clientID, subject: credentials.subject, email: credentials.email)
        let others = registrations.filter { $0.clientID != current.clientID && $0.subject != nil && $0.subject != current.subject }
        try savedRegistrations.write([current] + others)
        self.credentials = credentials
    }

    /// Clears the tokens from this iPhone. `revoke` then ends them at OpenAI.
    func signOut() -> Credentials? {
        defer { forgetTokens() }
        return credentials
    }

    func revoke(_ old: Credentials?) async {
        guard let old, let token = old.refreshToken else { return }
        var request = URLRequest(url: Config.openAI.revoke)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.form([
            "token": token, "token_type_hint": "refresh_token", "client_id": old.clientID,
        ]).utf8)
        // The token is gone from this iPhone, so this is the last chance.
        for pause in [0, 3, 15] {
            try? await Task.sleep(for: .seconds(pause))
            let reply = try? await URLSession.shared.data(for: request)
            if (reply?.1 as? HTTPURLResponse)?.statusCode == 200 { return }
        }
    }

    private func forgetTokens() {
        credentials = nil
        try? stored.write(nil)
    }

    // MARK: Using the plan

    /// A current access token. Only one refresh runs at a time, because each
    /// refresh token works once.
    func accessToken() async throws -> String {
        guard let credentials else { throw AIFailure.signedOut }
        guard credentials.sharesPlan else { throw AIFailure.planNotShared }
        if credentials.expiresAt > .now + 120 { return credentials.accessToken }
        if let refreshing { return try await refreshing.value }
        let task = Task { try await refresh(credentials) }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func refresh(_ old: Credentials) async throws -> String {
        guard let refreshToken = old.refreshToken else { throw AIFailure.signedOut }
        do {
            let response = try await requestTokens([
                "grant_type": "refresh_token",
                "client_id": old.clientID,
                "refresh_token": refreshToken,
                "resource": Config.openAI.resource,
            ])
            guard let accessToken = response.access_token else { throw AIFailure.unavailable }
            var new = old
            new.accessToken = accessToken
            new.refreshToken = response.refresh_token ?? old.refreshToken
            new.expiresAt = .now + (response.expires_in ?? 3600)
            if let scope = response.scope { new.scopes = scope.split(separator: " ").map(String.init) }
            guard credentials != nil else { throw AIFailure.signedOut }
            credentials = new
            try stored.write(new)
            return accessToken
        } catch let error as TokenError where error.endsSession {
            forgetTokens()
            throw AIFailure.signedOut
        } catch is TokenError {
            throw AIFailure.unavailable
        }
    }

    private func requestTokens(_ body: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: Config.openAI.token)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.form(body).utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw TokenError(data: data) }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    // MARK: Pieces

    /// Identifies this installation to OpenAI, as its docs require. Random.
    private static var hostID: String {
        let key = "chatgptHostID"
        if let saved = UserDefaults.standard.string(forKey: key) { return saved }
        let id = "urn:uuid:\(UUID().uuidString.lowercased())"
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    static func form(_ values: [String: String]) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return values.sorted { $0.key < $1.key }.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed)!)"
        }.joined(separator: "&")
    }
}

private struct TokenResponse: Decodable {
    var access_token: String?
    var refresh_token: String?
    var id_token: String?
    var expires_in: Double?
    var scope: String?
}

/// An error from the token endpoint, as `error` or `error.code`.
private struct TokenError: Error {
    let code: String?

    init(data: Data) {
        let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        code = body?["error"] as? String ?? (body?["error"] as? [String: Any])?["code"] as? String
    }

    var endsSession: Bool {
        [
            "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
            "refresh_token_invalidated", "refresh_token_reused",
        ].contains(code)
    }
}

struct IDClaims: Decodable {
    struct Audience: Decodable {
        let values: [String]
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            values = try (try? [container.decode(String.self)]) ?? container.decode([String].self)
        }
    }

    let iss: String
    let sub: String
    let aud: Audience
    let exp: Double
    let nonce: String?
    let email: String?

    init(token: String) throws {
        let parts = token.split(separator: ".")
        guard parts.count == 3, let payload = Data(base64URL: String(parts[1])) else {
            throw SignInError.rejected
        }
        self = try JSONDecoder().decode(IDClaims.self, from: payload)
    }
}

enum SignInError: LocalizedError {
    case cancelled, declined, rejected, couldNotStart, differentAccount

    var errorDescription: String? {
        switch self {
        case .cancelled: nil
        case .declined: "ChatGPT sign-in was turned down. You can try again."
        case .rejected: "ChatGPT sign-in didn’t finish. Try again."
        case .couldNotStart: "Sign-in couldn’t start. Close Mirage, open it, and try again."
        case .differentAccount:
            "That’s a different ChatGPT account from last time. To switch, choose Use a different account."
        }
    }
}

/// Shows OpenAI's page in the system's sign-in sheet, where Mirage can't see
/// what is typed, and waits for the loopback callback.
private final class SignInBrowser: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var waiting: CheckedContinuation<[String: String], Error>?
    private var session: ASWebAuthenticationSession?

    func open(_ url: URL, onReturn: @escaping @MainActor @Sendable () async -> Void) async throws -> [String: String] {
        let returns = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { _ in Task { @MainActor in await onReturn() } }
        let background = BackgroundTime()
        defer {
            NotificationCenter.default.removeObserver(returns)
            background.end()
            session?.cancel()
        }
        return try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            // No callback scheme: the answer arrives at the loopback server,
            // so this only ends when the person closes the sheet.
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { [weak self] _, _ in
                Task { @MainActor in self?.finish(with: .failure(SignInError.cancelled)) }
            }
            session.presentationContextProvider = self
            self.session = session
            if !session.start() { finish(with: .failure(SignInError.couldNotStart)) }
        }
    }

    func finish(with result: Result<[String: String], Error>) {
        waiting?.resume(with: result)
        waiting = nil
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.compactMap(\.keyWindow).first ?? ASPresentationAnchor(windowScene: scenes[0])
    }
}
