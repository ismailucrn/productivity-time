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
        false ? nil : .timingCurve(0.22, 0.8, 0.24, 1, duration: duration * (ProcessInfo.processInfo.environment["SLOW_MOTION"] == nil ? 1 : 12))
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
    @State private var hasSettled = false

    var body: some View {
        Capsule()
            .fill(color)
            .matchedGeometryEffect(id: id, in: namespace, isSource: false)
            // It first covers the whole row, and should not be seen to shrink from that.
            .transaction { if !hasSettled { $0.animation = nil } }
            .task { hasSettled = true }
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
