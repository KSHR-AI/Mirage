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
        #expect(app.details == AppDetails(name: "My app", tagline: "Made with Mirage", symbol: "sparkles", color: "blue", ageRating: "13+"))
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

    /// More than a page arrives while Mirage is open.
    @Test func newPostsNeverFallBetweenPages() async {
        var apps = [app(2), app(1)]
        let feed = Feed(blocks: BlockList(), history: History(defaults: defaults)) { before in
            let page = Array(apps.filter { $0.createdAt < before ?? .infinity }.prefix(3))
            return MirageAPI.Page(apps: page, next: page.count == 3 ? page.last?.createdAt : nil)
        }
        _ = await walk(feed, 2)
        apps = (1...12).reversed().map { app($0) }
        let names = await walk(feed, 30)
        #expect((3...12).allSatisfy { names.contains("app\($0)") })
    }

    /// The connection drops halfway through a long list of new posts.
    @Test func aDroppedConnectionLosesNoPosts() async {
        var apps = [app(2), app(1)]
        var dropsAfterFirstPage = false
        let feed = Feed(blocks: BlockList(), history: History(defaults: defaults)) { before in
            if before != nil, dropsAfterFirstPage {
                dropsAfterFirstPage = false
                throw URLError(.networkConnectionLost)
            }
            let page = Array(apps.filter { $0.createdAt < before ?? .infinity }.prefix(3))
            return MirageAPI.Page(apps: page, next: page.count == 3 ? page.last?.createdAt : nil)
        }
        _ = await walk(feed, 2)
        apps = (1...12).reversed().map { app($0) }
        dropsAfterFirstPage = true
        let names = await walk(feed, 40)
        #expect((3...12).allSatisfy { names.contains("app\($0)") })
    }

    @Test func ownPostComesUp() async {
        let feed = feed([app(2), app(1)], history: History(defaults: defaults))
        await feed.fill()
        feed.show(app(9), isNew: true)
        #expect(await walk(feed, 2) == ["app9", "app1"])
    }

    @Test func likesAreKeptNewestFirst() {
        let history = History(defaults: defaults)
        for id in ["a", "b", "c"] { history.setLike(id, true) }
        history.setLike("b", false)
        #expect(History(defaults: defaults).liked == ["c", "a"])
        history.setLike("a", true)
        #expect(history.liked == ["a", "c"])
    }

    @Test func hidingAGameHidesVersionsMadeFromIt() {
        let history = History(defaults: defaults)
        var remix = app(2, by: "someone")
        remix.remixOf = PostedApp.Credit(original: .init(id: "app1", name: "App 1", creatorId: "c", creatorName: "c"))
        #expect(!remix.isHidden(by: BlockList(), history))
        history.report("app1")
        #expect(remix.isHidden(by: BlockList(), history))
        remix.remixOf = PostedApp.Credit(original: nil)
        #expect(!remix.isHidden(by: BlockList(), history))
    }
}

struct MakingTests {
    @Test func stepsFollowTheCode() {
        #expect(Step(writing: "") == .dreaming)
        #expect(Step(writing: "<!doctype html><style>") == .colors)
        #expect(Step(writing: "<style></style><body>") == .world)
        let script = "<style></style><body><script>"
        #expect(Step(writing: script) == .rules)
        #expect(Step(writing: script + "const A = window.AudioContext; a = new A();") == .sound)
        // It says what is being written now, not what came up once.
        let later = "const A = window.AudioContext;" + String(repeating: "g.fillStyle = c; g.beginPath(); g.fill();", count: 50)
        #expect(Step(writing: script + later) == .drawing)
        #expect(Step(writing: "<script></script>") == .finishing)
        #expect(Step.words(in: "ctx.fillStyle = 'moonlight'; a.b") == ["fillstyle", "moonlight"])
        #expect(Step.words(in: "localStorage.set(beginning2)") == ["beginning"])
    }

    private func edit(_ old: String, _ new: String) -> String { "<<<<<<< FIND\n\(old)\n=======\n\(new)\n>>>>>>> REPLACE" }

    @Test func editsLeaveTheRestAlone() throws {
        let file = "<!--mirage {}-->\n<html>\n  a();\n  b(\"🐸\");\n  c();\n</html>"
        let reply = "Here you go:\n" + edit("  c();", "  c();\n  d();") + "\n\n" + edit("  a();\n", "  a2();\n")
        #expect(try AppEdits.apply(reply, to: file) == "<!--mirage {}-->\n<html>\n  a2();\n  b(\"🐸\");\n  c();\n  d();\n</html>")
        #expect(try AppEdits.apply(edit("  a();\n", ""), to: file).contains("<html>\n  b("))
        #expect(!AppEdits.areIn("<html></html>"))
    }

