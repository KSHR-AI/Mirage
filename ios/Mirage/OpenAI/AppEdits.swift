import Foundation
import WebKit

/// Changes to a game as find-and-replace edits, so everything a change doesn't
/// mention stays exactly as it was.
///
/// All of them apply or none do. A reply that doesn't fit the code throws, and
/// the whole file is asked for instead.
enum AppEdits {
    struct Unusable: Error {}

    static let find = "<<<<<<< FIND"
    static let with = "======="
    static let end = ">>>>>>> REPLACE"

    static func areIn(_ reply: String) -> Bool { reply.contains(find) }

    /// Every edit is looked up in the code as it was, not as earlier edits left it.
    static func apply(_ reply: String, to file: String) throws -> String {
        let text = file as NSString
        let edits = try parse(reply)
            .map { (range: try place(of: $0.old, in: text), new: $0.new) }
            .sorted { $0.range.location < $1.range.location }
        for (one, next) in zip(edits, edits.dropFirst()) where NSMaxRange(one.range) > next.range.location { throw Unusable() }
        let result = NSMutableString(string: file)
        for edit in edits.reversed() { result.replaceCharacters(in: edit.range, with: edit.new) }
        guard !result.isEqual(to: file) else { throw Unusable() }
        return result as String
    }

    static func parse(_ reply: String) throws -> [(old: String, new: String)] {
        var edits: [(old: String, new: String)] = []
        var old: [Substring]?
        var new: [Substring]?
        for line in reply.replacing("\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            switch line.trimmingCharacters(in: .whitespaces) {
            case find:
                guard old == nil else { throw Unusable() }
                old = []
            case with where old != nil && new == nil:
                new = []
            case end:
                guard let from = old, let to = new else { throw Unusable() }
                edits.append((from.joined(separator: "\n"), to.joined(separator: "\n")))
                old = nil
                new = nil
            default:
                if new != nil { new?.append(line) } else { old?.append(line) }
            }
        }
        guard old == nil, !edits.isEmpty else { throw Unusable() }
        return edits
    }

    /// The one place this text is found.
    private static func place(of old: String, in text: NSString) throws -> NSRange {
        guard !old.allSatisfy(\.isWhitespace) else { throw Unusable() }
        let first = text.range(of: old, options: .literal)
        guard first.location != NSNotFound else { throw Unusable() }
        let last = text.range(of: old, options: [.literal, .backwards])
        guard first == last else { throw Unusable() }
        return first
    }

    /// Whether the game's scripts still parse. They are only read, never run,
    /// in a web view of their own with nothing in it.
    static func parses(_ code: String) async -> Bool {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let page = WKWebView(frame: .zero, configuration: configuration)
        let check = """
        for (const script of new DOMParser().parseFromString(code, "text/html").scripts) {
          if (script.type && !script.type.includes("javascript")) continue;
          try { new Function(script.textContent); } catch { return false; }
        }
        return true;
        """
        let result = try? await page.callAsyncJavaScript(check, arguments: ["code": code], in: nil, contentWorld: .defaultClient)
        return result as? Bool ?? false
    }
}
