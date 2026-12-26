import SwiftUI
import UIKit

/// Pages through the feed and decides whether a touch moves it or plays.
///
/// - Until the current app has been touched, a vertical swipe anywhere moves
///   the feed.
/// - A tap, a hold, or a sideways drag starts playing. From then on the app
///   gets every touch on it, so no drag in a game can skip to the next one.
/// - A swipe that starts on Mirage's bar always moves the feed, so no app can
///   trap anyone.
///
/// One app runs at a time. The next and previous ones are loaded, shown as a
/// picture, and suspended. Everything further away is unloaded.
struct FeedPager: UIViewControllerRepresentable {
    let feed: Feed
    let items: [Feed.Item]
    let currentID: Int?
    let isPlaying: Bool
    let isActive: Bool
    let create: () -> Void
    let bar: AnyView
    @Environment(History.self) private var history

    func makeUIViewController(context: Context) -> FeedPagerController {
        FeedPagerController(feed: feed, history: history, bar: bar, create: create)
    }

    func updateUIViewController(_ controller: FeedPagerController, context: Context) {
        controller.update(items: items, currentID: currentID, isPlaying: isPlaying, isActive: isActive)
    }
}

final class FeedPagerController: UIViewController, UIScrollViewDelegate {
    private let feed: Feed
    private let history: History
    private let create: () -> Void
    private let scrollView = FeedScrollView()
    private let bar: UIHostingController<AnyView>
    private let touches = TouchWatcher()
    /// Apps get ready here, hidden behind the current page. WebKit doesn't
    /// paint a page that is scrolled out of view.
    private let backstage = UIView()

    private var items: [Feed.Item] = []
    private var pages: [Int: FeedPage] = [:]
    private var index = 0
    private var isActive = false
    private var pageSize = CGSize.zero

    init(feed: Feed, history: History, bar: AnyView, create: @escaping () -> Void) {
        self.feed = feed
        self.history = history
        self.bar = UIHostingController(rootView: bar)
        self.create = create
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        scrollView.isPagingEnabled = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = true
        scrollView.scrollsToTop = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = self
        scrollView.mayMove = { [weak self] in self?.mayMove($0) ?? false }
        scrollView.backgroundColor = .black
        view.addSubview(backstage)
        view.addSubview(scrollView)

        addChild(bar)
        bar.safeAreaRegions = []
        bar.view.backgroundColor = .black
        view.addSubview(bar.view)
        bar.didMove(toParent: self)

        // Swipes on the bar move the feed too.
        view.addGestureRecognizer(scrollView.panGestureRecognizer)
        touches.onUse = { [weak self] in
            guard let self, !scrollView.isDragging, !scrollView.isDecelerating else { return }
            startPlaying()
        }
        scrollView.addGestureRecognizer(touches)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        let barHeight = bar.sizeThatFits(in: CGSize(width: size.width, height: .infinity)).height.rounded(.up)
        bar.view.frame = CGRect(x: 0, y: size.height - barHeight, width: size.width, height: barHeight)
        let page = CGSize(width: size.width, height: max(0, size.height - barHeight))
        guard page != pageSize else { return }
        pageSize = page
        scrollView.frame = CGRect(origin: .zero, size: page)
        backstage.frame = scrollView.frame
        layoutPages()
        scrollView.contentOffset.y = CGFloat(index) * page.height
        refresh()
    }

    // MARK: Following the feed

    func update(items: [Feed.Item], currentID: Int?, isPlaying: Bool, isActive: Bool) {
        loadViewIfNeeded()
        self.isActive = isActive
        let shownID = self.items.indices.contains(index) ? self.items[index].id : nil
        if items != self.items {
            self.items = items
            let ids = Set(items.map(\.id))
            for id in pages.keys where !ids.contains(id) { unload(id) }
            // Items before this one may have gone. Stay on the same page.
            if let moved = items.firstIndex(where: { $0.id == shownID }), moved != index {
                scrollView.contentOffset.y += CGFloat(moved - index) * pageSize.height
                index = moved
            }
            layoutPages()
        }
        if let target = items.firstIndex(where: { $0.id == currentID }), currentID != shownID {
            let isNeighbor = abs(target - index) == 1 && items.contains { $0.id == shownID }
            index = target
            showPages(around: target)
            scrollView.setContentOffset(CGPoint(x: 0, y: CGFloat(target) * pageSize.height), animated: isNeighbor)
            if isNeighbor { return }
        }
        currentPage?.isPlaying = isPlaying
        if !isMoving { refresh() }
    }

    private var currentPage: FeedPage? {
        items.indices.contains(index) ? pages[items[index].id] : nil
    }

    private var isMoving: Bool { scrollView.isDragging || scrollView.isDecelerating }

    // MARK: Touches

