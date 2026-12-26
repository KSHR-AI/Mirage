import Foundation
import Observation

/// The index of every posted app, newest first, for Browse.
@Observable
final class Catalog {
    private(set) var apps: [PostedApp] = []
    private(set) var hasLoaded = false
    private(set) var problem: String?
    private var next: Double?

    func reload() async {
        do {
            let page = try await MirageAPI().feed()
            apps = page.apps
            next = page.next
            problem = nil
            hasLoaded = true
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    func loadMore(after app: PostedApp) async {
        guard app.id == apps.last?.id, let next else { return }
        self.next = nil
        do {
            let page = try await MirageAPI().feed(before: next)
            apps += page.apps.filter { new in !apps.contains { $0.id == new.id } }
            self.next = page.next
        } catch {
            self.next = next
        }
    }

    func remove(_ id: String) {
        apps.removeAll { $0.id == id }
    }
}
