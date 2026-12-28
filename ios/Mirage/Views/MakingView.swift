import SwiftUI

/// The wait, made into a small game of its own. The sparks carry words from
/// the code as it arrives, and the ring catches them.
struct MakingView: View {
    let workshop: Workshop
    @Environment(Studio.self) private var studio
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var toy = SparkToy()
    @State private var isStopping = false

    var body: some View {
        ZStack {
            if reduceMotion || voiceOver {
                Ring(size: 120, isBusy: true)
            } else {
                SparkField(toy: toy, workshop: workshop).ignoresSafeArea()
            }
            VStack(spacing: 0) {
                header
                Spacer()
                footer
            }
        }
        .onChange(of: workshop.step) {
            Feel.snap()
            toy.ripple()
            AccessibilityNotification.Announcement(workshop.step.title).post()
        }
        .alert("Stop making this?", isPresented: $isStopping) {
            Button("Stop", role: .destructive) { studio.leave() }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text("What’s been made so far will be lost. Your idea stays.")
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            ZStack {
                Text(workshop.step.title)
                    .font(.wide(.title))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .id(workshop.step)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .offset(y: 18).combined(with: .opacity), removal: .offset(y: -18).combined(with: .opacity)
                    ))
            }
            .animation(.snappy(duration: 0.4), value: workshop.step)
            HStack(spacing: 5) {
                ForEach(0..<7, id: \.self) { step in
                    Capsule()
                        .fill(step <= workshop.step.rawValue ? AnyShapeStyle(Theme.ring) : AnyShapeStyle(.white.opacity(0.15)))
                        .frame(height: 4)
                }
            }
            .frame(maxWidth: 220)
            .animation(.easeOut, value: workshop.step)
            .accessibilityElement()
            .accessibilityLabel("Step \(workshop.step.rawValue + 1) of 7")
            if let details = workshop.preview {
                HStack(spacing: 10) {
                    Poster(details: details).frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 12))
                    Text(details.name).font(.wide(.headline))
                }
                .padding(.top, 6)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            } else {
                Text("“\(workshop.request)”").foregroundStyle(Theme.quiet).lineLimit(3)
            }
        }
        .animation(.snappy, value: workshop.preview)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .allowsHitTesting(false)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Text(workshop.hasRestarted
                ? "iOS stopped it while you were away, so it started over."
                : "About three minutes. We’ll tell you when it’s ready.")
                .font(.footnote)
                .foregroundStyle(Theme.quiet)
            Button("Keep playing") { studio.isOpen = false }.buttonStyle(PillButton(look: .quiet))
            Button("Stop") { isStopping = true }.font(.subheadline).foregroundStyle(Theme.quiet).frame(minHeight: 44)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
    }
}

/// Where everything in the waiting game is. Drawn every frame, so it isn't
/// observed.
final class SparkToy {
    struct Spark {
        var place: CGPoint
        var speed: CGVector
        var word: String?
        var hue: Double
        var start: Double
        var end: Double
    }

    struct Burst { var place: CGPoint; var speed: CGVector; var life = 1.0; var hue: Double }

    private(set) var sparks: [Spark] = []
    private(set) var bursts: [Burst] = []
    private(set) var ring = CGPoint.zero
    private(set) var caught = 0
    /// 1 right after a catch, fading to 0.
    private(set) var glow = 0.0
    /// The ring tips in the direction it moves.
    private(set) var lean = 0.0
    /// Rings of light, by age in seconds.
    private(set) var ripples: [Double] = []
    /// Catches in quick succession.
    private(set) var streak = 0
    private var sinceCatch = 9.0
    var finger: CGPoint?
    private var last: Date?
    private var untilNext = 0.4

    static let reach = 58.0

    func ripple() { ripples.append(0) }

    /// How far down the sparks fall, as a share of the height.
    var floor = 1.0

    func move(to now: Date, in size: CGSize, words: () -> String?) {
        let step = min(now.timeIntervalSince(last ?? now), 0.05)
        last = now
        let home = CGPoint(x: size.width / 2, y: size.height * 0.54)
        if ring == .zero { ring = home }
        // The ring trails the finger a little, and drifts home without one.
        let goal = finger.map { CGPoint(x: $0.x, y: $0.y - 46) } ?? home
        let pull = 1 - exp(-step * (finger == nil ? 3 : 16))
        lean += ((goal.x - ring.x) * 0.006 - lean) * min(1, step * 9)
        ring.x += (goal.x - ring.x) * pull
        ring.y += (goal.y - ring.y) * pull
        glow = max(0, glow - step * 2.5)
        sinceCatch += step
        if sinceCatch > 1.6 { streak = 0 }
        ripples = ripples.map { $0 + step }.filter { $0 < 1.2 }

        untilNext -= step
        if untilNext <= 0, sparks.count < 14, size.width > 0 {
            let word = words()
            untilNext = word == nil ? 0.75 : 0.45
            sparks.append(Spark(
                place: CGPoint(x: .random(in: 40...max(41, size.width - 40)), y: size.height * 0.29),
                speed: CGVector(dx: .random(in: -26...26), dy: .random(in: 90...150) + Double(min(caught, 60))),
                word: word, hue: .random(in: 0.52...0.66), start: size.height * 0.29, end: size.height * floor
            ))
        }
        for index in sparks.indices {
            sparks[index].place.x += sparks[index].speed.dx * step
            sparks[index].place.y += sparks[index].speed.dy * step
        }
        for index in bursts.indices {
            bursts[index].place.x += bursts[index].speed.dx * step
            bursts[index].place.y += bursts[index].speed.dy * step
            bursts[index].life -= step * 1.8
        }
        bursts.removeAll { $0.life <= 0 }
        sparks.removeAll { spark in
            if hypot(spark.place.x - ring.x, spark.place.y - ring.y) < Self.reach {
                collect(spark)
                return true
            }
            return spark.place.y > spark.end
        }
    }

