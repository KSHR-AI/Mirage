import SwiftUI

/// Report, block, or delete.
struct AppMenu<Icon: View>: View {
    let app: PostedApp
    /// Tells the player to pause while a question or form is up.
    var onAsking: (Bool) -> Void = { _ in }
    @ViewBuilder let icon: Icon
    @Environment(Session.self) private var session
    @Environment(BlockList.self) private var blocks
    @Environment(Feed.self) private var feed
    @Environment(Studio.self) private var studio
    @Environment(Drafts.self) private var drafts
    @State private var isReporting = false
    @State private var isBlocking = false
    @State private var isDeleting = false
    @State private var problem: String?

    var body: some View {
        Menu {
            if app.creatorId != session.account?.id {
                Button("Make your own version", systemImage: "wand.and.stars") { studio.open(app, isOwn: false) }
            }
            if let original = app.remixOf?.original {
                Button("Play \(original.name)", systemImage: "play") { Task { await play(original.id) } }
            }
            if app.creatorId == session.account?.id {
                Button("Delete", systemImage: "trash", role: .destructive) { isDeleting = true }
            } else {
                Button("Report", systemImage: "flag") { isReporting = true }
                Button("Block \(app.creatorName)", systemImage: "hand.raised", role: .destructive) { isBlocking = true }
            }
        } label: { icon }
        .onChange(of: isReporting || isBlocking || isDeleting || problem != nil) { onAsking($1) }
        .sheet(isPresented: $isReporting, onDismiss: feed.applyFilters) { ReportView(app: app) }
        .alert("Block \(app.creatorName)?", isPresented: $isBlocking) {
            Button("Block", role: .destructive) {
                blocks.block(app)
                feed.applyFilters()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You won’t see anything they post. You can undo this in You.")
        }
        .alert("Delete \(app.name)?", isPresented: $isDeleting) {
            Button("Delete", role: .destructive) { Task { await delete() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Nobody will be able to play it anymore.")
        }
        .alert("That didn’t work", isPresented: .constant(problem != nil)) {
            Button("OK") { problem = nil }
        } message: {
            Text(problem ?? "")
        }
    }

    private func play(_ id: String) async {
        do { feed.show(try await session.api.open(id).0) } catch { problem = error.localizedDescription }
    }

    private func delete() async {
        do {
            try await session.api.delete(app.id)
            drafts.forgetPost(app.id)
            feed.remove(app.id)
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// One tap on what's wrong sends it.
private struct ReportView: View {
    let app: PostedApp
    @Environment(Session.self) private var session
    @Environment(History.self) private var history
    @Environment(\.dismiss) private var dismiss
    @State private var sending: String?
    @State private var isSent = false
    @State private var problem: String?
    @State private var height: CGFloat = 560

    private static let reasons = [
        ("sexual", "Sexual content"), ("violent", "Violence or danger"), ("hateful", "Hate or harassment"),
        ("scam", "Scam or fake sign-in"), ("privacy", "Shares private information"),
        ("copyright", "Copies someone’s work"), ("broken", "Doesn’t work"), ("other", "Something else"),
    ]

    var body: some View {
        Group {
            if isSent {
                Notice(symbol: "checkmark.circle.fill", title: "Thanks for telling us", text: "We’ll review \(app.name). You won’t see it again.") {
                    Button("Back to playing") { dismiss() }.buttonStyle(PillButton())
                }
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            } else {
                ScrollView {
                    list.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .animation(.snappy, value: isSent)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground { Backdrop() }
    }

    private var list: some View {
        VStack(spacing: 8) {
            Text("What’s wrong with \(app.name)?")
                .font(.wide(.title3)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 8)
            if let problem { Text(problem).font(.subheadline).foregroundStyle(Theme.problem).padding(.bottom, 4) }
            ForEach(Self.reasons, id: \.0) { value, label in
                Button { Task { await send(value) } } label: {
                    HStack {
                        Text(label).font(.body.weight(.semibold)).multilineTextAlignment(.leading)
                        Spacer()
                        if sending == value { Ring(size: 24, isBusy: true) }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .frame(minHeight: 50)
                    .background(Theme.raised, in: .rect(cornerRadius: 25))
                    .contentShape(.rect(cornerRadius: 25))
                }
                .buttonStyle(PressableTile())
            }
            .disabled(sending != nil)
        }
        .padding(.horizontal, 20)
        .padding(.top, 34)
        .padding(.bottom, 12)
    }

    private func send(_ reason: String) async {
        Feel.tap()
        sending = reason
        problem = nil
        defer { sending = nil }
        do {
            try await session.api.report(app.id, reason: reason)
            history.report(app.id)
            Feel.success()
            isSent = true
        } catch {
            problem = error.localizedDescription
        }
    }
}
