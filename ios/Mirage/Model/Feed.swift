import Observation
import UIKit

/// The endless feed: posts this person hasn't seen, newest first, then
/// earlier ones again, marked as such.
@Observable
final class Feed {
    struct Item: Identifiable, Equatable {
        enum Content: Equatable {
            case app(PostedApp, isRepeat: Bool)
            /// Says that everything after it has been seen before.
            case caughtUp
        }
        let id: Int
        var content: Content

        var app: PostedApp? {
            if case .app(let app, _) = content { app } else { nil }
        }
        var isRepeat: Bool {
            if case .app(_, let isRepeat) = content { isRepeat } else { false }
        }
    }

    enum Mode {
        /// Nobody has touched the app yet. Swipes move the feed.
        case browsing
        /// The app gets every touch.
        case playing
        case paused
    }

    private static let ahead = 4
    private static let pagesPerFill = 4
    private static let pagesOfNews = 20

    private(set) var items: [Item] = []
    private(set) var currentID: Int?
    private(set) var hasLoaded = false
    private(set) var problem: String?
    private(set) var mode = Mode.browsing
    /// The color along the current app's lower edge.
    var tint: UIColor?

    /// Every app the server listed since the last reload.
    @ObservationIgnored private var known: [PostedApp] = []
    /// Known apps still waiting for their turn in this round.
    @ObservationIgnored private var fresh: [PostedApp] = []
    @ObservationIgnored private var replays: [PostedApp] = []
    @ObservationIgnored private var next: Double?
    /// When the latest post the server listed was made.
    @ObservationIgnored private var newest = 0.0
    @ObservationIgnored private var reachedEnd = false
    @ObservationIgnored private var saidCaughtUp = false
    @ObservationIgnored private var lastID = 0
    @ObservationIgnored private var filling: Task<Void, Never>?
    @ObservationIgnored private var checkedAt = Date.distantPast

    @ObservationIgnored private let blocks: BlockList
    @ObservationIgnored private let history: History
    @ObservationIgnored private let fetch: (Double?) async throws -> MirageAPI.Page

    init(
        blocks: BlockList, history: History,
        fetch: @escaping (Double?) async throws -> MirageAPI.Page = { try await MirageAPI().feed(before: $0) }
    ) {
        self.blocks = blocks
        self.history = history
        self.fetch = fetch
    }

    var current: Item? { items.first { $0.id == currentID } }
    private var currentIndex: Int { items.firstIndex { $0.id == currentID } ?? 0 }

    // MARK: Moving

    func advance() { step(by: 1) }
    func goBack() { step(by: -1) }

    private func step(by offset: Int) {
        let index = currentIndex + offset
        if items.indices.contains(index) { settle(on: items[index].id) }
    }

    /// The feed came to rest on an item.
    func settle(on id: Int) {
        if id != currentID { mode = .browsing }
        currentID = id
        if let app = current?.app { history.see(app.id) }
        Task { await fill() }
    }

    func play() {
        guard mode != .playing, let app = current?.app else { return }
        mode = .playing
        history.use(app.id)
    }

    func pause() { if mode == .playing { mode = .paused } }

    // MARK: Filling

    func reload() async {
        filling?.cancel()
        filling = nil
        known = []
        fresh = []
        replays = []
        next = nil
        newest = 0
        reachedEnd = false
        saidCaughtUp = false
        items = []
        currentID = nil
        mode = .browsing
        hasLoaded = false
        await fill()
    }

    /// Keeps a few items ready after the current one.
    func fill() async {
        if let filling { return await filling.value }
        let task = Task { await addItems() }
        filling = task
        await task.value
        if filling == task { filling = nil }
    }

    /// Looks for posts made while Mirage was in the background.
    func checkForNew() async {
        guard hasLoaded, checkedAt.timeIntervalSinceNow < -300 else { return }
        await fetchNewest()
        await fill()
    }

