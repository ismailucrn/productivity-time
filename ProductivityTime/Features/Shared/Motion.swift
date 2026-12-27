import AppKit
import SwiftUI

/// The short animations of the window. All are nil while Reduce Motion is on.
@MainActor
enum Motion {
    /// Tabs, choices and panels.
    static var selection: Animation? { ease(0.22) }
    /// What makes room for something else. Shorter, so that the two are hardly seen on top of each other.
    static var leaving: Animation? { ease(0.11) }
    /// Starting, pausing and ending a session.
    static var session: Animation? { ease(0.24) }
    /// Sessions that are added to the history or deleted from it.
    static var list: Animation? { ease(0.26) }
    /// The bars of the summary.
    static var summary: Animation? { ease(0.38) }

    private static func ease(_ duration: Double) -> Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .timingCurve(0.22, 0.8, 0.24, 1, duration: duration)
    }
}

/// Fades a view, which also moves a few points into its place.
///
/// A view that is on its way out can no longer be clicked or read by VoiceOver.
struct SoftTransition: Transition {
    /// Where the view comes from, relative to its place.
    var enteringFrom: CGFloat = 0
    var leavingTo: CGFloat = 0

    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .offset(x: offset(in: phase))
            .opacity(phase.isIdentity ? 1 : 0)
            .transaction { transaction in
                if phase == .didDisappear, transaction.animation != nil { transaction.animation = Motion.leaving }
            }
            .allowsHitTesting(phase != .didDisappear)
            .accessibilityHidden(phase == .didDisappear)
    }

    private func offset(in phase: TransitionPhase) -> CGFloat {
        switch phase {
        case .willAppear: enteringFrom
        case .identity: 0
        case .didDisappear: leavingTo
        }
    }
}

/// The background of the selected choice in a row. It slides when `id` changes to that of another choice.
///
/// Goes behind choices that are marked with `slidingBackgroundTarget`.
struct SlidingBackground<ID: Hashable>: View {
    let id: ID
    let namespace: Namespace.ID
    let color: Color

    var body: some View {
        Capsule()
            .fill(color)
            .matchedGeometryEffect(id: id, in: namespace, isSource: false)
            .accessibilityHidden(true)
    }
}

extension View {
    func slidingBackgroundTarget(_ id: some Hashable, in namespace: Namespace.ID) -> some View {
        matchedGeometryEffect(id: id, in: namespace)
    }
}

/// Shows content that grows from 0 to 1 once, when it appears.
struct GrowingIn<Content: View>: View {
    @ViewBuilder let content: (Double) -> Content
    @State private var growth = 0.0

    var body: some View {
        content(growth)
            .onAppear { withAnimation(Motion.summary) { growth = 1 } }
    }
}

/// A value that rises or falls steadily between the moments at which it is set.
struct SteadyValue: Equatable {
    /// How long the shown value takes to reach a value that it did not expect.
    static let catchUpDuration = 1.0
    /// Without a new value the shown one stops here, so that it does not run ahead.
    private static let longestWait = 1.5

    private(set) var value: Double
    private var rate: Double
    private var date: Date
    /// How far the shown value was off when it began to catch up.
    private var gap = 0.0
    private(set) var catchUpStart = Date.distantPast

    init(_ value: Double, rate: Double, at date: Date) {
        self.value = value
        self.rate = rate
        self.date = date
    }

    mutating func set(_ newValue: Double, rate newRate: Double, at now: Date) {
        // A tenth of a second is within the usual delays, and too little to see.
        if abs(expected(at: now) - newValue) > max(abs(rate), abs(newRate)) * 0.1 {
            gap = shown(at: now) - newValue
            catchUpStart = now
        }
        value = newValue
        rate = newRate
        date = now
    }

    func shown(at now: Date) -> Double {
        let progress = now.timeIntervalSince(catchUpStart) / Self.catchUpDuration
        return expected(at: now) + gap * (1 - min(1, max(0, progress)))
    }

