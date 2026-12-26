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
}
