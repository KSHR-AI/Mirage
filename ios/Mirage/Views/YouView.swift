import SwiftUI

/// Everything of yours: a box to describe a new game, the games you made, and
/// the games you liked. Opening one takes over the screen.
struct YouView: View {
    let onPost: (PostedApp) -> Void
    @Environment(Studio.self) private var studio
    @Environment(Session.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the opened game's tile is, so it grows out of it.
    @State private var origin = UnitPoint.top

    var body: some View {
        ZStack {
            Backdrop()
            if let workshop = studio.workshop {
                GameView(workshop: workshop) { app in
                    onPost(app)
                    studio.close()
                }
                .transition(reduceMotion ? .opacity : .scale(scale: 0.35, anchor: origin).combined(with: .opacity))
            } else {
                HomeView { origin = $0 }
                    .transition(reduceMotion ? .opacity : .scale(scale: 1.06).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.42, bounce: 0.14), value: studio.workshop?.id)
        .sheet(isPresented: isSigningIn) {
            SignInView {
                let action = studio.pending
                studio.pending = nil
                action?()
            }
        }
        .sheet(isPresented: noticeShows) {
            PlanNotice { session.showsPlanNotice = false }.presentationBackground { Backdrop() }
        }
    }

    private var isSigningIn: Binding<Bool> {
        Binding(get: { studio.pending != nil }, set: { if !$0 { studio.pending = nil } })
    }

    /// After signing in again from a failure. The sign-in sheet shows it itself.
    private var noticeShows: Binding<Bool> {
        Binding(
            get: { session.showsPlanNotice && studio.pending == nil },
            set: { if !$0 { session.showsPlanNotice = false } }
        )
    }
}

private struct HomeView: View {
    let onOpen: (UnitPoint) -> Void
    @Environment(Studio.self) private var studio
    @Environment(Session.self) private var session
    @Environment(Drafts.self) private var drafts
    @Environment(BlockList.self) private var blocks
    @Environment(History.self) private var history
    @Environment(Feed.self) private var feed
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var posted: [PostedApp] = []
    @State private var liked: [PostedApp] = []
    @State private var problem: String?
    @State private var deleting: Mine?
    @FocusState private var isWriting: Bool

    /// One of this person's games: on this iPhone, posted, or both.
    private struct Mine: Identifiable {
        var draft: Draft?
        var app: PostedApp?
        var id: String { app?.id ?? draft!.id.uuidString }
        var details: AppDetails { draft?.version.details ?? app!.details }
        /// The shared copy, even if Mirage's server couldn't be asked about it.
        var postedID: String? { app?.id ?? draft?.postedID }
        var note: String? {
            if app?.underReview == true { return "Being reviewed" }
            return postedID == nil ? "Not shared yet" : nil
        }
    }

    private var mine: [Mine] {
        let here = drafts.all.map { draft in Mine(draft: draft, app: posted.first { $0.id == draft.postedID }) }
        return here + posted.filter { app in !drafts.all.contains { $0.postedID == app.id } }.map { Mine(app: $0) }
    }

    private var visibleLiked: [PostedApp] {
        history.liked.compactMap { id in liked.first { $0.id == id } }.filter { !$0.isHidden(by: blocks, history) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                composer
                if let problem {
                    Label(problem, systemImage: "wifi.slash").font(.subheadline).foregroundStyle(Theme.quiet)
                }
                if !mine.isEmpty {
                    section("Your games") {
                        ForEach(mine) { item in
                            GameTile(details: item.details, picture: item.draft?.id.uuidString ?? item.id, note: item.note) { place in
                                onOpen(place)
                                if let draft = item.draft { studio.open(draft) } else if let app = item.app { studio.open(app, isOwn: true) }
                            }
                            .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { deleting = item } }
                        }
                    }
                }
                if !visibleLiked.isEmpty {
                    section("Games you like") {
                        ForEach(visibleLiked) { app in
                            GameTile(details: app.details, picture: app.id, note: "by \(app.creatorName)") { place in
                                onOpen(place)
                                studio.open(app, isOwn: app.creatorId == session.account?.id)
                            }
                            .contextMenu {
                                Button("Unlike", systemImage: "heart.slash") { withAnimation { history.setLike(app.id, false) } }
                            }
                        }
                    }
                }
                if mine.isEmpty, visibleLiked.isEmpty { empty }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 12) { header }
        .task(id: session.status) { await load() }
        .alert("Delete \(deleting?.details.name ?? "")?", isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button("Delete", role: .destructive) {
                if item.postedID == nil { Task { await delete(item) } } else { studio.whenSignedIn { Task { await delete(item) } } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(item.postedID == nil ? "It’s only on this iPhone." : "Nobody will be able to play it anymore.")
        }
    }

    private var header: some View {
        HStack {
            CircleButton("Back to the feed", symbol: "chevron.down") { studio.close() }
            Spacer()
            AccountMenu()
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private func make() {
        isWriting = false
        Feel.pop()
        onOpen(UnitPoint(x: 0.85, y: 0.3))
        studio.make()
    }

    private var composer: some View {
        @Bindable var studio = studio
        let isReady = studio.idea.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3
        return VStack(alignment: .leading, spacing: 14) {
            Text("What should\nwe play?")
                .font(.wide(.largeTitle))
                .accessibilityLabel("What should we play?")
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 4) {
                TextField("Your idea", text: $studio.idea, prompt: Text("Describe a game").foregroundStyle(Theme.quiet), axis: .vertical)
                    .font(.title3.weight(.medium))
                    .lineLimit(2...6)
                    .focused($isWriting)
                    .submitLabel(.send)
                    .onSubmit { if isReady { make() } }
                    .accessibilityIdentifier("description")
                    .padding(.horizontal, 18)
                    .padding(.top, 18)
                HStack {
                    Button {
                        Feel.tap()
                        withAnimation(.snappy) { studio.idea = Ideas.surprise(not: studio.idea) }
                    } label: {
                        Label("Surprise me", systemImage: "dice.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.sky)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 48)
                            .contentShape(.rect)
                    }
                    Spacer()
                    Button(action: make) { SendMark(isReady: isReady) }
                        .disabled(!isReady)
                        .accessibilityLabel("Make it")
                }
                .buttonStyle(Springy())
                .padding(8)
            }
            .background(Theme.panel.opacity(0.92), in: .rect(cornerRadius: 28))
            .overlay {
                RoundedRectangle(cornerRadius: 28)
                    .strokeBorder(isWriting || isReady ? AnyShapeStyle(Theme.ring) : AnyShapeStyle(Theme.edge), lineWidth: isWriting || isReady ? 2 : 1)
            }
            .shadow(color: Color.accentColor.opacity(isWriting || isReady ? 0.45 : 0.15), radius: 26)
            .animation(.easeOut(duration: 0.25), value: isWriting)
            .animation(.easeOut(duration: 0.25), value: isReady)
            .onTapGesture { isWriting = true }
        }
    }

    private var empty: some View {
        HStack(spacing: 14) {
            Image(systemName: "heart.fill").font(.title2).foregroundStyle(Theme.heart)
            Text("Games you make or like will be here.").foregroundStyle(Theme.quiet)
        }
        .accessibilityElement(children: .combine)
    }

    private func section(_ title: String, @ViewBuilder _ tiles: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.wide(.title3)).accessibilityAddTraits(.isHeader)
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 12
            ) { tiles() }
        }
    }

    private func load() async {
        async let likes = try? session.api.apps(history.liked)
        if session.isSignedIn {
            do {
                posted = try await session.api.mine().apps
                problem = nil
            } catch let failure as MirageAPI.Failure where failure.code == "signed-out" {
                session.expire()
            } catch where !Task.isCancelled {
                problem = error.localizedDescription
            } catch {}
        } else {
            posted = []
        }
        if let likes = await likes { liked = likes }
    }

    private func delete(_ item: Mine) async {
        do {
            if let id = item.postedID {
                do {
                    try await session.api.delete(id)
                } catch let failure as MirageAPI.Failure where failure.code == "not-found" {
                    // Gone already.
                }
                posted.removeAll { $0.id == id }
                feed.remove(id)
            }
            if let draft = item.draft { drafts.delete(draft) }
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct SendMark: View {
    let isReady: Bool

    var body: some View {
        Image(systemName: "arrow.up")
            .font(.title3.bold())
            .foregroundStyle(isReady ? .white : .white.opacity(0.4))
            .frame(width: 48, height: 48)
            .background(isReady ? AnyShapeStyle(Theme.ring) : AnyShapeStyle(Theme.raised), in: .circle)
            .contentShape(.circle)
    }
}

/// A game as it looks when it opens.
private struct GameTile: View {
    let details: AppDetails
    let picture: String
    let note: String?
    let open: (UnitPoint) -> Void
    @State private var place = UnitPoint.center

    var body: some View {
        Button {
            Feel.tap()
            open(place)
        } label: {
            Color.clear
                .aspectRatio(0.72, contentMode: .fit)
                .overlay {
                    if let image = Thumbnail.image(picture) {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Poster(details: details)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(details.name).font(.wide(.subheadline)).lineLimit(2)
                        if let note { Text(note).font(.caption.weight(.medium)).lineLimit(1).opacity(0.8) }
                    }
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.white)
                    .padding(14)
                    .padding(.top, 56)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.clear, Theme.ink.opacity(0.82), Theme.ink.opacity(0.96)], startPoint: .top, endPoint: .bottom))
                }
                .clipShape(.rect(cornerRadius: 24))
                .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(Theme.edge) }
                .contentShape(.rect(cornerRadius: 24))
        }
        .buttonStyle(PressableTile())
        .onGeometryChange(for: UnitPoint.self) { space in
            let frame = space.frame(in: .global)
            let screen = UIScreen.main.bounds
            return UnitPoint(x: frame.midX / screen.width, y: frame.midY / screen.height)
        } action: { place = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([details.name, note].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open(place) }
    }
}

struct PressableTile: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.4), value: configuration.isPressed)
    }
}

