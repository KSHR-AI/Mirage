import SwiftUI
import UIKit

/// Pages through the feed and decides whether a touch moves it or plays.
///
/// - Until the current app has been touched, a vertical swipe anywhere moves
///   the feed.
/// - A tap, a hold, or a sideways drag starts playing. From then on the app
///   gets every touch on it, so no drag in a game can skip to the next one.
/// - A swipe that starts on Mirage's row always moves the feed, so no app can
///   trap anyone. So does any swipe while the app is paused.
///
/// One app runs at a time. The next and previous ones are loaded, shown as a
/// picture, and suspended. Everything further away is unloaded.
struct FeedPager: UIViewControllerRepresentable {
    let feed: Feed
    let items: [Feed.Item]
    let currentID: Int?
    let mode: Feed.Mode
    let isActive: Bool
    let parts: FeedParts
    @Environment(History.self) private var history

    func makeUIViewController(context: Context) -> FeedPagerController {
        FeedPagerController(feed: feed, history: history, parts: parts)
    }

    func updateUIViewController(_ controller: FeedPagerController, context: Context) {
        controller.update(items: items, currentID: currentID, mode: mode, isActive: isActive)
    }
}

/// Mirage's own controls. The pager hosts them, so it can tell their touches
/// from an app's.
struct FeedParts {
    /// The row below every app.
    let row: AnyView
    /// What an app is, over its lower edge until it's played.
    let details: (Feed.Item) -> AnyView
    let create: () -> Void
}

final class FeedPagerController: UIViewController, UIScrollViewDelegate {
    private let feed: Feed
    private let history: History
    private let parts: FeedParts
    private let scrollView = FeedScrollView()
    private let bar: UIHostingController<AnyView>
    private let touches = TouchWatcher()
    /// Apps get ready here, hidden behind the current page. WebKit doesn't
    /// paint a page that is scrolled out of view.
    private let backstage = UIView()

    private var items: [Feed.Item] = []
    private var pages: [Int: FeedPage] = [:]
    private var index = 0
    private var mode = Feed.Mode.browsing
    private var isActive = false
    private var pageSize = CGSize.zero
    /// The height of the clock's area. Kept while the clock is hidden, so a
    /// game doesn't change size when it starts.
    private var topInset: CGFloat = 0

    init(feed: Feed, history: History, parts: FeedParts) {
        self.feed = feed
        self.history = history
        self.parts = parts
        bar = UIHostingController(rootView: parts.row)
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
        scrollView.backgroundColor = Theme.inkUI
        view.backgroundColor = Theme.inkUI
        view.addSubview(backstage)
        view.addSubview(scrollView)

        addChild(bar)
        bar.safeAreaRegions = []
        bar.view.backgroundColor = Theme.inkUI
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
        topInset = max(topInset, view.safeAreaInsets.top)
        // The row's buttons may reach a little into the home indicator's area.
        let spare = max(view.safeAreaInsets.bottom - 14, 0)
        let barHeight = bar.sizeThatFits(in: CGSize(width: size.width, height: .infinity)).height.rounded(.up) + spare
        bar.view.frame = CGRect(x: 0, y: size.height - barHeight, width: size.width, height: barHeight)
        let page = CGSize(width: size.width, height: max(0, size.height - barHeight))
        for page in pages.values { page.topInset = topInset }
        guard page != pageSize else { return }
        pageSize = page
        scrollView.frame = CGRect(origin: .zero, size: page)
        backstage.frame = scrollView.frame
        layoutPages()
        scrollView.contentOffset.y = CGFloat(index) * page.height
        refresh()
    }

    // MARK: Following the feed

    func update(items: [Feed.Item], currentID: Int?, mode: Feed.Mode, isActive: Bool) {
        loadViewIfNeeded()
        self.isActive = isActive
        self.mode = mode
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
        currentPage?.mode = mode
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
        if bar.view.frame.contains(start) || currentPage?.isRunning != true || currentPage?.isReady != true { return true }
        if feed.mode == .playing { return false }
        if abs(moved.y) > abs(moved.x) { return true }
        startPlaying()
        return false
    }

    private func startPlaying() {
        guard let page = currentPage, page.isReady, page.isRunning || page.mode == .paused else { return }
        if feed.mode == .paused { Feel.tap() }
        feed.play()
        mode = feed.mode
        page.mode = mode
        showTint()
    }

