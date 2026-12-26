import Foundation
import Observation

/// Who is signed in, to ChatGPT and to Mirage.
@Observable
final class Session {
    enum Status: Equatable { case signedOut, signingIn, signedIn }

    private struct Saved: Codable { var token: String; var account: MirageAPI.Account }

    private(set) var status: Status
    private(set) var account: MirageAPI.Account?
    private(set) var email: String?
    private(set) var sharesPlan = false
    private(set) var models: [AIModel] = []
    var problem: String?
    /// Shown once, after the first sign-in that shares a plan.
    var showsPlanNotice = false

    @ObservationIgnored let chatGPT = ChatGPT()
    @ObservationIgnored private let stored = KeychainItem<Saved>(name: "mirage-session")
    private var token: String?

    init() {
        // The Keychain outlives a deleted app. A reinstall starts signed out.
        if !UserDefaults.standard.bool(forKey: "hasLaunched") {
            UserDefaults.standard.set(true, forKey: "hasLaunched")
            try? stored.write(nil)
            Task { [chatGPT] in await chatGPT.signOut() }
            status = .signedOut
            return
        }
        guard let saved = stored.read(), let credentials = chatGPT.credentials else {
            status = .signedOut
            return
        }
        token = saved.token
        account = saved.account
        email = credentials.email
        sharesPlan = credentials.sharesPlan
        status = .signedIn
    }

    var api: MirageAPI { MirageAPI(token: token) }
    var isSignedIn: Bool { status == .signedIn }
    var lastEmail: String? { chatGPT.registration?.email }
    var hasSignedInBefore: Bool { chatGPT.registration != nil }

    var model: AIModel? {
        let chosen = UserDefaults.standard.string(forKey: "model")
        return models.first { $0.slug == chosen } ?? models.first
    }

    func choose(_ model: AIModel) {
        UserDefaults.standard.set(model.slug, forKey: "model")
        models = models
    }

    /// - Parameter askAgain: Shows ChatGPT's permission screen again, for
    ///   someone who turned plan sharing off.
    func signIn(askAgain: Bool = false) async {
        guard status != .signingIn else { return }
        let before = status
        status = .signingIn
        problem = nil
        do {
            let verifier = Secrets.random()
            let challenge = try await MirageAPI().challenge(verifierHash: Secrets.sha256(verifier))
            let credentials = try await chatGPT.signIn(nonce: challenge.nonce, askAgain: askAgain)
            let session = try await MirageAPI().openSession(idToken: credentials.idToken, verifier: verifier)
            try chatGPT.keep(credentials)
            try stored.write(Saved(token: session.token, account: session.account))
            token = session.token
            account = session.account
            email = credentials.email
            sharesPlan = credentials.sharesPlan
            models = []
            status = .signedIn
            if sharesPlan, !UserDefaults.standard.bool(forKey: "sawPlanNotice") {
                UserDefaults.standard.set(true, forKey: "sawPlanNotice")
                showsPlanNotice = true
            }
        } catch {
            status = before
            problem = switch error {
            case let error as SignInError: error.errorDescription
            case let error as MirageAPI.Failure: error.message
            case let error as KeychainError: error.errorDescription
            default: "ChatGPT sign-in didn’t finish. Try again."
            }
        }
    }

    func useDifferentAccount() async {
        chatGPT.forgetRegistration()
        await signIn()
    }

    func signOut() async {
        let api = api
        forget()
        try? await api.closeSession()
        await chatGPT.signOut()
    }

    func deleteAccount() async throws {
        try await api.deleteAccount()
        forget()
        await chatGPT.signOut()
        chatGPT.forgetRegistration()
    }

    /// Mirage's server no longer accepts this session.
    func expire() {
        forget()
        problem = "You’ve been signed out. Sign in again to continue."
    }

    private func forget() {
        try? stored.write(nil)
        token = nil
        account = nil
        email = nil
        sharesPlan = false
        models = []
        status = .signedOut
    }

    func setName(_ name: String) async throws {
        account = try await api.setName(name)
        if let token, let account { try? stored.write(Saved(token: token, account: account)) }
    }

    func loadModels() async throws {
        if models.isEmpty { models = try await Responses(chatGPT: chatGPT).models() }
    }
}
