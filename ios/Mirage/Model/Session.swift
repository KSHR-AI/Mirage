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
            let old = chatGPT.signOut()
            Task { [chatGPT] in await chatGPT.revoke(old) }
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
    var hasSignedInBefore: Bool { chatGPT.registration != nil }

    /// OpenAI lists the one it recommends first.
    var model: AIModel? { models.first }

    /// - Parameter askAgain: Shows ChatGPT's permission screen again, for
    ///   someone who turned plan sharing off.
    /// - Parameter asNew: Lets someone choose another ChatGPT account.
    func signIn(askAgain: Bool = false, asNew: Bool = false) async {
        guard status != .signingIn else { return }
        let before = status
        status = .signingIn
        problem = nil
        do {
            let verifier = Secrets.random()
            let challenge = try await MirageAPI().challenge(verifierHash: Secrets.sha256(verifier))
            let credentials = try await chatGPT.signIn(nonce: challenge.nonce, askAgain: askAgain, asNew: asNew)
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

    /// Everything on this iPhone goes first, so a slow network can't leave
    /// tokens behind or end a sign-in made right after.
    func signOut() async {
        let api = api
        let old = chatGPT.signOut()
        forget()
        try? await api.closeSession()
        await chatGPT.revoke(old)
    }

    func deleteAccount() async throws {
        try await api.deleteAccount()
        let old = chatGPT.signOut()
        if let old { chatGPT.forgetRegistration(old.clientID) }
        forget()
        Task { [chatGPT] in await chatGPT.revoke(old) }
    }

    /// ChatGPT or Mirage no longer accepts this sign-in.
    func expire() {
        forget()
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
