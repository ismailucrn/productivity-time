import AppKit
import Combine
import SwiftUI

struct TimerPanelView: View {
    @EnvironmentObject private var model: AppModel
    let palette: ActivityPalette
    @Binding var openPanel: SidePanelKind?
    @State private var isTimerMode = false
    @State private var minutes = 25
    @State private var minutesText = "25"
    @State private var asksAboutSleep = false
    @Namespace private var modeChoice
    @Namespace private var presetChoice

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Spacer(minLength: 8)
            if model.displayedActivity == nil && model.activeSession == nil {
                emptyState
                    .transition(SoftTransition())
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    title
                    clock
                }
                .layoutPriority(1)
                .transition(SoftTransition())
            }
            controls
                .padding(.top, model.displayedActivity == nil ? 28 : 12)
            if offeredSleep > .zero {
                sleepOffer
                    .padding(.top, 12)
            } else if model.activeSession?.mode == .stopwatch {
                Text("Complete to record this session. Discard to cancel without saving.")
                    .font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
            if let error = model.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .background(translucent, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.top, 12)
                    .accessibilityIdentifier("timer.error")
            }
            Spacer(minLength: 16)
        }
        .padding(.horizontal, 48)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .animation(Motion.session, value: model.activeSession?.state)
        .onAppear { synchronizeActiveSessionConfiguration() }
        .onChange(of: model.activeSession?.id) { _, _ in
            synchronizeActiveSessionConfiguration()
        }
        .alert("Take Out the Sleep?", isPresented: $asksAboutSleep) {
            Button("Take Out") { complete(takingOutSleep: true) }
            Button("Keep") { complete(takingOutSleep: false) }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Your Mac slept for \(SessionPresentation.compactDurationText(for: offeredSleep)) during this session. The session is recorded after you choose.")
        }
    }

    private var ink: Color { Color(hex: palette.ink) }
    private var translucent: Color { .white.opacity(0.55) }

    private var offeredSleep: Duration { model.activeSession?.offeredSleep ?? .zero }

    /// Stays until it is answered, and the stopwatch goes on meanwhile.
    private var sleepOffer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { sleepOfferContent }
            VStack(alignment: .leading, spacing: 8) { sleepOfferContent }
        }
        .padding(.vertical, 10)
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .background(translucent, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sleep.offer")
    }

    @ViewBuilder
    private var sleepOfferContent: some View {
        Label("Your Mac slept for \(SessionPresentation.compactDurationText(for: offeredSleep)).", systemImage: "moon.zzz.fill")
            .font(.system(size: 15, weight: .bold))
            .fixedSize()
            .accessibilityIdentifier("sleep.text")
        HStack(spacing: 4) {
            Button("Take Out") { perform { try model.decideSleep(takeOut: true) } }
                .buttonStyle(PillButtonStyle(background: ink, foreground: .white, height: 40, horizontalPadding: 18, fontSize: 14))
                .help("Take this time out of the session")
                .accessibilityIdentifier("sleep.takeOut")
            Button("Keep") { perform { try model.decideSleep(takeOut: false) } }
                .buttonStyle(PillButtonStyle(foreground: ink, height: 40, horizontalPadding: 16, fontSize: 14))
                .help("Keep this time in the session")
                .accessibilityIdentifier("sleep.keep")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Spacer()
            HStack(spacing: 2) {
                modeButton("Stopwatch", isTimer: false)
                modeButton("Timer", isTimer: true)
            }
            .background {
                SlidingBackground(id: isTimerMode, namespace: modeChoice, color: .panel)
                    .opacity(model.activeSession == nil ? 1 : 0.4)
            }
            .padding(3)
            .background(translucent, in: Capsule())
            .disabled(model.activeSession != nil)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Mode")
            .accessibilityIdentifier("timer.mode")

            panelButton("Summary", systemImage: "chart.bar.fill", panel: .summary)
                .accessibilityIdentifier("summary.show")
            panelButton("History", systemImage: "clock.arrow.circlepath", panel: .history)
                .accessibilityIdentifier("history.show")
        }
        .padding(.top, 6)
        .padding(.trailing, -28)
    }

    private func panelButton(_ title: String, systemImage: String, panel: SidePanelKind) -> some View {
        let isOpen = openPanel == panel
        return Button { openPanel = isOpen ? nil : panel } label: {
            Image(systemName: systemImage)
        }
        .buttonStyle(PillButtonStyle(
            background: isOpen ? .panel : translucent,
            foreground: isOpen ? .white : ink,
            height: 44,
            horizontalPadding: 0
        ))
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    private func modeButton(_ title: String, isTimer: Bool) -> some View {
        let isSelected = isTimerMode == isTimer
        return Button(title) { withAnimation(Motion.selection) { isTimerMode = isTimer } }
            .buttonStyle(PillButtonStyle(
                foreground: isSelected ? .white : .panel,
                height: 38,
                horizontalPadding: 18,
                fontSize: 14
            ))
            .slidingBackgroundTarget(isTimer, in: modeChoice)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier(isTimer ? "timer.mode.timer" : "timer.mode.stopwatch")
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose an Activity")
                .font(.system(size: 52, weight: .heavy).width(.expanded))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Text("Select or add an activity below to begin.")
                .font(.system(size: 18, weight: .semibold))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timer.empty")
    }

    private var title: some View {
        let name = model.activeSession?.title ?? model.displayedActivity?.name.value ?? ""
        return HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(name)
                .font(.system(size: 34, weight: .heavy).width(.expanded))
                .lineLimit(1)
                .accessibilityIdentifier("timer.title")
                // A new text for each name, because a text that changes its width is cut off meanwhile.
                .id(name)
                .transition(SoftTransition())
            statusText
                .font(.system(size: 18, weight: .semibold))
                .fixedSize()
                .accessibilityIdentifier("timer.status")
        }
        // Moves as one, so that a text that fades out stays in line.
        .geometryGroup()
    }

    @ViewBuilder
    private var statusText: some View {
        if let session = model.activeSession {
            if session.mode == .timer, session.state == .running {
                TimerEndText(counter: model.counter)
            } else {
                Text(SessionPresentation.timerStateText(session.state))
            }
        } else {
            Text(isTimerMode ? "\(minutes) min timer" : "Stopwatch")
        }
    }

    /// Before a timer starts, the clock shows the duration it is set to.
    private var clock: some View {
        LargeClock(
            counter: model.counter,
            configured: model.activeSession == nil && isTimerMode ? .seconds(minutes * 60) : nil
        )
    }

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { controlGroups }
            VStack(alignment: .leading, spacing: 12) { controlGroups }
        }
    }

    @ViewBuilder
    private var controlGroups: some View {
        Button(action: primaryAction) {
            PrimaryLabel(title: primaryTitle, isRunning: model.activeSession?.state == .running)
            .frame(minWidth: 96)
        }
        .buttonStyle(PillButtonStyle(background: ink, foreground: .white, height: 60, horizontalPadding: 28, fontSize: 19))
        .accessibilityLabel(primaryTitle)
        .accessibilityIdentifier("timer.primary")
        .disabled(model.activeSession == nil && model.selectedActivityID == nil)

        if model.activeSession?.mode == .stopwatch {
            HStack(spacing: 6) {
                Button("Complete Session") {
                    if offeredSleep > .zero { asksAboutSleep = true } else { perform { try model.reset() } }
                }
                    .buttonStyle(PillButtonStyle(background: translucent, foreground: ink, height: 52))
                    .accessibilityIdentifier("timer.complete")
                Button("Discard", role: .destructive) { perform { try model.cancel() } }
                    .buttonStyle(PillButtonStyle(foreground: ink, height: 52))
                    .accessibilityIdentifier("timer.discard")
            }
            .transition(SoftTransition(enteringFrom: -10))
        } else if model.activeSession?.mode == .timer {
            Button("Cancel Timer", role: .destructive) { perform { try model.cancel() } }
                .buttonStyle(PillButtonStyle(foreground: ink, height: 52))
                .accessibilityIdentifier("timer.cancel")
                .transition(SoftTransition(enteringFrom: -10))
        } else if isTimerMode {
            HStack(spacing: 6) {
                ForEach(presets, id: \.self) { preset in
                    Button("\(preset) min") { withAnimation(Motion.selection) { minutes = preset } }
                        .buttonStyle(PillButtonStyle(
                            foreground: minutes == preset ? .white : ink,
                            horizontalPadding: 16
                        ))
                        .slidingBackgroundTarget(preset, in: presetChoice)
                        .accessibilityLabel(minutes == preset ? "\(preset) minutes, selected" : "\(preset) minutes")
                }
            }
            .background {
                if presets.contains(minutes) {
                    SlidingBackground(id: minutes, namespace: presetChoice, color: .panel)
                }
            }
            .transition(SoftTransition(enteringFrom: -10))
            customDuration
                .transition(SoftTransition(enteringFrom: -10))
        }
    }

    private let presets = [5, 25, 50]

    private var customDuration: some View {
        HStack(spacing: 4) {
            durationStep("minus", label: "Shorter", change: -1)
            // Bound to text so that Start uses what is typed, without waiting for Return.
            TextField("Minutes", text: $minutesText)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .font(.system(size: 16, weight: .bold))
                .monospacedDigit()
                .frame(width: 48)
                .accessibilityLabel("Duration in minutes")
                .accessibilityIdentifier("timer.duration")
            durationStep("plus", label: "Longer", change: 1)
        }
        .background(translucent, in: Capsule())
        .onAppear { minutesText = String(minutes) }
        .onChange(of: minutesText) { _, text in
            guard let value = Int(text) else { return }
            minutes = TimerPanelPresentation.clampedMinutes(value)
            if minutes != value { minutesText = String(minutes) }
        }
        .onChange(of: minutes) { _, value in
            if Int(minutesText) != value { minutesText = String(value) }
        }
    }

    private func durationStep(_ systemImage: String, label: String, change: Int) -> some View {
        Button { minutes = TimerPanelPresentation.clampedMinutes(minutes + change) } label: {
            Image(systemName: systemImage)
        }
        .buttonStyle(PillButtonStyle(foreground: ink, horizontalPadding: 0))
        .buttonRepeatBehavior(.enabled)
        .help(label)
        .accessibilityLabel(label)
    }

    private var primaryTitle: String {
        switch model.activeSession?.state {
        case .running: "Pause"
        case .paused: "Resume"
        default: "Start"
        }
    }

    private func primaryAction() {
        do {
            switch model.activeSession?.state {
            case .running: try model.pause()
            case .paused: try model.resume()
            default:
                guard let activityID = model.selectedActivityID else { return }
                if isTimerMode { try model.startTimer(for: activityID, duration: .seconds(minutes * 60)) }
                else { try model.startStopwatch(for: activityID) }
            }
        } catch {
            model.record(error)
        }
    }

    private func complete(takingOutSleep: Bool) {
        perform {
            try model.decideSleep(takeOut: takingOutSleep)
            try model.reset()
        }
    }

    private func perform(_ operation: () throws -> Void) {
        do {
            try operation()
        } catch {
            model.record(error)
        }
    }

    private func synchronizeActiveSessionConfiguration() {
        guard let activeSession = model.activeSession else { return }
        isTimerMode = activeSession.mode == .timer
        minutes = TimerPanelPresentation.configuredMinutes(
            from: activeSession.configuredDuration,
            fallback: minutes
        )
    }
}

