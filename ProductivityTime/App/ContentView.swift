import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var openPanel: SidePanelKind?
    @StateObject private var windowVisibility = WindowVisibilityObserver()
    @State private var hasRoomForWideSummary = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                TimerPanelView(palette: palette, openPanel: $openPanel.animation(Motion.selection))
                ActivityDockView()
                    .padding([.horizontal, .bottom], 14)
            }
            if let openPanel {
                ZStack(alignment: .trailing) { panel(openPanel) }
                    .frame(width: width(of: openPanel), alignment: .trailing)
                    .frame(maxHeight: .infinity)
                    .background(Color.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 28))
                    .padding([.vertical, .trailing], 12)
                    .ignoresSafeArea(.container, edges: .top)
                    .transition(SoftTransition(enteringFrom: 28, leavingTo: 28))
            }
        }
        .foregroundStyle(Color(hex: palette.ink))
        .background { background.ignoresSafeArea() }
        .environment(\.isWindowOnScreen, windowVisibility.isOnScreen)
        .background(WindowVisibilityAttachment(observer: windowVisibility))
        .onAppear { windowVisibility.bind(model: model) }
        .onDisappear { windowVisibility.update(state: .hidden) }
        .frame(minWidth: 820, minHeight: 560)
        .onGeometryChange(for: Bool.self) { proxy in
            SummaryPresentation.isWide(windowWidth: proxy.size.width)
        } action: { hasRoomForWideSummary = $0 }
        // The palettes are light in both system appearances.
        .preferredColorScheme(.light)
        .alert("Resume previous session?", isPresented: Binding(get: { model.restorableSession != nil }, set: { _ in })) {
            Button("Resume") { perform { try model.resumeRestoredSession() } }.accessibilityIdentifier("restore.resume")
            Button("Discard", role: .destructive) { perform { try model.discardRestoredSession() } }.accessibilityIdentifier("restore.discard")
        } message: {
            Text("The saved session was paused when the app quit.")
        }
    }

    @ViewBuilder
    private func panel(_ kind: SidePanelKind) -> some View {
        switch kind {
        case .summary:
            SummaryView(isWide: hasRoomForWideSummary, onClose: closePanel)
                .frame(width: width(of: kind))
                .transition(SoftTransition(enteringFrom: -10))
        case .history:
            HistoryView(onClose: closePanel)
                .frame(width: width(of: kind))
                .transition(SoftTransition(enteringFrom: 10))
        }
    }

    /// The panels keep their own width while one replaces the other.
    private func width(of kind: SidePanelKind) -> CGFloat {
        kind == .summary && hasRoomForWideSummary ? SummaryPresentation.wideWidth : 360
    }

    private func closePanel() {
        withAnimation(Motion.selection) { openPanel = nil }
    }

    private var background: some View {
        ZStack {
            // Stays behind both, so that the window does not shine through while one replaces the other.
            Color(hex: palette.ground)
            if let session = model.activeSession, session.mode == .stopwatch {
                StopwatchBackground(counter: model.counter, isRunning: session.state == .running, palette: palette)
                    .id(session.id)
            } else {
                TimerBackground(counter: model.counter, session: model.activeSession, palette: palette)
            }
        }
        .animation(Motion.session, value: model.activeSession?.id)
    }

    private var palette: ActivityPalette { .palette(for: model.displayedActivity) }

    private func perform(_ operation: () throws -> Void) {
        do {
            try operation()
        } catch {
            model.record(error)
        }
    }
}

/// The background of the window during a stopwatch session.
private struct StopwatchBackground: View {
    @ObservedObject var counter: SessionCounter
    let isRunning: Bool
    let palette: ActivityPalette

    var body: some View {
        StopwatchRingsView(seconds: counter.duration.timeInterval, isRunning: isRunning, palette: palette)
    }
}

/// The background of the window during a timer, which fills up, and without a session.
private struct TimerBackground: View {
    @ObservedObject var counter: SessionCounter
    let session: ActiveSessionPresentation?
    let palette: ActivityPalette
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { proxy in
            Color(hex: palette.ground)
                .overlay(alignment: .bottom) {
                    SteadyMotion(
                        value: level,
                        rate: rate,
                        framesPerSecond: SteadyValue.framesPerSecond(pixelsPerSecond: rate * proxy.size.height * displayScale)
                    ) { level in
                        Color(hex: palette.fill)
                            .frame(height: proxy.size.height * min(1, max(0, level)))
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
        }
        .accessibilityHidden(true)
    }

    private var level: Double {
        guard let session else { return 0 }
        return TimerPanelPresentation.fillLevel(displayed: counter.duration, configured: session.configuredDuration)
    }

    /// How much the level rises in a second.
    private var rate: Double {
        guard let session, session.state == .running, let total = session.configuredDuration?.timeInterval, total > 0 else { return 0 }
        return 1 / total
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
    static let panelTrack = Color(hex: 0x24242C)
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

/// The panels that open on the right, one at a time.
enum SidePanelKind {
    case summary
    case history
}

/// The content of the dark panel on the right, with its title and close button.
struct SidePanel<Content: View>: View {
    let title: String
    /// The start of the accessibility identifiers, as in "history.close".
    let identifier: String
    let onClose: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: 26, weight: .heavy).width(.expanded))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(PillButtonStyle(background: .panelControl, foreground: .white, height: 44, horizontalPadding: 0))
                .keyboardShortcut(.cancelAction)
                .help("Close \(title)")
                .accessibilityLabel("Close \(title)")
                .accessibilityIdentifier("\(identifier).close")
            }
            content
        }
        .padding(.top, 20)
        .padding(.horizontal, 24)
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title) panel")
        .accessibilityIdentifier("\(identifier).card")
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
