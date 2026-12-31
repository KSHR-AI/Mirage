import CryptoKit
import Foundation
import Observation

/// An app this person is making. Drafts stay on this iPhone until posted.
struct Draft: Codable, Identifiable, Equatable {
    var id = UUID()
    var version: AppVersion
    var updatedAt = Date.now
    /// The posted app this draft came from or became.
    var postedID: String?
    /// The posted app this one was made from, credited when it's posted.
    var remixOf: Origin?
    /// Changed since it was posted.
    var isChanged: Bool? = true

    /// Earlier versions, the latest last, and those undone, the next last.
    var earlier: [AppVersion]?
    var undone: [AppVersion]?

    private static let versionLimit = 10

    var canUndo: Bool { earlier?.isEmpty == false }
    var canRedo: Bool { undone?.isEmpty == false }

    /// Takes a new version, and keeps this one to go back to.
    mutating func take(_ new: AppVersion) {
        earlier = Array(((earlier ?? []) + [version]).suffix(Self.versionLimit))
        undone = nil
        version = new
        isChanged = true
    }

    mutating func undo() {
        guard let last = earlier?.popLast() else { return }
        undone = (undone ?? []) + [version]
        version = last
        isChanged = true
    }

    mutating func redo() {
        guard let next = undone?.popLast() else { return }
        earlier = (earlier ?? []) + [version]
        version = next
        isChanged = true
    }

    struct Origin: Codable, Equatable { let id: String; let name: String; let creatorName: String }
}

@Observable
final class Drafts {
    private(set) var all: [Draft] = []
    @ObservationIgnored private let folder = URL.applicationSupportDirectory.appending(path: "Drafts")

    init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        all = files
            .compactMap { try? JSONDecoder().decode(Draft.self, from: Data(contentsOf: $0)) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func save(_ draft: Draft) {
        all.removeAll { $0.id == draft.id }
        all.insert(draft, at: 0)
        try? JSONEncoder().encode(draft).write(to: file(draft), options: .atomic)
    }

    func delete(_ draft: Draft) {
        all.removeAll { $0.id == draft.id }
        try? FileManager.default.removeItem(at: file(draft))
        MiniAppStorage.delete(.draft(draft.id))
        Thumbnail.delete(draft.id.uuidString)
    }

    /// Its shared copy is gone, so sharing it again posts it as new.
    func forgetPost(_ id: String) {
        for var draft in all where draft.postedID == id {
            draft.postedID = nil
            draft.isChanged = true
            replace(draft)
        }
    }

    private func replace(_ draft: Draft) {
        guard let index = all.firstIndex(where: { $0.id == draft.id }) else { return }
        all[index] = draft
        try? JSONEncoder().encode(draft).write(to: file(draft), options: .atomic)
    }

    private func file(_ draft: Draft) -> URL {
        folder.appending(path: "\(draft.id.uuidString).json")
    }
}

/// Creators this person doesn't want to see. Kept on this iPhone, so it works
/// without signing in.
@Observable
final class BlockList {
    struct Creator: Codable, Identifiable, Equatable { let id: String; let name: String }

    private(set) var creators: [Creator]

    init() {
        let data = UserDefaults.standard.data(forKey: "blocked") ?? Data()
        creators = (try? JSONDecoder().decode([Creator].self, from: data)) ?? []
    }

    func contains(_ creatorID: String) -> Bool { creators.contains { $0.id == creatorID } }

    func block(_ app: PostedApp) {
        guard !contains(app.creatorId) else { return }
        creators.append(Creator(id: app.creatorId, name: app.creatorName))
        save()
        // Tell the maintainers too, so they can review what prompted it.
        Task { try? await MirageAPI().report(app.id, reason: "blocked-creator") }
    }

    func unblock(_ creator: Creator) {
        creators.removeAll { $0 == creator }
        save()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(creators), forKey: "blocked")
    }
}
