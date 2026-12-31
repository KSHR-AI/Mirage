import Foundation
import Network
import Testing
import WebKit
@testable import Mirage

/// Runs hostile pages in the real sandbox and checks what they manage to do.
@Suite(.serialized)
struct SandboxTests {
    private func run(_ code: String, in storage: MiniAppStorage = .draft(UUID())) async throws -> MiniAppSandbox {
        let sandbox = try await MiniAppSandbox.open(code: "<!doctype html><html><body>\(code)</body></html>", storage: storage) {}
        sandbox.webView.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        try await Task.sleep(for: .milliseconds(200))
        while sandbox.webView.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        return sandbox
    }

    private func value(_ script: String, in sandbox: MiniAppSandbox) async throws -> String {
        try await sandbox.webView.callAsyncJavaScript(script, contentWorld: .page) as? String ?? "nil"
    }

    @Test func runsScriptsAndKeepsStorage() async throws {
        let storage = MiniAppStorage.draft(UUID())
        let first = try await run("<p id=p></p><script>p.textContent = 'ran'; localStorage.setItem('k', 'mine')</script>", in: storage)
        #expect(try await value("return p.textContent", in: first) == "ran")
        #expect(try await value("return localStorage.getItem('k')", in: first) == "mine")

        let other = try await run("")
        #expect(try await value("return String(localStorage.getItem('k'))", in: other) == "null")
    }

    @Test func hasNoWayIntoSwift() async throws {
        let page = try await run("")
        #expect(try await value("return Object.keys(window.webkit?.messageHandlers ?? {}).join()", in: page) == "")
        #expect(try await value("return document.cookie", in: page) == "")
    }

    @Test func cannotReachTheNetwork() async throws {
        // A listener that notices any connection at all, blocked response or not.
        var connections = 0
        let listener = try NWListener(using: .tcp)
        listener.newConnectionHandler = { connection in
            MainActor.assumeIsolated { connections += 1 }
            connection.cancel()
        }
        listener.start(queue: .main)
        try await Task.sleep(for: .milliseconds(300))
        let address = "127.0.0.1:\(try #require(listener.port).rawValue)"
        defer { listener.cancel() }

        let page = try await run("""
        <img src="http://\(address)/img"><link rel="preconnect" href="http://\(address)">
        <link rel="stylesheet" href="http://\(address)/css"><script src="http://\(address)/js"></script>
        <iframe src="http://\(address)/frame"></iframe>
        <form id="f" action="http://\(address)/form" method="post"></form>
        <script>
        navigator.sendBeacon("http://\(address)/beacon", "x");
        try { new WebSocket("ws://\(address)/ws") } catch {}
        try { new EventSource("http://\(address)/events") } catch {}
        f.submit(); open("http://\(address)/open");
        </script>
        """)
        let fetched = try await value("try { await fetch('http://\(address)/'); return 'sent' } catch { return 'blocked' }", in: page)
        #expect(fetched == "blocked")
        _ = try? await page.webView.evaluateJavaScript("location.href = 'http://\(address)/leave?secret'")
        try await Task.sleep(for: .seconds(1))
        #expect(connections == 0)
        #expect(page.webView.url?.scheme == MiniAppSandbox.scheme)

        // The listener does notice a connection when one is made.
        let control = NWConnection(host: "127.0.0.1", port: try #require(listener.port), using: .tcp)
        control.start(queue: .main)
        try await Task.sleep(for: .milliseconds(500))
        #expect(connections == 1)
    }

    @Test func hasNoWebRTCEvenInFrames() async throws {
        let page = try await run("")
        let found = try await value("""
        const names = ["RTCPeerConnection", "webkitRTCPeerConnection", "WebTransport"];
        const windows = [window];
        const blank = document.createElement("iframe");
        document.body.append(blank);
        windows.push(blank.contentWindow);
        const written = document.createElement("iframe");
        written.srcdoc = "<p>hi</p>";
        document.body.append(written);
        windows.push(written.contentWindow);
        await new Promise((done) => setTimeout(done, 300));
        return windows.flatMap((w, i) => names.filter((n) => w && w[n]).map((n) => i + n)).join();
        """, in: page)
        #expect(found == "")
    }

    /// Games that measure the clock's area in code hear about it, once.
    @Test func measuresTheClockAfterLoading() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        defer { window.isHidden = true }
        for (viewport, height) in [(", viewport-fit=cover", 47), ("", 0)] {
            let page = try await MiniAppSandbox.open(code: """
            <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1\(viewport)">
            <style>#top { position: fixed; height: env(safe-area-inset-top) }</style></head><body><div id="top"></div><script>
            let seen = 0, resizes = 0;
            const measure = () => { seen = document.getElementById("top").offsetHeight; };
            measure();
            addEventListener("resize", () => { resizes++; measure(); });
            </script></body></html>
            """, storage: .draft(UUID())) {}
            page.webView.topInset = 47
            page.webView.frame = window.bounds
            window.addSubview(page.webView)
            await page.waitUntilDrawn()
            try await Task.sleep(for: .milliseconds(300))
            #expect(try await value("return String(seen)", in: page) == "\(height)")
            #expect(try await value("return String(resizes <= 2)", in: page) == "true")
        }
    }