    private func mayMove(_ pan: UIPanGestureRecognizer) -> Bool {
        let moved = pan.translation(in: view)
        let now = pan.location(in: view)
        let start = CGPoint(x: now.x - moved.x, y: now.y - moved.y)
        if bar.view.frame.contains(start) || currentPage?.isRunning != true { return true }
        if feed.isPlaying { return false }
        if abs(moved.y) > abs(moved.x) { return true }
        startPlaying()
        return false
    }

    private func startPlaying() {
        guard currentPage?.isRunning == true else { return }
        currentPage?.isPlaying = true
        feed.play()
    }

    // MARK: Scrolling

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard pageSize.height > 0 else { return }
        // A quick second swipe can reach a page before the first one settles.
        showPages(around: Int((scrollView.contentOffset.y / pageSize.height).rounded()))
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool) {
        if !willDecelerate { settle() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle() }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { settle() }

    private func settle() {
        guard pageSize.height > 0, !items.isEmpty else { return }
        let rested = Int((scrollView.contentOffset.y / pageSize.height).rounded())
        index = min(max(rested, 0), items.count - 1)
        if feed.currentID != items[index].id { feed.settle(on: items[index].id) }
        refresh()
    }

    // MARK: Pages

    private func layoutPages() {
        scrollView.contentSize = CGSize(width: pageSize.width, height: pageSize.height * CGFloat(items.count))
        for (position, item) in items.enumerated() {
            pages[item.id]?.view.frame = frame(at: position)
        }
    }

    private func frame(at position: Int) -> CGRect {
        CGRect(origin: CGPoint(x: 0, y: CGFloat(position) * pageSize.height), size: pageSize)
    }

    private func showPages(around center: Int) {
        for position in max(0, center - 1)...max(0, center + 1) where position < items.count {
            let item = items[position]
            guard pages[item.id] == nil else { continue }
            let page = FeedPage(item: item, backstage: backstage, create: create)
            page.onChange = { [weak self] in self?.loadNext() }
            page.onGone = { [weak self] in self?.feed.remove($0) }
            pages[item.id] = page
            addChild(page)
            page.view.frame = frame(at: position)
            scrollView.addSubview(page.view)
            page.didMove(toParent: self)
        }
    }

    /// Runs the current page, readies its neighbors, and unloads the rest.
    private func refresh() {
        guard pageSize.height > 0, items.indices.contains(index) else { return }
        showPages(around: index)
        let near = Set(items[max(0, index - 1)...min(items.count - 1, index + 1)].map(\.id))
        for id in pages.keys where !near.contains(id) { unload(id) }
        for (id, page) in pages {
            page.isCurrent = id == items[index].id
            page.isRunning = isActive && page.isCurrent
        }
        loadNext()
    }

    /// Loads one at a time: the current page, then the next, then the previous.
    private func loadNext() {
        for position in [index, index + 1, index - 1] where items.indices.contains(position) {
            guard let page = pages[items[position].id] else { continue }
            if page.isLoading { return }
            if page.needsLoad(isCurrent: position == index) { return page.load() }
        }
    }

    private func unload(_ id: Int) {
        guard let page = pages.removeValue(forKey: id) else { return }
        page.unload()
        page.willMove(toParent: nil)
        page.view.removeFromSuperview()
        page.removeFromParent()
        if let app = page.item.app { forget(app.id) }
    }

    /// Apps only scrolled past leave nothing behind on the iPhone.
    private func forget(_ id: String) {
        Task {
            // WebKit refuses while the page is still closing.
            try? await Task.sleep(for: .seconds(3))
            let isBack = pages.values.contains { $0.item.app?.id == id }
            if !isBack, !history.hasUsed(id) { MiniAppStorage.delete(.posted(id)) }
        }
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        for (id, page) in pages where !items.indices.contains(index) || id != items[index].id { page.unload() }
    }
}

/// One page: a picture or cover, with the running app underneath.
final class FeedPage: UIViewController {
    private enum Phase { case waiting, loading, ready, unloaded, failed }

    let item: Feed.Item
    var onChange: () -> Void = {}
    var onGone: (String) -> Void = { _ in }

    var isCurrent = false {
        didSet { if isCurrent, !oldValue, phase == .loading, let sandbox { attach(sandbox) } }
    }
    var isRunning = false {
        didSet { if isRunning != oldValue { isRunning ? resume() : pause() } }
    }
    /// The app's own scrolling waits until someone starts using it.
    var isPlaying = false {
        didSet { sandbox?.webView.scrollView.isScrollEnabled = isPlaying }
    }

    private let backstage: UIView
    private let create: () -> Void
    private let picture = UIImageView()
    private var cover: UIHostingController<FeedCover>?
    private var sandbox: MiniAppSandbox?
    private var phase = Phase.waiting
    private var task: Task<Void, Never>?
    /// Outdates a pause or resume still under way.
    private var turn = 0

