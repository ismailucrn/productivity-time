import AppKit
import SwiftUI

/// The bar at the bottom of the window that lists the activities.
struct ActivityDockView: View {
    @EnvironmentObject private var model: AppModel
    @State private var name = ""
    @State private var activityPendingRename: Activity?
    @State private var renamedActivityName = ""
    @State private var activityPendingDeletion: Activity?
    @Namespace private var choice
    @FocusState private var isNaming: Bool
    @State private var widths: [UUID: CGFloat] = [:]
    @State private var drag: ActivityDrag?
    /// Where the drag began, among the activities.
    @State private var dragStart: CGFloat = 0
    /// Also turns false when the system cancels the drag.
    @GestureState private var isDragging = false

    private static let spacing: CGFloat = 6
    private static let dragSpace = "activities"

    var body: some View {
        HStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: Self.spacing) {
                        ForEach(model.activities) { activity in
                            HStack(spacing: 2) {
                                item(for: activity)
                                    .highPriorityGesture(dragGesture(for: activity, scroll: proxy))
                                if activity.id == model.displayedActivity?.id { actionsMenu(for: activity) }
                            }
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths[activity.id] = $0 }
                            // Covers the activities that it passes over.
                            .background(drag?.id == activity.id ? Color.panel : .clear, in: Capsule())
                            .offset(x: drag?.offset(of: activity.id) ?? 0)
                            .animation(drag?.id == activity.id ? nil : Motion.selection, value: drag?.destinationID)
                            .zIndex(drag?.id == activity.id ? 1 : 0)
                            .id(activity.id)
                        }
                    }
                    .background(alignment: .leading) {
                        if let activity = model.displayedActivity {
                            SlidingBackground(
                                id: activity.id,
                                namespace: choice,
                                color: Color(hex: ActivityPalette.palette(for: activity).fill)
                            )
                        }
                    }
                    .coordinateSpace(.named(Self.dragSpace))
                }
                .scrollIndicators(.never)
                .clipShape(Capsule())
                .onChange(of: model.displayedActivity?.id) { _, id in
                    if let id { withAnimation(Motion.selection) { proxy.scrollTo(id) } }
                }
                .onChange(of: isDragging) { _, isDragging in
                    if !isDragging, drag != nil { withAnimation(Motion.selection) { drag = nil } }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            TextField(
                "New activity",
                text: $name,
                prompt: Text("New activity").foregroundStyle(Color.panelSecondaryText)
            )
            .textFieldStyle(.plain)
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 12)
            .frame(width: 140)
            .focused($isNaming)
            .onSubmit(addActivity)
            .accessibilityIdentifier("activity.name")
            .background(TypingOnlyWhenAsked())

            Button(action: addActivity) {
                Image(systemName: "plus")
            }
            .buttonStyle(PillButtonStyle(background: .panelControl, foreground: .white, horizontalPadding: 0))
            .help("Add activity")
            .accessibilityLabel("Add activity")
            .accessibilityIdentifier("activity.add")
        }
        .padding(8)
        .foregroundStyle(.white)
        .background(Color.panel, in: Capsule())
        .environment(\.colorScheme, .dark)
        .alert("Rename Activity", isPresented: Binding(get: { activityPendingRename != nil }, set: { isPresented in
            if !isPresented { activityPendingRename = nil }
        })) {
            TextField("Activity name", text: $renamedActivityName)
                .accessibilityIdentifier("activity.rename.name")
            Button("Rename") { renameActivity() }
                .accessibilityIdentifier("activity.rename.confirm")
            Button("Cancel", role: .cancel) { activityPendingRename = nil }
        } message: {
            Text("Choose a new name for \(activityPendingRename?.name.value ?? "this activity").")
        }
        .alert("Delete Activity?", isPresented: Binding(get: { activityPendingDeletion != nil }, set: { isPresented in
            if !isPresented { activityPendingDeletion = nil }
        })) {
            Button("Delete", role: .destructive) { deleteActivity() }
                .accessibilityIdentifier("activity.delete.confirm")
            Button("Cancel", role: .cancel) { activityPendingDeletion = nil }
        } message: {
            Text("Delete \(activityPendingDeletion?.name.value ?? "this activity")? This cannot be undone.")
        }
    }

    private func item(for activity: Activity) -> some View {
        let isDisplayed = activity.id == model.displayedActivity?.id
        let isActive = activity.id == model.activeSession?.activityID
        let fill = Color(hex: ActivityPalette.palette(for: activity).fill)
        let isDragged = activity.id == drag?.id
        return Button {
            // The window shows the active session until it ends.
            if model.activeSession == nil { withAnimation(Motion.selection) { model.selectActivity(activity.id) } }
        } label: {
            HStack(spacing: 9) {
                Circle()
                    .fill(isDisplayed ? Color.panel : fill)
                    .frame(width: 12, height: 12)
                Text(activity.name.value)
                if activity.isPinned {
                    Image(systemName: "pin.fill").font(.system(size: 11))
                }
            }
        }
        .buttonStyle(PillButtonStyle(
            background: isDragged ? (isDisplayed ? fill : .panelControl) : .clear,
            foreground: isDisplayed ? .panel : .white,
            horizontalPadding: 16,
            fontSize: 15
        ))
        .slidingBackgroundTarget(activity.id, in: choice)
        .contextMenu { actions(for: activity) }
        .accessibilityLabel(activity.name.value)
        .accessibilityValue([isActive ? "Active session" : nil, activity.isPinned ? "Pinned" : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isDisplayed ? .isSelected : [])
        .accessibilityActions {
            if let id = neighbor(of: activity, at: -1) { Button("Move Left") { move(activity.id, toPlaceOf: id) } }
            if let id = neighbor(of: activity, at: 1) { Button("Move Right") { move(activity.id, toPlaceOf: id) } }
        }
        .accessibilityIdentifier("activity.item")
    }

    /// A visible way to the actions of the right-click menu.
    private func actionsMenu(for activity: Activity) -> some View {
        Menu {
            actions(for: activity)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(PillButtonStyle(foreground: .white, height: 36, horizontalPadding: 0))
        .fixedSize()
        .help("Pin, rename or delete \(activity.name.value)")
        .accessibilityLabel("Actions for \(activity.name.value)")
        .accessibilityIdentifier("activity.actions")
    }

    @ViewBuilder
    private func actions(for activity: Activity) -> some View {
        Button(activity.isPinned ? "Unpin" : "Pin") { setPinned(activity, isPinned: !activity.isPinned) }
        Button("Rename") { beginRename(activity) }
        Button("Delete", role: .destructive) { activityPendingDeletion = activity }
            .disabled(activity.id == model.activeSession?.activityID)
    }

    /// The activities that one can trade places with: the pinned ones stay before the others.
    private func group(of activity: Activity) -> [UUID] {
        model.activities.filter { $0.isPinned == activity.isPinned }.map(\.id)
    }

    private func neighbor(of activity: Activity, at distance: Int) -> UUID? {
        let group = group(of: activity)
        guard let index = group.firstIndex(of: activity.id), group.indices.contains(index + distance) else { return nil }
        return group[index + distance]
    }

    private func dragGesture(for activity: Activity, scroll: ScrollViewProxy) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.dragSpace))
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { value in
                if drag?.id != activity.id {
                    dragStart = value.startLocation.x
                    drag = ActivityDrag(id: activity.id, among: group(of: activity), widths: widths, spacing: Self.spacing)
                }
                let previousDestination = drag?.destinationID
                drag?.translation = value.location.x - dragStart
                // Brings the places near the edge into view when there are more activities than fit.
                if let destination = drag?.destinationID, destination != previousDestination {
                    withAnimation(Motion.selection) { scroll.scrollTo(destination) }
                }
            }
            .onEnded { _ in
                let destination = drag?.destinationID
                withAnimation(Motion.selection) {
                    drag = nil
                    if let destination { move(activity.id, toPlaceOf: destination) }
                }
            }
    }

    private func move(_ id: UUID, toPlaceOf otherID: UUID) {
        perform { try withAnimation(Motion.selection) { try model.moveActivity(id, toPlaceOf: otherID) } }
    }

    private func addActivity() {
        guard !name.isEmpty else {
            isNaming = true
            return
        }
        perform {
            try withAnimation(Motion.selection) {
                let activity = try model.createActivity(named: name)
                model.selectActivity(activity.id)
            }
            name = ""
            isNaming = false
        }
    }

    private func beginRename(_ activity: Activity) {
        activityPendingRename = activity
        renamedActivityName = activity.name.value
    }

    private func renameActivity() {
        guard let activity = activityPendingRename else { return }
        perform {
            try model.renameActivity(activity.id, to: renamedActivityName)
            activityPendingRename = nil
        }
    }

    private func deleteActivity() {
        guard let activity = activityPendingDeletion else { return }
        perform {
            try withAnimation(Motion.selection) { try model.deleteActivity(activity.id) }
            activityPendingDeletion = nil
        }
    }

    private func setPinned(_ activity: Activity, isPinned: Bool) {
        perform { try model.setActivityPinned(activity.id, isPinned: isPinned) }
    }

    private func perform(_ operation: () throws -> Void) {
        do {
            try operation()
        } catch {
            model.record(error)
        }
    }
}

