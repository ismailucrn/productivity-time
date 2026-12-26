import Foundation

@MainActor
protocol DeliveryCoordinating: AnyObject {
    func deliverPending(destination: DeliveryDestination) async -> [DeliveryAttemptResult]
    func deliverAllPending() async -> [DeliveryAttemptResult]
    func retry(sessionID: UUID, destination: DeliveryDestination) async -> DeliveryAttemptResult
}

@MainActor final class DeliveryCoordinator {
    private let repository: any SessionRepository; private let notes: any NotesSessionSink; private let notion: any NotionSessionSink
    private let notesTarget: () -> NotesTarget; private let notionConfiguration: () -> NotionConfiguration; private let now: @Sendable () -> Date
    private let isNotionSetUp: () -> Bool
    private var inFlight = Set<String>()
    init(repository: any SessionRepository, notes: any NotesSessionSink, notion: any NotionSessionSink, notesTarget: @escaping () -> NotesTarget, notionConfiguration: @escaping () -> NotionConfiguration, isNotionSetUp: @escaping () -> Bool = { true }, now: @escaping @Sendable () -> Date = Date.init) { self.repository = repository; self.notes = notes; self.notion = notion; self.notesTarget = notesTarget; self.notionConfiguration = notionConfiguration; self.isNotionSetUp = isNotionSetUp; self.now = now }
    func deliverPending(destination: DeliveryDestination) async -> [DeliveryAttemptResult] {
        // Sessions wait as pending until Notion is set up, because trying them would mark them failed.
        if destination == .notion, !isNotionSetUp() { return [] }
        let jobs: [DestinationDelivery]
        do { jobs = try repository.pendingDeliveryRecords(for: destination, at: now()) }
        catch { return [failed(sessionID: nil, destination: destination, category: .pendingFetch)] }
        var results = [DeliveryAttemptResult](); for job in jobs {
            let result = await deliver(sessionID: job.sessionID, destination: destination)
            results.append(result)
            // The other jobs would fail the same way, as when the data source does not exist.
            if result.outcome == .failed(DeliveryError.configuration.category) { break }
        }
        return results
    }
    func deliverAllPending() async -> [DeliveryAttemptResult] { await deliverPending(destination: .appleNotes) + deliverPending(destination: .notion) }
    func retry(sessionID: UUID, destination: DeliveryDestination) async -> DeliveryAttemptResult {
        do {
            try repository.retryDelivery(sessionID: sessionID, destination: destination)
            return await deliver(sessionID: sessionID, destination: destination)
        } catch {
            return failed(sessionID: sessionID, destination: destination, category: .retry)
        }
    }
    private func deliver(sessionID: UUID, destination: DeliveryDestination) async -> DeliveryAttemptResult {
        let key = DestinationDeliveryRecord.jobKey(sessionID: sessionID, destination: destination); guard !inFlight.contains(key) else { return DeliveryAttemptResult(sessionID: sessionID, destination: destination, outcome: .skipped) }; inFlight.insert(key); defer { inFlight.remove(key) }

        let claim: DestinationDelivery
        do {
            guard let value = try repository.claimDelivery(sessionID: sessionID, destination: destination, at: now()) else {
                return DeliveryAttemptResult(sessionID: sessionID, destination: destination, outcome: .skipped)
            }
            claim = value
        } catch {
            return failed(sessionID: sessionID, destination: destination, category: .claim)
        }

        let session: CompletedSession
        do {
            guard let value = try repository.completedSession(sessionID) else {
                return await markClaimFailed(sessionID: sessionID, destination: destination, category: DeliveryAttemptFailureCategory.sessionLoad.rawValue, retryNotBefore: nil)
            }
            session = value
        } catch {
            return await markClaimFailed(sessionID: sessionID, destination: destination, category: DeliveryAttemptFailureCategory.sessionLoad.rawValue, retryNotBefore: nil)
        }

        _ = claim
        do {
            switch destination {
            case .appleNotes: _ = try await notes.deliver(session, to: notesTarget())
            case .notion: _ = try await notion.deliver(session, configuration: notionConfiguration())
            }
        } catch let error as DeliveryError {
            return await markClaimFailed(sessionID: sessionID, destination: destination, category: error.category, retryNotBefore: error.retryNotBefore)
        } catch {
            return await markClaimFailed(sessionID: sessionID, destination: destination, category: DeliveryAttemptFailureCategory.unknown.rawValue, retryNotBefore: nil)
        }

        do {
            try repository.markDeliverySucceeded(sessionID: sessionID, destination: destination)
            return DeliveryAttemptResult(sessionID: sessionID, destination: destination, outcome: .delivered)
        } catch {
            return await markClaimFailed(sessionID: sessionID, destination: destination, category: DeliveryAttemptFailureCategory.markSuccess.rawValue, retryNotBefore: nil)
        }
    }

    private func markClaimFailed(sessionID: UUID, destination: DeliveryDestination, category: String, retryNotBefore: Date?) async -> DeliveryAttemptResult {
        do {
            try repository.markDeliveryFailed(sessionID: sessionID, destination: destination, errorCategory: category, retryNotBefore: retryNotBefore)
            return DeliveryAttemptResult(sessionID: sessionID, destination: destination, outcome: .failed(category))
        } catch {
            return failed(sessionID: sessionID, destination: destination, category: .markFailure)
        }
    }

    private func failed(sessionID: UUID?, destination: DeliveryDestination, category: DeliveryAttemptFailureCategory) -> DeliveryAttemptResult {
        DeliveryAttemptResult(sessionID: sessionID, destination: destination, outcome: .failed(category.rawValue))
    }
}

extension DeliveryCoordinator: DeliveryCoordinating {}