    init(item: Feed.Item, backstage: UIView, create: @escaping () -> Void) {
        self.item = item
        self.backstage = backstage
        self.create = create
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.clipsToBounds = true
        picture.frame = view.bounds
        picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        picture.isHidden = true
        view.addSubview(picture)
        showCover(item.app.map { .loading($0.details) } ?? .caughtUp)
    }

    var isLoading: Bool { phase == .loading }

    /// One that failed or was unloaded waits for the person to come back to it.
    func needsLoad(isCurrent: Bool) -> Bool {
        item.app != nil && (phase == .waiting || phase == .unloaded && isCurrent)
    }

    func load() {
        guard let app = item.app else { return }
        phase = .loading
        showCover(.loading(app.details))
        task = Task {
            do {
                // Asked for every time, so an app hidden since then stays away.
                let (_, code) = try await MirageAPI().open(app.id)
                let sandbox = try await MiniAppSandbox.open(code: code, storage: .posted(app.id)) { [weak self] in
                    self?.stop()
                }
                try Task.checkCancellation()
                self.sandbox = sandbox
                sandbox.webView.scrollView.isScrollEnabled = isPlaying
                attach(sandbox)
                await sandbox.waitUntilDrawn()
                guard !Task.isCancelled, phase == .loading else { return }
                phase = .ready
                hideCover()
                if !isRunning { pause() }
            } catch let failure as MirageAPI.Failure where failure.code == "not-found" {
                return onGone(app.id)
            } catch {
                if Task.isCancelled { return }
                phase = .failed
                showCover(.failed(error.localizedDescription))
            }
            onChange()
        }
    }

    func unload() {
        task?.cancel()
        turn += 1
        sandbox?.webView.removeFromSuperview()
        sandbox = nil
        picture.image = nil
        picture.isHidden = true
        if item.app != nil {
            phase = .unloaded
            if let app = item.app { showCover(.loading(app.details)) }
        }
    }

    private func attach(_ sandbox: MiniAppSandbox) {
        let place = isCurrent ? view! : backstage
        guard sandbox.webView.superview != place else { return }
        sandbox.webView.frame = place.bounds
        sandbox.webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        place.insertSubview(sandbox.webView, at: 0)
    }

    private func resume() {
        guard phase == .ready, let sandbox else { return }
        turn += 1
        let turn = turn
        sandbox.webView.setAllMediaPlaybackSuspended(false)
        attach(sandbox)
        Task {
            await sandbox.waitForFrame()
            if turn == self.turn { picture.isHidden = true }
        }
    }

    /// Leaves a picture and takes the app out of the window, which suspends it.
    private func pause() {
        guard phase == .ready, let sandbox else { return }
        turn += 1
        let turn = turn
        sandbox.webView.setAllMediaPlaybackSuspended(true)
        attach(sandbox)
        Task {
            if !isCurrent { await sandbox.waitForFrame() }
            let image = await sandbox.picture()
            guard turn == self.turn else { return }
            picture.image = image
            picture.isHidden = image == nil
            sandbox.webView.removeFromSuperview()
        }
    }

    /// The app's process died.
    private func stop() {
        let wasRunning = isRunning
        unload()
        if wasRunning {
            phase = .failed
            showCover(.stopped)
        }
    }

    private func showCover(_ state: FeedCover.State) {
        let content = FeedCover(state: state, retry: { [weak self] in self?.load() }, create: create)
        if let cover {
            cover.rootView = content
            cover.view.isHidden = false
            return
        }
        let cover = UIHostingController(rootView: content)
        cover.safeAreaRegions = []
        cover.view.backgroundColor = .black
        cover.view.frame = view.bounds
        cover.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addChild(cover)
        view.addSubview(cover.view)
        cover.didMove(toParent: self)
        self.cover = cover
    }

    private func hideCover() { cover?.view.isHidden = true }
}

final class FeedScrollView: UIScrollView {
    var mayMove: (UIPanGestureRecognizer) -> Bool = { _ in true }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard recognizer == panGestureRecognizer else { return super.gestureRecognizerShouldBegin(recognizer) }
        return mayMove(panGestureRecognizer) && super.gestureRecognizerShouldBegin(recognizer)
    }
}

/// Notices a tap or hold on an app without taking it away from the app.
private final class TouchWatcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var onUse: () -> Void = {}
    private var hold: Task<Void, Never>?
    private var start = CGPoint.zero

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        hold?.cancel()
        start = location(in: nil)
        hold = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { self?.onUse() }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        // A flick can end before the feed's pan notices it. It isn't a tap.
        let end = location(in: nil)
        let rise = abs(end.y - start.y)
        if rise < 10 || rise <= abs(end.x - start.x) { onUse() }
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

    override func reset() { hold?.cancel() }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
