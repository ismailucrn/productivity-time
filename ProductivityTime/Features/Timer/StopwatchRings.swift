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
}

/// All rings of one tone, including the part of the current ring that is already drawn. The dot
/// in the middle has the hour tone.
struct StopwatchRingsShape: Shape {
    let tone: StopwatchRings.Tone
    var seconds: Double
    var ringWidth: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(seconds, ringWidth) }
        set {
            seconds = newValue.first
            ringWidth = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let design = StopwatchRings.designSize
        let scale = min(rect.width / design.width, rect.height / design.height)
        let center = CGPoint(x: rect.minX + rect.width * 0.73, y: rect.minY + rect.height * 0.455)
        let progress = max(0, seconds) / StopwatchRings.secondsPerRing
        let completed = Int(progress)
        let part = progress - Double(completed)

        var path = Path()
        if tone == .hour {
            let dot = StopwatchRings.dotRadius * scale
            path.addEllipse(in: CGRect(x: center.x - dot, y: center.y - dot, width: dot * 2, height: dot * 2))
        }
        for index in 0...completed where StopwatchRings.tone(ofRing: index) == tone {
            let inner = (StopwatchRings.coreRadius + Double(index) * ringWidth) * scale
            let outer = inner + ringWidth * scale
            let end = index < completed ? 1 : part
            guard end > 0 else { continue }
            path.addArc(center: center, radius: outer, from: 0, to: end)
            path.addArc(center: center, radius: inner, from: end, to: 0)
            path.closeSubpath()
        }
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

/// The background of the window during a stopwatch session.
struct StopwatchRingsView: View {
    let seconds: Double
    let palette: ActivityPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ringWidth: Double

    init(seconds: Double, palette: ActivityPalette) {
        self.seconds = seconds
        self.palette = palette
        _ringWidth = State(initialValue: Self.width(at: seconds))
    }

    var body: some View {
        ZStack {
            Color(hex: palette.ground)
            ForEach(StopwatchRings.Tone.allCases, id: \.self) { tone in
                StopwatchRingsShape(tone: tone, seconds: seconds, ringWidth: ringWidth)
                    .fill(Color(hex: palette.color(of: tone)))
            }
        }
        .animation(reduceMotion ? nil : .linear(duration: 1), value: seconds)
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
