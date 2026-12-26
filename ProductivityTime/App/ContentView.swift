import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingHistory = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                TimerPanelView(palette: palette, showingHistory: $showingHistory)
                ActivityDockView()
                    .padding([.horizontal, .bottom], 14)
            }
            if showingHistory {
                HistoryView { showingHistory = false }
                    .frame(width: 360)
                    .padding([.vertical, .trailing], 12)
                    .ignoresSafeArea(.container, edges: .top)
            }
        }
        .foregroundStyle(Color(hex: palette.ink))
        .background { fillBackground.ignoresSafeArea() }
        .frame(minWidth: 820, minHeight: 560)
        // The palettes are light in both system appearances.
        .preferredColorScheme(.light)
        .alert("Resume previous session?", isPresented: Binding(get: { model.restorableSession != nil }, set: { _ in })) {
            Button("Resume") { perform { try model.resumeRestoredSession() } }.accessibilityIdentifier("restore.resume")
            Button("Discard", role: .destructive) { perform { try model.discardRestoredSession() } }.accessibilityIdentifier("restore.discard")
        } message: {
            Text("The saved session was paused when the app quit.")
        }
    }

    private var fillBackground: some View {
        GeometryReader { proxy in
            Color(hex: palette.ground)
                .overlay(alignment: .bottom) {
                    Color(hex: palette.fill)
                        .frame(height: proxy.size.height * fillLevel)
                }
        }
        .animation(reduceMotion ? nil : .linear(duration: 1), value: fillLevel)
        .accessibilityHidden(true)
    }

    private var palette: ActivityPalette { .palette(for: model.displayedActivity) }

    private var fillLevel: Double {
        guard let session = model.activeSession else { return 0 }
        return TimerPanelPresentation.fillLevel(
            mode: session.mode,
            displayed: model.displayedDuration,
            configured: session.configuredDuration
        )
    }

    private func perform(_ operation: () throws -> Void) {
        do {
            try operation()
        } catch {
            model.record(error)
        }
    }
}

extension AppModel {
    /// The activity the window is about: the running one, or else the selected one.
    var displayedActivity: Activity? {
        guard let id = activeSession?.activityID ?? selectedActivityID else { return nil }
        return activities.first { $0.id == id }
    }
}

extension Color {
    static let panel = Color(hex: 0x15151A)
    static let panelControl = Color(hex: 0x34343E)
    static let panelSecondaryText = Color(hex: 0xB9B9C4)

    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// A rounded button with a flat background.
struct PillButtonStyle: ButtonStyle {
    var background: Color = .clear
    var foreground: Color
    var height: CGFloat = 48
    var horizontalPadding: CGFloat = 20
    var fontSize: CGFloat = 16

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: fontSize, weight: .bold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: height, minHeight: height)
            .foregroundStyle(foreground)
            .background(background, in: Capsule())
            .contentShape(Capsule())
            .contentShape(.focusEffect, Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}
