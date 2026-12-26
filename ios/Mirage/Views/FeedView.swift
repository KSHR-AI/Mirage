import SwiftUI

/// The home screen: one posted app per page, playable in place, without end.
struct FeedView: View {
    let isShowing: Bool
    let create: () -> Void
    @Environment(Feed.self) private var feed
    @Environment(Session.self) private var session
    @Environment(BlockList.self) private var blocks
    @Environment(History.self) private var history
    @Environment(Catalog.self) private var catalog
    @Environment(\.scenePhase) private var scenePhase
    @State private var isAsking = false

    private var isActive: Bool { isShowing && !isAsking && scenePhase != .background }

    var body: some View {
        Group {
            if !feed.items.isEmpty {
                FeedPager(
                    feed: feed, items: feed.items, currentID: feed.currentID, isPlaying: feed.isPlaying,
                    isActive: isActive, create: create,
                    // The pager hosts the bar, so a swipe on it can move the feed.
                    bar: AnyView(
                        FeedBar(isAsking: $isAsking)
                            .environment(feed).environment(session).environment(blocks)
                            .environment(history).environment(catalog)
                    )
                )
                .ignoresSafeArea(.keyboard)
            } else if feed.hasLoaded {
                ContentUnavailableView {
                    Label("Nothing to play yet", systemImage: "play.square.stack")
                } description: {
                    Text("Describe a mini game and be the first to post one.")
                } actions: {
                    Button("Make the first one", action: create).buttonStyle(.borderedProminent)
                    Button("Check again") { Task { await feed.reload() } }.frame(minHeight: 44)
                }
            } else if let problem = feed.problem {
                ContentUnavailableView {
                    Label("Can’t load the feed", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(problem)
                } actions: {
                    Button("Try again") { Task { await feed.reload() } }.buttonStyle(.borderedProminent)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .task { if feed.items.isEmpty { await feed.fill() } }
        .onChange(of: isActive) { if isActive { Task { await feed.checkForNew() } } }
    }
}

/// Belongs to Mirage and sits below the app, never over it. A swipe here
/// always moves the feed, whatever the app does with touches.
private struct FeedBar: View {
    @Binding var isAsking: Bool
    @Environment(Feed.self) private var feed
    @State private var sharing: PostedApp?
    @AppStorage("feedMoves") private var moves = 0

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(.tertiary).frame(width: 36, height: 4).padding(.top, 6).accessibilityHidden(true)
            HStack(spacing: 2) {
                if let app = feed.current?.app {
                    AppIconView(details: app.details, size: 36).padding(.trailing, 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.name).font(.subheadline.bold())
                        Text(caption(app)).font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .accessibilityElement(children: .combine)
                    .accessibilityAction(named: "Previous app") { feed.goBack() }
                    Spacer(minLength: 0)
                    Button("Share", systemImage: "square.and.arrow.up") { sharing = app }
                        .frame(width: 44, height: 44)
                    AppMenu(app: app, onAsking: { isAsking = $0 }, onGone: {})
                        .frame(width: 44, height: 44)
                        .id(app.id)
                } else {
                    Text("Swipe for earlier apps").font(.subheadline).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                Button("Next app", systemImage: "chevron.down") { feed.advance() }
                    .frame(width: 44, height: 44)
                    // Swiping the app no longer moves on, so point to what does.
                    .foregroundStyle(feed.isPlaying ? Color.black : .white)
                    .background(feed.isPlaying ? Color.white : .white.opacity(0.18), in: .circle)
                    .animation(.default, value: feed.isPlaying)
                    .padding(.leading, 4)
            }
            .labelStyle(.iconOnly)
            .font(.headline)
            .tint(.primary)
            .padding(.leading, 14)
            .padding(.trailing, 12)
            .padding(.vertical, 6)
        }
        .frame(maxWidth: .infinity)
        .background(Color.black)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .onChange(of: feed.currentID) {
            moves += 1
            // The question was about the last app, and its menu left with it.
            isAsking = false
        }
        .sheet(item: $sharing, onDismiss: { isAsking = false }) { app in
            ShareSheet(link: app.link)
                .presentationDetents([.medium, .large])
                .onAppear { isAsking = true }
        }
    }

    /// Teaches the two swipes until they've been used a few times.
    private func caption(_ app: PostedApp) -> String {
        if moves < 4 { return feed.isPlaying ? "Swipe up here to move on" : "Tap to play or swipe up" }
        return feed.current?.isRepeat == true ? "Seen before · \(app.creatorName)" : "By \(app.creatorName)"
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let link: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [link], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// What a page shows when its app isn't running.
struct FeedCover: View {
    enum State: Equatable {
        case loading(AppDetails)
        case failed(String)
        case stopped
        case caughtUp
    }

    let state: State
    let retry: () -> Void
    let create: () -> Void

    var body: some View {
        switch state {
        case .loading(let details):
            VStack(spacing: 14) {
                AppIconView(details: details, size: 96)
                Text(details.name).font(.title2.bold())
                Text(details.tagline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppIcon.color(details.color).opacity(0.25))
        case .failed(let problem):
            message("Can’t open this one", symbol: "exclamationmark.triangle", problem, button: "Try again", action: retry)
        case .stopped:
            message(
                "This app stopped", symbol: "exclamationmark.triangle", "It may have used too much memory.",
                button: "Restart", action: retry
            )
        case .caughtUp:
            message(
                "That’s everything new", symbol: "checkmark.circle", "Keep swiping to play earlier ones again.",
                button: "Make something new", action: create
            )
        }
    }

    private func message(
        _ title: String, symbol: String, _ text: String, button: String, action: @escaping () -> Void
    ) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(text)
        } actions: {
            Button(button, action: action).buttonStyle(.borderedProminent)
        }
    }
}
