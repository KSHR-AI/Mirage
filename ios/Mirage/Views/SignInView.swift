import SwiftUI

struct SignInView: View {
    @Environment(Session.self) private var session
    #if DEBUG
    @State private var usesTestAccounts = TestAccounts.isOn
    #endif

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Image("MirageMark").resizable().scaledToFit().frame(height: 120).accessibilityHidden(true)
            Text("Describe an app.\nThen use it.")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .padding(.top, 28)
            Text("Mirage makes it with your ChatGPT Plus or Pro plan. Post it, and anyone here can use it too.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 10)
            Spacer()
            if let problem = session.problem {
                Text(problem)
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 14)
            }
            if session.status == .signingIn {
                ProgressView("Finishing sign-in").frame(minHeight: 52)
            } else {
                ChatGPTButton { Task { await session.signIn() } }
                if session.hasSignedInBefore {
                    Button("Use a different account") { Task { await session.useDifferentAccount() } }
                        .font(.subheadline)
                        .frame(minHeight: 44)
                }
            }
            Text("Mirage can’t see your ChatGPT chats. By continuing you agree to the [rules](\(Config.rules)) and [privacy policy](\(Config.privacy)).")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 14)
            #if DEBUG
            Toggle("Use local test accounts", isOn: $usesTestAccounts)
                .font(.footnote)
                .padding(.top, 14)
                .onChange(of: usesTestAccounts) {
                    TestAccounts.isOn = usesTestAccounts
                    session.chatGPT.forgetRegistration()
                }
            #endif
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .frame(maxWidth: 480)
    }
}

/// Shown once after the first sign-in, as OpenAI's guidelines ask.
struct PlanNotice: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            Image("ChatGPTMark").resizable().frame(width: 40, height: 40)
            Text("You’re using your ChatGPT plan").font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
            Text("Making and changing apps counts toward your plan. You can check or limit what Mirage uses in ChatGPT’s settings.")
                .foregroundStyle(.secondary)
            Button("Got it") { dismiss() }.buttonStyle(WideButton()).padding(.top, 12)
            Link("Manage usage", destination: Config.chatGPTUsage).font(.subheadline).frame(minHeight: 44)
        }
        .multilineTextAlignment(.center)
        .padding(28)
        .presentationDetents([.height(360)])
    }
}
