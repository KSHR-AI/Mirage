import SwiftUI

/// One game, full screen: made, played, changed, and shared from one row.
struct GameView: View {
    let workshop: Workshop
    let onPost: (PostedApp) -> Void
    @Environment(Studio.self) private var studio

    var body: some View {
        ZStack {
            Backdrop()
            switch workshop.phase {
            case .opening:
                Ring(size: 92, isBusy: true).transition(.opacity)
            case .thinking where workshop.version == nil, .writing where workshop.version == nil:
                MakingView(workshop: workshop).transition(.opacity)
            case .unavailable(let problem):
                Notice(symbol: "exclamationmark.triangle.fill", title: "Can’t open this one", text: problem) {
                    Button("Back") { studio.leave() }.buttonStyle(PillButton())
                }
            case .failed(let failure):
                AIFailureView(failure: failure, retry: studio.retry, edit: back)
                    .safeAreaInset(edge: .top) {
                        HStack {
                            CircleButton("Back", symbol: "chevron.left", action: back)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                    }
            case .idle, .thinking, .writing:
                // The game stays playable while it's being changed.
                PlayView(workshop: workshop, onPost: onPost)
                    // A new game takes over the ring without a seam.
                    .transition(.asymmetric(insertion: workshop.isFresh ? .identity : .opacity, removal: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.35), value: workshop.phase)
    }

    /// The words stay, in the box they were typed in.
    private func back() {
        if workshop.version == nil { studio.leave() } else { workshop.cancel() }
    }
}

private struct PlayView: View {
    let workshop: Workshop
    let onPost: (PostedApp) -> Void
    @Environment(Studio.self) private var studio
    @Environment(History.self) private var history
    @State private var isSharing = false
    @State private var sending: Link?
    @Environment(\.scenePhase) private var scenePhase
    @State private var topInset: CGFloat = 0
    @State private var bottomInset: CGFloat = 0
    @FocusState private var isWriting: Bool
    /// What is on screen. A finished change waits for a tap, so it never cuts
    /// off a game someone is in the middle of.
    @State private var shown: Shown?
    @State private var isStopping = false
    @State private var hasRow = false

    private struct Shown {
        let code: String
        let storage: MiniAppStorage
        /// It comes out of the ring.
        let isArriving: Bool
    }
    private struct Link: Identifiable { let url: URL; var id: URL { url } }

    private var spare: CGFloat { max(0, bottomInset - 14) }
    private var isEmpty: Bool { workshop.change.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var isWaiting: Bool { !workshop.isWorking && shown.map { $0.code != workshop.version?.code } ?? false }

    var body: some View {
        if let version = workshop.version {
            let shown = shown ?? latest(isArriving: workshop.isFresh)
            let picture = workshop.draft?.id.uuidString ?? workshop.source?.id ?? ""
            MiniAppView(
                code: shown.code, storage: shown.storage, topInset: topInset, thumbnail: picture,
                isPaused: isWriting || isSharing || sending != nil || studio.pending != nil || scenePhase == .background,
                isNew: shown.isArriving, ring: workshop.ring, below: 62 + spare
            ) {
                self.shown = Shown(code: shown.code, storage: shown.storage, isArriving: false)
                // Keeps its scores when the feed passes it by.
                if let source = workshop.source { history.use(source.id) }
                guard workshop.isFresh else { return }
                workshop.isFresh = false
                celebrate("\(version.details.name) is ready to play")
            }
            .onChange(of: isWaiting) {
                guard isWaiting else { return }
                workshop.isFresh = false
                celebrate("The new version is ready")
            }
            .alert("Stop this change?", isPresented: $isStopping) {
                Button("Stop", role: .destructive) { workshop.cancel() }
                Button("Keep going", role: .cancel) {}
            } message: { Text("The game stays as it was.") }
            .overlay {
                // A tap on the game puts the keyboard away.
                Color.black.opacity(isWriting ? 0.5 : 0).ignoresSafeArea()
                    .allowsHitTesting(isWriting)
                    .onTapGesture { isWriting = false }
            }
            .padding(.bottom, 62 + spare)
            .ignoresSafeArea()
            .overlay(alignment: .bottom) { row.opacity(hasRow ? 1 : 0) }
            .statusBarHidden()
            .onAppear {
                withAnimation(.easeOut(duration: 0.4)) { hasRow = true }
                // The keyboard and a hidden clock change what SwiftUI reports.
                let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
                topInset = window?.safeAreaInsets.top ?? 0
                bottomInset = window?.safeAreaInsets.bottom ?? 0
            }
            .sheet(item: $sending) {
                ShareSheet(link: $0.url, title: version.details.name, picture: Thumbnail.image(picture)).presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $isSharing) { SharePanel(workshop: workshop, onPost: onPost) }
        }
    }

    private func latest(isArriving: Bool) -> Shown {
        let storage: MiniAppStorage = if let source = workshop.source { .posted(source.id) } else { .draft(workshop.draft?.id ?? UUID()) }
        return Shown(code: workshop.version?.code ?? "", storage: storage, isArriving: isArriving)
    }

    private func celebrate(_ words: String) {
        Feel.success()
        Feel.play(.ready)
        AccessibilityNotification.Announcement(words).post()
    }

    private func go(_ change: (inout Draft) -> Void) {
        Feel.snap()
        workshop.update(change)
        shown = latest(isArriving: true)
    }

    private var row: some View {
        ZStack {
            if workshop.isWorking {
                progress.transition(.opacity)
            } else if isWaiting {
                Button("Play the new version") {
                    Feel.pop()
                    shown = latest(isArriving: true)
                }
                .buttonStyle(PillButton())
                .padding(.horizontal, 10)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            } else {
                tools.transition(.opacity)
            }
        }
        .frame(minHeight: 46)
        .padding(.vertical, 8)
        // Like the feed's row, it reaches a little into the home indicator's area.
        .offset(y: isWriting ? 0 : bottomInset - spare)
        .background { Theme.ink.offset(y: isWriting ? 0 : bottomInset - spare).ignoresSafeArea() }
        .animation(.snappy(duration: 0.25), value: isWriting)
        .animation(.snappy(duration: 0.35), value: workshop.isWorking)
        .animation(.snappy(duration: 0.35), value: isWaiting)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// ChatGPT is on it, and the game above carries on.
    private var progress: some View {
        HStack(spacing: 4) {
            icon("chevron.left", "Back to the feed") { studio.close() }
            Ring(size: 30, isBusy: true)
            VStack(alignment: .leading, spacing: 5) {
                Text(workshop.step.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    .contentTransition(.opacity)
                Capsule().fill(.white.opacity(0.15)).frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { space in
                            Capsule().fill(Theme.ring).frame(width: space.size.width * Double(workshop.step.rawValue + 1) / 7)
                        }
                    }
            }
            .padding(.leading, 8)
            .animation(.easeOut, value: workshop.step)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Changing it. \(workshop.step.title). Step \(workshop.step.rawValue + 1) of 7")
            icon("xmark", "Stop") { isStopping = true }
        }
        .padding(.horizontal, 2)
    }

    private func icon(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.headline).frame(width: 44, height: 46).contentShape(.rect)
        }
        .buttonStyle(Springy())
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }

    private func change() {
        isWriting = false
        Feel.pop()
        studio.change()
    }

    private var tools: some View {
        @Bindable var workshop = workshop
        return HStack(alignment: .bottom, spacing: 4) {
            if !isWriting {
                icon("chevron.left", "Back") { studio.leave() }
            }
            HStack(alignment: .bottom, spacing: 0) {
                TextField("What to change", text: $workshop.change, prompt: Text("Change anything").foregroundStyle(Theme.quiet), axis: .vertical)
                    .lineLimit(1...4)
                    .focused($isWriting)
                    .submitLabel(.send)
                    .onSubmit { if !isEmpty { change() } }
                    .padding(.leading, 18)
                    .padding(.vertical, 12)
                    .accessibilityIdentifier("change")
                if isWriting || !isEmpty {
                    Button(action: change) { SendMark(isReady: !isEmpty).scaleEffect(0.8) }
                        .disabled(isEmpty)
                        .accessibilityLabel("Make the change")
                } else {
                    if workshop.draft?.canUndo == true { icon("arrow.uturn.backward", "Undo the last change") { go { $0.undo() } } }
                    if workshop.draft?.canRedo == true { icon("arrow.uturn.forward", "Redo the change") { go { $0.redo() } } }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Theme.raised, in: .rect(cornerRadius: 24))
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(Theme.edge) }
            if !isWriting, isEmpty { share.padding(.leading, 4) }
        }
        .buttonStyle(Springy())
        .padding(.leading, isWriting ? 10 : 2)
        .padding(.trailing, 10)
    }

    @ViewBuilder private var share: some View {
        let label = Text(workshop.isShared ? "Update" : "Share").font(.headline).padding(.horizontal, 20).frame(minHeight: 46)
            .background(Theme.ring, in: .capsule).contentShape(.capsule)
        if let link = workshop.link {
            Button { sending = Link(url: link) } label: { label }
        } else {
            Button {
                Feel.tap()
                isSharing = true
            } label: { label }
        }
    }
}

/// The one step between a game and everyone else.
private struct SharePanel: View {
    let workshop: Workshop
    let onPost: (PostedApp) -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var creatorName = CreatorName.suggestion()
    @State private var ageRating = "4+"
    @State private var isPosting = false
    @State private var problem: String?
    @State private var height: CGFloat = 440

    private var action: String { workshop.isShared ? "Update for everyone" : "Share with everyone" }
    private var needsName: Bool { session.account?.name == nil }

    var body: some View {
        if let draft = workshop.draft {
            ScrollView {
                VStack(spacing: 18) {
                    picture(draft)
                    Text(draft.version.details.name).font(.wide(.title2))
                    if needsName { name }
                    if let problem { Text(problem).font(.subheadline).foregroundStyle(Theme.problem) }
                    Button { Task { await post(draft) } } label: {
                        if isPosting { Ring(size: 28, isBusy: true) } else { Text(action) }
                    }
                    .buttonStyle(PillButton(look: isPosting ? .quiet : .ring))
                    .disabled(isPosting || needsName && !CreatorName.isValid(creatorName))
                    .accessibilityLabel(action)
                    VStack(spacing: 2) {
                        Text(workshop.isShared ? "Everyone gets this version from now on." : "Anyone can play it and make their own version. By sharing you agree to the [rules](\(Config.rules)).")
                        HStack(spacing: 0) {
                            Text("OK for ages")
                            Picker("Suitable for ages", selection: $ageRating) {
                                ForEach(AppDetails.ageRatings, id: \.self) { Text($0) }
                            }
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(Theme.quiet)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.top, 34)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .interactiveDismissDisabled(isPosting)
            .presentationDetents([.height(height)])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(34)
            .presentationBackground { Backdrop() }
            .onAppear { ageRating = draft.version.details.ageRating }
        }
    }

    private func picture(_ draft: Draft) -> some View {
        Group {
            if let image = Thumbnail.image(draft.id.uuidString) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Poster(details: draft.version.details)
            }
        }
        .frame(width: 112, height: 156)
        .clipShape(.rect(cornerRadius: 24))
        .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(Theme.edge) }
        .rotationEffect(.degrees(-4))
        .shadow(color: Color.accentColor.opacity(0.6), radius: 34)
        .accessibilityHidden(true)
    }

    private var name: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                Text("by").foregroundStyle(Theme.quiet).padding(.leading, 18)
                TextField("Creator name", text: $creatorName)
                    .fontWeight(.semibold)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.leading, 6)
                Button {
                    Feel.tap()
                    creatorName = CreatorName.suggestion()
                } label: { Image(systemName: "dice.fill").foregroundStyle(Theme.sky).frame(width: 52, height: 50).contentShape(.rect) }
                    .buttonStyle(Springy())
                    .accessibilityLabel("Suggest another name")
            }
            .frame(minHeight: 50)
            .background(Theme.raised, in: .capsule)
            .overlay { Capsule().strokeBorder(Theme.edge) }
            Text(CreatorName.isValid(creatorName) ? "Your name on Mirage. It can’t be changed later." : "Use 3 to 20 letters, numbers, or underscores.")
                .font(.footnote)
                .foregroundStyle(CreatorName.isValid(creatorName) ? AnyShapeStyle(Theme.quiet) : AnyShapeStyle(Theme.problem))
        }
    }