/// The large digits. Apart from the panel, because they change every second.
private struct LargeClock: View {
    @ObservedObject var counter: SessionCounter
    /// Shown instead of the counter.
    let configured: Duration?

    var body: some View {
        let text = SessionPresentation.largeClockText(for: configured ?? counter.duration)
        return GeometryReader { proxy in
            // The divisors are the approximate width of the text in ems.
            let size = min(280, proxy.size.height, proxy.size.width / (text.count > 5 ? 4.9 : 3.7))
            Text(text)
                .font(.system(size: max(40, size), weight: .heavy).width(.expanded))
                .monospacedDigit()
                .tracking(-0.03 * size)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                // The digits roll when another duration is chosen. Ticks are not animated.
                .contentTransition(.numericText())
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
                .accessibilityIdentifier("timer.duration.display")
        }
        .frame(minHeight: 90, maxHeight: 250)
    }
}

/// When the running timer ends.
private struct TimerEndText: View {
    @ObservedObject var counter: SessionCounter

    var body: some View {
        // Presentation only: the engine decides when the timer completes.
        let end = Date.now.addingTimeInterval(counter.duration.timeInterval)
        Text("Ends at \(end, format: .dateTime.hour().minute())")
    }
}

/// The symbol and the title of the main button.
private struct PrimaryLabel: View {
    let title: String
    let isRunning: Bool
    // A button updates its label without animation when it is clicked, so the label follows on its own.
    @State private var shownTitle: String
    @State private var pause: Double