    private func addItems() async {
        var fetched = 0
        while !Task.isCancelled, items.count - currentIndex <= Self.ahead {
            if let app = takeAllowed(from: &fresh) {
                saidCaughtUp = false
                append(.app(app, isRepeat: false))
            } else if !reachedEnd, fetched < Self.pagesPerFill, await fetchPage() {
                fetched += 1
            } else if Task.isCancelled {
                return
            } else if reachedEnd, !saidCaughtUp, items.last?.isRepeat == false {
                saidCaughtUp = true
                append(.caughtUp)
            } else if let app = takeAllowed(from: &replays) {
                append(.app(app, isRepeat: true))
            } else {
                // Everything had its turn. Start another round, new posts first.
                if reachedEnd, !items.isEmpty { await fetchNewest() }
                let order = known.filter(isAllowed)
                guard !order.isEmpty, !Task.isCancelled else { break }
                if fresh.isEmpty { replays = leastRecent(order) }
            }
        }
        if Task.isCancelled { return }
        if currentID == nil, let first = items.first { settle(on: first.id) }
        hasLoaded = hasLoaded || problem == nil
    }

    private func fetchPage() async -> Bool {
        do {
            let page = try await fetch(next)
            if Task.isCancelled { return false }
            if next == nil { checkedAt = .now }
            if next == nil { newest = page.apps.first?.createdAt ?? 0 }
            add(page.apps)
            next = page.next
            reachedEnd = page.next == nil
            problem = nil
            return true
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
            return false
        }
    }

    /// Reads back to what was newest last time, so nothing falls in between.
    private func fetchNewest() async {
        var latest = newest
        var cursor: Double?
        for _ in 0..<Self.pagesOfNews {
            guard let page = try? await fetch(cursor), !Task.isCancelled else { return }
            checkedAt = .now
            latest = max(latest, page.apps.first?.createdAt ?? 0)
            add(page.apps)
            cursor = page.next
            // A page can be empty when its posts were just taken down.
            if cursor == nil || page.apps.last.map({ $0.createdAt <= newest }) == true { break }
        }
        newest = latest
    }

    private func add(_ apps: [PostedApp]) {
        let new = apps.filter { app in !known.contains { $0.id == app.id } }
        known += new
        fresh += new.filter { !history.hasSeen($0.id) }
        replays += new.filter { history.hasSeen($0.id) }
    }

    /// Apps already lined up count as just shown.
    private func leastRecent(_ apps: [PostedApp]) -> [PostedApp] {
        let shown = items.compactMap(\.app?.id)
        return apps
            .map { app in (app, shown.lastIndex(of: app.id) ?? -1) }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    private func takeAllowed(from list: inout [PostedApp]) -> PostedApp? {
        list.removeAll { !isAllowed($0) }
        return list.isEmpty ? nil : list.removeFirst()
    }

    private func isAllowed(_ app: PostedApp) -> Bool {
        !app.isHidden(by: blocks, history)
    }

    private func append(_ content: Item.Content) {
        items.append(makeItem(content))
    }

    private func makeItem(_ content: Item.Content) -> Item {
        lastID += 1
        return Item(id: lastID, content: content)
    }

    // MARK: Changes

    /// Goes to an app someone picked, or just posted.
    func show(_ app: PostedApp, isNew: Bool = false) {
        guard isNew || current?.app?.id != app.id else { return }
        showNext(app)
        if current?.app?.id != app.id { advance() }
    }

    private func showNext(_ app: PostedApp) {
        known.removeAll { $0.id == app.id }
        known.insert(app, at: 0)
        fresh.removeAll { $0.id == app.id }
        replays.removeAll { $0.id == app.id }
        drop { $0.app?.id == app.id }
        let item = makeItem(.app(app, isRepeat: false))
        items.insert(item, at: items.isEmpty ? 0 : currentIndex + 1)
        if currentID == nil { settle(on: item.id) }
        hasLoaded = true
    }

    /// Takes out an app that was deleted or hidden.
    func remove(_ id: String) {
        known.removeAll { $0.id == id }
        fresh.removeAll { $0.id == id }
        replays.removeAll { $0.id == id }
        drop { $0.app?.id == id }
        Task { await fill() }
    }

    /// Takes out whatever this person has since blocked or reported.
    func applyFilters() {
        drop { $0.app.map { !self.isAllowed($0) } ?? false }
        Task { await fill() }
    }

    private func drop(where isGone: (Item) -> Bool) {
        guard items.contains(where: isGone) else { return }
        let index = currentIndex
        let successor = items[index...].first { !isGone($0) } ?? items[..<index].last { !isGone($0) }
        items.removeAll(where: isGone)
        if successor?.id != currentID {
            currentID = nil
            mode = .browsing
            if let successor { settle(on: successor.id) }
        }
    }
}
