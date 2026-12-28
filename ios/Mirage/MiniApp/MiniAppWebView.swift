import CryptoKit
import SwiftUI
import WebKit

/// Which mini app a web view runs. Each one gets storage no other can open.
enum MiniAppStorage {
    case posted(String)
    case draft(UUID)

    var id: UUID {
        switch self {
        case .draft(let id): return id
        case .posted(let id):
            let hash = Array(SHA256.hash(data: Data("posted:\(id)".utf8)))
            return hash.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        }
    }

    static func delete(_ storage: MiniAppStorage) {
        WKWebsiteDataStore.remove(forIdentifier: storage.id) { _ in }
    }
}

/// Runs a stranger's HTML with nothing worth taking and no way to send it:
///
/// - Its origin, `mirage-app://<id>`, and its data store are its own. No
///   cookies, Keychain values, or other app's data are in reach.
/// - There are no script message handlers, so JavaScript can't call Swift.
/// - A content security policy and a content rule list each block every
///   network request. Navigation, new windows, and downloads are refused.
/// - WebRTC, which content policies don't cover in WebKit, is removed.
/// - Camera, microphone, motion, and file requests are denied.
/// - Outside a window it is suspended: no timers, drawing, or sound.
@MainActor
final class MiniAppSandbox: NSObject {
    static let scheme = "mirage-app"
    static let policy = [
        "default-src 'none'",
        "script-src 'unsafe-inline'",
        "style-src 'unsafe-inline'",
        "img-src data: blob:",
        "media-src data: blob:",
        "font-src data:",
        "base-uri 'none'",
        "form-action 'none'",
        "webrtc 'block'",
    ].joined(separator: "; ")

    private static let removals = """
    for (const name of ["RTCPeerConnection", "webkitRTCPeerConnection", "RTCDataChannel", "RTCIceTransport", "WebTransport"]) {
      Object.defineProperty(window, name, { value: undefined, writable: false, configurable: false });
    }
    """

    /// iOS sends a click only where an element is listening for one, which would
    /// leave a game that listens to the whole window waiting forever.
    private static let clickable = """
    const style = document.createElement("style");
    style.textContent = ":root { -webkit-tap-highlight-color: transparent; }";
    document.documentElement.append(style);
    document.body.addEventListener("click", () => {});
    // iOS tells the page about the clock's area only after its scripts have
    // run. Games that measured it in code look again when resized.
    const clock = document.createElement("div");
    clock.style.cssText = "position:fixed;top:0;left:0;width:1px;height:env(safe-area-inset-top,0px);visibility:hidden;pointer-events:none";
    document.documentElement.append(clock);
    let known = 0;
    new ResizeObserver(() => {
      if (clock.offsetHeight === known) return;
      known = clock.offsetHeight;
      // Between frames. Resizing a canvas clears it, and here it would stay
      // blank until the next one.
      setTimeout(() => window.dispatchEvent(new Event("resize")));
    }).observe(clock);
    """

    let webView: AppWebView
    /// The app keeps its own controls clear of the clock.
    let isFullBleed: Bool
    private let page: URL
    private let onCrash: () -> Void
    private var onLoad: (() -> Void)?
    private static var rules: WKContentRuleList?

    /// Fails if the network rules can't be compiled, rather than run without them.
    static func open(code: String, storage: MiniAppStorage, onCrash: @escaping () -> Void) async throws -> MiniAppSandbox {
        let rules = try await networkRules()
        return MiniAppSandbox(code: code, storage: storage, rules: rules, onCrash: onCrash)
    }

