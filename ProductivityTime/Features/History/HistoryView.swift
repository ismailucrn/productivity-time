import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var model: AppModel
    let onClose: () -> Void
    @State private var sessionPendingDeletion: CompletedSession?
    @State private var draft: SessionDraft?

    var body: some View {
        if let draft {
            SessionEditorView(draft: draft) { self.draft = nil }
        } else {
            history
        }
    }

    private var history: some View {
        SidePanel(title: "History", identifier: "history", onClose: onClose) {
            addButton
            if model.completedSessions.isEmpty {
                ContentUnavailableView(
                    "No Completed Sessions",
                    systemImage: "clock",
                    description: Text("Completed stopwatch and timer sessions will appear here.")
                )
            } else {
                // A list, because only its rows can be swiped.
                List(model.completedSessions) { session in
                    row(for: session)
                        .overlay(alignment: .top) { Color.panelControl.frame(height: 1) }
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Delete", role: .destructive) { sessionPendingDeletion = session }
                            Button("Edit") { draft = SessionDraft(editing: session) }
                                .tint(.panelControl)
                        }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .scrollIndicators(.never)
                // Lines the rows up with the title, because a list adds its own margins.
                .padding(.horizontal, -8)
                .accessibilityIdentifier("history.list")
            }
        }
        .alert("Delete Session?", isPresented: Binding(get: { sessionPendingDeletion != nil }, set: { isPresented in
            if !isPresented { sessionPendingDeletion = nil }
        }), presenting: sessionPendingDeletion) { session in
            Button("Delete", role: .destructive) { delete(session) }
                .accessibilityIdentifier("history.delete.confirm")
            Button("Cancel", role: .cancel) { sessionPendingDeletion = nil }
        } message: { session in
            Text(SessionPresentation.deletionMessage(for: session, deliveries: model.deliveryRecordsBySessionID[session.id] ?? [:]))
        }
    }

    private var addButton: some View {
        Button {
            guard let activity = model.displayedActivity ?? model.activities.first else { return }
            draft = SessionDraft(newSessionFor: activity.id, completedAt: .now)
        } label: {
            Label("Add Session", systemImage: "plus")
        }
        .buttonStyle(PillButtonStyle(background: .panelControl, foreground: .white, height: 40, horizontalPadding: 16, fontSize: 14))
        .disabled(model.activities.isEmpty)
        .help(model.activities.isEmpty ? "Add an activity first" : "Add a session you forgot to track")
        .accessibilityIdentifier("history.add")
    }

    private func delete(_ session: CompletedSession) {
        sessionPendingDeletion = nil
        do {
            try model.deleteCompletedSession(session.id)
        } catch {
            model.record(error)
        }
    }

    private func row(for session: CompletedSession) -> some View {
        HStack(spacing: 14) {
            Capsule()
                .fill(Color(hex: palette(for: session).fill))
                .frame(width: 14)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(session.titleSnapshot)
                        .lineLimit(1)
                    Spacer()
                    Text(SessionPresentation.compactDurationText(for: session.duration))
                        .fixedSize()
                }
                .font(.system(size: 17, weight: .bold))
                HStack {
                    Text("\(SessionPresentation.modeText(session.mode)) · \(session.completedAt, format: .dateTime.day().month().year().hour().minute())")
                        .foregroundStyle(Color.panelSecondaryText)
                    Spacer()
                    Button { sessionPendingDeletion = session } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(PillButtonStyle(background: .panelControl, foreground: .white, height: 28, horizontalPadding: 0, fontSize: 12))
                    .help("Delete session")
                    .accessibilityLabel("Delete session \(session.titleSnapshot)")
                    .accessibilityIdentifier("history.delete.\(session.id.uuidString)")
                }
                destinationRow(for: session, destination: .appleNotes, name: "Apple Notes")
                destinationRow(for: session, destination: .notion, name: "Notion")
            }
            .font(.system(size: 13))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Edit") { draft = SessionDraft(editing: session) }
            Button("Delete", role: .destructive) { sessionPendingDeletion = session }
        }
    }

    private func palette(for session: CompletedSession) -> ActivityPalette {
        .palette(for: model.activities.first { $0.id == session.activityID })
    }

    private func destinationRow(for session: CompletedSession, destination: DeliveryDestination, name: String) -> some View {
        let record = model.deliveryRecord(for: session.id, destination: destination)
        let presentation = DeliveryStatusPresentation.make(from: record)
        return HStack {
            Label("\(name): \(presentation.text)", systemImage: presentation.systemImage)
                .foregroundStyle(statusColor(for: presentation.role))
                .accessibilityLabel("\(name) delivery status: \(presentation.text)")
                .accessibilityIdentifier("history.status.\(destination.rawValue).\(session.id.uuidString)")
            Spacer()
            if presentation.canRetry {
                Button("Retry") { model.retryDelivery(sessionID: session.id, destination: destination) }
                    .buttonStyle(PillButtonStyle(
                        background: statusColor(for: .failure),
                        foreground: .panel,
                        height: 28,
                        horizontalPadding: 12,
                        fontSize: 12
                    ))
                    .accessibilityIdentifier("history.retry.\(destination.rawValue).\(session.id.uuidString)")
                    .accessibilityLabel("Retry \(name) delivery")
            }
        }
        .frame(minHeight: 24)
    }

    private func statusColor(for role: DeliveryStatusRole) -> Color {
        switch role {
        case .neutral: .panelSecondaryText
        case .progress: Color(hex: 0xFFB84D)
        case .success: Color(hex: 0x5FD3A0)
        case .failure: Color(hex: 0xFF9C8A)
        }
    }
}
