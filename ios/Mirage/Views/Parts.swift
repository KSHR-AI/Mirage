import SwiftUI

/// A game's cover art: its color and symbol, large.
struct Poster: View {
    let details: AppDetails

    var body: some View {
        GeometryReader { space in
            let size = space.size
            let color = AppIcon.color(details.color)
            let isUpright = size.height > size.width * 1.2
            ZStack {
                LinearGradient(
                    colors: [color.mix(with: .white, by: 0.12), color.mix(with: .black, by: 0.55)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                Circle().fill(.white.opacity(0.1)).frame(width: size.width * 1.1)
                    .offset(x: size.width * 0.35, y: -size.height * 0.3)
                Circle().fill(.black.opacity(0.1)).frame(width: size.width * 0.9)
                    .offset(x: -size.width * 0.4, y: size.height * 0.36)
                Image(systemName: details.symbol)
                    .font(.system(size: min(size.width, size.height) * (isUpright ? 0.42 : 0.5), weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: color.mix(with: .black, by: 0.6).opacity(0.6), radius: 0, x: 0, y: min(size.width, size.height) * 0.025)
                    .rotationEffect(.degrees(-8))
                    .offset(y: -size.height * 0.08)
            }
            .frame(width: size.width, height: size.height)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// "Continue with ChatGPT", in the white style OpenAI's guidelines show.
struct ChatGPTButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image("ChatGPTMark").renderingMode(.template).resizable().frame(width: 20, height: 20)
                Text("Continue with ChatGPT")
            }
        }
        .buttonStyle(PillButton(look: .white))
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
            Image(systemName: symbol).font(.system(size: 44, weight: .semibold)).foregroundStyle(Theme.sky).padding(.bottom, 8)
            Text(title).font(.wide(.title2))
            Text(message).foregroundStyle(Theme.quiet)
            if let problem = session.problem { Text(problem).font(.subheadline).foregroundStyle(Theme.problem) }
            VStack(spacing: 10) {
                switch failure {
                case .signedOut where session.status == .signingIn, .planNotShared where session.status == .signingIn:
                    ProgressView("Finishing sign-in").frame(minHeight: 52)
                case .usageLimit:
                    Button("Manage usage") { openURL(Config.chatGPTUsage) }.buttonStyle(PillButton())
                    Button("Try again", action: retry).buttonStyle(PillButton(look: .quiet))
                case .notEligible:
                    Button("See ChatGPT plans") { openURL(URL(string: "https://chatgpt.com/#pricing")!) }
                        .buttonStyle(PillButton())
                    Button("Try again", action: retry).buttonStyle(PillButton(look: .quiet))
                case .signedOut:
                    ChatGPTButton { signIn(askAgain: false) }
                case .planNotShared:
                    ChatGPTButton { signIn(askAgain: true) }
                case .declined:
                    Button("Edit description", action: edit).buttonStyle(PillButton())
                case .unavailable, .interrupted, .offline, .stopped, .other:
                    Button("Try again", action: retry).buttonStyle(PillButton())
                }
            }
            .padding(.top, 12)
        }
        .multilineTextAlignment(.center)
        .padding(28)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        case .stopped: "stop.circle"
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
        case .stopped: "This was stopped"
        case .other: "Something went wrong"
        }
    }

    private var message: String {
        switch failure {
        case .usageLimit:
            "This could be your ChatGPT plan’s limit or the one set for Mirage. Check both in ChatGPT."
        case .notEligible:
            "Making games uses your own ChatGPT plan, and this account can’t share one. You can still play everything others post."
        case .signedOut: "Your ChatGPT sign-in has ended."
        case .planNotShared: "Mirage makes games with your ChatGPT plan. Allow it on the next screen."
        case .declined(let words): words.isEmpty ? "Try describing it another way." : words
        case .offline: "Connect to the internet and try again."
        case .unavailable: "It couldn’t take this request. Wait a minute and try again."
        case .interrupted: "Your game wasn’t finished. Keep Mirage open while it’s being made."
        case .stopped: "It was stopped while Mirage was in the background. Your idea is still here."
        case .other(let code): code.map { "ChatGPT couldn’t finish this (\($0))." } ?? "ChatGPT couldn’t finish this."
        }
    }
}
