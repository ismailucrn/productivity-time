import SwiftUI

/// The measures of the stopwatch rings, for a window of `designSize`.
///
/// A stopwatch has no end to fill up to, so it adds one ring every five minutes. All rings of a
/// session stay visible, and the last ring of each hour is darker.
enum StopwatchRings {
    enum Tone: CaseIterable {
        case soft, strong, hour
    }

    static let designSize = CGSize(width: 1_080, height: 700)
    static let secondsPerRing = 300.0
    static let ringsPerHour = 12
    static let coreRadius = 20.0
    static let dotRadius = 13.0

    static func tone(ofRing index: Int) -> Tone {
        if index % ringsPerHour == ringsPerHour - 1 { return .hour }
        return index.isMultiple(of: 2) ? .strong : .soft
    }

    static func completedHours(at seconds: Double) -> Int {
        max(0, Int(seconds / (secondsPerRing * Double(ringsPerHour))))
    }

    /// The width depends only on the completed hours, so that rings hold still within an hour.
    /// Changing it all the time would make every ring on the screen tremble.
    static func ringWidth(completedHours: Int) -> Double {
        max(8, 528 / Double(ringsPerHour * (completedHours + 1)))
    }

    /// How large the rings are in a window of this size, compared to `designSize`.
    static func scale(in size: CGSize) -> Double {
        min(size.width / designSize.width, size.height / designSize.height)
    }

    /// How many points the outer end of the current ring moves in a second.
    static func speed(at seconds: Double, ringWidth: Double, scale: Double) -> Double {
        let ring = (max(0, seconds) / secondsPerRing).rounded(.down)
        return 2 * .pi * (coreRadius + (ring + 1) * ringWidth) * scale / secondsPerRing
    }
}

/// All rings of one tone, including the part of the current ring that is already drawn. The dot
/// in the middle has the hour tone.
struct StopwatchRingsShape: Shape {
    let tone: StopwatchRings.Tone
    let seconds: Double
    let ringWidth: Double

    func path(in rect: CGRect) -> Path {
        let progress = max(0, seconds) / StopwatchRings.secondsPerRing
        let completed = Int(progress)

        var path = Path()
        if tone == .hour {
            let center = StopwatchRingShape.center(in: rect)
            let dot = StopwatchRings.dotRadius * StopwatchRings.scale(in: rect.size)
            path.addEllipse(in: CGRect(x: center.x - dot, y: center.y - dot, width: dot * 2, height: dot * 2))
        }
        for index in 0...completed where StopwatchRings.tone(ofRing: index) == tone {
            let part = index < completed ? 1 : progress - Double(completed)
            path.addPath(StopwatchRingShape(index: index, part: part, ringWidth: ringWidth).path(in: rect))
        }
        return path
    }
}

/// One ring, or the part of it that is already drawn, from 0 to 1.
struct StopwatchRingShape: Shape {
    let index: Int
    let part: Double
    let ringWidth: Double

    static func center(in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + rect.width * 0.73, y: rect.minY + rect.height * 0.455)
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard part > 0 else { return path }
        let center = Self.center(in: rect)
        let scale = StopwatchRings.scale(in: rect.size)
        let inner = (StopwatchRings.coreRadius + Double(index) * ringWidth) * scale
        let outer = inner + ringWidth * scale
        path.addArc(center: center, radius: outer, from: 0, to: part)
        path.addArc(center: center, radius: inner, from: part, to: 0)
        path.closeSubpath()
        return path
    }
}

private extension Path {
    /// Adds an arc between two parts of a turn, counted clockwise from the top. An arc that
    /// starts at the top begins a new outline, and one that ends there continues it.
    mutating func addArc(center: CGPoint, radius: Double, from start: Double, to end: Double) {
        let angle = Angle.degrees(start * 360 - 90)
        if start == 0 { move(to: CGPoint(x: center.x, y: center.y - radius)) }
        addRelativeArc(center: center, radius: radius, startAngle: angle, delta: .degrees((end - start) * 360))
    }
}

/// The rings of a stopwatch, of which only the current one moves.
struct StopwatchRingsView: View {
    let seconds: Double
    let isRunning: Bool
    let palette: ActivityPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var ringWidth: Double

    init(seconds: Double, isRunning: Bool, palette: ActivityPalette) {
        self.seconds = seconds
        self.isRunning = isRunning
        self.palette = palette
        _ringWidth = State(initialValue: Self.width(at: seconds))
    }

    var body: some View {
        GeometryReader { proxy in
            let speed = StopwatchRings.speed(at: seconds, ringWidth: ringWidth, scale: StopwatchRings.scale(in: proxy.size))
            RingsLayers(
                seconds: seconds,
                rate: isRunning ? 1 : 0,
                framesPerSecond: SteadyValue.framesPerSecond(pixelsPerSecond: speed * displayScale),
                palette: palette,
                ringWidth: ringWidth
            )
        }
        .onChange(of: Self.width(at: seconds)) { _, width in
            // One smooth move at each full hour makes room for the next twelve rings.
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 1.8)) { ringWidth = width }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    private static func width(at seconds: Double) -> Double {
        StopwatchRings.ringWidth(completedHours: StopwatchRings.completedHours(at: seconds))
    }
}

/// Animatable, so that both layers always have the same ring width.
private struct RingsLayers: View, Animatable {
    let seconds: Double
    let rate: Double
    let framesPerSecond: Double
    let palette: ActivityPalette
    var ringWidth: Double

    nonisolated var animatableData: Double {
        get { ringWidth }
        set { ringWidth = newValue }
    }

    var body: some View {
        SteadyMotion(value: seconds, rate: rate, framesPerSecond: framesPerSecond) { seconds in
            let progress = max(0, seconds) / StopwatchRings.secondsPerRing
            let current = Int(progress)
            ZStack {
                CompletedRings(count: current, ringWidth: ringWidth, palette: palette)
                    .equatable()
                StopwatchRingShape(index: current, part: progress - Double(current), ringWidth: ringWidth)
                    .fill(Color(hex: palette.color(of: StopwatchRings.tone(ofRing: current))))
            }
        }
    }
}

/// The rings that no longer change, as one picture. As shapes, they would all be drawn again for
/// each frame of the current ring, which takes longer with every hour.
private struct CompletedRings: View, Equatable {
    let count: Int
    let ringWidth: Double
    let palette: ActivityPalette

    var body: some View {
        Canvas(opaque: true) { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(rect), with: .color(Color(hex: palette.ground)))
            for tone in StopwatchRings.Tone.allCases {
                let rings = StopwatchRingsShape(tone: tone, seconds: Double(count) * StopwatchRings.secondsPerRing, ringWidth: ringWidth)
                context.fill(rings.path(in: rect), with: .color(Color(hex: palette.color(of: tone))))
            }
        }
    }
}

extension ActivityPalette {
    func color(of tone: StopwatchRings.Tone) -> UInt32 {
        switch tone {
        case .soft: Self.mix(ground, fill, 0.5)
        case .strong: fill
        case .hour: Self.mix(fill, ink, 0.16)
        }
    }

    private static func mix(_ first: UInt32, _ second: UInt32, _ amount: Double) -> UInt32 {
        [16, 8, 0].reduce(0) { result, shift in
            let from = Double((first >> UInt32(shift)) & 0xFF)
            let to = Double((second >> UInt32(shift)) & 0xFF)
            return result | UInt32((from + (to - from) * amount).rounded()) << UInt32(shift)
        }
    }
}
