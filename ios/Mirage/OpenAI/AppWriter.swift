import Foundation

/// Asks the model for a mini app and reads the answer.
enum AppWriter {
    static let instructions = """
    You build small, polished mini apps for iPhone. Each one is a single HTML file that runs full screen inside an app called Mirage.

    Reply with only the file, in exactly this form:
    <!--mirage {"name":"…","tagline":"…","symbol":"…","color":"…","ageRating":"…"}-->
    <!doctype html>
    <html lang="en">…</html>

    The first line describes the app:
    - name: 2 to 24 characters, specific and plain.
    - tagline: what it does for someone, under 60 characters, no exclamation marks.
    - symbol: one of \(AppIcon.symbols.joined(separator: ", ")).
    - color: one of \(AppIcon.colors.joined(separator: ", ")).
    - ageRating: 4+, 9+, or 13+. Decline requests that need a higher rating.

    What the app can do:
    - Everything lives in the one file: inline CSS and JavaScript, drawing with CSS, SVG, or canvas. No libraries.
    - There is no internet. Never load, link to, or send anything. Don't use fetch, iframes, external fonts, or embedded photos.
    - alert, confirm, prompt, file inputs, password inputs, camera, microphone, and location don't work. Build your own dialogs.
    - Save people's data with localStorage and restore it on launch.
    - Sound through Web Audio is fine after a tap.

    How it should feel:
    - Finished and useful on the first screen, with real starting content, not placeholders.
    - Made for one hand on a phone about 390 points wide: tap targets of at least 44 points, inputs at 16px or larger, no hover, no horizontal scrolling. Handle touch and dragging properly.
    - Include a viewport meta tag with viewport-fit=cover, and leave env(safe-area-inset-bottom) clear. Mirage shows its own title bar, so don't repeat the app's name at the top.
    - One clear visual idea that suits the subject. Use the system font, strong hierarchy, readable contrast, and support light and dark appearance unless the design calls for one.
    - Handle empty input, zero, and mistakes without breaking.

    Never build sexual content, hate, harassment, encouragement of self-harm, scams, gambling with money, fake sign-in screens, or anything that collects passwords. If asked for something like that, reply with one short sentence saying you can't, and no HTML.
    """

    static func request(for description: String) -> String {
        "Build this app: \(description)"
    }

    static func request(changing app: AppVersion, to change: String) -> String {
        """
        Change the app below: \(change)

        Keep everything else as it is, and reply with the complete updated file in the same form.

        CURRENT CODE
        \(app.file)
        """
    }

    /// Reads the app out of a finished reply.
    static func read(_ reply: String) throws -> AppVersion {
        guard let start = reply.range(of: "<!doctype html", options: .caseInsensitive) ?? reply.range(of: "<html", options: .caseInsensitive),
              let end = reply.range(of: "</html>", options: [.caseInsensitive, .backwards]),
              start.lowerBound < end.upperBound
        else {
            let words = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AIFailure.declined(String(words.prefix(400)))
        }
        let code = String(reply[start.lowerBound..<end.upperBound])
        let details = reply.firstMatch(of: /<!--mirage\s*(\{.*?\})\s*-->/.dotMatchesNewlines())
            .flatMap { try? JSONDecoder().decode(AppDetails.self, from: Data($0.1.utf8)) }
        return AppVersion(details: (details ?? AppDetails()).tidied, code: code)
    }
}
