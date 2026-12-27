import SwiftUI

/// The panel that adds a forgotten session, or corrects the time of a recorded one.
struct SessionEditorView: View {
    private enum Field { case hours, minutes }

    @EnvironmentObject private var model: AppModel
    @State private var draft: SessionDraft
    @FocusState private var focusedField: Field?
    /// Gets the session that was added, if any.
    private let onClose: (_ addedSessionID: UUID?) -> Void

    init(draft: SessionDraft, onClose: @escaping (_ addedSessionID: UUID?) -> Void) {
        _draft = State(initialValue: draft)
        self.onClose = onClose
    }

    var body: some View {
        SidePanel(title: draft.original == nil ? "Add Session" : "Edit Session", identifier: "session-editor", onClose: cancel) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    section("Activity") { activityPicker }
                    section("Duration") { durationFields }
                    section("Finished") { finishedPicker }
                    if let note = draft.original.flatMap({ SessionPresentation.editingNote(deliveries: model.deliveryRecordsBySessionID[$0.id] ?? [:]) }) {
                        Text(note)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.panelSecondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("session-editor.note")
                    }
                    buttons
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.never)
        }
        .onAppear { focusedField = .minutes }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.panelSecondaryText)
                .accessibilityHidden(true)
            content()
        }
    }

    // MARK: Activity

    @ViewBuilder
    private var activityPicker: some View {
        if let original = draft.original {
            activityTile(name: original.titleSnapshot, canChange: false)
                .accessibilityElement(children: .combine)
        } else {
            Menu {
                ForEach(model.activities) { activity in
                    Button(activity.name.value) { draft.activityID = activity.id }
                }
            } label: {
                activityTile(name: activity?.name.value ?? "Choose an activity", canChange: true)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .accessibilityLabel("Activity, \(activity?.name.value ?? "none")")
            .accessibilityIdentifier("session-editor.activity")
        }
    }

    private func activityTile(name: String, canChange: Bool) -> some View {
        let palette = ActivityPalette.palette(for: activity)
        return HStack(spacing: 12) {
            Text(name).lineLimit(1)
            Spacer(minLength: 0)
            if canChange {
                // Hidden, because each visible part of a menu's label becomes a menu of its own for VoiceOver.
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .bold))
                    .accessibilityHidden(true)
            }
        }
        .font(.system(size: 16, weight: .bold))
        .padding(.horizontal, 16)
        .frame(height: 44)
        .foregroundStyle(Color(hex: palette.ink))
        .background(Color(hex: palette.fill), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(RoundedRectangle(cornerRadius: 14))
    }

    private var activity: Activity? { model.activities.first { $0.id == draft.activityID } }

    // MARK: Time

    private var durationFields: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            durationField("Hours", text: $draft.hoursText, field: .hours, identifier: "session-editor.hours")
            unit("hr").padding(.trailing, 6)
            durationField("Minutes", text: $draft.minutesText, field: .minutes, identifier: "session-editor.minutes")
            unit("min")
        }
    }

    private func durationField(_ title: String, text: Binding<String>, field: Field, identifier: String) -> some View {
        TextField(title, text: text, prompt: Text(verbatim: "0"))
            .textFieldStyle(.plain)
            .multilineTextAlignment(.center)
            .font(.system(size: 32, weight: .heavy).width(.expanded))
            .monospacedDigit()
            .focused($focusedField, equals: field)
            .frame(width: 88)
            .padding(.vertical, 8)
            .background(Color.panelControl, in: RoundedRectangle(cornerRadius: 14))
            .accessibilityLabel(title)
            .accessibilityIdentifier(identifier)
    }

    private func unit(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 17, weight: .heavy).width(.expanded))
            .fixedSize()
            .accessibilityHidden(true)
    }

    private var finishedPicker: some View {
        DatePicker("Finished", selection: $draft.completedAt, in: ...Date.now, displayedComponents: [.date, .hourAndMinute])
            .labelsHidden()
            .datePickerStyle(.compact)
            .fixedSize()
            .accessibilityIdentifier("session-editor.finished")
    }

    // MARK: Saving

    private var buttons: some View {
        HStack(spacing: 6) {
            Button(draft.original == nil ? "Add" : "Save", action: save)
                .buttonStyle(PillButtonStyle(background: .white, foreground: .panel, horizontalPadding: 28))
                .keyboardShortcut(.defaultAction)
                .disabled(draft.duration == nil)
                .accessibilityIdentifier("session-editor.save")
            Button("Cancel", action: cancel)
                .buttonStyle(PillButtonStyle(foreground: .white))
                .accessibilityIdentifier("session-editor.cancel")
        }
    }

    private func cancel() { onClose(nil) }

    private func save() {
        guard let duration = draft.duration else { return }
        do {
            let knownIDs = Set(model.completedSessions.map(\.id))
            if let original = draft.original {
                try model.updateCompletedSession(original.id, duration: duration, completedAt: draft.completedAt)
            } else {
                try model.addCompletedSession(for: draft.activityID, duration: duration, completedAt: draft.completedAt)
            }
            onClose(model.completedSessions.first { !knownIDs.contains($0.id) }?.id)
        } catch {
            model.record(error)
        }
    }
}

/// What is typed in the editor before it is saved.
struct SessionDraft: Equatable {
    /// The session that is corrected, or nil for a new one.
    let original: CompletedSession?
    var activityID: UUID
    var hoursText: String
    var minutesText: String
    var completedAt: Date

    init(newSessionFor activityID: UUID, completedAt: Date) {
        original = nil
        self.activityID = activityID
        hoursText = "0"
        minutesText = "30"
        self.completedAt = completedAt
    }

    init(editing session: CompletedSession) {
        original = session
        activityID = session.activityID
        let minutes = Self.wholeMinutes(of: session.duration)
        hoursText = String(minutes / 60)
        minutesText = String(minutes % 60)
        completedAt = session.completedAt
    }

    /// Nil while the text is not a usable time. Text that still shows the recorded time keeps its seconds.
    var duration: Duration? {
        guard let hours = Self.number(in: hoursText), let minutes = Self.number(in: minutesText) else { return nil }
        let total = hours * 60 + minutes
        if let original, total == Self.wholeMinutes(of: original.duration) { return original.duration }
        return total > 0 ? .seconds(total * 60) : nil
    }

    private static func wholeMinutes(of duration: Duration) -> Int { Int(duration.components.seconds) / 60 }

    /// An empty field counts as zero.
    private static func number(in text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return 0 }
        guard let value = Int(trimmed), (0...9_999).contains(value) else { return nil }
        return value
    }
}