    // MARK: Scrolling

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard pageSize.height > 0 else { return }
        // A quick second swipe can reach a page before the first one settles.
        showPages(around: Int((scrollView.contentOffset.y / pageSize.height).rounded()))
        updateDistances()
    }

    private func updateDistances() {
        guard pageSize.height > 0 else { return }
        let place = scrollView.contentOffset.y / pageSize.height
        for (position, item) in items.enumerated() where pages[item.id] != nil {
            pages[item.id]?.setDistance(abs(place - CGFloat(position)))
        }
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
        if feed.currentID != items[index].id {
            Feel.snap()
            feed.settle(on: items[index].id)
            mode = feed.mode
        }
        refresh()
    }

    // MARK: Pages

    private func layoutPages() {
        scrollView.contentSize = CGSize(width: pageSize.width, height: pageSize.height * CGFloat(items.count))
        for (position, item) in items.enumerated() {
            // Not the frame: pages are scaled while they move.
            pages[item.id]?.view.bounds.size = pageSize
            pages[item.id]?.view.center = middle(of: position)
        }
        updateDistances()
    }

    private func middle(of position: Int) -> CGPoint {
        CGPoint(x: pageSize.width / 2, y: (CGFloat(position) + 0.5) * pageSize.height)
    }

    private func showPages(around center: Int) {
        for position in max(0, center - 1)...max(0, center + 1) where position < items.count {
            let item = items[position]
            guard pages[item.id] == nil else { continue }
            let page = FeedPage(item: item, backstage: backstage, parts: parts)
            page.topInset = topInset
            page.onChange = { [weak self] in
                self?.loadNext()
                self?.showTint()
            }
            page.onGone = { [weak self] in self?.feed.remove($0) }
            pages[item.id] = page
            addChild(page)
            page.view.bounds.size = pageSize
            page.view.center = middle(of: position)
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
            page.isRunning = isActive && page.isCurrent && mode != .paused
            if !page.isCurrent { page.mode = .browsing }
        }
        currentPage?.mode = mode
        showTint()
        loadNext()
    }

    /// The row takes on the app's own color, so the app seems to fill the screen.
    private func showTint() {
        let tint = currentPage?.bottomColor
        if feed.tint != tint { feed.tint = tint }
        let color = mode == .playing ? tint ?? Theme.inkUI : Theme.inkUI
        guard bar.view.backgroundColor != color else { return }
        UIView.animate(withDuration: 0.28, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bar.view.backgroundColor = color
        }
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
            guard !isBack else { return }
            if !history.hasUsed(id) { MiniAppStorage.delete(.posted(id)) }
            if !history.likes(id) { Thumbnail.delete(id) }
        }
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        for (id, page) in pages where !items.indices.contains(index) || id != items[index].id { page.unload() }
    }
}

/// One page: a picture or cover, with the running app underneath and what it
/// is on top.
final class FeedPage: UIViewController {
    private enum Phase { case waiting, loading, ready, unloaded, failed }

    /// There is something to play.
    var isReady: Bool { phase == .ready }

    let item: Feed.Item
    var onChange: () -> Void = {}
    var onGone: (String) -> Void = { _ in }
    var topInset: CGFloat = 0 { didSet { if topInset != oldValue { layoutApp() } } }
    private(set) var bottomColor: UIColor?

    var isCurrent = false {
        didSet { if isCurrent, !oldValue, phase == .loading, let sandbox { attach(sandbox) } }
    }
    var isRunning = false {
        didSet { if isRunning != oldValue { isRunning ? resume() : pause() } }
    }
    var mode = Feed.Mode.browsing {
        didSet { if mode != oldValue { showMode() } }
    }

