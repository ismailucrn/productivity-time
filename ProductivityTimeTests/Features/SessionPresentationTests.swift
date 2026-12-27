import SwiftUI
import XCTest
@testable import ProductivityTime

final class SessionPresentationTests: XCTestCase {
    func testDraggedActivityTakesThePlaceItCoversAndTheOthersMakeRoom() throws {
        let ids = (0..<4).map { _ in UUID() }
        let widths = Dictionary(uniqueKeysWithValues: zip(ids, [100.0, 60, 80, 50].map { CGFloat($0) }))
        // The leading edges are at 0, 110, 180 and 270.
        var drag = try XCTUnwrap(ActivityDrag(id: ids[3], among: ids, widths: widths, spacing: 10))
        XCTAssertNil(drag.destinationID)

        drag.translation = -60
        XCTAssertEqual(drag.destinationID, ids[2])
        XCTAssertEqual(ids.map(drag.offset(of:)), [0, 0, 60, -60])

        // It stops at the first place.
        drag.translation = -900
        XCTAssertEqual(drag.destinationID, ids[0])
        XCTAssertEqual(ids.map(drag.offset(of:)), [60, 60, 60, -270])

        var first = try XCTUnwrap(ActivityDrag(id: ids[0], among: ids, widths: widths, spacing: 10))
        first.translation = 45
        XCTAssertEqual(first.destinationID, ids[1])
        XCTAssertEqual(ids.map(first.offset(of:)), [45, -110, 0, 0])
        first.translation = 900
        XCTAssertEqual(first.destinationID, ids[3])
        XCTAssertEqual(first.offset(of: ids[0]), 220)

        XCTAssertNil(ActivityDrag(id: UUID(), among: ids, widths: widths, spacing: 10))
        // An activity that is not in the group stays where it is.
        XCTAssertEqual(first.offset(of: UUID()), 0)
    }

