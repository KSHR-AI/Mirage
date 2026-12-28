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
    /// What the model is working on, judged by the code so far.
    private(set) var step = Step.dreaming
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
        words = []
        request = switch job {
        case .make(let text), .change(let text): text
        }
        let background = BackgroundTime(title: "Making your game") { [weak self] in self?.stop() }
        self.background = background
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            do {
                let input: String
                switch job {
                case .make(let description):
                    input = AppWriter.request(for: description)
                case .change(let change):
                    guard let version else { return }
                    input = source == nil
                        ? AppWriter.request(changing: version, to: change) : AppWriter.request(remixing: version, to: change)
                }
                let version = try await writePatiently(input)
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

    /// Starts over, once, if iOS cut the connection because Mirage wasn't on
    /// screen.
    private func writePatiently(_ input: String) async throws -> AppVersion {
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
            return try await write(input)
        }
    }

    private func write(_ input: String) async throws -> AppVersion {
        // The model says nothing while it plans. Show iOS this isn't stuck.
        let planning = Task {
            for second in 1...150 {
                try await Task.sleep(for: .seconds(1))
                background?.update(Double(second) / 600, step.title)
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
            step = Step(writing: reply)
            // A word still arriving waits for its end.
            let whole = reply[...(reply.lastIndex { !$0.isLetter } ?? reply.startIndex)]
            words = Array((words + Step.words(in: whole.dropFirst(read))).suffix(24))
            read = whole.count
            background?.update(0.25 + 0.7 * min(1, Double(read) / 22_000), step.title)
        }
        return try AppWriter.read(reply, current: source == nil ? version?.details : nil)
    }
}

/// The stages someone sees while an app is written. Each is read from the
/// code itself, so none of them is made up.
enum Step: Int, Comparable {
    case dreaming, colors, world, rules, controls, sound, finishing

    var title: String {
        switch self {
        case .dreaming: "Dreaming it up"
        case .colors: "Mixing the colors"
        case .world: "Building the world"
        case .rules: "Teaching it the rules"
        case .controls: "Wiring up your fingers"
        case .sound: "Tuning the sound"
        case .finishing: "Finishing touches"
        }
    }

    init(writing code: String) {
        let signs: [(Step, String)] = [
            (.finishing, "</script>"), (.sound, "AudioContext("), (.controls, "addEventListener("),
            (.rules, "<script"), (.world, "<body"), (.colors, "<style"),
        ]
        self = signs.first { code.contains($0.1) }?.0 ?? .dreaming
    }

    static func < (left: Step, right: Step) -> Bool { left.rawValue < right.rawValue }

    static func words(in code: some StringProtocol) -> [String] {
        code.split { !$0.isASCII || !$0.isLetter }.filter { 4...11 ~= $0.count }.map { $0.lowercased() }
    }
}
