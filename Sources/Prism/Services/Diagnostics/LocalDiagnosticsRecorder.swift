import Darwin
import Foundation
import OSLog

enum LocalDiagnosticRecordingOutcome: Equatable, Sendable {
    case recorded(LocalDiagnosticsHistory)
    case failed(LocalDiagnosticFailure)
}

enum LocalDiagnosticsLifecycleEvent: String, Sendable {
    case repositoryOpened = "repository_opened"
    case historyCleared = "history_cleared"
    case allLocalDataDeletionStarted = "all_local_data_deletion_started"
    case allLocalDataDeletionFinished = "all_local_data_deletion_finished"
}

enum LocalDiagnosticsClearComponent: String, Hashable, Sendable {
    case historyFile
    case key
    case repository
}

enum LocalDiagnosticsClearError: Error, Equatable, Sendable {
    case incomplete(Set<LocalDiagnosticsClearComponent>)
}

enum LocalDiagnosticsManagerError: Error, Equatable, Sendable {
    case unavailable
}

protocol LocalDiagnosticsManaging: Sendable {
    func load() async throws -> LocalDiagnosticsHistory?
    func record(
        event: LocalDiagnosticEventCode,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) async -> LocalDiagnosticRecordingOutcome
    func clear() async throws
}

protocol LocalDiagnosticsEventLogging: Sendable {
    func logRecord(
        event: LocalDiagnosticEventCode,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) async
    func logLifecycle(
        event: LocalDiagnosticsLifecycleEvent,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) async
}

struct UnifiedLocalDiagnosticsLogger: LocalDiagnosticsEventLogging {
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Prism",
        category: "LocalDiagnostics"
    )

    func logRecord(
        event: LocalDiagnosticEventCode,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) async {
        let failureCode = failure?.rawValue ?? "none"
        logger.info(
            "record event=\(event.rawValue, privacy: .public) result=\(result.rawValue, privacy: .public) failure=\(failureCode, privacy: .public)"
        )
    }

    func logLifecycle(
        event: LocalDiagnosticsLifecycleEvent,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) async {
        let failureCode = failure?.rawValue ?? "none"
        logger.info(
            "lifecycle event=\(event.rawValue, privacy: .public) result=\(result.rawValue, privacy: .public) failure=\(failureCode, privacy: .public)"
        )
    }
}

