import Network
import Testing
import UIKit
@testable import Mirage

struct LoopbackTests {
    private func request(_ target: String, method: String = "GET", host: String = "127.0.0.1:5000") -> String {
        "\(method) \(target) HTTP/1.1\r\nHost: \(host)\r\n\r\n"
    }

    @Test func readsTheCallback() {
        let values = LoopbackServer.callback(
            in: request("/auth/callback?code=c%2B1&state=s&client_id=oaiapp_1&scope=email+openid"), port: 5000, state: "s"
        )
        #expect(values?["code"] == "c+1")
        #expect(values?["scope"] == "email openid")
        #expect(values?["client_id"] == "oaiapp_1")
    }

    @Test(arguments: [
        "/auth/callback?code=c&state=wrong", "/auth/callback?code=c", "/other?code=c&state=s",
        "/auth/callback?code=c&code=d&state=s",
    ])
    func ignoresStrayRequests(target: String) {
        #expect(LoopbackServer.callback(in: request(target), port: 5000, state: "s") == nil)
    }

    @Test func ignoresOtherHostsAndMethods() {
        let target = "/auth/callback?code=c&state=s"
        #expect(LoopbackServer.callback(in: request(target, host: "evil.example"), port: 5000, state: "s") == nil)
        #expect(LoopbackServer.callback(in: request(target, method: "POST"), port: 5000, state: "s") == nil)
    }

    @Test func servesTheCallbackAndReopensTheSamePort() async throws {
        var received: [String: String]?
        let server = LoopbackServer(state: "s") { received = $0 }
        try await server.start()
        let port = server.port
        #expect(port != 0)
        await server.restart()
        #expect(server.port == port)
        // A raw socket, because App Transport Security blocks URLSession here.
        let client = NWConnection(host: "127.0.0.1", port: .init(rawValue: port)!, using: .tcp)
        client.start(queue: .main)
        client.send(
            content: Data(request("/auth/callback?code=c&state=s", host: "127.0.0.1:\(port)").utf8),
            completion: .idempotent
        )
        for _ in 0..<30 where received == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(received?["code"] == "c")
        server.stop()
    }
}

struct ResponseTests {
    @Test func readsEvents() throws {
        #expect(try ResponseEvent(line: #"data: {"type":"response.output_text.delta","delta":"hi"}"#) == .text("hi"))
        #expect(try ResponseEvent(line: #"data: {"type":"response.completed"}"#) == .completed)
        #expect(try ResponseEvent(line: "event: response.created") == nil)
        #expect(throws: AIFailure.usageLimit) {
            try ResponseEvent(line: #"data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#)
        }
    }

    @Test func sendsOnlyWhatThePlanRouteAccepts() throws {
        let body = try Responses.body(model: "m", instructions: "i", input: "x")
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(Set(json.keys) == ["model", "instructions", "input", "store", "stream"])
        #expect(json["store"] as? Bool == false)
        #expect(json["stream"] as? Bool == true)
    }

    @Test func mapsFailures() {
        #expect(AIFailure(code: "subscription_sharing_user_not_eligible", status: 403) == .notEligible)
        #expect(AIFailure(code: nil, status: 429) == .usageLimit)
        #expect(AIFailure(code: nil, status: 503) == .unavailable)
        #expect(AIFailure(code: nil, status: 401) == .signedOut)
    }
}

struct AppWriterTests {
    @Test func readsAnApp() throws {
        let app = try AppWriter.read("""
        ```html
        <!--mirage {"name":"Tea","tagline":"Time tea","symbol":"timer","color":"red","ageRating":"4+"}-->
        <!doctype html><html><body></body></html>
        ```
        """)
        #expect(app.details.name == "Tea")
        #expect(app.code == "<!doctype html><html><body></body></html>")
        #expect(try AppWriter.read(app.file) == app)
    }

    @Test func replacesDetailsMirageDoesNotOffer() throws {
        let app = try AppWriter.read("""
        <!--mirage {"name":" ","tagline":"","symbol":"nope","color":"nope","ageRating":"18+"}--><html></html>
        """)
        #expect(app.details == AppDetails(name: "My app", tagline: "", symbol: "sparkles", color: "blue", ageRating: "13+"))
    }

    @Test func treatsWordsAsARefusal() {
        #expect(throws: AIFailure.declined("I can’t make that.")) { try AppWriter.read("I can’t make that.") }
    }
}