struct CircleButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    init(_ title: String, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) { CircleMark(symbol: symbol) }
            .buttonStyle(Springy())
            .accessibilityLabel(title)
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }
}

private struct CircleMark: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.headline)
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(Theme.raised.opacity(0.9), in: .circle)
            .overlay { Circle().strokeBorder(Theme.edge) }
            .contentShape(.circle)
    }
}

/// Everything about the account and the rules, out of the way in one menu.
private struct AccountMenu: View {
    @Environment(Session.self) private var session
    @Environment(BlockList.self) private var blocks
    @Environment(Feed.self) private var feed
    @Environment(Studio.self) private var studio
    @Environment(Drafts.self) private var drafts
    @State private var isDeleting = false
    @State private var problem: String?

    var body: some View {
        Menu {
            if session.isSignedIn {
                Section(session.account?.name ?? session.email ?? "ChatGPT") {
                    Link(destination: Config.chatGPTUsage) { Label("ChatGPT plan usage", systemImage: "gauge.with.dots.needle.33percent") }
                }
            } else {
                Button("Sign in with ChatGPT", systemImage: "person.crop.circle") { studio.pending = {} }
            }
            Section {
                Link(destination: Config.allGames) { Label("All games", systemImage: "square.grid.2x2") }
                Link(destination: Config.support) { Label("Help and contact", systemImage: "questionmark.circle") }
                Link(destination: Config.rules) { Label("Rules", systemImage: "checkmark.shield") }
                Link(destination: Config.privacy) { Label("Privacy", systemImage: "hand.raised") }
                if !blocks.creators.isEmpty {
                    Menu("Blocked creators", systemImage: "nosign") {
                        ForEach(blocks.creators) { creator in
                            Button("Unblock \(creator.name)") { blocks.unblock(creator) }
                        }
                    }
                }
            }
            if session.isSignedIn {
                Section {
                    Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right") { Task { await session.signOut() } }
                    Button("Delete account", systemImage: "trash", role: .destructive) { isDeleting = true }
                }
            }
        } label: { CircleMark(symbol: "ellipsis") }
            .accessibilityLabel("Account and help")
            .alert("Delete your account?", isPresented: $isDeleting) {
                Button("Delete", role: .destructive) {
                    Task {
                        do {
                            let posted = try await session.api.mine().apps
                            try await session.deleteAccount()
                            posted.forEach { drafts.forgetPost($0.id) }
                            await feed.reload()
                        } catch { problem = error.localizedDescription }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes every game you shared. Games on this iPhone stay. It can’t be undone.")
            }
            .alert("That didn’t work", isPresented: .constant(problem != nil)) {
                Button("OK") { problem = nil }
            } message: { Text(problem ?? "") }
    }
}

/// For someone facing an empty box.
enum Ideas {
    private static let surprises = [
        "Bounce a sleepy cat between clouds without waking it",
        "Slice flying fruit, but never the grumpy lemon",
        "Guide a paper plane through an office full of fans",
        "Pop bubble wrap that slowly fights back",
        "Herd glowing sheep into a pen before the moon sets",
        "Land a tiny rocket on moving asteroids",
        "Sort falling sushi onto the right plates",
        "Skip a stone across a lake as far as it will go",
        "Dig up dinosaur bones without breaking them",
        "Keep a disco ball spinning by tapping on the beat",
        "Untangle glowing strings until none of them cross",
        "Sneak a raccoon past garden lights to the trash cans",
        "Stack wobbly pancakes as high as they will go",
        "Fling penguins across the ice onto a target",
        "Balance a waiter’s tray as more dishes land on it",
        "Drive a taxi through neon traffic without a scratch",
    ]

    static func surprise(not current: String) -> String { surprises.filter { $0 != current }.randomElement()! }
}