    private func collect(_ spark: Spark) {
        caught += 1
        glow = 1
        // Only when someone is playing. The ring also catches a few by itself.
        streak += 1
        sinceCatch = 0
        if finger != nil {
            Feel.tap()
            Feel.play(.spark(streak - 1))
        }
        for _ in 0..<9 {
            let angle = Double.random(in: 0...(2 * .pi))
            let speed = Double.random(in: 60...190)
            bursts.append(Burst(
                place: spark.place, speed: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed), hue: spark.hue
            ))
        }
    }
}

struct SparkField: View {
    let toy: SparkToy
    var workshop: Workshop?

    var body: some View {
        toy.floor = workshop == nil ? 1 : 0.77
        return TimelineView(.animation) { timeline in
            Canvas { context, size in
                toy.move(to: timeline.date, in: size) { workshop.flatMap { $0.words.isEmpty ? nil : $0.words.removeFirst() } }
                workshop?.ring = toy.ring
                draw(context)
            } symbols: {
                Image("MirageMark").resizable().scaledToFit().frame(width: 132, height: 132).tag("ring")
            }
        }
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { toy.finger = $0.location }
                .onEnded { _ in toy.finger = nil }
        )
        .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext) {
        for age in toy.ripples {
            let radius = 60 + age * 420
            context.stroke(
                Path(ellipseIn: CGRect(x: toy.ring.x - radius, y: toy.ring.y - radius, width: radius * 2, height: radius * 2)),
                with: .color(Theme.sky.opacity(max(0, 0.6 - age * 0.5))), lineWidth: 3
            )
        }
        for spark in toy.sparks {
            // They appear below the heading, and are gone before the buttons.
            var context = context
            context.opacity = min(1, max(0, (spark.place.y - spark.start) / 70)) * min(1, max(0, (spark.end - spark.place.y) / 70))
            let color = Color(hue: spark.hue, saturation: 0.55, brightness: 1)
            var trail = Path()
            trail.move(to: spark.place)
            trail.addLine(to: CGPoint(x: spark.place.x - spark.speed.dx * 0.18, y: spark.place.y - spark.speed.dy * 0.18))
            context.stroke(trail, with: .color(color.opacity(0.35)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            context.fill(Path(ellipseIn: CGRect(x: spark.place.x - 5, y: spark.place.y - 5, width: 10, height: 10)), with: .color(color))
            if let word = spark.word {
                context.draw(
                    Text(word).font(.footnote.weight(.semibold).monospaced()).foregroundStyle(color),
                    at: CGPoint(x: spark.place.x, y: spark.place.y + 16)
                )
            }
        }
        for burst in toy.bursts {
            let radius = 3.5 * burst.life
            context.fill(
                Path(ellipseIn: CGRect(x: burst.place.x - radius, y: burst.place.y - radius, width: radius * 2, height: radius * 2)),
                with: .color(Color(hue: burst.hue, saturation: 0.4, brightness: 1).opacity(burst.life))
            )
        }
        let halo = 95 + toy.glow * 25
        context.fill(
            Path(ellipseIn: CGRect(x: toy.ring.x - halo, y: toy.ring.y - halo, width: halo * 2, height: halo * 2)),
            with: .radialGradient(
                Gradient(colors: [Color.accentColor.opacity(0.35 + toy.glow * 0.35), .clear]),
                center: toy.ring, startRadius: 20, endRadius: halo
            )
        )
        if let ring = context.resolveSymbol(id: "ring") {
            var scaled = context
            scaled.translateBy(x: toy.ring.x, y: toy.ring.y)
            scaled.rotate(by: .radians(toy.lean))
            scaled.scaleBy(x: 1 + toy.glow * 0.1, y: 1 + toy.glow * 0.1)
            scaled.draw(ring, at: .zero)
        }
        if toy.caught > 0 {
            context.draw(Text("\(toy.caught)").font(.wide(.title2)).foregroundStyle(.white), at: toy.ring)
            if toy.streak > 2 {
                context.draw(
                    Text("\(toy.streak) in a row").font(.wide(.footnote)).foregroundStyle(Theme.sky),
                    at: CGPoint(x: toy.ring.x, y: toy.ring.y - 92)
                )
            }
        } else {
            context.draw(
                Text("Drag the ring to catch sparks").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.sky),
                at: CGPoint(x: toy.ring.x, y: toy.ring.y + 100)
            )
        }
    }
}