    init(title: String, isRunning: Bool) {
        self.title = title
        self.isRunning = isRunning
        _shownTitle = State(initialValue: title)
        _pause = State(initialValue: isRunning ? 1 : 0)
    }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                PlayPauseShape(pause: pause)
                // Rounds the corners.
                PlayPauseShape(pause: pause).stroke(style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            }
            .frame(width: 15, height: 15)
            .padding(1)
            .accessibilityHidden(true)
            Text(shownTitle)
                .fixedSize()
                .id(shownTitle)
                .transition(SoftTransition())
        }
        .geometryGroup()
        .onChange(of: title) { _, title in
            withAnimation(Motion.session) {
                shownTitle = title
                pause = isRunning ? 1 : 0
            }
        }
    }
}

@MainActor
struct WindowVisibilityState: Equatable {
    let appIsActive: Bool
    let windowIsKey: Bool
    let windowIsVisible: Bool
    let windowIsMiniaturized: Bool
    let windowIsOccluded: Bool
    let isObscuredBySheet: Bool

    var keepsCounterVisible: Bool {
        appIsActive && windowIsKey && windowIsVisible && !windowIsMiniaturized && !windowIsOccluded && !isObscuredBySheet
    }

    var isOnScreen: Bool { windowIsVisible && !windowIsMiniaturized && !windowIsOccluded }

