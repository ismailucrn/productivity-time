import Foundation
import SwiftData

@MainActor
final class SwiftDataStore: SessionRepository {
    private let context: ModelContext
    private var didMigrateLegacyDeliveryRecords = false

    init(container: ModelContainer) throws {
        context = ModelContext(container)
    }

    static func makeInMemoryContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: ActivityRecord.self, SessionRecord.self, ActiveSessionRecord.self, DestinationDeliveryRecord.self, configurations: configuration)
    }

    static func makeApplicationContainer() throws -> ModelContainer {
        try ModelContainer(for: ActivityRecord.self, SessionRecord.self, ActiveSessionRecord.self, DestinationDeliveryRecord.self)
    }

    func createActivity(named name: ActivityName, createdAt: Date) throws -> Activity {
        let normalizedName = ActivityName.stableCaseInsensitiveKey(name.value)
        var descriptor = FetchDescriptor<ActivityRecord>(predicate: #Predicate { $0.normalizedName == normalizedName })
        descriptor.fetchLimit = 1

        guard try context.fetch(descriptor).isEmpty else {
            throw SessionRepositoryError.activityNameConflict
        }

        let colorIndex = ActivityColorAssignment.nextIndex(used: try coloredActivityRecords().compactMap(\.colorIndex))
        let record = ActivityRecord(id: UUID(), name: name.value, createdAt: createdAt, colorIndex: colorIndex)
        context.insert(record)
        try context.save()
        return record.activity
    }

    func renameActivity(_ id: UUID, to name: ActivityName) throws -> Activity {
        let record = try fetchActivity(id)
        let normalizedName = ActivityName.stableCaseInsensitiveKey(name.value)
        var duplicateDescriptor = FetchDescriptor<ActivityRecord>(predicate: #Predicate { $0.normalizedName == normalizedName })
        duplicateDescriptor.fetchLimit = 1
        if let duplicate = try context.fetch(duplicateDescriptor).first, duplicate.id != id {
            throw SessionRepositoryError.activityNameConflict
        }
        record.name = name.value
        record.normalizedName = normalizedName
        try context.save()
        return record.activity
    }

    func deleteActivity(_ id: UUID) throws {
        _ = try fetchActivity(id)
        let activeDescriptor = FetchDescriptor<ActiveSessionRecord>(predicate: #Predicate { $0.activityID == id })
        guard try context.fetch(activeDescriptor).isEmpty else {
            throw SessionRepositoryError.activityHasActiveSession
        }
        let record = try fetchActivity(id)
        context.delete(record)
        try context.save()
    }

    func setActivityPinned(_ id: UUID, isPinned: Bool) throws {
        let record = try fetchActivity(id)
        record.isPinned = isPinned
        try context.save()
    }

    func moveActivity(_ id: UUID, toPlaceOf otherID: UUID) throws {
        let isPinned = try fetchActivity(id).isPinned ?? false
        guard try fetchActivity(otherID).isPinned ?? false == isPinned else { return }
        var records = try arrangedActivityRecords()
        // The other group keeps its places, so that an activity returns to its own when it is unpinned.
        let places = records.indices.filter { records[$0].isPinned ?? false == isPinned }
        var group = places.map { records[$0] }
        guard let source = group.firstIndex(where: { $0.id == id }),
              let destination = group.firstIndex(where: { $0.id == otherID }),
              source != destination else { return }
        group.insert(group.remove(at: source), at: destination)
        for (place, record) in zip(places, group) { records[place] = record }
        for (position, record) in records.enumerated() { record.position = position }
        try context.save()
    }

    func activities() throws -> [Activity] {
        let records = try arrangedActivityRecords()
        return (records.filter { $0.isPinned ?? false } + records.filter { !($0.isPinned ?? false) }).map(\.activity)
    }

    /// In the order of the user, regardless of pins.
    private func arrangedActivityRecords() throws -> [ActivityRecord] {
        let records = try coloredActivityRecords()
        let arranged = records.filter { $0.position != nil }.sorted { ($0.position ?? 0) < ($1.position ?? 0) }
        return arranged + records.filter { $0.position == nil }
    }

    /// Stores created before activity colors have none. Saving the assigned color keeps it
    /// stable when other activities are pinned or deleted.
    private func coloredActivityRecords() throws -> [ActivityRecord] {
        let descriptor = FetchDescriptor<ActivityRecord>(sortBy: [SortDescriptor(\.createdAt), SortDescriptor(\.id)])
        let records = try context.fetch(descriptor)
        var used = records.compactMap(\.colorIndex)
        let uncolored = records.filter { $0.colorIndex == nil }
        guard !uncolored.isEmpty else { return records }
        for record in uncolored {
            let index = ActivityColorAssignment.nextIndex(used: used)
            record.colorIndex = index
            used.append(index)
        }
        try context.save()
        return records
    }

    func saveCompleted(_ session: CompletedSession) throws {
        let sessionID = session.id
        var descriptor = FetchDescriptor<SessionRecord>(predicate: #Predicate { $0.id == sessionID })
        descriptor.fetchLimit = 1
        guard try context.fetch(descriptor).isEmpty else {
            throw SessionRepositoryError.sessionIDConflict
        }
        context.insert(SessionRecord(session: session))
        DeliveryDestination.allCases.forEach { destination in
            context.insert(DestinationDeliveryRecord(sessionID: session.id, destination: destination))
        }
        try context.save()
    }

    func updateCompletedSession(_ id: UUID, duration: Duration, completedAt: Date) throws {
        let record = try fetchSession(id)
        record.workPeriodsData = StoredPeriods.data(from: record.session().workPeriods(changedTo: duration, completedAt: completedAt))
        record.durationSeconds = duration.timeInterval
        record.completedAt = completedAt
        try context.save()
    }

    func deleteCompletedSession(_ id: UUID) throws {
        let record = try fetchSession(id)
        try destinationRecords(for: id).forEach(context.delete)
        context.delete(record)
        try context.save()
    }

    func deliveryRecords(for sessionID: UUID) throws -> [DestinationDelivery] {
        try migrateLegacyDeliveryRecordsIfNeeded()
        let descriptor = FetchDescriptor<DestinationDeliveryRecord>(
            predicate: #Predicate { $0.sessionID == sessionID },
            sortBy: [SortDescriptor(\.jobKey)]
        )
        return try context.fetch(descriptor).map(\.delivery)
    }

    func completedSessions() throws -> [CompletedSession] {
        let descriptor = FetchDescriptor<SessionRecord>(sortBy: [SortDescriptor(\.completedAt, order: .reverse)])
        try migrateLegacyDeliveryRecordsIfNeeded()
        let deliveries = try destinationRecordsBySession()
        return try context.fetch(descriptor).map { record in
            record.session(deliveryState: aggregateDeliveryState(of: deliveries[record.id] ?? []))
        }
    }

    func completedSession(_ id: UUID) throws -> CompletedSession? {
        try migrateLegacyDeliveryRecordsIfNeeded()
        var descriptor = FetchDescriptor<SessionRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first.map(completedSession(for:))
    }

    func deliveryRecords(for sessions: [CompletedSession]) throws -> [DestinationDelivery] {
        try migrateLegacyDeliveryRecordsIfNeeded()
        let sessionIDs = Set(sessions.map(\.id))
        return try context.fetch(FetchDescriptor<DestinationDeliveryRecord>())
            .filter { sessionIDs.contains($0.sessionID) }
            .map(\.delivery)
    }

    func pendingDeliverySessions() throws -> [CompletedSession] {
        try migrateLegacyDeliveryRecordsIfNeeded()
        return try completedSessions().filter { session in
            switch session.deliveryState {
            case .pending, .failed: true
            case .delivering, .delivered: false
            }
        }
    }

    func updateDeliveryState(sessionID: UUID, to state: DeliveryState) throws {
        try migrateLegacyDeliveryRecordsIfNeeded()
        let records = try destinationRecords(for: sessionID)
        guard records.count == DeliveryDestination.allCases.count else { throw SessionRepositoryError.destinationDeliveryNotFound }
        guard records.allSatisfy({ isLegalDeliveryTransition(from: $0.phase, to: state) }) else {
            throw SessionRepositoryError.invalidDeliveryStateTransition
        }
        records.forEach { set($0, to: state) }
        try updateLegacyAggregateState(for: sessionID)
        try context.save()
    }

    func pendingDeliveryRecords(for destination: DeliveryDestination, at date: Date) throws -> [DestinationDelivery] {
        try migrateLegacyDeliveryRecordsIfNeeded()
        let rawValue = destination.rawValue
        let descriptor = FetchDescriptor<DestinationDeliveryRecord>(
            predicate: #Predicate { $0.destinationRawValue == rawValue },
            sortBy: [SortDescriptor(\.jobKey)]
        )
        return try context.fetch(descriptor).compactMap { record in
            switch record.phase {
            case .pending:
                return record.delivery
            case .failed where record.retryNotBefore == nil || record.retryNotBefore! <= date:
                return record.delivery
            case .delivering, .delivered, .failed:
                return nil
            }
        }
    }

    func claimDelivery(sessionID: UUID, destination: DeliveryDestination, at date: Date) throws -> DestinationDelivery? {
        try migrateLegacyDeliveryRecordsIfNeeded()
        let record = try fetchDestinationRecord(sessionID: sessionID, destination: destination)
        switch record.phase {
        case .pending:
            break
        case .failed where record.retryNotBefore == nil || record.retryNotBefore! <= date:
            break
        case .delivering, .delivered, .failed:
            return nil
        }
        record.phaseRawValue = DeliveryPhase.delivering.rawValue
        record.errorCategory = nil
        record.retryNotBefore = nil
        try updateLegacyAggregateState(for: sessionID)
        try context.save()
        return record.delivery
    }

    func markDeliverySucceeded(sessionID: UUID, destination: DeliveryDestination) throws {
        try migrateLegacyDeliveryRecordsIfNeeded()
        let record = try fetchDestinationRecord(sessionID: sessionID, destination: destination)
        guard record.phase == .delivering else { throw SessionRepositoryError.invalidDeliveryStateTransition }
        record.phaseRawValue = DeliveryPhase.delivered.rawValue
        record.errorCategory = nil
        record.retryNotBefore = nil
        try updateLegacyAggregateState(for: sessionID)
        try context.save()
    }

    func markDeliveryFailed(sessionID: UUID, destination: DeliveryDestination, errorCategory: String, retryNotBefore: Date?) throws {
        try migrateLegacyDeliveryRecordsIfNeeded()
        let record = try fetchDestinationRecord(sessionID: sessionID, destination: destination)
        guard record.phase == .delivering else { throw SessionRepositoryError.invalidDeliveryStateTransition }
        record.phaseRawValue = DeliveryPhase.failed.rawValue
        record.errorCategory = sanitizedErrorCategory(errorCategory)
        record.retryNotBefore = retryNotBefore
        try updateLegacyAggregateState(for: sessionID)
        try context.save()
    }

    func retryDelivery(sessionID: UUID, destination: DeliveryDestination) throws {
        try migrateLegacyDeliveryRecordsIfNeeded()
        let record = try fetchDestinationRecord(sessionID: sessionID, destination: destination)
        guard record.phase == .failed else { throw SessionRepositoryError.invalidDeliveryStateTransition }
        record.phaseRawValue = DeliveryPhase.pending.rawValue
        record.errorCategory = nil
        record.retryNotBefore = nil
        try updateLegacyAggregateState(for: sessionID)
        try context.save()
    }

    func saveActive(_ snapshot: ActiveSessionSnapshot?) throws {
        let records = try context.fetch(FetchDescriptor<ActiveSessionRecord>())
        if let snapshot {
            if let record = records.first {
                record.update(from: snapshot)
            } else {
                context.insert(ActiveSessionRecord(snapshot: snapshot))
            }
        } else {
            guard !records.isEmpty else { return }
            records.forEach(context.delete)
        }
        try context.save()
    }

    func loadActive() throws -> ActiveSessionSnapshot? {
        try context.fetch(FetchDescriptor<ActiveSessionRecord>()).first?.snapshot
    }

    private func fetchActivity(_ id: UUID) throws -> ActivityRecord {
        var descriptor = FetchDescriptor<ActivityRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let record = try context.fetch(descriptor).first else {
            throw SessionRepositoryError.activityNotFound
        }
        return record
    }

    private func fetchSession(_ id: UUID) throws -> SessionRecord {
        var descriptor = FetchDescriptor<SessionRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let record = try context.fetch(descriptor).first else { throw SessionRepositoryError.sessionNotFound }
        return record
    }

    func recoverInterruptedDeliveries() throws {
        try migrateLegacyDeliveryRecordsIfNeeded()
        let descriptor = FetchDescriptor<DestinationDeliveryRecord>(predicate: #Predicate { $0.phaseRawValue == "delivering" })
        let interruptedRecords = try context.fetch(descriptor)
        guard !interruptedRecords.isEmpty else {
            return
        }
        let sessionIDs = Set(interruptedRecords.map(\.sessionID))
        interruptedRecords.forEach {
            $0.phaseRawValue = DeliveryPhase.pending.rawValue
            $0.errorCategory = nil
            $0.retryNotBefore = nil
        }
        try sessionIDs.forEach(updateLegacyAggregateState(for:))
        try context.save()
    }

    private func isLegalDeliveryTransition(from current: DeliveryPhase, to next: DeliveryState) -> Bool {
        switch (current, next) {
        case (.pending, .delivering), (.failed, .delivering), (.delivering, .delivered), (.delivering, .failed):
            true
        default:
            false
        }
    }

    private func destinationRecords(for sessionID: UUID) throws -> [DestinationDeliveryRecord] {
        let descriptor = FetchDescriptor<DestinationDeliveryRecord>(predicate: #Predicate { $0.sessionID == sessionID })
        return try context.fetch(descriptor)
    }

    private func fetchDestinationRecord(sessionID: UUID, destination: DeliveryDestination) throws -> DestinationDeliveryRecord {
        let jobKey = DestinationDeliveryRecord.jobKey(sessionID: sessionID, destination: destination)
        var descriptor = FetchDescriptor<DestinationDeliveryRecord>(predicate: #Predicate { $0.jobKey == jobKey })
        descriptor.fetchLimit = 1
        guard let record = try context.fetch(descriptor).first else { throw SessionRepositoryError.destinationDeliveryNotFound }
        return record
    }

    private func completedSession(for record: SessionRecord) throws -> CompletedSession {
        record.session(deliveryState: try aggregateDeliveryState(for: record.id))
    }

    private func aggregateDeliveryState(for sessionID: UUID) throws -> DeliveryState {
        aggregateDeliveryState(of: try destinationRecords(for: sessionID))
    }

    private func aggregateDeliveryState(of records: [DestinationDeliveryRecord]) -> DeliveryState {
        guard records.count == DeliveryDestination.allCases.count else { return .pending }
        if records.allSatisfy({ $0.phase == .delivered }) { return .delivered }
        if records.contains(where: { $0.phase == .delivering }) { return .delivering }
        if let failed = records.first(where: { $0.phase == .failed }) { return .failed(errorCategory: failed.errorCategory ?? "unknown") }
        return .pending
    }

    private func updateLegacyAggregateState(for sessionID: UUID) throws {
        var descriptor = FetchDescriptor<SessionRecord>(predicate: #Predicate { $0.id == sessionID })
        descriptor.fetchLimit = 1
        guard let record = try context.fetch(descriptor).first else { throw SessionRepositoryError.sessionNotFound }
        record.setDeliveryState(try aggregateDeliveryState(for: sessionID))
    }

    private func set(_ record: DestinationDeliveryRecord, to state: DeliveryState) {
        switch state {
        case .pending:
            record.phaseRawValue = DeliveryPhase.pending.rawValue
            record.errorCategory = nil
            record.retryNotBefore = nil
        case .delivering:
            record.phaseRawValue = DeliveryPhase.delivering.rawValue
            record.errorCategory = nil
            record.retryNotBefore = nil
        case .delivered:
            record.phaseRawValue = DeliveryPhase.delivered.rawValue
            record.errorCategory = nil
            record.retryNotBefore = nil
        case let .failed(errorCategory):
            record.phaseRawValue = DeliveryPhase.failed.rawValue
            record.errorCategory = sanitizedErrorCategory(errorCategory)
            record.retryNotBefore = nil
        }
    }

    private func destinationRecordsBySession() throws -> [UUID: [DestinationDeliveryRecord]] {
        Dictionary(grouping: try context.fetch(FetchDescriptor<DestinationDeliveryRecord>()), by: \.sessionID)
    }

    /// Runs once for each store, because every session saved since then gets its records with it.
    private func migrateLegacyDeliveryRecordsIfNeeded() throws {
        guard !didMigrateLegacyDeliveryRecords else { return }
        let sessions = try context.fetch(FetchDescriptor<SessionRecord>())
        let deliveries = try destinationRecordsBySession()
        var didCreateRecords = false
        for session in sessions {
            let existingDestinations = Set((deliveries[session.id] ?? []).map(\.destination))
            for destination in DeliveryDestination.allCases where !existingDestinations.contains(destination) {
                // The legacy aggregate represented the original Apple Notes outbox.
                // A migration preserves it there and starts Notion pending, avoiding
                // any false claim that a legacy session reached both destinations.
                let legacyState: DeliveryState = destination == .appleNotes ? session.deliveryState : .pending
                let record = DestinationDeliveryRecord(sessionID: session.id, destination: destination)
                set(record, to: legacyState)
                context.insert(record)
                didCreateRecords = true
            }
        }
        if didCreateRecords { try context.save() }
        didMigrateLegacyDeliveryRecords = true
    }

    private func sanitizedErrorCategory(_ rawValue: String) -> String {
        switch rawValue {
        case "authorization", "configuration", "network", "notesUnavailable", "notionUnavailable", "permissionDenied", "schema", "unknown":
            rawValue
        default:
            "unknown"
        }
    }
}
