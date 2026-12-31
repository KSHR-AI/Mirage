import Foundation

enum Config {
    static let appName = "Mirage"
    /// Public links always name the production site, whatever server a debug build uses.
    static let site = URL(string: "https://mirageml.com")!
    static let support = site.appending(path: "apps/support")
    static let rules = site.appending(path: "apps/terms")
    static let allGames = site.appending(path: "apps")
    static let privacy = site.appending(path: "apps/privacy")
    static let chatGPTUsage = URL(string: "https://chatgpt.com/settings/usage")!

    #if DEBUG
    static let api = URL(string: "http://localhost:3000/api/mirage")!
    #else
    static let api = URL(string: "https://mirageml.com/api/mirage")!
    #endif

    struct OpenAI {
        let issuer: String
        let api: URL
        let resource = "https://api.openai.com/v1"

        var authorize: URL { URL(string: issuer + "/api/accounts/authorize")! }
        var token: URL { URL(string: issuer + "/api/accounts/oauth/token")! }
        var revoke: URL { URL(string: issuer + "/api/accounts/oauth/revoke")! }

        static let real = OpenAI(
            issuer: "https://auth.openai.com",
            api: URL(string: "https://api.openai.com/v1")!
        )
    }

    #if DEBUG
    static var openAI: OpenAI { TestAccounts.isOn ? TestAccounts.openAI : .real }
    #else
    static let openAI = OpenAI.real
    #endif
}

#if DEBUG
/// Points sign-in and generation at `scripts/mirage/openai-stub.mjs`. The
/// client code is the same; only the addresses differ. Not in release builds.
enum TestAccounts {
    private static let key = "usesTestAccounts"

    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static let openAI = Config.OpenAI(
        issuer: "http://localhost:4010",
        api: URL(string: "http://localhost:4010/v1")!
    )
}
#endif
