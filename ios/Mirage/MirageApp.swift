import LinkPresentation
import SwiftUI

@main
struct MirageApp: App {
    @State private var session: Session
    @State private var drafts: Drafts
    @State private var blocks: BlockList
    @State private var history: History
    @State private var feed: Feed
    @State private var studio: Studio

    init() {
        let session = Session()
        let drafts = Drafts()
        let blocks = BlockList()
        let history = History()
        _session = State(initialValue: session)
        _drafts = State(initialValue: drafts)
        _blocks = State(initialValue: blocks)
        _history = State(initialValue: history)
        _feed = State(initialValue: Feed(blocks: blocks, history: history))
        _studio = State(initialValue: Studio(session: session, drafts: drafts))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(drafts)
                .environment(blocks)
                .environment(history)
                .environment(feed)
                .environment(studio)
        }
    }
}

/// The feed is the app. You comes up over it and goes away again.
struct RootView: View {
    @Environment(Session.self) private var session
    @Environment(Feed.self) private var feed
    @Environment(Studio.self) private var studio
    @Environment(BlockList.self) private var blocks
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var news: News?
    /// A game that was just posted, to celebrate once You is out of the way.
    @State private var posted: PostedApp?
    @State private var isCelebrating = false
    @State private var sharing: PostedApp?

    var body: some View {
        @Bindable var studio = studio
        FeedView(isShowing: !studio.isOpen && sharing == nil)
            .overlay { if isCelebrating { RingBurst() } }
            .overlay(alignment: .top) {
                if let news {
                    NewsBanner(news: news) { self.news = nil }
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }
            .fullScreenCover(isPresented: $studio.isOpen, onDismiss: didClose) {
                YouView { app in
                    posted = app
                    // It's already there when You slides away.
                    feed.show(app, isNew: true)
                }
            }
            .sheet(item: $sharing) { ShareSheet(link: $0.link, title: $0.name, picture: Thumbnail.image($0.id)).presentationDetents([.medium, .large]) }
            .animation(.spring(duration: 0.45, bounce: 0.25), value: news)
            .preferredColorScheme(.dark)
            .tint(.accentColor)
            .onAppear {
                studio.onNews = { tell($0) }
                if studio.hasUnfinished {
                    news = News(title: "Your game didn’t get finished", text: "Mirage was closed. Your idea is still here.", opensYou: true)
                }
            }
            .onOpenURL { url in
                if let id = PostedApp.id(in: url) { Task { await open(id) } }
            }
            .task(id: news) {
                guard let news else { return }
                AccessibilityNotification.Announcement(news.title).post()
                try? await Task.sleep(for: .seconds(news.opensYou ? 60 : 6))
                if !Task.isCancelled { self.news = nil }
            }
    }

    private func tell(_ workshop: Workshop) {
        if case .failed = workshop.phase {
            news = News(title: "Your game needs you", text: "ChatGPT couldn’t finish it.", opensYou: true)
        } else if let draft = workshop.draft {
            Feel.success()
            Feel.play(.ready)
            news = News(title: "\(draft.version.details.name) is ready", text: "Come and play it.", opensYou: true)
        }
    }

    /// Lands on a game that was just posted, then offers the link to send.
    private func didClose() {
        studio.didClose()
        guard let app = posted else { return }
        posted = nil
        Feel.success()
        Feel.play(.posted)
        isCelebrating = true
        AccessibilityNotification.Announcement("\(app.name) is live").post()
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            isCelebrating = false
            sharing = app
        }
    }

    /// Opens a link to someone's game right in the feed.
    private func open(_ id: String) async {
        studio.close()
        do {
            let (app, _) = try await session.api.open(id)
            if blocks.contains(app.creatorId) {
                news = News(title: "You blocked \(app.creatorName)", text: "You can unblock them in You.", opensYou: false)
            } else {
                feed.show(app)
            }
        } catch {
            news = News(title: "Can’t open that game", text: error.localizedDescription, opensYou: false)
        }
    }
}

/// Something that happened while the person was playing.
struct News: Equatable {
    let title: String
    let text: String
    let opensYou: Bool
}

private struct NewsBanner: View {
    let news: News
    let close: () -> Void
    @Environment(Studio.self) private var studio

    var body: some View {
        HStack(spacing: 12) {
            Ring(size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(news.title).font(.subheadline.bold())
                Text(news.text).font(.footnote).foregroundStyle(Theme.quiet)
            }
            .lineLimit(2)
            Spacer(minLength: 0)
            if news.opensYou {
                Button("Open") {
                    close()
                    studio.isOpen = true
                }
                .font(.subheadline.bold())
                .buttonStyle(.plain)
                .padding(.horizontal, 18)
                .frame(minHeight: 40)
                .background(Theme.ring, in: .capsule)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .background(Theme.panel, in: .rect(cornerRadius: 28))
        .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(Theme.edge) }
        .shadow(color: Color.accentColor.opacity(0.35), radius: 24, y: 4)
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .gesture(DragGesture(minimumDistance: 12).onEnded { if $0.translation.height < 0 { close() } })
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, close)
    }
}

/// Sends a link, shown as the game it opens.
struct ShareSheet: UIViewControllerRepresentable {
    let link: URL
    let title: String
    let picture: UIImage?

    private final class Item: NSObject, UIActivityItemSource {
        let sheet: ShareSheet
        init(_ sheet: ShareSheet) { self.sheet = sheet }

        func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { sheet.link }
        func activityViewController(_ controller: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?) -> Any? {
            sheet.link
        }
        func activityViewController(_ controller: UIActivityViewController, subjectForActivityType type: UIActivity.ActivityType?) -> String {
            sheet.title
        }
        func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
            let metadata = LPLinkMetadata()
            metadata.originalURL = sheet.link
            metadata.url = sheet.link
            metadata.title = sheet.title
            if let picture = sheet.picture { metadata.iconProvider = NSItemProvider(object: picture) }
            return metadata
        }
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [Item(self)], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
