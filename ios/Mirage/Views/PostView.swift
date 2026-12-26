import SwiftUI

/// The last look before an app goes public.
struct PostView: View {
    let workshop: Workshop
    @Environment(Session.self) private var session
    @Environment(Feed.self) private var feed
    @Environment(\.dismiss) private var dismiss
    @State private var details = AppDetails()
    @State private var creatorName = ""
    @State private var isPosting = false
    @State private var problem: String?
    @State private var posted: PostedApp?

    var body: some View {
        NavigationStack {
            Group {
                if let posted { done(posted) } else { form }
            }
            .navigationTitle(posted == nil ? "Post app" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if posted == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(isPosting) }
                    ToolbarItem(placement: .confirmationAction) {
                        if isPosting {
                            ProgressView()
                        } else {
                            Button("Post") { Task { await post() } }.disabled(!isReady)
                        }
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
        .interactiveDismissDisabled(isPosting)
        .onAppear { if let draft = workshop.draft { details = draft.version.details } }
    }

    private var isReady: Bool {
        !details.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !details.tagline.trimmingCharacters(in: .whitespaces).isEmpty
            && (session.account?.name != nil || creatorName.wholeMatch(of: /[A-Za-z0-9_]{3,20}/) != nil)
    }

    private var form: some View {
        Form {
            Section {
                NavigationLink {
                    IconPicker(details: $details)
                } label: {
                    HStack(spacing: 14) {
                        AppIconView(details: details)
                        Text("Icon")
                    }
                }
                TextField("Name", text: $details.name)
                    .onChange(of: details.name) { details.name = String(details.name.prefix(AppDetails.nameLimit)) }
                TextField("What it does", text: $details.tagline, axis: .vertical)
                    .onChange(of: details.tagline) {
                        details.tagline = String(details.tagline.prefix(AppDetails.taglineLimit))
                    }
            } footer: {
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            if session.account?.name == nil {
                Section {
                    TextField("Creator name", text: $creatorName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("People see this on everything you post. Use 3 to 20 letters, numbers, or underscores. You can’t change it later.")
                }
            }
            Section {
                Picker("Suitable for ages", selection: $details.ageRating) {
                    ForEach(AppDetails.ageRatings, id: \.self) { Text($0) }
                }
            } footer: {
                Text("Anyone will be able to use this app. By posting you agree to the [rules](\(Config.rules)).")
            }
        }
    }

    private func done(_ app: PostedApp) -> some View {
        VStack(spacing: 10) {
            AppIconView(details: app.details, size: 96)
            Text("\(app.name) is live").font(.title2.bold()).padding(.top, 10)
            Text("It’s next in your feed, and anyone can play it.").foregroundStyle(.secondary)
            ShareLink(item: app.link) { Text("Share link") }.buttonStyle(WideButton()).padding(.top, 20)
        }
        .multilineTextAlignment(.center)
        .padding(28)
        .frame(maxHeight: .infinity)
    }

    private func post() async {
        guard let draft = workshop.draft else { return }
        isPosting = true
        problem = nil
        defer { isPosting = false }
        do {
            if session.account?.name == nil { try await session.setName(creatorName) }
            var version = draft.version
            version.details = details
            let app = try await session.api.post(version, replacing: draft.postedID)
            workshop.update {
                $0.version = version
                $0.postedID = app.id
            }
            posted = app
            feed.showNext(app)
        } catch let failure as MirageAPI.Failure where failure.code == "not-found" {
            // It was deleted since. The next try posts it as a new app.
            workshop.update { $0.postedID = nil }
            problem = "The posted copy was deleted. Post again to put it back."
        } catch let failure as MirageAPI.Failure where failure.code == "signed-out" {
            problem = "You’ve been signed out. Close this app, then sign in again. Your draft is saved."
        } catch {
            problem = error.localizedDescription
        }
    }
}

private struct IconPicker: View {
    @Binding var details: AppDetails

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                AppIconView(details: details, size: 112)
                LazyVGrid(columns: Array(repeating: GridItem(), count: 5), spacing: 14) {
                    ForEach(AppIcon.colors, id: \.self) { color in
                        Button { details.color = color } label: {
                            Circle().fill(AppIcon.color(color).gradient)
                                .frame(width: 44, height: 44)
                                .overlay { if details.color == color { Image(systemName: "checkmark").foregroundStyle(.white).bold() } }
                        }
                        .accessibilityLabel(color)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(), count: 6), spacing: 14) {
                    ForEach(AppIcon.symbols, id: \.self) { symbol in
                        Button { details.symbol = symbol } label: {
                            Image(systemName: symbol)
                                .font(.title3)
                                .foregroundStyle(details.symbol == symbol ? .white : .primary)
                                .frame(width: 48, height: 48)
                                .background(
                                    details.symbol == symbol ? AppIcon.color(details.color) : Color(.secondarySystemBackground),
                                    in: .rect(cornerRadius: 12)
                                )
                        }
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle("Icon")
    }
}
