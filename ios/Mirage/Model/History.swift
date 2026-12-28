import Foundation
import Observation

/// What this person has seen, used, and reported. Kept on this iPhone.
@Observable
final class History {
    private struct Saved: Codable {
        /// Oldest first.
        var seen: [String] = []
        var used: [String] = []
        var reported: [String] = []
        var liked: [String]? = []
    }

    private static let limit = 2000
    private var saved: Saved { didSet { save() } }
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = defaults.data(forKey: "history").flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    func hasSeen(_ id: String) -> Bool { saved.seen.contains(id) }
    func hasUsed(_ id: String) -> Bool { saved.used.contains(id) }
    func hasReported(_ id: String) -> Bool { saved.reported.contains(id) }

    /// Newest first.
    var liked: [String] { (saved.liked ?? []).reversed() }
    func likes(_ id: String) -> Bool { saved.liked?.contains(id) == true }
    /// Kept on this iPhone, so it works without signing in.
    func setLike(_ id: String, _ likes: Bool) {
        let others = (saved.liked ?? []).filter { $0 != id }
        saved.liked = likes ? others + [id] : others
    }

    func see(_ id: String) { saved.seen = Self.moved(id, in: saved.seen) }
    func use(_ id: String) { if !hasUsed(id) { saved.used.append(id) } }
    func report(_ id: String) { if !hasReported(id) { saved.reported.append(id) } }

    private static func moved(_ id: String, in list: [String]) -> [String] {
        (list.filter { $0 != id } + [id]).suffix(limit)
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(saved), forKey: "history")
    }
}
