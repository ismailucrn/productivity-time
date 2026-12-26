
@MainActor
extension AppModelTests {
    func testProbeWriteOldStore() throws {
        let url = URL(fileURLWithPath: "/tmp/probe-store/old.store")
        let container = try ModelContainer(for: ActivityRecord.self, SessionRecord.self, ActiveSessionRecord.self, DestinationDeliveryRecord.self, configurations: ModelConfiguration(url: url))
        let store = try SwiftDataStore(container: container)
        let acts = try ["Writing", "Reading", "Design"].enumerated().map { try store.createActivity(named: ActivityName($1), createdAt: Date(timeIntervalSince1970: Double($0))) }
        try store.setActivityPinned(acts[1].id, isPinned: true)
        let context = ModelContext(container)
        for i in 0..<1000 {
            let s = CompletedSession(id: UUID(), activityID: acts[i % 3].id, titleSnapshot: "x", mode: .stopwatch, duration: .seconds(60), completedAt: Date(timeIntervalSince1970: Double(i)), deliveryState: .pending)
            context.insert(SessionRecord(session: s))
            for d in DeliveryDestination.allCases { context.insert(DestinationDeliveryRecord(sessionID: s.id, destination: d, phase: .delivered)) }
        }
        try context.save()
        try store.saveActive(ActiveSessionSnapshot(id: UUID(), activityID: acts[0].id, titleSnapshot: "Writing", mode: .stopwatch, configuredDuration: nil, duration: .seconds(25), state: .paused))
        print("PROBE old store written")
    }
}