    private static func networkRules() async throws -> WKContentRuleList {
        if let rules { return rules }
        let blockNetwork = ["^https?://", "^wss?://", "^ftp://", "^file://"].map {
            ["trigger": ["url-filter": $0], "action": ["type": "block"]]
        }
        let json = String(decoding: try JSONSerialization.data(withJSONObject: blockNetwork), as: UTF8.self)
        let compiled = try await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "block-network", encodedContentRuleList: json
        )
        guard let compiled else { throw CocoaError(.featureUnsupported) }
        rules = compiled
        return compiled
    }

    private init(code: String, storage: MiniAppStorage, rules: WKContentRuleList, onCrash: @escaping () -> Void) {
        page = URL(string: "\(Self.scheme)://\(storage.id.uuidString.lowercased())/")!
        self.onCrash = onCrash
        isFullBleed = code.contains("safe-area-inset-top") && code.contains("viewport-fit=cover")
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: storage.id)
        configuration.setURLSchemeHandler(PageHandler(page: page, code: code), forURLScheme: Self.scheme)
        configuration.userContentController.add(rules)
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.removals, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.clickable, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)
        )
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.inactiveSchedulingPolicy = .suspend
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsAirPlayForMediaPlayback = false
        webView = AppWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsLinkPreview = false
        webView.isOpaque = false
        webView.backgroundColor = Theme.inkUI
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        #if DEBUG
        webView.isInspectable = true
        #endif
        restart()
    }

    func restart() {
        webView.load(URLRequest(url: page))
    }

    /// Returns once the page has loaded and drawn, or after `limit`: an app
    /// that never finishes must not hold anything up.
    func waitUntilDrawn(limit: Duration = .seconds(4)) async {
        await firstOf(limit) { done in
            if self.webView.isLoading { self.onLoad = done } else { done() }
        }
        await waitForFrame()
    }

    /// Returns false for a page that isn't drawing, such as one covered up.
    @discardableResult func waitForFrame() async -> Bool {
        var isDrawn = false
        await firstOf(.milliseconds(500)) { done in
            // Runs apart from the page's own scripts, which can't interfere.
            self.webView.callAsyncJavaScript(
                "await new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done)))",
                arguments: [:], in: nil, in: .defaultClient
            ) { _ in
                isDrawn = true
                done()
            }
        }
        return isDrawn
    }

    func picture() async -> UIImage? {
        var picture: UIImage?
        await firstOf(.milliseconds(500)) { done in
            self.webView.takeSnapshot(with: nil) { image, _ in
                picture = image
                done()
            }
        }
        return picture
    }

    private func firstOf(_ limit: Duration, _ start: (@escaping () -> Void) -> Void) async {
        await withCheckedContinuation { continuation in
            var isDone = false
            let done = {
                guard !isDone else { return }
                isDone = true
                continuation.resume()
            }
            start(done)
            Task {
                try? await Task.sleep(for: limit)
                done()
            }
        }
    }
}

/// Tells the page about the clock's area by a fixed amount. iOS would change it
/// while the feed moves, and the page would lay itself out again.
final class AppWebView: WKWebView {
    var topInset: CGFloat = 0 { didSet { if topInset != oldValue { safeAreaInsetsDidChange() } } }
    override var safeAreaInsets: UIEdgeInsets { UIEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0) }
}

/// Serves one document and nothing else.
private final class PageHandler: NSObject, WKURLSchemeHandler {
    private let page: URL
    private let code: Data

    init(page: URL, code: String) {
        self.page = page
        self.code = Data(code.utf8)
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard task.request.url == page else {
            return task.didFailWithError(URLError(.unsupportedURL))
        }
        task.didReceive(HTTPURLResponse(url: page, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": "text/html; charset=utf-8",
            "Content-Security-Policy": MiniAppSandbox.policy,
            "Referrer-Policy": "no-referrer",
            "Cache-Control": "no-store",
        ])!)
        task.didReceive(code)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

extension MiniAppSandbox: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, !action.shouldPerformDownload else { return .cancel }
        // Reloads and #fragments stay on the page. Everything else would leave it.
        let isOwnPage = url.scheme == page.scheme && url.host() == page.host() && url.path() == page.path() && url.query() == nil
        let isBlankFrame = action.targetFrame?.isMainFrame == false && ["about:blank", "about:srcdoc"].contains(url.absoluteString)
        return isOwnPage || isBlankFrame ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        response.canShowMIMEType ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onLoad?()
        onLoad = nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        onCrash()
    }

    func webView(
        _ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType
    ) async -> WKPermissionDecision { .deny }

    func webView(
        _ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) { decisionHandler(.deny) }

    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo
    ) async -> [URL]? { nil }
}

/// A draft, running.
struct MiniAppView: View {
    let code: String
    let storage: MiniAppStorage
    let topInset: CGFloat
    let thumbnail: String
    let isPaused: Bool
    /// Just made, so it opens out of the ring that was making it.
    let isNew: Bool
    /// Where the ring was during the wait.
    let ring: CGPoint?
    /// Height of what sits below, so the ring stays where it was.
    let below: CGFloat
    let onReady: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opensFromRing = false
    @State private var still: UIImage?
    @State private var sandbox: MiniAppSandbox?
    @State private var hasStopped = false
    @State private var isReady = false
    @State private var isRingHome = false

