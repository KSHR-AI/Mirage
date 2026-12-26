import SwiftUI

@main
struct MirageApp: App {
    @State private var session = Session()
    @State private var drafts = Drafts()
    @State private var blocks = BlockList()
    @State private var feed = Feed()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(drafts)
                .environment(blocks)
                .environment(feed)
        }
    }
}

struct RootView: View {
    enum Tab { case discover, create, you }

    @Environment(Session.self) private var session
    @State private var tab = Tab.discover
    @State private var linked: LinkedApp?

    private struct LinkedApp: Identifiable { let id: String }

    var body: some View {
        @Bindable var session = session
        TabView(selection: $tab) {
            SwiftUI.Tab("Discover", systemImage: "square.grid.2x2.fill", value: Tab.discover) {
                DiscoverView { tab = .create }
            }
            SwiftUI.Tab("Create", systemImage: "plus.circle.fill", value: Tab.create) {
                CreateView()
            }
            SwiftUI.Tab("You", systemImage: "person.crop.circle.fill", value: Tab.you) {
                YouView { tab = .create }
            }
        }
        .sheet(isPresented: $session.showsPlanNotice) { PlanNotice() }
        .fullScreenCover(item: $linked) { RunnerView(id: $0.id) }
        .onOpenURL { url in
            if let id = PostedApp.id(in: url) { linked = LinkedApp(id: id) }
        }
    }
}
