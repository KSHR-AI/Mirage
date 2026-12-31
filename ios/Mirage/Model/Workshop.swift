import Foundation
import Observation
import UIKit

/// One game: opened, made, tried, and changed.
@Observable
final class Workshop: Identifiable {
    enum Phase: Equatable {
        /// Getting a posted game.
        case opening
        case unavailable(String)
        case thinking
        case writing
        case idle
        case failed(AIFailure)
    }

    private enum Job { case make(String), change(String) }

    private(set) var phase: Phase = .idle
    /// This person's own game. Saved once it has been made or changed here.
    private(set) var draft: Draft?
    /// Someone else's game. Changing it makes a copy.
    private(set) var source: PostedApp?
    private var sourceVersion: AppVersion?
    /// What to change next, as typed so far.
    var change = ""
    /// What the app will be called, as soon as the model has said.
    private(set) var preview: AppDetails?
    /// What the model is writing now.
    private(set) var step = Step.dreaming
    @ObservationIgnored private var steppedAt = ContinuousClock.now
    /// From 0 to 1, by the amount written.
    private(set) var progress = 0.0
    /// Changing parts of the game rather than writing all of it.
    private(set) var isEditing = false
    /// Words the model just wrote, for the sparks to carry.
    @ObservationIgnored var words: [String] = []
    /// What the person asked for most recently.
    private(set) var request = ""

    @ObservationIgnored var onFinish: () -> Void = {}
    @ObservationIgnored private let session: Session
    @ObservationIgnored private let drafts: Drafts
    @ObservationIgnored private var job: Job?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var background: BackgroundTime?
    /// iOS stopped Mirage part-way, so this started over once.
    private(set) var hasRestarted = false

    init(session: Session, drafts: Drafts) {
        self.session = session
        self.drafts = drafts
    }

    var isWorking: Bool {
        switch phase {
        case .thinking, .writing: true
        case .opening, .unavailable, .idle, .failed: false
        }
    }

    /// This is a new game from a description, and it's done.
    var hasMadeNew: Bool {
        if case .make = job { phase == .idle && draft != nil } else { false }
    }

    /// Just made, and not yet seen.
    @ObservationIgnored var isFresh = false
    /// Where the waiting game's ring is. The new game opens from there.
    @ObservationIgnored var ring: CGPoint?

    /// The link to it, unless there is something new to post first.
    var link: URL? {
        if let source { return source.link }
        guard let draft, let id = draft.postedID, draft.isChanged == false else { return nil }
        return Config.site.appending(path: "apps/\(id)")
    }

    /// Shared, and changed since.
    var isShared: Bool { draft?.postedID != nil && draft?.isChanged != false }

    var version: AppVersion? { draft?.version ?? sourceVersion }

    func open(_ draft: Draft) { self.draft = draft }

    func open(_ app: PostedApp, isOwn: Bool) {
        phase = .opening
        preview = app.details
        if !isOwn { source = app }
        task = Task {
            do {
                let (latest, code) = try await session.api.open(app.id)
                try Task.checkCancellation()
                let version = AppVersion(details: latest.details, code: code)
                if isOwn {
                    // One ID per posted game, which its scores are kept under.
                    draft = Draft(id: MiniAppStorage.posted(app.id).id, version: version, postedID: app.id, isChanged: false)
                } else {
                    source = latest
                    sourceVersion = version
                }
                phase = .idle
            } catch {
                if !Task.isCancelled { phase = .unavailable(error.localizedDescription) }
            }
        }
    }

    func make(_ description: String) { start(.make(description)) }
    func makeChange(_ request: String) { start(.change(request)) }
    func retry() { if let job { start(job) } }

    func cancel() {
        task?.cancel()
        task = nil
        end(success: false)
        phase = .idle
    }

    /// From outside the app.
    private func stop() {
        guard isWorking else { return }
        task?.cancel()
        end(success: false)
        phase = .failed(.stopped)
        onFinish()
    }

    private func end(success: Bool) {
        background?.end(success: success)
        background = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func update(_ change: (inout Draft) -> Void) {
        guard var draft else { return }
        change(&draft)
        draft.updatedAt = .now
        self.draft = draft
        drafts.save(draft)
    }

    private func start(_ job: Job) {
        task?.cancel()
        end(success: false)
        self.job = job
        hasRestarted = false
        phase = .thinking
        preview = nil
        step = .dreaming
        progress = 0
        isEditing = false
        words = []
        request = switch job {
        case .make(let text), .change(let text): text
        }
        let background = BackgroundTime(title: "Making your game") { [weak self] in self?.stop() }
        self.background = background
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            do {
                let version: AppVersion
                switch job {
                case .make(let description):
                    version = try AppWriter.read(await writePatiently(AppWriter.request(for: description)))
                case .change(let change):
                    guard let current = self.version else { return }
                    version = source == nil
                        ? try await rework(current, to: change)
                        : try AppWriter.read(await writePatiently(AppWriter.request(remixing: current, to: change)))
                }
                try Task.checkCancellation()
                if draft == nil {
                    let origin = source.map { Draft.Origin(id: $0.id, name: $0.name, creatorName: $0.creatorName) }
                    draft = Draft(version: version, remixOf: origin)
                    source = nil
                    sourceVersion = nil
                    update { _ in }
                } else {
                    update { $0.take(version) }
                }
                change = ""
                isFresh = true
                end(success: true)
                phase = .idle
            } catch {
                if Task.isCancelled { return }
                end(success: false)
                let failure = AIFailure(error)
                if failure == .signedOut { session.expire() }
                phase = .failed(failure)
            }
            onFinish()
        }
    }