    @Test(arguments: [
        "<<<<<<< FIND\na\n=======\nb", // Cut short.
        "<<<<<<< FIND\nz\n=======\nb\n>>>>>>> REPLACE", // Not there.
        "<<<<<<< FIND\nx\n=======\nb\n>>>>>>> REPLACE", // There twice.
        "<<<<<<< FIND\na\n=======\na\n>>>>>>> REPLACE", // Changes nothing.
        "<<<<<<< FIND\n\n=======\nb\n>>>>>>> REPLACE", // Finds anything.
        "<<<<<<< FIND\na\nx\n=======\nb\n>>>>>>> REPLACE\n<<<<<<< FIND\na\n=======\nc\n>>>>>>> REPLACE", // Overlap.
    ]) func editsThatDontFitAreRefused(_ reply: String) {
        #expect(throws: AppEdits.Unusable.self) { try AppEdits.apply(reply, to: "a\nx\nx\n") }
    }

    /// Reading a script must never run it.
    @Test func checksThatScriptsParse() async {
        #expect(await AppEdits.parses("<html><script>const a = 1; while (true) {}</script><script type=\"text/plain\">not code</script></html>"))
        #expect(await !AppEdits.parses("<html><script>const a = 1; if (</script></html>"))
        #expect(await !AppEdits.parses("<html><script>} while (true) {} {</script></html>"))
    }

    @Test func aReplyWithoutDetailsKeepsTheName() throws {
        let code = "<!doctype html><html></html>"
        let current = AppDetails(name: "Neon Taxi", tagline: "Weave through traffic")
        #expect(try AppWriter.read(code, current: current).details == current)
        #expect(try !AppWriter.read(code).details.tagline.isEmpty)
        let partial = try AppWriter.read("<!--mirage {\"name\":\"Moon Hop\",\"color\":7}-->" + code).details
        #expect(partial.name == "Moon Hop" && partial.color == "blue" && !partial.tagline.isEmpty)
    }

    @Test func deletingAPostKeepsTheGameAsUnshared() {
        let drafts = Drafts()
        let draft = Draft(version: AppVersion(details: AppDetails(), code: ""), postedID: "abcdefghijkl", isChanged: false)
        drafts.save(draft)
        defer { drafts.delete(draft) }
        drafts.forgetPost("abcdefghijkl")
        let kept = Drafts().all.first { $0.id == draft.id }
        #expect(kept?.postedID == nil && kept?.isChanged == true)
    }

    /// A change to someone's game is a new one that credits it. A change to
    /// your own is still yours.
    @Test func asksForAChangeOrARemix() {
        let app = AppVersion(details: AppDetails(), code: "<html>old</html>")
        #expect(AppWriter.request(remixing: app, to: "in space").contains("new name"))
        #expect(!AppWriter.request(changing: app, to: "in space").contains("new name"))
        for request in [AppWriter.request(remixing: app, to: "in space"), AppWriter.request(changing: app, to: "in space")] {
            #expect(request.contains("in space") && request.contains("<html>old</html>"))
        }
    }

    @Test func offersTheLinkOnlyWhenTheSharedCopyIsCurrent() {
        let workshop = Workshop(session: Session(), drafts: Drafts())
        let version = AppVersion(details: AppDetails(), code: "<html></html>")
        workshop.open(Draft(version: version))
        #expect(workshop.link == nil)
        workshop.open(Draft(version: version, postedID: "abcdefghijkl", isChanged: true))
        #expect(workshop.link == nil)
        workshop.open(Draft(version: version, postedID: "abcdefghijkl", isChanged: false))
        #expect(workshop.link?.path() == "/apps/abcdefghijkl")
    }

    @Test func changesCanBeUndone() throws {
        func version(_ code: Int) -> AppVersion { AppVersion(details: AppDetails(), code: "\(code)") }
        // Saved before versions were kept.
        let old = try JSONEncoder().encode(Draft(version: version(0), isChanged: false))
        #expect(!String(decoding: old, as: UTF8.self).contains("earlier"))
        var draft = try JSONDecoder().decode(Draft.self, from: old)
        #expect(!draft.canUndo && !draft.canRedo)
        for change in 1...12 { draft.take(version(change)) }
        draft.undo()
        draft.undo()
        #expect(draft.version.code == "10" && draft.canRedo && draft.isChanged == true)
        draft.redo()
        #expect(draft.version.code == "11")
        // A new change after an undo starts a new line.
        draft.take(version(20))
        #expect(!draft.canRedo)
        var steps = 0
        while draft.canUndo { draft.undo(); steps += 1 }
        #expect(steps == 10)
    }

    @Test func suggestedNamesAreAllowed() {
        for _ in 0..<50 { #expect(CreatorName.isValid(CreatorName.suggestion())) }
        #expect(!CreatorName.isValid("a b") && !CreatorName.isValid("ab"))
    }
}