struct ModelTests {
    @Test func everyIconExists() {
        #expect(AppIcon.symbols.filter { UIImage(systemName: $0) == nil } == [])
    }

    @Test func readsLinks() {
        let id = "o9sBMKGRDtie"
        #expect(PostedApp.id(in: URL(string: "https://mirageml.com/apps/\(id)")!) == id)
        #expect(PostedApp.id(in: URL(string: "mirage://apps/\(id)")!) == id)
        for other in ["https://evil.example/apps/\(id)", "mirage://apps/../x", "https://mirageml.com/apps/privacy"] {
            #expect(PostedApp.id(in: URL(string: other)!) == nil)
        }
    }

    @Test func encodesFormValues() {
        #expect(ChatGPT.form(["b": "a+b&c=d e", "a": "1"]) == "a=1&b=a%2Bb%26c%3Dd%20e")
    }
}

struct FeedTests {
    private let defaults = UserDefaults(suiteName: "feed-\(UUID())")!

    private func app(_ number: Int, by creator: String = "c") -> PostedApp {
        PostedApp(
            id: "app\(number)", name: "App \(number)", tagline: "", symbol: "star.fill", color: "blue", ageRating: "4+",
            creatorId: creator, creatorName: creator, createdAt: Double(number), updatedAt: Double(number)
        )
    }

    /// A server with `apps`, newest first, in pages of three.
    private func feed(_ apps: [PostedApp], history: History, blocks: BlockList = BlockList()) -> Feed {
        Feed(blocks: blocks, history: history) { before in
            let page = Array(apps.filter { $0.createdAt < before ?? .infinity }.prefix(3))
            return MirageAPI.Page(apps: page, next: page.count == 3 ? page.last?.createdAt : nil)
        }
    }

    private func walk(_ feed: Feed, _ steps: Int) async -> [String] {
        var names: [String] = []
        for _ in 0..<steps {
            await feed.fill()
            names.append(feed.current?.app.map { feed.current!.isRepeat ? "\($0.id) again" : $0.id } ?? "caught up")
            feed.advance()
        }
        return names
    }

    @Test func showsNewPostsThenEarlierOnesMarked() async {
        let feed = feed([app(4), app(3), app(2), app(1)], history: History(defaults: defaults))
        #expect(await walk(feed, 11) == [
            "app4", "app3", "app2", "app1", "caught up",
            "app4 again", "app3 again", "app2 again", "app1 again", "app4 again", "app3 again",
        ])
    }

    @Test func nextLaunchStartsWithWhatIsNew() async {
        let history = History(defaults: defaults)
        _ = await walk(feed([app(2), app(1)], history: history), 2)
        let later = feed([app(3), app(2), app(1)], history: History(defaults: defaults))
        #expect(await walk(later, 3) == ["app3", "caught up", "app2 again"])
        // With nothing new, it opens on something to play rather than a notice.
        let nothingNew = feed([app(3), app(2), app(1)], history: History(defaults: defaults))
        #expect(await walk(nothingNew, 3) == ["app3 again", "app2 again", "app1 again"])
    }

    @Test func aSinglePostNeverEnds() async {
        let feed = feed([app(1)], history: History(defaults: defaults))
        #expect(await walk(feed, 4) == ["app1", "caught up", "app1 again", "app1 again"])
    }

    @Test func noPostsIsEmpty() async {
        let feed = feed([], history: History(defaults: defaults))
        await feed.fill()
        #expect(feed.items.isEmpty && feed.hasLoaded)
    }

    @Test func reportedAndRemovedAppsNeverReturn() async {
        let history = History(defaults: defaults)
        let feed = feed([app(5), app(4), app(3), app(2), app(1)], history: history)
        await feed.fill()
        history.report("app5")
        feed.applyFilters()
        #expect(feed.current?.app?.id == "app4")
        feed.remove("app3")
        let names = await walk(feed, 15).joined(separator: " ")
        #expect(!names.contains("app5"))
        #expect(names.contains("app1 again"))
    }

    @Test func ownPostComesNext() async {
        let feed = feed([app(2), app(1)], history: History(defaults: defaults))
        await feed.fill()
        feed.showNext(app(9))
        #expect(await walk(feed, 3) == ["app2", "app9", "app1"])
    }
}
