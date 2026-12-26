import SwiftUI

/// Where an app gets made, tried, changed, and posted.
struct WorkshopView: View {
    let workshop: Workshop
    @Environment(\.dismiss) private var dismiss
    @State private var change = ""
    @State private var isPosting = false
    @State private var isLeaving = false
    @FocusState private var isWriting: Bool

    var body: some View {
        VStack(spacing: 0) {
            RunnerBar(
                details: workshop.draft?.version.details,
                caption: workshop.draft?.postedID == nil ? "Draft" : "Posted",
                close: { if workshop.isWorking { isLeaving = true } else { dismiss() } }
            ) {
                if workshop.draft != nil {
                    Button(workshop.draft?.postedID == nil ? "Post" : "Update") { isPosting = true }
                        .font(.subheadline.bold())
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .tint(.accentColor)
                        .disabled(workshop.isWorking)
                        .padding(.trailing, 8)
                }
            }
            content
        }
        .sheet(isPresented: $isPosting) { PostView(workshop: workshop) }
        .alert("Stop making this?", isPresented: $isLeaving) {
            Button("Stop", role: .destructive) {
                workshop.cancel()
                dismiss()
            }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text("What’s been written so far will be lost.")
        }
    }

    @ViewBuilder private var content: some View {
        switch workshop.phase {
        case .thinking, .writing:
            ProgressPane(workshop: workshop)
        case .failed(let failure):
            AIFailureView(
                failure: failure,
                retry: { workshop.retry() },
                edit: { if workshop.draft == nil { dismiss() } else { workshop.cancel() } }
            )
            if workshop.draft != nil {
                Button("Back to the app") { workshop.cancel() }.frame(minHeight: 44).padding(.bottom, 12)
            }
        case .idle:
            if let draft = workshop.draft {
                MiniAppView(code: draft.version.code, storage: .draft(draft.id))
                    .id(draft.version.code)
                changeBar
            }
        }
    }

    private var changeBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask for a change", text: $change, axis: .vertical)
                .lineLimit(1...4)
                .focused($isWriting)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 22))
                .accessibilityIdentifier("change")
            Button("Send", systemImage: "arrow.up") {
                isWriting = false
                workshop.change(change)
                change = ""
            }
            .labelStyle(.iconOnly)
            .font(.headline)
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(isEmpty ? Color(.systemGray3) : .accentColor, in: .circle)
            .disabled(isEmpty)
        }
        .padding(12)
        .background(Color(.systemBackground))
        .overlay(alignment: .top) { Divider() }
    }

    private var isEmpty: Bool { change.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

private struct ProgressPane: View {
    let workshop: Workshop

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(title).font(.title2.bold()).contentTransition(.numericText())
                }
                Text(workshop.request).foregroundStyle(.secondary).lineLimit(3)
            }
            Text(workshop.latestCode)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .mask(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .center))
                .clipped()
                .accessibilityHidden(true)
            Text("This can take a few minutes. Keep Mirage open.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var title: String {
        switch workshop.phase {
        case .writing(let lines) where lines > 1: "Writing it, \(lines) lines"
        case .writing: "Writing it"
        default: "Planning your app"
        }
    }
}
