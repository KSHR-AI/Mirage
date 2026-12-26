import Foundation
import Observation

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

    private static let ahead = 4
    private static let pagesPerFill = 4

    private(set) var items: [Item] = []
    private(set) var currentID: Int?
    private(set) var hasLoaded = false
    private(set) var problem: String?
    /// The current app has been touched, so it gets every touch.
    var isPlaying = false

    /// Every app the server listed since the last reload.
    @ObservationIgnored private var known: [PostedApp] = []
    /// Known apps still waiting for their turn in this round.
    @ObservationIgnored private var fresh: [PostedApp] = []
    @ObservationIgnored private var replays: [PostedApp] = []
    @ObservationIgnored private var next: Double?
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
        if id != currentID { isPlaying = false }
        currentID = id
        if let app = current?.app { history.see(app.id) }
        Task { await fill() }
    }

    func play() {
        guard !isPlaying, let app = current?.app else { return }
        isPlaying = true
        history.use(app.id)
    }

    // MARK: Filling

    func reload() async {
        filling?.cancel()
        filling = nil
        known = []
        fresh = []
        replays = []
        next = nil
        reachedEnd = false
        saidCaughtUp = false
        items = []
        currentID = nil
        isPlaying = false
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

    private func fetchNewest() async {
        guard let page = try? await fetch(nil), !Task.isCancelled else { return }
        checkedAt = .now
        add(page.apps)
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
        !blocks.contains(app.creatorId) && !history.hasReported(app.id)
    }

    private func append(_ content: Item.Content) {
        items.append(makeItem(content))
    }

    private func makeItem(_ content: Item.Content) -> Item {
        lastID += 1
        return Item(id: lastID, content: content)
    }

    // MARK: Changes

    /// Puts something this person just posted right after the current page.
    func showNext(_ app: PostedApp) {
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
            isPlaying = false
            if let successor { settle(on: successor.id) }
        }
    }
}
