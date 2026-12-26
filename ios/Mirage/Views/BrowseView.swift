import SwiftUI

/// The index of every posted app.
struct BrowseView: View {
    let create: () -> Void
    @Environment(Catalog.self) private var catalog
    @Environment(BlockList.self) private var blocks
    @Environment(History.self) private var history
    @State private var opened: PostedApp?

    private var visible: [PostedApp] {
        catalog.apps.filter { !blocks.contains($0.creatorId) && !history.hasReported($0.id) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if !visible.isEmpty {
                    list
                } else if catalog.hasLoaded {
                    ContentUnavailableView {
                        Label("No apps yet", systemImage: "square.grid.2x2")
                    } description: {
                        Text("Make something and be the first to post.")
                    } actions: {
                        Button("Make an app", action: create).buttonStyle(.borderedProminent)
                    }
                } else if let problem = catalog.problem {
                    ContentUnavailableView {
                        Label("Can’t load apps", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(problem)
                    } actions: {
                        Button("Try again") { Task { await catalog.reload() } }.buttonStyle(.borderedProminent)
                    }
                } else {
                    placeholder
                }
            }
            .navigationTitle("Browse")
            .navigationDestination(for: PostedApp.self) { AppDetailView(app: $0) }
            .refreshable { await catalog.reload() }
        }
        .task { await catalog.reload() }
        .fullScreenCover(item: $opened) { RunnerView(id: $0.id) }
    }

    private var list: some View {
        List(visible) { app in
            NavigationLink(value: app) {
                AppRow(details: app.details, caption: "By \(app.creatorName)") {
                    Button("Open") { opened = app }
                        .font(.subheadline.bold())
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .accessibilityLabel("Open \(app.name)")
                }
            }
            .navigationLinkIndicatorVisibility(.hidden)
            .task { await catalog.loadMore(after: app) }
        }
        .listStyle(.plain)
    }

    private var placeholder: some View {
        List(0..<6, id: \.self) { _ in
            AppRow(details: AppDetails(name: "Loading name", tagline: "A line about this app"), caption: "By someone") {
                EmptyView()
            }
        }
        .listStyle(.plain)
        .redacted(reason: .placeholder)
        .allowsHitTesting(false)
        .accessibilityLabel("Loading apps")
    }
}

struct AppDetailView: View {
    let app: PostedApp
    @State private var isOpen = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            VStack(spacing: 8) {
                AppIconView(details: app.details, size: 112)
                Text(app.name).font(.title.bold()).padding(.top, 8)
                Text(app.tagline).foregroundStyle(.secondary)
                Button("Open") { isOpen = true }.buttonStyle(WideButton()).padding(.top, 16)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            Section {
                LabeledContent("Made by", value: app.creatorName)
                LabeledContent("Ages", value: app.ageRating)
                LabeledContent("Updated", value: Date(timeIntervalSince1970: app.updatedAt / 1000).formatted(date: .abbreviated, time: .omitted))
            } footer: {
                Text("Made with AI by a Mirage user. It can’t reach the internet or anything else on your iPhone.")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: app.link)
                AppMenu(app: app, onGone: { dismiss() })
            }
        }
        .fullScreenCover(isPresented: $isOpen) { RunnerView(id: app.id) }
    }
}

/// Report, block, or delete.
struct AppMenu: View {
    let app: PostedApp
    /// Tells the player to pause while a question or form is up.
    var onAsking: (Bool) -> Void = { _ in }
    let onGone: () -> Void
    @Environment(Session.self) private var session
    @Environment(BlockList.self) private var blocks
    @Environment(Feed.self) private var feed
    @Environment(Catalog.self) private var catalog
    @State private var isReporting = false
    @State private var isBlocking = false
    @State private var isDeleting = false
    @State private var problem: String?

    var body: some View {
        Menu("More", systemImage: "ellipsis") {
            if app.creatorId == session.account?.id {
                Button("Delete", systemImage: "trash", role: .destructive) { isDeleting = true }
            } else {
                Button("Report", systemImage: "flag") { isReporting = true }
                Button("Block \(app.creatorName)", systemImage: "hand.raised", role: .destructive) { isBlocking = true }
            }
        }
        .onChange(of: isReporting || isBlocking || isDeleting || problem != nil) { onAsking($1) }
        .sheet(isPresented: $isReporting, onDismiss: feed.applyFilters) { ReportView(app: app) }
        .alert("Block \(app.creatorName)?", isPresented: $isBlocking) {
            Button("Block", role: .destructive) {
                blocks.block(app)
                feed.applyFilters()
                onGone()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You won’t see anything they post. You can undo this in You, under Settings.")
        }
        .alert("Delete \(app.name)?", isPresented: $isDeleting) {
            Button("Delete", role: .destructive) { Task { await delete() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Nobody will be able to open it anymore.")
        }
        .alert("Couldn’t delete it", isPresented: .constant(problem != nil)) {
            Button("OK") { problem = nil }
        } message: {
            Text(problem ?? "")
        }
    }

    private func delete() async {
        do {
            try await session.api.delete(app.id)
            feed.remove(app.id)
            catalog.remove(app.id)
            onGone()
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct ReportView: View {
    let app: PostedApp
    @Environment(Session.self) private var session
    @Environment(History.self) private var history
    @Environment(\.dismiss) private var dismiss
    @State private var reason: String?
    @State private var note = ""
    @State private var isSending = false
    @State private var isSent = false
    @State private var problem: String?

    private static let reasons = [
        ("sexual", "Sexual content"), ("violent", "Violence or danger"), ("hateful", "Hate or harassment"),
        ("scam", "Scam or fake sign-in"), ("privacy", "Shares private information"),
        ("copyright", "Copies someone’s work"), ("broken", "Doesn’t work"), ("other", "Something else"),
    ]

    var body: some View {
        NavigationStack {
            Group {
                if isSent {
                    ContentUnavailableView(
                        "Thanks for reporting", systemImage: "checkmark.circle",
                        description: Text("We’ll review \(app.name). It won’t come up for you again.")
                    )
                } else {
                    form
                }
            }
            .navigationTitle("Report \(app.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isSent {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                } else {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send") { Task { await send() } }.disabled(reason == nil || isSending)
                    }
                }
            }
        }
    }

    private var form: some View {
        Form {
            Section("What’s wrong?") {
                ForEach(Self.reasons, id: \.0) { value, label in
                    Button { reason = value } label: {
                        HStack {
                            Text(label).foregroundStyle(Color.primary)
                            Spacer()
                            if reason == value { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                    .accessibilityAddTraits(reason == value ? .isSelected : [])
                }
            }
            Section {
                TextField("Anything we should know (optional)", text: $note, axis: .vertical).lineLimit(3...)
            } footer: {
                if let problem { Text(problem).foregroundStyle(.red) }
            }
        }
    }

    private func send() async {
        guard let reason else { return }
        isSending = true
        defer { isSending = false }
        do {
            try await session.api.report(app.id, reason: reason, note: note)
            history.report(app.id)
            isSent = true
        } catch {
            problem = error.localizedDescription
        }
    }
}