    func testHistoryShowsTheHoursOfASessionWhenTheyAreKnown() {
        let end = Date(timeIntervalSince1970: 1_704_110_400)
        var session = CompletedSession(id: UUID(), activityID: UUID(), titleSnapshot: "Writing", mode: .stopwatch, duration: .seconds(7_200), completedAt: end, deliveryState: .pending)
        XCTAssertFalse(SessionPresentation.dateText(for: session).contains("–"))

        session.workPeriods = [DateInterval(start: end.addingTimeInterval(-18_000), duration: 3_600), DateInterval(start: end.addingTimeInterval(-3_600), duration: 3_600)]
        let hours = "\(SessionPresentation.timeText(end.addingTimeInterval(-18_000)))–\(SessionPresentation.timeText(end))"
        XCTAssertTrue(SessionPresentation.dateText(for: session).hasSuffix(hours))

        // Paused overnight for more than a day, the hours alone would hide the first day.
        let start = end.addingTimeInterval(-25 * 3_600)
        session.workPeriods = [DateInterval(start: start, duration: 3_600), DateInterval(start: end.addingTimeInterval(-3_600), duration: 3_600)]
        let days = [start, end].map { $0.formatted(.dateTime.day().month()) }
        XCTAssertTrue(days.allSatisfy(SessionPresentation.dateText(for: session).contains))
    }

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
        XCTAssertEqual(TimerPanelPresentation.fillLevel(displayed: .seconds(1_500), configured: .seconds(1_500)), 0)
        XCTAssertEqual(TimerPanelPresentation.fillLevel(displayed: .seconds(375), configured: .seconds(1_500)), 0.75)
        XCTAssertEqual(TimerPanelPresentation.fillLevel(displayed: .zero, configured: .seconds(1_500)), 1)
        XCTAssertEqual(TimerPanelPresentation.fillLevel(displayed: .seconds(10), configured: nil), 0)
    }

    func testStopwatchAddsARingEveryFiveMinutesAndMarksEachHour() {
        XCTAssertEqual((0..<12).map(StopwatchRings.tone(ofRing:)), [
            .strong, .soft, .strong, .soft, .strong, .soft, .strong, .soft, .strong, .soft, .strong, .hour
        ])
        XCTAssertEqual(StopwatchRings.tone(ofRing: 12), .strong)
        XCTAssertEqual(StopwatchRings.tone(ofRing: 23), .hour)
        XCTAssertEqual([0, 3_599, 3_600, 7_200].map(StopwatchRings.completedHours(at:)), [0, 0, 1, 2])
    }

    func testStopwatchRingsHoldStillWithinAnHourAndMakeRoomAfterIt() {
        // The left edge of the only dark ring, from just after the first hour to just before the second.
        let edges = stride(from: 3_600.0, to: 6_900, by: 37).map { seconds in
            ringBounds(.hour, at: seconds).minX
        }
        XCTAssertEqual(Set(edges).count, 1)

        let reach = StopwatchRings.coreRadius + 24 * StopwatchRings.ringWidth(completedHours: 1)
        XCTAssertLessThanOrEqual(reach, StopwatchRings.coreRadius + 12 * StopwatchRings.ringWidth(completedHours: 0))
        XCTAssertEqual(StopwatchRings.ringWidth(completedHours: 40), 8)
    }

    func testCurrentStopwatchRingGrowsClockwiseFromTheTop() {
        XCTAssertTrue(ringPath(.strong, at: 0).isEmpty)
        let center = CGPoint(x: 1_080 * 0.73, y: 700 * 0.455)
        let radius = StopwatchRings.coreRadius + StopwatchRings.ringWidth(completedHours: 0) / 2
        let right = CGPoint(x: center.x + radius, y: center.y)
        let left = CGPoint(x: center.x - radius, y: center.y)
        XCTAssertTrue(ringPath(.strong, at: 150).contains(right))
        XCTAssertFalse(ringPath(.strong, at: 150).contains(left))
        XCTAssertTrue(ringPath(.strong, at: 300).contains(left))
        XCTAssertFalse(ringPath(.strong, at: 300).contains(center))
    }

    private func ringPath(_ tone: StopwatchRings.Tone, at seconds: Double) -> Path {
        let width = StopwatchRings.ringWidth(completedHours: StopwatchRings.completedHours(at: seconds))
        return StopwatchRingsShape(tone: tone, seconds: seconds, ringWidth: width)
            .path(in: CGRect(origin: .zero, size: StopwatchRings.designSize))
    }

    private func ringBounds(_ tone: StopwatchRings.Tone, at seconds: Double) -> CGRect {
        ringPath(tone, at: seconds).boundingRect
    }

    func testSessionDraftReadsTypedTime() {
        var draft = SessionDraft(newSessionFor: UUID(), completedAt: .now)
        XCTAssertEqual(draft.duration, .seconds(1_800))
        draft.hoursText = "1"
        draft.minutesText = ""
        XCTAssertEqual(draft.duration, .seconds(3_600))
        draft.hoursText = ""
        draft.minutesText = "90"
        XCTAssertEqual(draft.duration, .seconds(5_400))
        for text in ["0", "", "abc", "-5", "99999999999999999999"] {
            draft.minutesText = text
            XCTAssertNil(draft.duration, text)
        }
    }

    func testSessionDraftKeepsSecondsUntilTheTimeIsChanged() {
        func draft(seconds: Int) -> SessionDraft {
            SessionDraft(editing: CompletedSession(id: UUID(), activityID: UUID(), titleSnapshot: "Writing", mode: .stopwatch, duration: .seconds(seconds), completedAt: .now, deliveryState: .pending))
        }
        var long = draft(seconds: 5_430)
        XCTAssertEqual([long.hoursText, long.minutesText], ["1", "30"])
        XCTAssertEqual(long.duration, .seconds(5_430))
        long.minutesText = "15"
        XCTAssertEqual(long.duration, .seconds(4_500))
        XCTAssertEqual(draft(seconds: 20).duration, .seconds(20))
    }

    func testEditingNoteNamesOnlyThePlacesWithACopy() {
        func delivery(_ destination: DeliveryDestination, _ phase: DeliveryPhase) -> DestinationDelivery {
            DestinationDelivery(sessionID: UUID(), destination: destination, phase: phase, errorCategory: nil, retryNotBefore: nil)
        }
        XCTAssertNil(SessionPresentation.editingNote(deliveries: [.appleNotes: delivery(.appleNotes, .pending), .notion: delivery(.notion, .failed)]))
        XCTAssertEqual(
            SessionPresentation.editingNote(deliveries: [.appleNotes: delivery(.appleNotes, .delivered)]),
            "The copy in Apple Notes keeps the old time."
        )
        XCTAssertEqual(
            SessionPresentation.editingNote(deliveries: [.appleNotes: delivery(.appleNotes, .delivered), .notion: delivery(.notion, .delivering)]),
            "The copies in Apple Notes and Notion keep the old time."
        )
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
            for tone in StopwatchRings.Tone.allCases {
                XCTAssertGreaterThanOrEqual(contrast(palette.ink, palette.color(of: tone)), 5.5)
            }
        }
    }

    func testSteadyValueGoesOnBetweenTicksAndCatchesUpAfterAJump() {
        let start = Date(timeIntervalSince1970: 1_000)
        var steady = SteadyValue(100, rate: 1, at: start)
        XCTAssertEqual(steady.shown(at: start + 0.5), 100.5, accuracy: 0.001)
        // Without a new value it stops soon, as after the Mac slept.
        XCTAssertEqual(steady.shown(at: start + 3_600), 101.5, accuracy: 0.001)

        // An ordinary tick, a little late, is no reason to catch up.
        steady.set(101.02, rate: 1, at: start + 1.02)
        XCTAssertEqual(steady.catchUpStart, .distantPast)

        // Taking out sleep moves back within a second, starting from what was shown.
        steady.set(41, rate: 1, at: start + 2)
        XCTAssertEqual(steady.catchUpStart, start + 2)
        XCTAssertEqual(steady.shown(at: start + 2), 102, accuracy: 0.001)
        XCTAssertEqual(steady.shown(at: start + 2.5), 72, accuracy: 0.001)
        XCTAssertEqual(steady.shown(at: start + 3), 42, accuracy: 0.001)

        // A tick on the way does not interrupt it.
        steady.set(42, rate: 1, at: start + 3)
        XCTAssertEqual(steady.catchUpStart, start + 2)
    }

    func testMovementUsesOnlyTheFramesItNeeds() {
        XCTAssertEqual(SteadyValue.framesPerSecond(pixelsPerSecond: 0), 1)
        XCTAssertEqual(SteadyValue.framesPerSecond(pixelsPerSecond: 5), 5)
        XCTAssertEqual(SteadyValue.framesPerSecond(pixelsPerSecond: 200), 30)
        // The end of the first ring, with a radius of 64 points, goes around once in five minutes.
        let width = StopwatchRings.ringWidth(completedHours: 0)
        XCTAssertEqual(StopwatchRings.speed(at: 10, ringWidth: width, scale: 1), 1.34, accuracy: 0.01)
        XCTAssertEqual(StopwatchRings.speed(at: 10, ringWidth: width, scale: 2), 2.68, accuracy: 0.01)
    }

    func testPlaySymbolTurnsFromOneTriangleIntoTwoBars() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        let play = PlayPauseShape(pause: 0).path(in: rect)
        let bars = PlayPauseShape(pause: 1).path(in: rect)

        XCTAssertTrue(play.contains(CGPoint(x: 49, y: 50)))
        XCTAssertTrue(play.contains(CGPoint(x: 90, y: 50)))
        XCTAssertFalse(play.contains(CGPoint(x: 80, y: 10)))
        XCTAssertFalse(bars.contains(CGPoint(x: 50, y: 50)))
        XCTAssertTrue(bars.contains(CGPoint(x: 20, y: 5)))
        XCTAssertTrue(bars.contains(CGPoint(x: 80, y: 5)))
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
