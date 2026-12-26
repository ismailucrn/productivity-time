import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var model: AppModel
    let onClose: () -> Void

    var body: some View {
        SidePanel(title: "History", identifier: "history", onClose: onClose) {
            if model.completedSessions.isEmpty {
                ContentUnavailableView(
                    "No Completed Sessions",
                    systemImage: "clock",
                    description: Text("Completed stopwatch and timer sessions will appear here.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.completedSessions) { session in
                            Color.panelControl.frame(height: 1)
                            row(for: session)
                        }
                    }
                }
                .scrollIndicators(.never)
                .accessibilityIdentifier("history.list")
            }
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
                Text("\(SessionPresentation.modeText(session.mode)) · \(session.completedAt, format: .dateTime.day().month().year().hour().minute())")
                    .foregroundStyle(Color.panelSecondaryText)
                destinationRow(for: session, destination: .appleNotes, name: "Apple Notes")
                destinationRow(for: session, destination: .notion, name: "Notion")
            }
            .font(.system(size: 13))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 14)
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