    var body: some View {
        ZStack {
            if hasStopped {
                Notice(symbol: "exclamationmark.triangle.fill", title: "This one stopped", text: "It may have used too much memory.") {
                    Button("Restart") {
                        hasStopped = false
                        sandbox?.restart()
                    }
                    .buttonStyle(PillButton())
                }
            } else if let sandbox {
                WebViewHost(
                    webView: sandbox.webView, topInset: sandbox.isFullBleed ? topInset : 0, isAway: still != nil,
                    isShown: isReady, opensFromRing: opensFromRing, below: below
                )
                .overlay { if let still { Image(uiImage: still).resizable() } }
                .padding(.top, sandbox.isFullBleed ? 0 : topInset)
            }
            if !hasStopped { placeholder.allowsHitTesting(false).accessibilityHidden(true) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A picture stands in, which suspends the game.
        .task(id: isPaused) {
            guard let sandbox, isReady else { return }
            await sandbox.webView.setAllMediaPlaybackSuspended(isPaused)
            let picture = isPaused ? await sandbox.picture() : nil
            if !Task.isCancelled { still = picture }
        }
        .task(id: code) {
            isReady = false
            hasStopped = false
            opensFromRing = isNew && !reduceMotion
            guard let opened = try? await MiniAppSandbox.open(code: code, storage: storage, onCrash: { hasStopped = true }) else {
                hasStopped = true
                return
            }
            sandbox = opened
            await opened.waitUntilDrawn()
            if Task.isCancelled { return }
            withAnimation(opensFromRing ? .easeIn(duration: PortalView.duration) : .easeOut(duration: 0.25)) { isReady = true }
            onReady()
            if let picture = await opened.picture() { Thumbnail.save(picture, as: thumbnail) }
        }
    }

    /// Last time's picture, or the ring, until the game has drawn.
    @ViewBuilder private var placeholder: some View {
        if opensFromRing || isNew {
            GeometryReader { space in
                let home = PortalView.center(in: space.size, below: below)
                Ring(size: 132, isBusy: true)
                    .scaleEffect(isReady ? 11 : 1)
                    .opacity(isReady ? 0 : 1)
                    .position(isRingHome ? home : ring ?? home)
                    .onAppear { withAnimation(.smooth(duration: 0.4)) { isRingHome = true } }
            }
        } else if !isReady {
            if let picture = Thumbnail.image(thumbnail) {
                Image(uiImage: picture).resizable().transition(.opacity)
            } else {
                Ring(size: 92, isBusy: true)
            }
        }
    }
}

/// Hides the game until it's ready. A new one then opens from a circle that
/// grows with the ring.
private final class PortalView: UIView {
    static let duration = 0.6
    static func center(in size: CGSize, below: CGFloat) -> CGPoint { CGPoint(x: size.width / 2, y: (size.height + below) * 0.54) }

    func show(fromRing: Bool, below: CGFloat) {
        guard isHidden else { return }
        isHidden = false
        guard fromRing, bounds.height > 0 else { return }
        let center = Self.center(in: bounds.size, below: below)
        func circle(_ radius: CGFloat) -> CGPath {
            CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2), transform: nil)
        }
        let mask = CAShapeLayer()
        mask.path = circle(bounds.height)
        let growth = CABasicAnimation(keyPath: "path")
        growth.fromValue = circle(1)
        growth.duration = Self.duration
        growth.timingFunction = CAMediaTimingFunction(name: .easeIn)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.layer.mask = nil }
        layer.mask = mask
        mask.add(growth, forKey: nil)
        CATransaction.commit()
    }
}

private struct WebViewHost: UIViewRepresentable {
    let webView: AppWebView
    let topInset: CGFloat
    let isAway: Bool
    let isShown: Bool
    let opensFromRing: Bool
    let below: CGFloat

    func makeUIView(context: Context) -> PortalView {
        let container = PortalView()
        container.isHidden = true
        updateUIView(container, context: context)
        return container
    }

    func updateUIView(_ container: PortalView, context: Context) {
        if isShown { container.show(fromRing: opensFromRing, below: below) } else { container.isHidden = true }
        webView.topInset = topInset
        if isAway { return webView.removeFromSuperview() }
        guard webView.superview != container else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(webView)
    }
}