/// An activity on its way to another place in its row, while the ones it passes make room.
struct ActivityDrag {
    let id: UUID
    var translation: CGFloat = 0
    private let ids: [UUID]
    private let widths: [CGFloat]
    private let source: Int
    private let spacing: CGFloat

    init?(id: UUID, among ids: [UUID], widths: [UUID: CGFloat], spacing: CGFloat) {
        guard let source = ids.firstIndex(of: id) else { return nil }
        self.id = id
        self.ids = ids
        self.widths = ids.map { widths[$0] ?? 0 }
        self.source = source
        self.spacing = spacing
    }

    /// The activity whose place it takes when it is dropped now. Nil for its own place.
    var destinationID: UUID? {
        destination == source ? nil : ids[destination]
    }

    func offset(of id: UUID) -> CGFloat {
        guard let index = ids.firstIndex(of: id) else { return 0 }
        if index == source { return ownOffset }
        let room = widths[source] + spacing
        if index > source, index <= destination { return -room }
        if index < source, index >= destination { return room }
        return 0
    }

    /// It does not leave the row.
    private var ownOffset: CGFloat {
        let end = leadingEdge(of: ids.count - 1) + widths[ids.count - 1] - widths[source]
        return min(max(translation, -leadingEdge(of: source)), end - leadingEdge(of: source))
    }

