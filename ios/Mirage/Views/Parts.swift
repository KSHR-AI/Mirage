import SwiftUI

struct AppIconView: View {
    let details: AppDetails
    var size: CGFloat = 60

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
            .fill(AppIcon.color(details.color).gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: details.symbol)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

/// A row for a posted app or a draft.
struct AppRow<Trailing: View>: View {
    let details: AppDetails
    let caption: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            AppIconView(details: details)
            VStack(alignment: .leading, spacing: 2) {
                Text(details.name).font(.headline).lineLimit(1)
                Text(details.tagline).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.vertical, 6)
    }
}

/// The wide button at the bottom of a screen or card.
struct WideButton: ButtonStyle {
    var color: Color = .accentColor
    var label: Color = .white
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(isEnabled ? label : Color.secondary)
            .background(isEnabled ? color : Color(.tertiarySystemFill), in: .capsule)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(.capsule)
    }
}

/// "Continue with ChatGPT", in the black or white style OpenAI's guidelines show.
struct ChatGPTButton: View {
    var title = "Continue with ChatGPT"
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image("ChatGPTMark").resizable().frame(width: 20, height: 20)
                Text(title)
            }
        }
        .buttonStyle(WideButton(
            color: colorScheme == .dark ? .white : .black,
            label: colorScheme == .dark ? .black : .white
        ))
    }
}

/// What went wrong with OpenAI and the one thing to do about it.
struct AIFailureView: View {
    let failure: AIFailure
    let retry: () -> Void
    let edit: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 40)).foregroundStyle(.secondary)
            Text(title).font(.title2.bold())
            Text(message).foregroundStyle(.secondary)
            if let problem = session.problem { Text(problem).font(.subheadline).foregroundStyle(.red) }
            VStack(spacing: 4) {
                switch failure {
                case .signedOut where session.status == .signingIn, .planNotShared where session.status == .signingIn:
                    ProgressView("Finishing sign-in").frame(minHeight: 52)
                case .usageLimit:
                    Button("Manage usage") { openURL(Config.chatGPTUsage) }.buttonStyle(WideButton())
                    Button("Try again", action: retry).frame(minHeight: 44)
                case .notEligible:
                    Button("See ChatGPT plans") { openURL(URL(string: "https://chatgpt.com/#pricing")!) }
                        .buttonStyle(WideButton())
                    Button("Try again", action: retry).frame(minHeight: 44)
                case .signedOut:
                    ChatGPTButton { signIn(askAgain: false) }
                case .planNotShared:
                    ChatGPTButton { signIn(askAgain: true) }
                case .declined:
                    Button("Edit description", action: edit).buttonStyle(WideButton())
                case .unavailable, .interrupted, .offline, .other:
                    Button("Try again", action: retry).buttonStyle(WideButton())
                }
            }
            .padding(.top, 12)
        }
        .multilineTextAlignment(.center)
        .padding(28)
        .frame(maxWidth: 480, maxHeight: .infinity)
    }

    private func signIn(askAgain: Bool) {
        Task {
            await session.signIn(askAgain: askAgain)
            if session.isSignedIn, session.sharesPlan { retry() }
        }
    }

    private var symbol: String {
        switch failure {
        case .usageLimit: "gauge.with.dots.needle.100percent"
        case .notEligible: "person.crop.circle.badge.exclamationmark"
        case .signedOut, .planNotShared: "person.crop.circle.badge.questionmark"
        case .declined: "text.bubble"
        case .offline: "wifi.slash"
        case .unavailable, .interrupted, .other: "exclamationmark.triangle"
        }
    }

    private var title: String {
        switch failure {
        case .usageLimit: "Usage limit reached"
        case .notEligible: "You need ChatGPT Plus or Pro"
        case .signedOut: "Sign in again"
        case .planNotShared: "Share your ChatGPT plan"
        case .declined: "That one can’t be made"
        case .offline: "You’re offline"
        case .unavailable: "ChatGPT is busy"
        case .interrupted: "The connection dropped"
        case .other: "Something went wrong"
        }
    }

    private var message: String {
        switch failure {
        case .usageLimit:
            "This could be your ChatGPT plan’s limit or the one set for Mirage. Check both in ChatGPT."
        case .notEligible:
            "Making apps uses your own ChatGPT plan, and this account can’t share one. You can still play everything others post."
        case .signedOut: "Your ChatGPT sign-in has ended."
        case .planNotShared: "Mirage makes apps with your ChatGPT plan. Allow it on the next screen."
        case .declined(let words): words.isEmpty ? "Try describing it another way." : words
        case .offline: "Connect to the internet and try again."
        case .unavailable: "It couldn’t take this request. Wait a minute and try again."
        case .interrupted: "The app wasn’t finished. Keep Mirage open while it’s being made."
        case .other(let code): code.map { "ChatGPT couldn’t finish this (\($0))." } ?? "ChatGPT couldn’t finish this."
        }
    }
}