    static let visible = WindowVisibilityState(appIsActive: true, windowIsKey: true, windowIsVisible: true, windowIsMiniaturized: false, windowIsOccluded: false, isObscuredBySheet: false)
    static let inactive = WindowVisibilityState(appIsActive: false, windowIsKey: true, windowIsVisible: true, windowIsMiniaturized: false, windowIsOccluded: false, isObscuredBySheet: false)
    static let occluded = WindowVisibilityState(appIsActive: true, windowIsKey: true, windowIsVisible: true, windowIsMiniaturized: false, windowIsOccluded: true, isObscuredBySheet: false)
    static let hidden = WindowVisibilityState(appIsActive: false, windowIsKey: false, windowIsVisible: false, windowIsMiniaturized: false, windowIsOccluded: true, isObscuredBySheet: false)

    static func fromSystem(window: NSWindow?) -> WindowVisibilityState {
        guard let window else { return .hidden }
        return WindowVisibilityState(
            appIsActive: NSApp.isActive,
            windowIsKey: window.isKeyWindow,
            windowIsVisible: window.isVisible,
            windowIsMiniaturized: window.isMiniaturized,
            windowIsOccluded: !window.occlusionState.contains(.visible),
            isObscuredBySheet: window.attachedSheet != nil
        )
    }
}

@MainActor
final class WindowVisibilityObserver: ObservableObject {
    /// Whether any part of the window can be seen, also while another app is in front.
    @Published private(set) var isOnScreen = true
    private weak var model: AppModel?
    private weak var window: NSWindow?
    private var notificationTokens: [NSObjectProtocol] = []
    private let stateProvider: @MainActor (NSWindow?) -> WindowVisibilityState

    init(_ stateProvider: @escaping @MainActor (NSWindow?) -> WindowVisibilityState = WindowVisibilityState.fromSystem) {
        self.stateProvider = stateProvider
    }

    isolated deinit {
        let center = NotificationCenter.default
        notificationTokens.forEach(center.removeObserver)
    }

    func bind(model: AppModel) {
        self.model = model
        updateFromSystemState()
    }

    func attach(to window: NSWindow?) {
        guard self.window !== window else { return }
        removeNotifications()
        self.window = window
        guard window != nil else {
            update(state: .hidden)
            return
        }

        let center = NotificationCenter.default
        let appNames: [Notification.Name] = [
            NSApplication.didBecomeActiveNotification,
            NSApplication.didResignActiveNotification
        ]
        let windowNames: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.willBeginSheetNotification,
            NSWindow.didEndSheetNotification
        ]
        notificationTokens = appNames.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.updateFromSystemState() }
            }
        }
        notificationTokens += windowNames.map { name in
            center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.updateFromSystemState() }
            }
        }
        updateFromSystemState()
    }

    func update(state: WindowVisibilityState) {
        model?.setCounterVisible(state.keepsCounterVisible)
        if isOnScreen != state.isOnScreen { isOnScreen = state.isOnScreen }
    }

    private func updateFromSystemState() {
        update(state: stateProvider(window))
    }

    private func removeNotifications() {
        let center = NotificationCenter.default
        notificationTokens.forEach(center.removeObserver)
        notificationTokens.removeAll()
    }
}

extension EnvironmentValues {
    private struct IsWindowOnScreenKey: EnvironmentKey { static let defaultValue = true }

    /// Movement that nobody can see stops while this is false.
    var isWindowOnScreen: Bool {
        get { self[IsWindowOnScreenKey.self] }
        set { self[IsWindowOnScreenKey.self] = newValue }
    }
}

struct WindowVisibilityAttachment: NSViewRepresentable {
    let observer: WindowVisibilityObserver

    func makeNSView(context: Context) -> VisibilityAttachmentView {
        VisibilityAttachmentView(observer: observer)
    }

    func updateNSView(_ nsView: VisibilityAttachmentView, context: Context) {
        nsView.observer = observer
        observer.attach(to: nsView.window)
    }
}

private final class VisibilityAttachmentView: NSView {
    weak var observer: WindowVisibilityObserver?

    init(observer: WindowVisibilityObserver) {
        self.observer = observer
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observer?.attach(to: window)
    }
}
