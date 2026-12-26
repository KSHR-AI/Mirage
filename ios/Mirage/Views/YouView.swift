import SwiftUI

struct YouView: View {
    let create: () -> Void
    @Environment(Session.self) private var session
    @Environment(Drafts.self) private var drafts
    @State private var posted: [PostedApp] = []
    @State private var problem: String?
    @State private var workshop: Workshop?

    var body: some View {
        NavigationStack {
            List {
                if session.isSignedIn {
                    if let problem {
                        Section { Label(problem, systemImage: "wifi.exclamationmark").foregroundStyle(.secondary) }
                    }
                    if !posted.isEmpty { postedSection }
                }
                if !drafts.all.isEmpty { draftsSection }
            }
            .overlay { if posted.isEmpty, drafts.all.isEmpty, problem == nil { empty } }
            .navigationTitle(session.account?.name ?? "You")
            .navigationDestination(for: PostedApp.self) { AppDetailView(app: $0) }
            .toolbar {
                NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") }
            }
            .refreshable { await load() }
            .task(id: session.status) { await load() }
            .onAppear { Task { await load() } }
        }
        .fullScreenCover(item: $workshop, onDismiss: { Task { await load() } }) { WorkshopView(workshop: $0) }
    }

    private var postedSection: some View {
        Section("Posted") {
            ForEach(posted) { app in
                NavigationLink(value: app) {
                    AppRow(
                        details: app.details,
                        caption: app.underReview == true ? "Hidden while we review reports" : "Live"
                    ) { EmptyView() }
                }
            }
        }
    }

    private var draftsSection: some View {
        Section("On this iPhone") {
            ForEach(drafts.all) { draft in
                Button {
                    workshop = Workshop(session: session, drafts: drafts, draft: draft)
                } label: {
                    AppRow(
                        details: draft.version.details,
                        caption: draft.postedID == nil ? "Draft" : "Posted"
                    ) { EmptyView() }
                }
                .foregroundStyle(Color.primary)
            }
            .onDelete { $0.map { drafts.all[$0] }.forEach(drafts.delete) }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("Nothing made yet", systemImage: "hammer")
        } description: {
            Text("Apps you make show up here.")
        } actions: {
            Button("Make an app", action: create).buttonStyle(.borderedProminent)
        }
    }

    private func load() async {
        guard session.isSignedIn else {
            posted = []
            return
        }
        do {
            posted = try await session.api.mine().apps
            problem = nil
        } catch let failure as MirageAPI.Failure where failure.code == "signed-out" {
            session.expire()
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct SettingsView: View {
    @Environment(Session.self) private var session
    @Environment(BlockList.self) private var blocks
    @Environment(Feed.self) private var feed
    @State private var isDeleting = false
    @State private var problem: String?

    var body: some View {
        List {
            if session.isSignedIn {
                Section {
                    LabeledContent("ChatGPT", value: session.email ?? "Signed in")
                    LabeledContent("ChatGPT plan", value: session.sharesPlan ? "In use" : "Not shared")
                    Link("Manage usage", destination: Config.chatGPTUsage)
                }
            }
            if !blocks.creators.isEmpty {
                Section("Blocked creators") {
                    ForEach(blocks.creators) { creator in
                        LabeledContent(creator.name) {
                            Button("Unblock") { blocks.unblock(creator) }
                        }
                    }
                }
            }
            Section {
                Link("Help and contact", destination: Config.support)
                Link("Rules", destination: Config.rules)
                Link("Privacy", destination: Config.privacy)
            }
            if session.isSignedIn {
                Section {
                    Button("Sign out") { Task { await session.signOut() } }
                    Button("Delete account", role: .destructive) { isDeleting = true }
                } footer: {
                    if let problem { Text(problem).foregroundStyle(.red) }
                }
            }
        }
        .navigationTitle("Settings")
        .alert("Delete your account?", isPresented: $isDeleting) {
            Button("Delete", role: .destructive) {
                Task {
                    do {
                        try await session.deleteAccount()
                        await feed.reload()
                    } catch { problem = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes every app you posted. Drafts on this iPhone stay. It can’t be undone.")
        }
    }
}
