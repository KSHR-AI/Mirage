import AVFoundation
import SwiftUI

/// Mirage is dark, wide-set, and built around its blue ring.
enum Theme {
    static let ink = Color("Ink")
    static let inkUI = UIColor(red: 0.024, green: 0.031, blue: 0.055, alpha: 1)
    static let panel = Color(red: 0.075, green: 0.09, blue: 0.14)
    static let raised = Color(red: 0.12, green: 0.14, blue: 0.21)
    static let sky = Color(red: 0.55, green: 0.76, blue: 1)
    /// Second to white, and still easy to read on any backdrop.
    static let quiet = Color.white.opacity(0.68)
    static let problem = Color(red: 1, green: 0.55, blue: 0.52)
    static let heart = Color(red: 1, green: 0.22, blue: 0.4)
    /// A lit upper edge, so panels look solid.
    static let edge = LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom)
    static let ring = LinearGradient(
        colors: [Color(red: 0.05, green: 0.45, blue: 0.98), Color(red: 0.36, green: 0.66, blue: 1)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
}

extension Font {
    /// Headings. A text style, so it follows Dynamic Type.
    static func wide(_ style: TextStyle, _ weight: Weight = .heavy) -> Font {
        .system(style, weight: weight).width(.expanded)
    }
}

/// The logo. It turns while Mirage is busy, unless motion is reduced.
struct Ring: View {
    var size: CGFloat
    var isBusy = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation(paused: !isBusy)) { context in
            // It picks up speed from how it looks at rest.
            let passed = isBusy ? max(0, context.date.timeIntervalSince(start)) : 0
            let time = passed < 1 ? passed * passed / 2 : passed - 0.5
            Image("MirageMark").resizable().scaledToFit()
                .rotationEffect(.degrees(reduceMotion ? 0 : time * 150))
                .opacity(reduceMotion && isBusy ? 0.7 + 0.3 * sin(time * 3) : 1)
        }
        .frame(width: size, height: size)
        .onChange(of: isBusy) { if isBusy { start = .now } }
        .accessibilityHidden(true)
    }
}

/// Slow blue light moving under ink.
struct Backdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
            let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000)
            let sway = { (speed: Double, size: Double) in Float(sin(time * speed) * size) }
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5 + sway(0.31, 0.22), 0], [1, 0],
                [0, 0.36 + sway(0.23, 0.1)], [0.5 + sway(0.4, 0.2), 0.34 + sway(0.29, 0.1)], [1, 0.4 + sway(0.37, 0.12)],
                [0, 1], [0.5, 1], [1, 1],
            ], colors: [
                Color(red: 0.03, green: 0.16, blue: 0.42), Color(red: 0.06, green: 0.33, blue: 0.75), Color(red: 0.11, green: 0.12, blue: 0.45),
                Theme.ink, Color(red: 0.03, green: 0.07, blue: 0.2), Theme.ink,
                Theme.ink, Theme.ink, Theme.ink,
            ])
        }
        .background(Theme.ink)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Fills as the work goes on.
struct ProgressBar: View {
    /// From 0 to 1.
    let value: Double

    var body: some View {
        Capsule().fill(.white.opacity(0.15))
            .overlay(alignment: .leading) {
                GeometryReader { space in
                    Capsule().fill(Theme.ring).frame(width: max(4, space.size.width * value))
                }
            }
            .frame(height: 4)
            .animation(.linear(duration: 0.8), value: value)
            .accessibilityElement()
            .accessibilityLabel("Progress")
            .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
    }
}

/// The main button on a screen.
struct PillButton: ButtonStyle {
    enum Look { case ring, white, quiet }
    var look = Look.ring
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 54)
            .padding(.horizontal, 20)
            .foregroundStyle(isEnabled ? (look == .white ? Color.black : .white) : .white.opacity(0.45))
            .background { background.clipShape(.capsule) }
            .contentShape(.capsule)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }

    @ViewBuilder private var background: some View {
        if !isEnabled || look == .quiet { Theme.raised } else if look == .white { Color.white } else { Theme.ring }
    }
}

/// An empty, finished, or failed state, in Mirage's own voice.
struct Notice<Actions: View>: View {
    var symbol: String?
    let title: String
    let text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 10) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 44, weight: .semibold)).foregroundStyle(Theme.sky).padding(.bottom, 8).accessibilityHidden(true)
            } else {
                Ring(size: 92).padding(.bottom, 8)
            }
            Text(title).font(.wide(.title2))
            Text(text).foregroundStyle(Theme.quiet)
            VStack(spacing: 10) { actions }.padding(.top, 16).frame(maxWidth: 320)
        }
        .multilineTextAlignment(.center)
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Small touches and sounds. Sounds follow the silent switch and mix with
/// whatever else is playing.
enum Feel {
    enum Sound: String, CaseIterable {
        case like, ready, posted, spark0, spark1, spark2, spark3, spark4, spark5
        /// Up a scale and back down.
        static func spark(_ number: Int) -> Sound {
            let step = number % 10
            return [.spark0, .spark1, .spark2, .spark3, .spark4, .spark5][step < 6 ? step : 10 - step]
        }
    }

    private static let players: [Sound: AVAudioPlayer] = {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        return Dictionary(uniqueKeysWithValues: Sound.allCases.compactMap { sound in
            guard let url = Bundle.main.url(forResource: sound.rawValue, withExtension: "wav"),
                  let player = try? AVAudioPlayer(contentsOf: url)
            else { return nil }
            player.prepareToPlay()
            return (sound, player)
        })
    }()
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)

    static func tap() { light.impactOccurred() }
    static func snap() { soft.impactOccurred(intensity: 0.7) }
    static func pop() { rigid.impactOccurred(intensity: 0.9) }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }

    static func play(_ sound: Sound) {
        guard let player = players[sound] else { return }
        player.currentTime = 0
        player.play()
    }
}
