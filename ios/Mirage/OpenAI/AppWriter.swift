import Foundation

/// Asks the model for a mini app and reads the answer.
enum AppWriter {
    static let instructions = """
    You make small, polished mini games and toys for iPhone. Each one is a single HTML file that runs inside an app called Mirage, where people swipe through an endless feed and play each one right on its page. Make a game unless the person clearly wants something else, such as a tool.

    Reply with only the file, in exactly this form, unless you are asked for edits:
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
    - Make every sound with Web Audio, starting inside the first tap. Never use an audio or video element: those ignore the phone's mute switch. Make them easy to hear on a phone's speaker: send everything through one master gain and a DynamicsCompressorNode, give single sounds a peak gain of 0.3 to 0.6, and stay mostly above 300 Hz.

    How it fits the feed:
    - It appears at once: draw the first screen immediately, with no splash screen, loading step, or heavy work at launch.
    - The first screen makes sense at a glance and one tap starts it. Nothing counts down, scores, or can be lost before that tap. Start on click, not pointerdown, because swiping past also begins with a touch. Keep rounds short and make starting again one tap.
    - Fill the whole space edge to edge, behind the clock too, without scrolling the page: from 320 by 520 points up to 440 by 890. Size from innerWidth and innerHeight or 100dvh, and lay out again on resize without restarting or losing anything.
    - Use <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">. Backgrounds run to the very top, but keep text, scores, and buttons below env(safe-area-inset-top) plus 12px. That inset can still be 0 while scripts first run, so prefer it in CSS, and read it again on every resize if code needs it. Nothing people must see or reach during play may pass under a score or button.
    - Until the first tap, Mirage shows the title and buttons over the bottom 170 points. Put the start button or prompt in the middle of the screen, and leave the bottom free of anything needed before starting. Mirage shows the name and creator, so don't show the name yourself.
    - After the first tap every touch is yours, including vertical drags. Use pointer events, set touch-action: none on areas people drag, and treat pointercancel like pointerup.
    - Pause when document.hidden becomes true and carry on from there when it's false. Cap the time step in animation loops.

    How it should feel:
    - Like a studio made it: one bold visual idea that suits the subject, carried through the background, the characters, the effects, and the type. Use the system font.
    - Rich to look at: layers with depth, light and shadow from one direction, shaded and shaped characters rather than bare circles and boxes, and a scene that is quietly alive before anyone touches it. Draw at the screen's devicePixelRatio, up to 3, so edges are crisp, and prepare anything costly, such as blurs and gradients, once on an offscreen canvas so it runs at full frame rate.
    - Unlike the others in the feed. Pick a look from the subject itself, such as paper cutouts, neon lines, claymation shapes, blueprint, comic ink, stained glass, chalk, or soft 3D. Don't fall back on pixel art, sunsets, or purple gradients unless asked.
    - Juicy: every action answers within a frame, with squash and stretch, a trail, particles, a small shake, or a score that jumps. Ease everything; nothing snaps, blinks, or teleports. Give each kind of event its own short, soft sound, with pitch that climbs through a streak. Keep motion gentle when prefers-reduced-motion is set.
    - Three moments matter most. Starting: the first screen turns into the game in one continuous move, with a sound. Failing: slow down or freeze for a beat, show what went wrong, then bring in the score, counting up, and celebrate a new best. Going again: one tap, back in play in under half a second, no menus.
    - Forgiving at first: for the first ten seconds, nobody who has only just worked out what to do can lose, even if they do nothing for a moment. Then it gets harder.
    - Worth another go: there is a skill to get better at, some way to lose or to beat the clock, and a score. Show the best score at the end, with one tap to go again. Even a calm game needs something to aim for, such as rarer finds or a streak.
    - Made for one hand: tap targets of at least 44 points, inputs at 16px or larger, no hover, readable contrast.
    - Finished, with real content rather than placeholders. Handle empty input, zero, and mistakes without breaking.

    Never build sexual content, hate, harassment, encouragement of self-harm, scams, gambling with money, fake sign-in screens, or anything that collects passwords. If asked for something like that, reply with one short sentence saying you can't, and no HTML.
    """

    static func request(for description: String) -> String {
        "Build this: \(description)"
    }

    static func request(remixing app: AppVersion, to change: String) -> String {
        """
        Remix the app below into a new one: \(change)

        Keep what makes it fun, but make the difference obvious from the first screen. Give it a new name and tagline, \
        and reply with the complete file in the same form.

        CURRENT CODE
        \(app.file)
        """
    }

    /// The details on a reply's first line, once it has arrived.
    static func details(in reply: String) -> AppDetails? {
        guard let match = reply.firstMatch(of: /<!--mirage\s*(\{.*?\})\s*-->/.dotMatchesNewlines()) else { return nil }
        return (try? JSONDecoder().decode(AppDetails.self, from: Data(match.1.utf8)))?.tidied
    }

    /// Asks for just the parts that change.
    static func request(editing file: String, to change: String) -> String {
        """
        Change the app below: \(change)

        Reply with only edits to it, each in exactly this form:
        \(AppEdits.find)
        lines copied from the current code
        \(AppEdits.with)
        what to put in their place
        \(AppEdits.end)

        - Copy the lines to find exactly, character for character and with their indentation. They must appear only once in the code, so take in a neighboring line if they don't.
        - Every edit is applied to the code as it is now, not after the other edits. Edits never overlap.
        - Keep each edit as small as it can be, and leave everything the change doesn't need alone.
        - Make all the edits the change needs to work and to look and sound as finished as the rest.
        - Edit the first line too if the name or tagline no longer fits.
        - Only if nearly all of the code has to change, reply with the complete file instead.

        CURRENT CODE
        \(file)
        """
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
    /// - Parameter current: What the app is called so far, in case the reply
    ///   doesn't say.
    static func read(_ reply: String, current: AppDetails? = nil) throws -> AppVersion {
        guard let start = reply.range(of: "<!doctype html", options: .caseInsensitive) ?? reply.range(of: "<html", options: .caseInsensitive),
              let end = reply.range(of: "</html>", options: [.caseInsensitive, .backwards]),
              start.lowerBound < end.upperBound
        else {
            let words = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AIFailure.declined(String(words.prefix(400)))
        }
        let code = String(reply[start.lowerBound..<end.upperBound])
        return AppVersion(details: details(in: reply) ?? current ?? AppDetails().tidied, code: code)
    }
}