    /// Asks for edits first: quicker, and they can't damage the rest. If they
    /// don't fit the code, asks for all of it.
    private func rework(_ current: AppVersion, to change: String) async throws -> AppVersion {
        let file = current.file.replacing("\r\n", with: "\n")
        isEditing = true
        let reply = try await writePatiently(AppWriter.request(editing: file, to: change))
        guard AppEdits.areIn(reply) else { return try AppWriter.read(reply, current: current.details) }
        if let edited = try? AppWriter.read(AppEdits.apply(reply, to: file), current: current.details), await AppEdits.parses(edited.code) {
            return edited
        }
        try Task.checkCancellation()
        isEditing = false
        phase = .thinking
        step = .dreaming
        progress = 0
        return try AppWriter.read(
            await writePatiently(AppWriter.request(changing: current, to: change)), current: current.details
        )
    }

    /// Starts over, once, if iOS cut the connection because Mirage wasn't on
    /// screen.
    private func writePatiently(_ input: String) async throws -> String {
        var wentAway = false
        let watch = Task {
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didEnterBackgroundNotification) { wentAway = true }
        }
        defer { watch.cancel() }
        do {
            return try await write(input)
        } catch where wentAway && [.interrupted, .offline].contains(AIFailure(error)) {
            while UIApplication.shared.applicationState == .background { try await Task.sleep(for: .milliseconds(300)) }
            hasRestarted = true
            phase = .thinking
            step = .dreaming
            progress = 0
            return try await write(input)
        }
    }

    private func write(_ input: String) async throws -> String {
        // The model says nothing while it plans. Show iOS this isn't stuck.
        let planning = Task {
            for second in 1...600 {
                try await Task.sleep(for: .seconds(1))
                // An edit is mostly planning. A whole game is mostly writing.
                advance(to: (isEditing ? 0.6 : 0.15) * (1 - exp(-Double(second) / 45)))
            }
        }
        defer { planning.cancel() }
        try await session.loadModels()
        guard let model = session.model else { throw AIFailure.notEligible }
        var reply = ""
        var read = 0
        var shown = ContinuousClock.now
        try await Responses(chatGPT: session.chatGPT).stream(
            model: model.slug, instructions: AppWriter.instructions, input: input
        ) { text in
            planning.cancel()
            reply += text
            guard shown.duration(to: .now) > .milliseconds(150) else { return }
            shown = .now
            if phase != .writing { phase = .writing }
            if draft == nil { preview = AppWriter.details(in: reply) ?? preview }
            follow(reply)
            // A word still arriving waits for its end.
            let whole = reply[...(reply.lastIndex { !$0.isLetter } ?? reply.startIndex)]
            words = Array((words + Step.words(in: whole.dropFirst(read))).suffix(24))
            read = whole.count
            // How long it will be isn't known, so it slows as it goes on.
            let start = isEditing ? 0.4 : 0.05
            advance(to: start + (0.96 - start) * (1 - exp(-Double(read) / (isEditing ? 4_000 : 20_000))))
        }
        return reply
    }

    private func advance(to amount: Double) {
        progress = max(progress, amount)
        background?.update(progress, stage)
    }

    /// What's happening, in a few words.
    var stage: String {
        guard isEditing else { return step.title }
        return phase == .writing ? "Making the change" : "Planning the change"
    }

    /// Long enough on each step to read it.
    private func follow(_ reply: String) {
        let now = Step(writing: reply)
        guard now != step, now == .finishing || step.isEarly || steppedAt.duration(to: .now) > .seconds(8) else { return }
        step = now
        steppedAt = .now
    }
}

/// What someone sees while an app is written. Each is read from the code
/// itself, so none of them is made up.
enum Step {
    case dreaming, colors, world, rules, drawing, controls, sound, finishing

    var title: String {
        switch self {
        case .dreaming: "Dreaming it up"
        case .colors: "Mixing the colors"
        case .world: "Building the world"
        case .rules: "Teaching it the rules"
        case .drawing: "Drawing everything"
        case .controls: "Wiring up your fingers"
        case .sound: "Tuning the sound"
        case .finishing: "Finishing touches"
        }
    }

    /// These come in order. The rest take turns while the script is written.
    var isEarly: Bool { [.dreaming, .colors, .world].contains(self) }

    init(writing code: String) {
        self = if code.contains("</script>") { .finishing } else if code.contains("<script") {
            Self.topic(of: String(code.suffix(1500)))
        } else if code.contains("<body") { .world } else if code.contains("<style") { .colors } else { .dreaming }
    }

    /// What the latest part of a script is mostly about.
    private static func topic(of code: String) -> Step {
        let signs: [(Step, [String])] = [
            (.sound, ["AudioContext", "createOscillator", "createGain", "frequency", ".connect("]),
            (.controls, ["addEventListener", "pointer", "clientX", "clientY"]),
            (.drawing, ["fillStyle", "beginPath", ".arc(", "Gradient(", ".fill(", ".stroke", "lineTo", "CurveTo"]),
            (.rules, ["score", "best", "speed", "lives", "level", "Math.random", "if ("]),
        ]
        let counts = signs.map { step, words in (step, words.reduce(0) { $0 + code.ranges(of: $1).count }) }
        guard let most = counts.max(by: { $0.1 < $1.1 }), most.1 > 0 else { return .rules }
        return most.0
    }

    static func words(in code: some StringProtocol) -> [String] {
        code.split { !$0.isASCII || !$0.isLetter }.filter { 4...11 ~= $0.count }.map { $0.lowercased() }
    }
}