    private let backstage: UIView
    private let parts: FeedParts
    private let picture = UIImageView()
    private let shade = ShadeView()
    private let dim = UIView()
    private let pausedMark = UIImageView(image: UIImage(
        systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .bold)
    ))
    private var details: UIHostingController<AnyView>?
    private var cover: UIHostingController<FeedCover>?
    private var sandbox: MiniAppSandbox?
    private var phase = Phase.waiting
    private var task: Task<Void, Never>?
    /// Outdates a pause or resume still under way.
    private var turn = 0
    private var distance: CGFloat = 0

    init(item: Feed.Item, backstage: UIView, parts: FeedParts) {
        self.item = item
        self.backstage = backstage
        self.parts = parts
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.inkUI
        view.clipsToBounds = true
        view.layer.cornerCurve = .continuous
        picture.frame = view.bounds
        picture.isHidden = true
        view.addSubview(picture)
        showCover(item.app.map { .loading($0.details, picture: $0.id) } ?? .caughtUp)
        guard item.app != nil else { return }
        shade.frame = view.bounds
        shade.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(shade)
        dim.backgroundColor = Theme.inkUI.withAlphaComponent(0.6)
        dim.isUserInteractionEnabled = false
        dim.alpha = 0
        view.insertSubview(dim, belowSubview: shade)
        pausedMark.tintColor = .white
        pausedMark.contentMode = .center
        pausedMark.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        pausedMark.layer.cornerRadius = 44
        pausedMark.alpha = 0
        view.addSubview(pausedMark)
        details = host(parts.details(item))
        details?.view.isUserInteractionEnabled = false
    }

    private func host(_ content: AnyView) -> UIHostingController<AnyView> {
        let host = UIHostingController(rootView: content)
        host.safeAreaRegions = []
        host.sizingOptions = .intrinsicContentSize
        host.view.backgroundColor = .clear
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        return host
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        dim.frame = view.bounds
        pausedMark.frame = CGRect(x: size.width / 2 - 44, y: size.height * 0.42 - 44, width: 88, height: 88)
        layoutApp()
        guard let details else { return }
        let height = details.sizeThatFits(in: CGSize(width: size.width, height: CGFloat.infinity)).height
        details.view.bounds.size = CGSize(width: size.width, height: height)
        details.view.center = CGPoint(x: size.width / 2, y: size.height - height / 2 - 6)
    }

    /// How far the page is from filling the screen, from 0 to 1. Pages lift off
    /// as they leave and settle as they arrive.
    func setDistance(_ distance: CGFloat) {
        let away = min(max(distance, 0), 1)
        guard away != self.distance else { return }
        self.distance = away
        let isStill = UIAccessibility.isReduceMotionEnabled
        view.layer.cornerRadius = away == 0 || isStill ? 0 : min(away * 6, 1) * 44
        view.transform = isStill ? .identity : CGAffineTransform(scaleX: 1 - away * 0.1, y: 1 - away * 0.1)
        details?.view.transform = isStill ? .identity : CGAffineTransform(translationX: 0, y: away * 70)
        if mode != .playing { details?.view.alpha = 1 - away * 1.4 }
    }

    /// The app's own scrolling, and the whole screen, wait until it's played.
    private func showMode() {
        sandbox?.webView.scrollView.isScrollEnabled = mode == .playing
        let isOver = mode != .playing
        UIView.animate(withDuration: 0.28, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            for view in [self.shade, self.details?.view] { view?.alpha = isOver ? 1 : 0 }
            for view in [self.dim, self.pausedMark] { view.alpha = self.mode == .paused ? 1 : 0 }
        }
        details?.view.accessibilityElementsHidden = !isOver
    }

    /// Apps that know about the clock run behind it. Others start below it.
    private func layoutApp() {
        let frame = view.bounds.inset(by: UIEdgeInsets(top: sandbox?.isFullBleed == false ? topInset : 0, left: 0, bottom: 0, right: 0))
        picture.frame = frame
        guard let sandbox else { return }
        sandbox.webView.topInset = sandbox.isFullBleed ? topInset : 0
        if sandbox.webView.superview != nil { sandbox.webView.frame = frame }
    }

    var isLoading: Bool { phase == .loading }

    /// One that failed or was unloaded waits for the person to come back to it.
    func needsLoad(isCurrent: Bool) -> Bool {
        item.app != nil && (phase == .waiting || phase == .unloaded && isCurrent)
    }

    func load() {
        guard let app = item.app else { return }
        phase = .loading
        showCover(.loading(app.details, picture: app.id))
        task = Task {
            do {
                // Asked for every time, so an app hidden since then stays away.
                let (_, code) = try await MirageAPI().open(app.id)
                let sandbox = try await MiniAppSandbox.open(code: code, storage: .posted(app.id)) { [weak self] in
                    self?.stop()
                }
                try Task.checkCancellation()
                self.sandbox = sandbox
                sandbox.webView.scrollView.isScrollEnabled = mode == .playing
                attach(sandbox)
                await sandbox.waitUntilDrawn()
                guard !Task.isCancelled, phase == .loading else { return }
                phase = .ready
                if let image = await sandbox.picture() {
                    takeColors(from: image)
                    Thumbnail.save(image, as: app.id)
                }
                guard !Task.isCancelled, phase == .ready else { return }
                if isRunning { resume() } else { pause() }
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
            if let app = item.app { showCover(.loading(app.details, picture: app.id)) }
        }
    }

    private func attach(_ sandbox: MiniAppSandbox) {
        let place = isCurrent ? view! : backstage
        guard sandbox.webView.superview != place else { return }
        place.insertSubview(sandbox.webView, at: 0)
        layoutApp()
    }

    private func resume() {
        guard phase == .ready, let sandbox else { return }
        turn += 1
        let turn = turn
        sandbox.webView.setAllMediaPlaybackSuspended(false)
        attach(sandbox)
        Task {
            await sandbox.waitForFrame()
            guard turn == self.turn else { return }
            picture.isHidden = true
            hideCover()
        }
    }

    /// Leaves a picture and takes the app out of the window, which suspends it.
    private func pause() {
        guard phase == .ready, let sandbox else { return }
        turn += 1
        let turn = turn
        sandbox.webView.setAllMediaPlaybackSuspended(true)
        // On its way out it stays in place, or the page would show bare.
        let isShowing = sandbox.webView.superview == view
        if !isShowing { attach(sandbox) }
        let mustWait = !isShowing || cover?.view.isHidden == false
        Task {
            let isDrawn = mustWait ? await sandbox.waitForFrame() : true
            let image = isDrawn ? await sandbox.picture() : nil
            guard turn == self.turn else { return }
            if let image {
                picture.image = image
                takeColors(from: image)
                picture.isHidden = false
                hideCover()
            } else if cover?.view.isHidden != false {
                // Nothing to leave in its place.
                return
            }
            sandbox.webView.removeFromSuperview()
        }
    }

    private func takeColors(from image: UIImage) {
        view.backgroundColor = image.edgeColor(atTop: true)
        bottomColor = image.edgeColor(atTop: false)
        onChange()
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
        let content = FeedCover(state: state, retry: { [weak self] in self?.load() }, create: parts.create)
        if let cover {
            cover.rootView = content
            cover.view.isHidden = false
            return
        }
        let cover = UIHostingController(rootView: content)
        cover.safeAreaRegions = []
        cover.view.backgroundColor = .clear
        cover.view.frame = view.bounds
        cover.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addChild(cover)
        view.addSubview(cover.view)
        cover.didMove(toParent: self)
        self.cover = cover
    }

    private func hideCover() {
        guard let view = cover?.view, !view.isHidden else { return }
        UIView.animate(withDuration: 0.35, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            view.alpha = 0
        } completion: { _ in
            view.isHidden = self.phase == .ready
            view.alpha = 1
        }
    }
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

/// Darkens the clock's area and the lower edge, so white text reads on any app.
private final class ShadeView: UIView {
    private let top = CAGradientLayer()
    private let bottom = CAGradientLayer()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        let ink = Theme.inkUI
        top.colors = [ink.withAlphaComponent(0.55).cgColor, ink.withAlphaComponent(0).cgColor]
        bottom.colors = [0, 0.62, 0.9, 1].map { ink.withAlphaComponent($0).cgColor }
        bottom.locations = [0, 0.36, 0.66, 1]
        layer.addSublayer(top)
        layer.addSublayer(bottom)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        top.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 90)
        bottom.frame = CGRect(x: 0, y: bounds.height - 300, width: bounds.width, height: 300)
        CATransaction.commit()
    }
}

private extension UIImage {
    /// The average color along the top or bottom edge.
    func edgeColor(atTop: Bool) -> UIColor? {
        guard let image = cgImage else { return nil }
        let y = atTop ? 0 : max(0, image.height - 3)
        guard let strip = image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: min(3, image.height))) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
    }
}
