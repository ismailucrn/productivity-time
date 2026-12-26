import XCTest
@testable import ProductivityTime

final class SessionPresentationTests: XCTestCase {
    func testSettingsStatusPresentationCoversEveryConnectionAndNotificationState() {
        XCTAssertEqual(SettingsStatusPresentation.connectionLabel(for: .idle), "Not tested")
        XCTAssertEqual(SettingsStatusPresentation.connectionLabel(for: .testing), "Testing connection")
        XCTAssertEqual(SettingsStatusPresentation.connectionLabel(for: .succeeded), "Connected")
        XCTAssertEqual(SettingsStatusPresentation.connectionLabel(for: .failed), "Connection failed")

        XCTAssertEqual(SettingsStatusPresentation.notificationLabel(for: .notDetermined), "Not requested")
        XCTAssertEqual(SettingsStatusPresentation.notificationLabel(for: .authorized), "Allowed")
        XCTAssertEqual(SettingsStatusPresentation.notificationLabel(for: .denied), "Denied")
    }

    func testClockTextUsesStableTwoDigitFieldsAndClampsNegativeValues() {
        XCTAssertEqual(SessionPresentation.clockText(for: .zero), "00:00:00")
        XCTAssertEqual(SessionPresentation.clockText(for: .seconds(3_661)), "01:01:01")
        XCTAssertEqual(SessionPresentation.clockText(for: .seconds(-4)), "00:00:00")
    }

    func testCompactDurationAvoidsRawFloatingPointOutput() {
        XCTAssertEqual(SessionPresentation.compactDurationText(for: .seconds(45)), "45 sec")
        XCTAssertEqual(SessionPresentation.compactDurationText(for: .seconds(3_900)), "1 hr 5 min")
    }

    func testTimerPresentationRestoresCustomDurationAndContextualActions() {
        XCTAssertEqual(TimerPanelPresentation.configuredMinutes(from: .seconds(3_000), fallback: 25), 50)
        XCTAssertEqual(TimerPanelPresentation.configuredMinutes(from: nil, fallback: 25), 25)
        XCTAssertEqual(TimerPanelPresentation.secondaryActions(for: .stopwatch), [.completeSession, .discard])
        XCTAssertEqual(TimerPanelPresentation.secondaryActions(for: .timer), [.cancelTimer])
        XCTAssertEqual(TimerPanelPresentation.secondaryActions(for: nil), [])
    }

    func testDeliveryPresentationKeepsDestinationsIndependentlyReadable() {
        let failed = DestinationDelivery(
            sessionID: UUID(),
            destination: .notion,
            phase: .failed,
            errorCategory: "network",
            retryNotBefore: nil
        )

        XCTAssertEqual(
            DeliveryStatusPresentation.make(from: failed),
            DeliveryStatusPresentation(
                text: "Failed",
                systemImage: "exclamationmark.triangle.fill",
                role: .failure,
                canRetry: true
            )
        )
        XCTAssertEqual(DeliveryStatusPresentation.make(from: nil).text, "Pending")
        XCTAssertFalse(DeliveryStatusPresentation.make(from: nil).canRetry)
    }

    func testEveryDeliveryPhaseHasAReadableLabelAndRetryOnlyOnFailure() {
        let id = UUID()
        let values: [(DeliveryPhase, String, Bool)] = [
            (.pending, "Pending", false),
            (.delivering, "Delivering", false),
            (.delivered, "Delivered", false),
            (.failed, "Failed", true)
        ]

        for (phase, text, canRetry) in values {
            let record = DestinationDelivery(sessionID: id, destination: .appleNotes, phase: phase, errorCategory: nil, retryNotBefore: nil)
            let presentation = DeliveryStatusPresentation.make(from: record)
            XCTAssertEqual(presentation.text, text)
            XCTAssertEqual(presentation.canRetry, canRetry)
        }
    }