    /// Resizing a canvas clears it. No picture may be taken before it's drawn again.
    @Test func picturesShowTheCanvas() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        defer { window.isHidden = true }
        for _ in 0..<8 {
            let page = try await MiniAppSandbox.open(code: """
            <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
            <style>body { margin: 0; background: #00f; padding-top: env(safe-area-inset-top) } canvas { position: fixed; inset: 0; width: 100%; height: 100% }</style>
            </head><body><canvas id="c"></canvas><script>
            const size = () => { c.width = innerWidth * devicePixelRatio; c.height = innerHeight * devicePixelRatio; };
            size();
            addEventListener("resize", size);
            const g = c.getContext("2d");
            (function draw() { g.fillStyle = "#f00"; g.fillRect(0, 0, c.width, c.height); requestAnimationFrame(draw); })();
            </script></body></html>
            """, storage: .draft(UUID())) {}
            page.webView.topInset = 47
            page.webView.frame = window.bounds
            window.addSubview(page.webView)
            await page.waitUntilDrawn()
            let picture = try #require(await page.picture()?.cgImage)
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = try #require(CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(picture, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            #expect(pixel[0] > 200 && pixel[2] < 80, "\(pixel)")
            page.webView.removeFromSuperview()
        }
    }

    @Test func stopsOutsideAWindowAndCarriesOnInside() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        defer { window.isHidden = true }
        let page = try await MiniAppSandbox.open(code: """
        <!doctype html><html><body><script>
        window.ticks = 0; window.frames_ = 0; window.kept = "round 3";
        setInterval(() => ticks++, 20);
        (function draw() { frames_++; requestAnimationFrame(draw); })();
        </script></body></html>
        """, storage: .draft(UUID())) {}
        page.webView.frame = window.bounds
        window.addSubview(page.webView)
        await page.waitUntilDrawn()
        let counts = "return `${ticks} ${frames_}`"
        func read() async throws -> [Int] { try await value(counts, in: page).split(separator: " ").map { Int($0)! } }

        let start = try await read()
        try await Task.sleep(for: .seconds(1))
        let running = try await read()
        #expect(running[0] - start[0] > 20)
        #expect(running[1] - start[1] > 5) // A busy simulator draws slowly.

        page.webView.removeFromSuperview()
        try await Task.sleep(for: .milliseconds(300))
        let left = try await read()
        try await Task.sleep(for: .seconds(2))
        let away = try await read()
        #expect(away[0] - left[0] <= 5, "timers ran \(away[0] - left[0]) times")
        #expect(away[1] - left[1] <= 2, "drew \(away[1] - left[1]) times")

        window.addSubview(page.webView)
        await page.waitForFrame()
        try await Task.sleep(for: .seconds(1))
        #expect(try await read()[1] - away[1] > 5)
        #expect(try await value("return kept", in: page) == "round 3")
    }

    /// The way the feed uses it: readied behind the current page, suspended,
    /// then brought forward.
    @Test func paintsBackstageAndAgainAfterSuspension() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        defer { window.isHidden = true }
        let backstage = UIView(frame: window.bounds)
        let front = UIView(frame: window.bounds)
        window.addSubview(backstage)
        window.addSubview(front)
        let page = try await MiniAppSandbox.open(
            code: "<!doctype html><html><body style='background:#f0f'></body></html>", storage: .draft(UUID())
        ) {}
        page.webView.frame = window.bounds
        page.webView.scrollView.isScrollEnabled = false
        backstage.addSubview(page.webView)
        await page.waitUntilDrawn()
        let picture = await page.picture()
        #expect(isMagenta(picture))
        page.webView.removeFromSuperview()
        try await Task.sleep(for: .seconds(1))
        front.addSubview(page.webView)
        await page.waitForFrame()
        let screen = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        #expect(isMagenta(screen))
    }

    private func isMagenta(_ image: UIImage?) -> Bool {
        guard let image = image?.cgImage else { return false }
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
        return pixel[0] > 200 && pixel[1] < 60 && pixel[2] > 200
    }

    @Test func soundStopsWithTheApp() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        defer { window.isHidden = true }
        let page = try await run("")
        window.addSubview(page.webView)
        await page.waitForFrame()
        _ = try await value("""
        window.sound = new AudioContext();
        const note = sound.createOscillator(); note.connect(sound.destination); note.start();
        await sound.resume(); return sound.state
        """, in: page)
        func played() async throws -> Double {
            let time = try await value("return String(sound.currentTime)", in: page)
            return Double(time) ?? -1
        }
        let start = try await played()
        try await Task.sleep(for: .seconds(1))
        let playing = try await played()
        #expect(playing - start > 0.5)
        await page.webView.setAllMediaPlaybackSuspended(true)
        page.webView.removeFromSuperview()
        try await Task.sleep(for: .milliseconds(300))
        let left = try await played()
        try await Task.sleep(for: .seconds(2))
        let later = try await played()
        #expect(later - left < 0.3)
    }

    @Test func anUnloadedAppIsFreed() async throws {
        weak var page: MiniAppSandbox?
        weak var webView: WKWebView?
        do {
            let opened = try await run("<script>setInterval(() => {}, 10)</script>")
            await opened.waitUntilDrawn(limit: .milliseconds(200))
            (page, webView) = (opened, opened.webView)
        }
        for _ in 0..<30 where webView != nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(page == nil && webView == nil)
    }

    @Test func storageCanBeDeletedOnceUnloaded() async throws {
        let storage = MiniAppStorage.posted("scrolledPast")
        do { _ = try await run("<script>localStorage.setItem('k', 'v')</script>", in: storage) }
        #expect(await WKWebsiteDataStore.allDataStoreIdentifiers.contains(storage.id))
        // As long as the feed waits.
        try await Task.sleep(for: .seconds(3))
        MiniAppStorage.delete(storage)
        try await Task.sleep(for: .seconds(1))
        #expect(await !WKWebsiteDataStore.allDataStoreIdentifiers.contains(storage.id))
    }

    @Test func aStuckAppHoldsNothingUp() async throws {
        let page = try await MiniAppSandbox.open(
            code: "<!doctype html><html><body><script>while (true) {}</script></body></html>", storage: .draft(UUID())
        ) {}
        let start = ContinuousClock.now
        await page.waitUntilDrawn(limit: .seconds(1))
        _ = await page.picture()
        #expect(start.duration(to: .now) < .seconds(3))
    }
}
