import SwiftUI

@main
struct MirageApp: App {
    @State private var session = Session()
    @State private var drafts = Drafts()
    @State private var blocks: BlockList
    @State private var history: History
    @State private var feed: Feed
    @State private var catalog = Catalog()

    init() {
        let blocks = BlockList()
        let history = History()
        _blocks = State(initialValue: blocks)
        _history = State(initialValue: history)
        _feed = State(initialValue: Feed(blocks: blocks, history: history))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(drafts)
                .environment(blocks)
                .environment(history)
                .environment(feed)
                .environment(catalog)
        }
    }
}

struct RootView: View {
    enum Tab { case play, browse, create, you }

    @Environment(Session.self) private var session
    @State private var tab = Tab.play
    @State private var linked: LinkedApp?

    private struct LinkedApp: Identifiable { let id: String }

    var body: some View {
        @Bindable var session = session
        TabView(selection: $tab) {
            SwiftUI.Tab("Play", systemImage: "play.fill", value: Tab.play) {
                FeedView(isShowing: tab == .play && linked == nil) { tab = .create }
            }
            SwiftUI.Tab("Browse", systemImage: "square.grid.2x2.fill", value: Tab.browse) {
                BrowseView { tab = .create }
            }
            SwiftUI.Tab("Create", systemImage: "plus.circle.fill", value: Tab.create) {
                CreateView()
            }
            SwiftUI.Tab("You", systemImage: "person.crop.circle.fill", value: Tab.you) {
                YouView { tab = .create }
            }
        }
        // The feed is dark, like a video feed; other screens follow the iPhone.
        .preferredColorScheme(tab == .play ? .dark : nil)
        .sheet(isPresented: $session.showsPlanNotice) { PlanNotice() }
        .fullScreenCover(item: $linked) { RunnerView(id: $0.id) }
        .onOpenURL { url in
            if let id = PostedApp.id(in: url) { linked = LinkedApp(id: id) }
        }
    }
}
