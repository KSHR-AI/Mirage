import SwiftUI

/// The bar above a running mini app. It belongs to Mirage and is always
/// there, so an app can't trap anyone or pass itself off as Mirage.
struct RunnerBar<Trailing: View>: View {
    let details: AppDetails?
    let caption: String?
    let close: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Button("Close", systemImage: "xmark", action: close)
                .labelStyle(.iconOnly)
                .font(.headline)
                .frame(width: 44, height: 44)
            if let details {
                AppIconView(details: details, size: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text(details.name).font(.subheadline.bold()).lineLimit(1)
                    if let caption { Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        .tint(.primary)
        .padding(.horizontal, 8)
        .frame(minHeight: 52)
        .background(Color(.systemBackground))
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Opens someone's posted app full screen.
struct RunnerView: View {
    let id: String
    @Environment(\.dismiss) private var dismiss
    @Environment(BlockList.self) private var blocks
    @Environment(History.self) private var history
    @State private var app: PostedApp?
    @State private var code: String?
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 0) {
            RunnerBar(details: app?.details, caption: app.map { "By \($0.creatorName)" }, close: { dismiss() }) {
                if let app {
                    AppMenu(app: app, onGone: { dismiss() })
                        .labelStyle(.iconOnly)
                        .font(.headline)
                        .frame(width: 44, height: 44)
                }
            }
            if let app, blocks.contains(app.creatorId) {
                ContentUnavailableView(
                    "You blocked this creator", systemImage: "hand.raised",
                    description: Text("Unblock \(app.creatorName) in You, under Settings, to open it.")
                )
            } else if let code {
                MiniAppView(code: code, storage: .posted(id))
            } else if let problem {
                ContentUnavailableView {
                    Label("Can’t open this app", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(problem)
                } actions: {
                    Button("Try again") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
            } else {
                ProgressView("Opening").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await load() }
    }

    private func load() async {
        problem = nil
        do {
            (app, code) = try await MirageAPI().open(id)
            history.use(id)
        } catch {
            problem = error.localizedDescription
        }
    }
}