    private func expected(at now: Date) -> Double {
        value + rate * min(Self.longestWait, max(0, now.timeIntervalSince(date)))
    }

    /// Two frames for each pixel look the same as more, and slow movement needs very few.
    static func framesPerSecond(pixelsPerSecond: Double) -> Double {
        min(30, max(1, abs(pixelsPerSecond) * 2))
    }
}

/// Frames at a fixed rate, or only one when it is nil.
///
/// The `animation` schedule leaves frames out too, but it still wakes the app each time the display is refreshed.
private struct FrameSchedule: TimelineSchedule {
    let framesPerSecond: Double?

    func entries(from startDate: Date, mode: Mode) -> AnySequence<Date> {
        guard let framesPerSecond else { return AnySequence([startDate]) }
        return AnySequence(sequence(first: startDate) { $0.addingTimeInterval(1 / framesPerSecond) })
    }
}

/// Shows something that moves slowly for a long time, with no more frames than it takes to look smooth.
///
/// A SwiftUI animation would draw as often as the display can, for hours.
struct SteadyMotion<Content: View>: View {
    let value: Double
    /// How much the value changes in a second.
    let rate: Double
    let framesPerSecond: Double
    let content: (Double) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isWindowOnScreen) private var isWindowOnScreen
    @State private var steady: SteadyValue
    @State private var isCatchingUp = false

    init(value: Double, rate: Double, framesPerSecond: Double, @ViewBuilder content: @escaping (Double) -> Content) {
        self.value = value
        self.rate = rate
        self.framesPerSecond = framesPerSecond
        self.content = content
        _steady = State(initialValue: SteadyValue(value, rate: rate, at: .now))
    }

    var body: some View {
        let isMoving = rate != 0 || isCatchingUp
        TimelineView(FrameSchedule(
            framesPerSecond: !isMoving || !isWindowOnScreen || reduceMotion ? nil : isCatchingUp ? 60 : framesPerSecond
        )) { context in
            content(reduceMotion ? value : isMoving ? steady.shown(at: context.date) : steady.value)
        }
        .onChange(of: [value, rate]) {
            steady.set(value, rate: rate, at: .now)
        }
        .onChange(of: steady.catchUpStart) { isCatchingUp = true }
        .task(id: steady.catchUpStart) {
            guard (try? await Task.sleep(for: .seconds(SteadyValue.catchUpDuration))) != nil else { return }
            isCatchingUp = false
        }
    }
}

/// The symbol of the main button, which turns from a triangle into two bars.
struct PlayPauseShape: Shape {
    /// 0 is the triangle, and 1 is the two bars.
    var pause: Double

    var animatableData: Double {
        get { pause }
        set { pause = newValue }
    }

    // The triangle is cut in the middle, so that each half becomes a bar. In parts of the size.
    private static let play: [[CGPoint]] = [
        [CGPoint(x: 0.06, y: 0), CGPoint(x: 0.5, y: 0.25), CGPoint(x: 0.5, y: 0.75), CGPoint(x: 0.06, y: 1)],
        [CGPoint(x: 0.5, y: 0.25), CGPoint(x: 0.94, y: 0.5), CGPoint(x: 0.94, y: 0.5), CGPoint(x: 0.5, y: 0.75)]
    ]
    private static let bars: [[CGPoint]] = [
        [CGPoint(x: 0.1, y: 0), CGPoint(x: 0.36, y: 0), CGPoint(x: 0.36, y: 1), CGPoint(x: 0.1, y: 1)],
        [CGPoint(x: 0.64, y: 0), CGPoint(x: 0.9, y: 0), CGPoint(x: 0.9, y: 1), CGPoint(x: 0.64, y: 1)]
    ]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (from, to) in zip(Self.play, Self.bars) {
            path.addLines(zip(from, to).map { start, end in
                CGPoint(
                    x: rect.minX + rect.width * (start.x + (end.x - start.x) * pause),
                    y: rect.minY + rect.height * (start.y + (end.y - start.y) * pause)
                )
            })
            path.closeSubpath()
        }
        return path
    }
}
