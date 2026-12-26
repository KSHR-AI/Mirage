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

    let webView: WKWebView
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
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: storage.id)
        configuration.setURLSchemeHandler(PageHandler(page: page, code: code), forURLScheme: Self.scheme)
        configuration.userContentController.add(rules)
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.removals, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.inactiveSchedulingPolicy = .suspend
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsAirPlayForMediaPlayback = false
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsLinkPreview = false
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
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

    func waitForFrame() async {
        await firstOf(.milliseconds(500)) { done in
            // Runs apart from the page's own scripts, which can't interfere.
            self.webView.callAsyncJavaScript(
                "await new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done)))",
                arguments: [:], in: nil, in: .defaultClient
            ) { _ in done() }
        }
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

/// A running mini app, with its loading and stopped states.
struct MiniAppView: View {
    let code: String
    let storage: MiniAppStorage

    @State private var sandbox: MiniAppSandbox?
    @State private var hasStopped = false

    var body: some View {
        ZStack {
            if hasStopped {
                ContentUnavailableView {
                    Label("This app stopped", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("It may have used too much memory.")
                } actions: {
                    Button("Restart") {
                        hasStopped = false
                        sandbox?.restart()
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else if let sandbox {
                WebViewHost(webView: sandbox.webView).ignoresSafeArea(edges: .bottom)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: code) {
            sandbox = try? await MiniAppSandbox.open(code: code, storage: storage) { hasStopped = true }
            hasStopped = sandbox == nil
        }
    }
}

private struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        updateUIView(container, context: context)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        guard webView.superview != container else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(webView)
    }
}