actor LocalDiagnosticsRecorder: LocalDiagnosticsManaging {
    private var repository: (any LocalDiagnosticsRepository)?
    private let keyManager: any LocalDiagnosticsKeyManaging
    private let reopenRepository: @Sendable () async throws -> any LocalDiagnosticsRepository
    private let appVersion: String
    private let now: @Sendable () -> Date
    private let logger: any LocalDiagnosticsEventLogging

    init(
        repository: any LocalDiagnosticsRepository,
        keyManager: any LocalDiagnosticsKeyManaging,
        reopenRepository: @escaping @Sendable () async throws -> any LocalDiagnosticsRepository,
        appVersion: String,
        now: @escaping @Sendable () -> Date = Date.init,
        logger: any LocalDiagnosticsEventLogging = UnifiedLocalDiagnosticsLogger()
    ) {
        self.repository = repository
        self.keyManager = keyManager
        self.reopenRepository = reopenRepository
        self.appVersion = appVersion
        self.now = now
        self.logger = logger
    }

    func load() async throws -> LocalDiagnosticsHistory? {
        guard let repository else {
            throw LocalDiagnosticsManagerError.unavailable
        }
        return try await repository.load()
    }

    func record(
        event: LocalDiagnosticEventCode,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) async -> LocalDiagnosticRecordingOutcome {
        let occurredAt = now()
        let record: LocalDiagnosticRecord
        do {
            record = try LocalDiagnosticRecord(
                id: UUID(),
                occurredAt: occurredAt,
                eventCode: event,
                result: result,
                failure: failure,
                appVersion: appVersion,
                referenceDate: occurredAt
            )
        } catch {
            return await recordingFailure(event: event, failure: .validationFailed)
        }

        for attempt in 0..<2 {
            guard let repository else {
                return await recordingFailure(
                    event: event,
                    failure: .diagnosticWriteFailed
                )
            }
            do {
                let current = try await repository.load()
                let proposedRevision: Int
                if let revision = current?.revision {
                    let (next, overflow) = revision.addingReportingOverflow(1)
                    guard !overflow else {
                        return await recordingFailure(
                            event: event,
                            failure: .diagnosticWriteFailed
                        )
                    }
                    proposedRevision = next
                } else {
                    proposedRevision = 0
                }
                let retained = ([record] + (current?.records ?? []))
                    .sorted(by: Self.recordComesBefore)
                    .prefix(LocalDiagnosticsHistory.maximumRecords)
                let history = try LocalDiagnosticsHistory(
                    revision: proposedRevision,
                    records: Array(retained)
                )
                try await repository.save(
                    history,
                    expectedRevision: current?.revision
                )
                await logger.logRecord(
                    event: event,
                    result: result,
                    failure: failure
                )
                return .recorded(history)
            } catch LocalDiagnosticsRepositoryError.staleRevision where attempt == 0 {
                continue
            } catch {
                return await recordingFailure(
                    event: event,
                    failure: Self.classify(error)
                )
            }
        }
        return await recordingFailure(event: event, failure: .diagnosticWriteFailed)
    }

    func clear() async throws {
        var keyWasDeleted = false
        if let repository {
            do {
                if let rotating = repository as? any LocalDiagnosticsKeyRotatingRepository {
                    try await rotating.clearAndDeleteKey { [keyManager] in
                        try keyManager.deleteKey()
                    }
                    keyWasDeleted = true
                } else {
                    try await repository.clear()
                }
                self.repository = nil
            } catch {
                await logger.logLifecycle(
                    event: .historyCleared,
                    result: .failed,
                    failure: Self.classify(error)
                )
                throw LocalDiagnosticsClearError.incomplete([.historyFile])
            }
        }

        if !keyWasDeleted {
            do {
                try keyManager.deleteKey()
            } catch {
                await logger.logLifecycle(
                    event: .historyCleared,
                    result: .failed,
                    failure: Self.classify(error)
                )
                throw LocalDiagnosticsClearError.incomplete([.key])
            }
        }

        do {
            repository = try await reopenRepository()
        } catch {
            await logger.logLifecycle(
                event: .historyCleared,
                result: .incomplete,
                failure: Self.classify(error)
            )
            throw LocalDiagnosticsClearError.incomplete([.repository])
        }
        await logger.logLifecycle(
            event: .historyCleared,
            result: .succeeded,
            failure: nil
        )
    }

    private func recordingFailure(
        event: LocalDiagnosticEventCode,
        failure: LocalDiagnosticFailure
    ) async -> LocalDiagnosticRecordingOutcome {
        await logger.logRecord(
            event: event,
            result: .incomplete,
            failure: failure
        )
        return .failed(failure)
    }

    private static func recordComesBefore(
        _ lhs: LocalDiagnosticRecord,
        _ rhs: LocalDiagnosticRecord
    ) -> Bool {
        if lhs.occurredAt != rhs.occurredAt {
            return lhs.occurredAt > rhs.occurredAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    static func classify(_ error: Error) -> LocalDiagnosticFailure {
        if let keyError = error as? LocalDiagnosticsKeyProviderError {
            switch keyError {
            case .keychainLocked: return .keychainLocked
            case .accessDenied: return .accessDenied
            case .missing, .malformed: return .keyMissingOrMalformed
            case .storage(let code), .osStatus(let code):
                return code == ENOSPC ? .storageFull : .storageUnavailable
            case .unsafeStorage: return .accessDenied
            case .randomGenerationFailed: return .diagnosticWriteFailed
            }
        }
        if let repositoryError = error as? EncryptedLocalDiagnosticsRepositoryError {
            switch repositoryError {
            case .unsupportedSchema: return .incompatibleFormat
            case .decryptionFailed, .corruptState: return .dataCorrupt
            case .stateTooLarge: return .dataCorrupt
            case .unsafeStorage: return .accessDenied
            case .storage(_, let code):
                return code == ENOSPC ? .storageFull : .storageUnavailable
            case .encryptionFailed: return .diagnosticWriteFailed
            }
        }
        if error is LocalDiagnosticValidationError {
            return .validationFailed
        }
        return .diagnosticWriteFailed
    }
}
