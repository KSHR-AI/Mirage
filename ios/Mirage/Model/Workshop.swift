import Foundation
import Observation
import UIKit

/// Makes one app and the changes to it.
@Observable
final class Workshop: Identifiable {
    enum Phase: Equatable {
        case thinking
        case writing(lines: Int)
        case idle
        case failed(AIFailure)
    }

    private enum Job { case make(String), change(String) }

    private(set) var phase: Phase = .idle
    private(set) var draft: Draft?
    /// The last few lines the model wrote.
    private(set) var latestCode = ""
    /// What the person asked for most recently.
    private(set) var request = ""

    @ObservationIgnored private let session: Session
    @ObservationIgnored private let drafts: Drafts
    @ObservationIgnored private var job: Job?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(session: Session, drafts: Drafts, draft: Draft? = nil) {
        self.session = session
        self.drafts = drafts
        self.draft = draft
    }

    var isWorking: Bool {
        switch phase {
        case .thinking, .writing: true
        case .idle, .failed: false
        }
    }

    func make(_ description: String) { start(.make(description)) }
    func change(_ request: String) { start(.change(request)) }
    func retry() { if let job { start(job) } }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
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
        self.job = job
        phase = .thinking
        latestCode = ""
        let input: String
        switch job {
        case .make(let description):
            request = description
            input = AppWriter.request(for: description)
        case .change(let change):
            guard let draft else { return }
            request = change
            input = AppWriter.request(changing: draft.version, to: change)
        }
        task = Task {
            do {
                let version = try await write(input)
                try Task.checkCancellation()
                if draft == nil { draft = Draft(version: version) }
                update { $0.version = version }
                phase = .idle
            } catch {
                if Task.isCancelled { return }
                let failure = AIFailure(error)
                if failure == .signedOut { session.expire() }
                phase = .failed(failure)
            }
        }
    }

    private func write(_ input: String) async throws -> AppVersion {
        // iOS allows about 30 more seconds if the person leaves mid-way.
        let background = BackgroundTime()
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            UIApplication.shared.isIdleTimerDisabled = false
            background.end()
        }
        try await session.loadModels()
        guard let model = session.model else { throw AIFailure.notEligible }
        var reply = ""
        var shown = ContinuousClock.now
        try await Responses(chatGPT: session.chatGPT).stream(
            model: model.slug, instructions: AppWriter.instructions, input: input
        ) { text in
            reply += text
            guard shown.duration(to: .now) > .milliseconds(80) else { return }
            shown = .now
            phase = .writing(lines: reply.count { $0 == "\n" } + 1)
            latestCode = reply.suffix(900).split(separator: "\n").suffix(14).joined(separator: "\n")
        }
        return try AppWriter.read(reply)
    }
}
