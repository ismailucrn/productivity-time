import Foundation

enum SessionRepositoryError: Error, Equatable {
    case activityNameConflict
    case activityNotFound
    case activityHasActiveSession
    case sessionIDConflict
    case sessionNotFound
    case destinationDeliveryNotFound
    case invalidDeliveryStateTransition
}

@MainActor
protocol SessionRepository {
    func createActivity(named name: ActivityName, createdAt: Date) throws -> Activity
    func renameActivity(_ id: UUID, to name: ActivityName) throws -> Activity
    func deleteActivity(_ id: UUID) throws
    func setActivityPinned(_ id: UUID, isPinned: Bool) throws
    /// Moves an activity to the place of another one, which makes room for it.
    /// Pinned activities come first, so both have to be pinned or both unpinned.
    func moveActivity(_ id: UUID, toPlaceOf otherID: UUID) throws
    func activities() throws -> [Activity]
    func saveCompleted(_ session: CompletedSession) throws
    /// Leaves the delivery records as they are, so that nothing is sent twice.
    func updateCompletedSession(_ id: UUID, duration: Duration, completedAt: Date) throws
    /// Also deletes the delivery records of the session, so that nothing more is sent for it.
    func deleteCompletedSession(_ id: UUID) throws
    func completedSessions() throws -> [CompletedSession]
    func completedSession(_ id: UUID) throws -> CompletedSession?
    func pendingDeliverySessions() throws -> [CompletedSession]
    func deliveryRecords(for sessionID: UUID) throws -> [DestinationDelivery]
    func deliveryRecords(for sessions: [CompletedSession]) throws -> [DestinationDelivery]
    func pendingDeliveryRecords(for destination: DeliveryDestination, at date: Date) throws -> [DestinationDelivery]
    func claimDelivery(sessionID: UUID, destination: DeliveryDestination, at date: Date) throws -> DestinationDelivery?
    func markDeliverySucceeded(sessionID: UUID, destination: DeliveryDestination) throws
    func markDeliveryFailed(sessionID: UUID, destination: DeliveryDestination, errorCategory: String, retryNotBefore: Date?) throws
    func retryDelivery(sessionID: UUID, destination: DeliveryDestination) throws
    func recoverInterruptedDeliveries() throws
    func updateDeliveryState(sessionID: UUID, to state: DeliveryState) throws
    func saveActive(_ snapshot: ActiveSessionSnapshot?) throws
    func loadActive() throws -> ActiveSessionSnapshot?
}

/// Simple versions for small stores. `SwiftDataStore` answers each of these with one query.
extension SessionRepository {
    func completedSession(_ id: UUID) throws -> CompletedSession? {
        try completedSessions().first { $0.id == id }
    }

    func deliveryRecords(for sessions: [CompletedSession]) throws -> [DestinationDelivery] {
        try sessions.flatMap { try deliveryRecords(for: $0.id) }
    }
}