    func testDeletionMessageNamesTheCopiesThatStay() {
        let session = CompletedSession(id: UUID(), activityID: UUID(), titleSnapshot: "Writing", mode: .stopwatch, duration: .seconds(5), completedAt: .now, deliveryState: .pending)
        func message(notes: DeliveryPhase, notion: DeliveryPhase) -> String {
            let phases: [DeliveryDestination: DeliveryPhase] = [.appleNotes: notes, .notion: notion]
            let deliveries = Dictionary(uniqueKeysWithValues: phases.map { destination, phase in
                (destination, DestinationDelivery(sessionID: session.id, destination: destination, phase: phase, errorCategory: nil, retryNotBefore: nil))
            })
            return SessionPresentation.deletionMessage(for: session, deliveries: deliveries)
        }

        XCTAssertEqual(message(notes: .pending, notion: .failed), "Delete Writing, 5 sec? This cannot be undone.")
        XCTAssertEqual(message(notes: .delivered, notion: .pending), "Delete Writing, 5 sec? This cannot be undone. The copy in Apple Notes stays there.")
        XCTAssertEqual(message(notes: .delivered, notion: .delivering), "Delete Writing, 5 sec? This cannot be undone. The copies in Apple Notes and Notion stay there.")
    }

    func testLargeClockShowsHoursOnlyWhenNeeded() {
        XCTAssertEqual(SessionPresentation.largeClockText(for: .seconds(-4)), "00:00")
        XCTAssertEqual(SessionPresentation.largeClockText(for: .seconds(1_500)), "25:00")
        XCTAssertEqual(SessionPresentation.largeClockText(for: .seconds(3_599)), "59:59")
        XCTAssertEqual(SessionPresentation.largeClockText(for: .seconds(3_661)), "1:01:01")
    }

    func testTimerFillsOverItsConfiguredDuration() {
        XCTAssertEqual(TimerPanelPresentation.fillLevel(mode: .timer, displayed: .seconds(1_500), configured: .seconds(1_500)), 0)
        XCTAssertEqual(TimerPanelPresentation.fillLevel(mode: .timer, displayed: .seconds(375), configured: .seconds(1_500)), 0.75)
        XCTAssertEqual(TimerPanelPresentation.fillLevel(mode: .timer, displayed: .zero, configured: .seconds(1_500)), 1)
        XCTAssertEqual(TimerPanelPresentation.fillLevel(mode: .timer, displayed: .seconds(10), configured: nil), 0)
    }

    func testStopwatchFillsOncePerHour() {
        XCTAssertEqual(TimerPanelPresentation.fillLevel(mode: .stopwatch, displayed: .seconds(1_800), configured: nil), 0.5)
        XCTAssertEqual(TimerPanelPresentation.fillLevel(mode: .stopwatch, displayed: .seconds(4_500), configured: nil), 0.25)
    }

    func testMinutesStayWithinTheSupportedRange() {
        XCTAssertEqual(TimerPanelPresentation.clampedMinutes(0), 1)
        XCTAssertEqual(TimerPanelPresentation.clampedMinutes(27), 27)
        XCTAssertEqual(TimerPanelPresentation.clampedMinutes(9_999), 1_440)
    }

    func testEveryPaletteKeepsTextReadableOnBothBackgrounds() {
        XCTAssertEqual(ActivityPalette.all.count, ActivityColorAssignment.colorCount)
        for palette in ActivityPalette.all + [.neutral] {
            XCTAssertGreaterThanOrEqual(contrast(palette.ink, palette.ground), 7)
            XCTAssertGreaterThanOrEqual(contrast(palette.ink, palette.fill), 7)
        }
    }

    private func contrast(_ first: UInt32, _ second: UInt32) -> Double {
        let values = [luminance(first), luminance(second)].sorted()
        return (values[1] + 0.05) / (values[0] + 0.05)
    }

    private func luminance(_ hex: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let value = Double((hex >> shift) & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }
}
