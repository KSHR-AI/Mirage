import Foundation
import Observation

/// Where games get made. It outlives its screen, so someone can go back to
/// playing while their own game is being written.
@Observable
final class Studio {
    /// You is on screen.
    var isOpen = false
    /// The game being made, tried, or changed.
    private(set) var workshop: Workshop?
    /// What someone typed for a new game, kept if they leave to look at something.
    var idea = ""
    /// Waits for someone to sign in.
    var pending: (() -> Void)?
    /// Mirage was closed part-way through a game.
    private(set) var hasUnfinished = false

    /// What to bring back if Mirage is closed before it's done.
    @ObservationIgnored private var attempt: Unfinished?
    @ObservationIgnored private let session: Session
    @ObservationIgnored private let drafts: Drafts
    /// Something finished or failed while nobody was looking.
    @ObservationIgnored var onNews: (Workshop) -> Void = { _ in }

    init(session: Session, drafts: Drafts) {
        self.session = session
        self.drafts = drafts
        if let lost = Unfinished.saved { recover(lost) }
    }

    var isWorking: Bool { workshop?.isWorking == true }

    // MARK: Going in and out

    func open(_ draft: Draft) { enter { $0.open(draft) } }
    /// - Parameter isOwn: Changes update it, rather than make a copy.
    func open(_ app: PostedApp, isOwn: Bool) {
        // The copy here may have changes that aren't shared yet.
        if isOwn, let draft = drafts.all.first(where: { $0.postedID == app.id }) { return open(draft) }
        enter { $0.open(app, isOwn: isOwn) }
    }

    private func enter(_ start: (Workshop) -> Void) {
        isOpen = true
        guard !isWorking else { return }
        let workshop = newWorkshop()
        start(workshop)
        self.workshop = workshop
    }

    /// Back to You from a game.
    func leave() {
        workshop?.cancel()
        workshop = nil
        Unfinished.saved = nil
    }

    func close() { isOpen = false }

    /// You is off the screen. A game still being made carries on.
    func didClose() { if !isWorking { leave() } }

    // MARK: Making

    func make() {
        let request = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { return }
        whenSignedIn { [self] in
            let workshop = newWorkshop()
            self.workshop = workshop
            attempt = Unfinished(request: request)
            Unfinished.saved = attempt
            workshop.make(request)
        }
    }

    func change() {
        guard let workshop else { return }
        let request = workshop.change.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { return }
        whenSignedIn { [self] in
            attempt = Unfinished(request: request, source: workshop.source, draft: workshop.draft?.id)
            Unfinished.saved = attempt
            workshop.makeChange(request)
        }
    }

    func retry() {
        Unfinished.saved = attempt
        workshop?.retry()
    }

    func whenSignedIn(_ action: @escaping () -> Void) {
        if session.isSignedIn { action() } else { pending = action }
    }

    private func newWorkshop() -> Workshop {
        let workshop = Workshop(session: session, drafts: drafts)
        workshop.onFinish = { [weak self, weak workshop] in
            guard let self, let workshop, self.workshop === workshop else { return }
            Unfinished.saved = nil
            if workshop.hasMadeNew { idea = "" }
            if !isOpen { onNews(workshop) }
        }
        return workshop
    }

    // MARK: Recovering

    /// What was being made, in case iOS closes Mirage before it's done.
    private struct Unfinished: Codable {
        let request: String
        var source: PostedApp?
        var draft: UUID?

        static var saved: Unfinished? {
            get { UserDefaults.standard.data(forKey: "unfinished").flatMap { try? JSONDecoder().decode(Unfinished.self, from: $0) } }
            set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "unfinished") }
        }
    }

    private func recover(_ lost: Unfinished) {
        hasUnfinished = true
        Unfinished.saved = nil
        let draft = drafts.all.first { $0.id == lost.draft }
        let workshop = newWorkshop()
        if let draft {
            workshop.open(draft)
        } else if let source = lost.source {
            workshop.open(source, isOwn: false)
        } else {
            idea = lost.request
            return
        }
        workshop.change = lost.request
        self.workshop = workshop
    }
}
