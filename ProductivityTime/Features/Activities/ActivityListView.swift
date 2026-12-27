import SwiftUI

/// The bar at the bottom of the window that lists the activities.
struct ActivityDockView: View {
    @EnvironmentObject private var model: AppModel
    @State private var name = ""
    @State private var activityPendingRename: Activity?
    @State private var renamedActivityName = ""
    @State private var activityPendingDeletion: Activity?
    @Namespace private var choice

    var body: some View {
        HStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(model.activities) { activity in
                            HStack(spacing: 2) {
                                item(for: activity)
                                if activity.id == model.displayedActivity?.id { actionsMenu(for: activity) }
                            }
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
                }
                .scrollIndicators(.never)
                .clipShape(Capsule())
                .onChange(of: model.displayedActivity?.id) { _, id in
                    if let id { withAnimation(Motion.selection) { proxy.scrollTo(id) } }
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
            .onSubmit(addActivity)
            .accessibilityIdentifier("activity.name")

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
            foreground: isDisplayed ? .panel : .white,
            horizontalPadding: 16,
            fontSize: 15
        ))
        .slidingBackgroundTarget(activity.id, in: choice)
        .contextMenu { actions(for: activity) }
        .accessibilityLabel(activity.name.value)
        .accessibilityValue([isActive ? "Active session" : nil, activity.isPinned ? "Pinned" : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isDisplayed ? .isSelected : [])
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

    private func addActivity() {
        guard !name.isEmpty else { return }
        perform {
            try withAnimation(Motion.selection) {
                let activity = try model.createActivity(named: name)
                model.selectActivity(activity.id)
            }
            name = ""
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