    /// It takes a place once it covers half of the activity there.
    private var destination: Int {
        let leading = leadingEdge(of: source) + ownOffset
        let trailing = leading + widths[source]
        if ownOffset < 0 { return ids.indices.first { $0 < source && leading < middle(of: $0) } ?? source }
        return ids.indices.last { $0 > source && trailing > middle(of: $0) } ?? source
    }

    private func leadingEdge(of index: Int) -> CGFloat {
        widths[..<index].reduce(0) { $0 + $1 + spacing }
    }

    private func middle(of index: Int) -> CGFloat {
        leadingEdge(of: index) + widths[index] / 2
    }
}

/// Goes behind a text field, so that it takes the keyboard only after a click or Tab and gives it back on a click elsewhere.
///
/// By itself, macOS starts typing in the first field of a window as soon as it opens, and stays there.
private struct TypingOnlyWhenAsked: NSViewRepresentable {
    func makeNSView(context: Context) -> RestingFocusView { RestingFocusView() }
    func updateNSView(_ nsView: RestingFocusView, context: Context) {}
}

/// Holds the keyboard focus of the window while nobody types in the field in front of it.
private final class RestingFocusView: NSView {
    private var clickMonitor: Any?

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        guard let window else { return }
        window.initialFirstResponder = self
        // The window can come back later with the same field.
        NotificationCenter.default.addObserver(self, selector: #selector(rest), name: NSWindow.willCloseNotification, object: window)
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.restAfterClickElsewhere(event)
            return event
        }
    }

    @objc private func rest() {
        window?.makeFirstResponder(self)
    }

    private func restAfterClickElsewhere(_ event: NSEvent) {
        guard let window, event.window === window,
              let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
              let field = editor.delegate as? NSView,
              convert(field.bounds, from: field).intersects(bounds),
              !bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        rest()
    }
}
