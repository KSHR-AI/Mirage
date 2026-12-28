import SwiftUI

/// Comes up only when someone wants to make or manage something. Playing never
/// needs it.
struct SignInView: View {
    /// Signed in, and past the notice about plan usage.
    let onDone: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    /// Holds the notice still while the sheet goes away.
    @State private var isFinishing = false
    #if DEBUG
    @State private var usesTestAccounts = TestAccounts.isOn
    #endif

    var body: some View {
        Group {
            if session.isSignedIn, session.showsPlanNotice || isFinishing { PlanNotice(onDone: finish) } else { signIn }
        }
        .onChange(of: session.isSignedIn) { if session.isSignedIn, !session.showsPlanNotice { finish() } }
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .presentationBackground { Backdrop() }
    }

    private func finish() {
        isFinishing = session.showsPlanNotice
        session.showsPlanNotice = false
        onDone()
        dismiss()
    }

    private var signIn: some View {
        ScrollView {
            VStack(spacing: 14) {
                Ring(size: 104, isBusy: session.status == .signingIn).padding(.top, 48).padding(.bottom, 14)
                Text("Made by you.\nBuilt by ChatGPT.").font(.wide(.title)).fixedSize(horizontal: false, vertical: true)
                Text("Games are made with your own ChatGPT Plus or Pro plan. Playing is always free.")
                    .foregroundStyle(Theme.quiet)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 28)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) { buttons }
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            if let problem = session.problem {
                Text(problem).font(.subheadline).foregroundStyle(Theme.problem)
            }
            if session.status == .signingIn || session.isSignedIn {
                Text("Waiting for ChatGPT").font(.headline).frame(minHeight: 54)
            } else {
                ChatGPTButton { Task { await session.signIn() } }
                if session.hasSignedInBefore {
                    Button("Use a different account") { Task { await session.signIn(asNew: true) } }
                        .font(.subheadline)
                        .frame(minHeight: 44)
                }
            }
            Text("Mirage can’t see your ChatGPT chats. By continuing you agree to the [rules](\(Config.rules)) and [privacy policy](\(Config.privacy)).")
                .font(.footnote)
                .foregroundStyle(Theme.quiet)
            #if DEBUG
            Toggle("Use local test accounts", isOn: $usesTestAccounts)
                .font(.footnote)
                .onChange(of: usesTestAccounts) {
                    TestAccounts.isOn = usesTestAccounts
                    session.chatGPT.forgetRegistration()
                }
            #endif
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .frame(maxWidth: 480)
    }
}

/// Shown once after the first sign-in, as OpenAI's guidelines ask.
struct PlanNotice: View {
    let onDone: () -> Void

    var body: some View {
        Notice(
            symbol: "gauge.with.dots.needle.33percent", title: "This uses your ChatGPT plan",
            text: "Making and changing games counts toward it. You can check or limit what Mirage uses in ChatGPT’s settings."
        ) {
            Button("Got it", action: onDone).buttonStyle(PillButton())
            Link("Manage usage", destination: Config.chatGPTUsage).font(.subheadline).frame(minHeight: 44)
        }
    }
}
