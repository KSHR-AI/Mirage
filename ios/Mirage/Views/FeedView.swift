import SwiftUI

/// The home screen: one posted app per page, playable in place, without end.
struct FeedView: View {
    let isShowing: Bool
    @Environment(Feed.self) private var feed
    @Environment(Session.self) private var session
    @Environment(BlockList.self) private var blocks
    @Environment(History.self) private var history
    @Environment(Studio.self) private var studio
    @Environment(Drafts.self) private var drafts
    @Environment(\.scenePhase) private var scenePhase
    @State private var isAsking = false
    @State private var toy = SparkToy()

    private var isActive: Bool { isShowing && !isAsking && scenePhase != .background }

    var body: some View {
        Group {
            if !feed.items.isEmpty {
                FeedPager(
                    feed: feed, items: feed.items, currentID: feed.currentID, mode: feed.mode,
                    isActive: isActive, parts: parts
                )
                .ignoresSafeArea()
                .statusBarHidden(feed.mode == .playing)
            } else {
                VStack(spacing: 0) {
                    placeholder.frame(maxWidth: .infinity, maxHeight: .infinity)
                    FeedRow(isAsking: $isAsking)
                }
                .background(Backdrop())
            }
        }
        .task { if feed.items.isEmpty { await feed.fill() } }
        .onChange(of: isActive) {
            if isActive { Task { await feed.checkForNew() } } else { feed.pause() }
        }
        // A question was about the last app, and went away with it.
        .onChange(of: feed.currentID) { isAsking = false }
    }

    @ViewBuilder private var placeholder: some View {
        if feed.hasLoaded {
            // Something to play with, even before anyone has posted.
            ZStack {
                SparkField(toy: toy)
                VStack(spacing: 10) {
                    Text("The first game is yours").font(.wide(.title))
                    Text("Nobody has shared one yet. Describe a game, and ChatGPT builds it.").foregroundStyle(Theme.quiet)
                    Spacer()
                    Button("Make the first game") { studio.isOpen = true }.buttonStyle(PillButton())
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                .padding(.top, 48)
                .padding(.bottom, 20)
            }
            .task {
                // Someone else may get there first.
                while !Task.isCancelled, feed.items.isEmpty {
                    try? await Task.sleep(for: .seconds(20))
                    if isActive { await feed.fill() }
                }
            }
        } else if let problem = feed.problem {
            Notice(symbol: "wifi.slash", title: "Can’t reach Mirage", text: problem) {
                Button("Try again") { Task { await feed.reload() } }.buttonStyle(PillButton())
            }
        } else {
            Ring(size: 92, isBusy: true).accessibilityHidden(false).accessibilityLabel("Loading")
        }
    }

    private var parts: FeedParts {
        FeedParts(
            row: supplied(FeedRow(isAsking: $isAsking)),
            details: { supplied(FeedDetails(id: $0.id)) },
            create: { studio.isOpen = true }
        )
    }

    /// The pager hosts these views itself, outside this view's environment.
    private func supplied(_ view: some View) -> AnyView {
        AnyView(
            view
                .environment(feed).environment(session).environment(blocks)
                .environment(history).environment(studio).environment(drafts)
                .environment(\.colorScheme, .dark)
        )
    }
}

/// Mirage's one strip of the screen. It sits below the app, never over it, and
/// a swipe here always moves the feed, whatever the app does with touches.
private struct FeedRow: View {
    @Binding var isAsking: Bool
    @State private var sharing: PostedApp?
    @Environment(Feed.self) private var feed
    @Environment(Studio.self) private var studio
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isPlaying: Bool { feed.mode == .playing }
    private var color: Color { isPlaying && feed.tint?.isLight == true ? .black : .white }

    var body: some View {
        ZStack {
            if isPlaying, let app = feed.current?.app {
                HStack(spacing: 0) {
                    button("Pause", "pause.fill") { feed.pause() }
                    Text(app.name).lineLimit(1).frame(maxWidth: .infinity)
                        .accessibilityAction(named: "Previous game") { feed.goBack() }
                    LikeButton(app: app, color: color)
                    button("Next game", "chevron.down") { feed.advance() }
                }
                .transition(.opacity)
            } else {
                HStack(spacing: 0) {
                    if let app = feed.current?.app {
                        LikeButton(app: app, color: color)
                        button("Share", "square.and.arrow.up") { sharing = app }
                        AppMenu(app: app, onAsking: { isAsking = $0 }) { icon("ellipsis") }
                            .accessibilityLabel("More")
                            .id(app.id)
                    }
                    Spacer(minLength: 0)
                    you
                }
                .transition(.opacity)
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(color)
        .buttonStyle(Springy())
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 54)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: feed.mode)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sheet(item: $sharing) { ShareSheet(link: $0.link, title: $0.name, picture: Thumbnail.image($0.id)).presentationDetents([.medium, .large]) }
    }

