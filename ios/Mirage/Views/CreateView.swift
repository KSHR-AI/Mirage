import SwiftUI

struct CreateView: View {
    @Environment(Session.self) private var session
    @Environment(Drafts.self) private var drafts
    @State private var description = ""
    @State private var workshop: Workshop?
    @FocusState private var isWriting: Bool

    private static let ideas = [
        "A tip splitter that remembers how my friends like to pay",
        "A one-minute breathing guide for stressful moments",
        "A game where I catch falling stars in a basket",
    ]

    var body: some View {
        Group {
            if session.isSignedIn { composer } else { SignInView() }
        }
        .fullScreenCover(item: $workshop) { workshop in
            WorkshopView(workshop: workshop)
                .onDisappear { if workshop.draft != nil { description = "" } }
        }
    }

    private var composer: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("What do you want to make?").font(.largeTitle.bold())
                TextField("A timer for my sourdough steps", text: $description, axis: .vertical)
                    .lineLimit(5...10)
                    .focused($isWriting)
                    .padding(16)
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
                    .accessibilityIdentifier("description")
                if description.isEmpty { ideas }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .bottom) { footer }
        .task { try? await session.loadModels() }
    }

    private var ideas: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Or start with an idea").font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 4)
            ForEach(Self.ideas, id: \.self) { idea in
                Button { description = idea } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(idea).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "arrow.up.left").font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 12)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                if idea != Self.ideas.last { Divider() }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image("ChatGPTMark").resizable().frame(width: 14, height: 14)
                if session.sharesPlan {
                    Text("Using ChatGPT plan")
                    Link("Manage usage", destination: Config.chatGPTUsage).foregroundStyle(.tint)
                } else {
                    Text("ChatGPT plan not shared")
                    Button("Allow") { Task { await session.signIn(askAgain: true) } }.foregroundStyle(.tint)
                }
                Spacer()
                if session.models.count > 1, let model = session.model {
                    Menu {
                        ForEach(session.models) { model in
                            Button(model.display_name) { session.choose(model) }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(model.display_name).lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                        }
                    }
                    .accessibilityLabel("Model, \(model.display_name)")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            Button("Make it") {
                isWriting = false
                let workshop = Workshop(session: session, drafts: drafts)
                workshop.make(description.trimmingCharacters(in: .whitespacesAndNewlines))
                self.workshop = workshop
            }
            .buttonStyle(WideButton())
            .disabled(description.trimmingCharacters(in: .whitespacesAndNewlines).count < 3 || !session.sharesPlan)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(.systemGroupedBackground))
    }
}
