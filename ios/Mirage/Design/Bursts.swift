import SwiftUI

/// Hearts that fly out of the like button.
struct HeartBurst: View {
    /// Goes up with every like.
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Heart { let x: Double; let y: Double; let size: Double; let turn: Double; let delay: Double }
    private static let hearts = [
        Heart(x: -10, y: -120, size: 24, turn: -14, delay: 0), Heart(x: 26, y: -96, size: 17, turn: 18, delay: 0.03),
        Heart(x: -24, y: -78, size: 13, turn: -26, delay: 0.05), Heart(x: 12, y: -156, size: 15, turn: 10, delay: 0.08),
        Heart(x: 48, y: -62, size: 11, turn: 30, delay: 0.02), Heart(x: 34, y: -140, size: 10, turn: -8, delay: 0.1),
    ]

    var body: some View {
        // Here before the first like, because a change of `count` sets it off.
        if !reduceMotion {
            ZStack {
                ForEach(Self.hearts.indices, id: \.self) { index in
                    let heart = Self.hearts[index]
                    Image(systemName: "heart.fill")
                        .font(.system(size: heart.size))
                        .foregroundStyle(Theme.heart)
                        .keyframeAnimator(initialValue: 0.0, trigger: count) { view, time in
                            view
                                .scaleEffect(min(1, time * 4))
                                .rotationEffect(.degrees(heart.turn * time))
                                .offset(x: heart.x * time, y: heart.y * time)
                                .opacity(time == 0 || time >= 1 ? 0 : min(1, (1 - time) * 2.2))
                        } keyframes: { _ in
                            LinearKeyframe(0.001, duration: 0.01 + heart.delay)
                            CubicKeyframe(1, duration: 0.85)
                        }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// The ring flies past, for a game that just went live.
struct RingBurst: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date.now
    private let sparks = (0..<70).map { _ in
        (angle: Double.random(in: 0...(2 * .pi)), speed: Double.random(in: 120...620), size: Double.random(in: 3...9), hue: Double.random(in: 0.5...0.66))
    }

    var body: some View {
        if reduceMotion {
            Text("It’s live").font(.wide(.largeTitle)).shadow(radius: 12)
        } else {
            TimelineView(.animation) { timeline in
                let time = timeline.date.timeIntervalSince(start)
                let ease = 1 - pow(1 - min(time / 1.3, 1), 3)
                ZStack {
                    // Darker for as long as the words are up, so they stand alone.
                    Theme.ink.opacity(0.72 * min(1, time * 6) * max(0, min(1, (1.5 - time) * 3)))
                    Color.accentColor.opacity(max(0, 0.55 - time * 1.4))
                    Canvas { context, size in
                        context.blendMode = .plusLighter
                        let middle = CGPoint(x: size.width / 2, y: size.height * 0.45)
                        for spark in sparks {
                            let away = spark.speed * ease
                            let place = CGPoint(x: middle.x + cos(spark.angle) * away, y: middle.y + sin(spark.angle) * away + 160 * ease * ease)
                            let side = spark.size * max(0, 1.3 - time)
                            context.fill(
                                Path(ellipseIn: CGRect(x: place.x - side, y: place.y - side, width: side * 2, height: side * 2)),
                                with: .color(Color(hue: spark.hue, saturation: 0.5, brightness: 1).opacity(max(0, 1.2 - time)))
                            )
                        }
                    }
                    Image("MirageMark").resizable().scaledToFit().frame(width: 150)
                        .scaleEffect(0.2 + ease * 5)
                        .rotationEffect(.degrees(time * 90))
                        .opacity(max(0, 1 - time * 0.95))
                    Text("It’s live")
                        .font(.wide(.largeTitle))
                        .shadow(color: .black.opacity(0.5), radius: 14)
                        .scaleEffect(0.6 + 0.4 * min(1, time * 4))
                        .opacity(min(1, time * 5) * max(0, min(1, (1.5 - time) * 4)))
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