    private var you: some View {
        Button {
            Feel.tap()
            studio.isOpen = true
        } label: {
            HStack(spacing: 8) {
                Ring(size: 24, isBusy: studio.isWorking)
                Text(studio.isWorking ? "Making" : "You").font(.wide(.subheadline))
            }
            .padding(.leading, 14)
            .padding(.trailing, 18)
            .frame(height: 44)
            .background(Theme.raised, in: .capsule)
            .overlay { Capsule().strokeBorder(Theme.edge) }
            .contentShape(.capsule)
        }
        .accessibilityLabel(studio.isWorking ? "You. Your game is being made" : "You. Make games, and find the ones you like")
        .accessibilityShowsLargeContentViewer { Text("You") }
    }

    private func button(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { icon(symbol) }
            .accessibilityLabel(title)
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.title3.weight(.semibold)).frame(width: 50, height: 50).contentShape(.rect)
    }
}

struct Springy: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.5), value: configuration.isPressed)
    }
}

/// Keeps a game in You.
struct LikeButton: View {
    let app: PostedApp
    let color: Color
    @Environment(History.self) private var history
    @State private var bursts = 0

    var body: some View {
        let isLiked = history.likes(app.id)
        Button {
            history.setLike(app.id, !isLiked)
            if isLiked { return Feel.tap() }
            bursts += 1
            Feel.pop()
            Feel.play(.like)
        } label: {
            Image(systemName: isLiked ? "heart.fill" : "heart")
                .font(.title3.weight(.semibold))
                .foregroundStyle(isLiked ? Theme.heart : color)
                .keyframeAnimator(initialValue: 1.0, trigger: bursts) { $0.scaleEffect($1) } keyframes: { _ in
                    SpringKeyframe(0.6, duration: 0.08)
                    SpringKeyframe(1.45, duration: 0.16)
                    SpringKeyframe(1, duration: 0.4, spring: .bouncy)
                }
                .frame(width: 50, height: 50)
                .contentShape(.rect)
        }
        .overlay { HeartBurst(count: bursts) }
        .accessibilityLabel("Like")
        .accessibilityHint("Keeps it in You")
        .accessibilityAddTraits(isLiked ? .isSelected : [])
    }
}

/// What the app is and who made it.
private struct FeedDetails: View {
    let id: Int
    @Environment(Feed.self) private var feed
    @AppStorage("feedMoves") private var moves = 0

    var body: some View {
        if let item = feed.items.first(where: { $0.id == id }), let app = item.app {
            VStack(alignment: .leading, spacing: 5) {
                if let hint = hint(item) {
                    Label(hint.text, systemImage: hint.symbol)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.sky)
                        .padding(.bottom, 3)
                }
                Text(app.name).font(.wide(.title)).lineLimit(2).minimumScaleFactor(0.7)
                if !app.tagline.isEmpty { Text(app.tagline).font(.subheadline).lineLimit(2).opacity(0.9) }
                Text("by \(app.creatorName)").font(.footnote.weight(.semibold)).lineLimit(1).opacity(0.75).padding(.top, 1)
                if let credit = app.remixOf {
                    Label(
                        credit.original.map { "Made from \($0.name) by \($0.creatorName)" } ?? "Made from a game that’s gone",
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                    .font(.footnote).lineLimit(1).opacity(0.75)
                }
            }
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 18)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Double-tap the game to play")
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .onChange(of: feed.currentID) { if feed.currentID == id { moves += 1 } }
        }
    }

    /// Teaches the two gestures until they've been used a few times.
    private func hint(_ item: Feed.Item) -> (text: String, symbol: String)? {
        if feed.mode == .paused, feed.currentID == id { return ("Paused. Tap to go on", "pause.fill") }
        if moves < 2 { return ("Tap to play", "hand.tap.fill") }
        if moves < 5 { return ("Swipe up for another", "arrow.up") }
        return nil
    }
}

/// What a page shows when its app isn't running.
struct FeedCover: View {
    enum State: Equatable {
        case loading(AppDetails, picture: String)
        case failed(String)
        case stopped
        case caughtUp
    }

    let state: State
    let retry: () -> Void
    let create: () -> Void

    var body: some View {
        ZStack {
            // A picture stands alone, so nothing dark shows through as it fades.
            if case .loading = state {} else { Backdrop() }
            switch state {
            case .loading(let details, let picture):
                if let image = Thumbnail.image(picture) {
                    Image(uiImage: image).resizable()
                } else {
                    Poster(details: details)
                }
            case .failed(let problem):
                Notice(symbol: "exclamationmark.triangle.fill", title: "Can’t open this one", text: problem) {
                    Button("Try again", action: retry).buttonStyle(PillButton())
                }
            case .stopped:
                Notice(symbol: "exclamationmark.triangle.fill", title: "This one stopped", text: "It may have used too much memory.") {
                    Button("Restart", action: retry).buttonStyle(PillButton())
                }
            case .caughtUp:
                Notice(title: "You’ve seen it all", text: "Keep swiping to replay your way back, or add something new.") {
                    Button("Make a game", action: create).buttonStyle(PillButton())
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

private extension UIColor {
    /// Black reads better on it than white.
    var isLight: Bool {
        var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        getRed(&red, green: &green, blue: &blue, alpha: nil)
        func linear(_ value: CGFloat) -> CGFloat { value <= 0.04 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue) > 0.18
    }
}