    private func post(_ draft: Draft) async {
        isPosting = true
        problem = nil
        defer { isPosting = false }
        do {
            if needsName { try await session.setName(creatorName) }
            var version = draft.version
            version.details.ageRating = ageRating
            let app = try await session.api.post(version, replacing: draft.postedID, remixOf: draft.remixOf?.id)
            workshop.update {
                $0.version = version
                $0.postedID = app.id
                $0.isChanged = false
            }
            if let picture = Thumbnail.image(draft.id.uuidString) { Thumbnail.save(picture, as: app.id) }
            if app.underReview == true {
                problem = "Saved. People reported this game, so it stays out of the feed until we’ve looked at it."
                return
            }
            dismiss()
            onPost(app)
        } catch let failure as MirageAPI.Failure where failure.code == "not-found" && draft.postedID != nil {
            // It was deleted since. The next try posts it as a new game.
            workshop.update { $0.postedID = nil }
            problem = "The shared copy was deleted. Share again to put it back."
        } catch let failure as MirageAPI.Failure where failure.code == "signed-out" {
            session.expire()
            problem = "You’ve been signed out. Your game is saved. Go back and sign in from the menu."
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Names people post under. A suggestion says nothing about who someone is.
enum CreatorName {
    private static let first = ["neon", "sleepy", "cosmic", "turbo", "tiny", "lucky", "fuzzy", "velvet", "pixel", "salty", "mellow", "electric"]
    private static let second = ["otter", "comet", "waffle", "gecko", "noodle", "badger", "pickle", "moth", "yeti", "tugboat", "panda", "cactus"]

    static func suggestion() -> String {
        "\(first.randomElement()!)\(second.randomElement()!)\(Int.random(in: 10...99))"
    }

    static func isValid(_ name: String) -> Bool { name.wholeMatch(of: /[A-Za-z0-9_]{3,20}/) != nil }
}
