import Foundation
import Observation

typealias LocalDiagnosticsRecordingHandler = @MainActor @Sendable (
    LocalDiagnosticEventCode,
    LocalDiagnosticResult,
    LocalDiagnosticFailure?
) async -> Void

enum LocalDiagnosticsAvailabilityFailure: String, Equatable, Sendable {
    case keychainLocked
    case unrecoverable
    case incompatible
    case unavailable
}

enum LocalDiagnosticsViewState: Equatable, Sendable {
    case idle
    case loading
    case empty
    case ready(LocalDiagnosticsHistory)
    case failed(LocalDiagnosticsAvailabilityFailure)
}

@MainActor
@Observable
final class LocalDiagnosticsController {
    private(set) var state: LocalDiagnosticsViewState = .idle
    private(set) var isHistoryIncomplete = false
    private(set) var isClearing = false
    private(set) var clearFailure: LocalDiagnosticsAvailabilityFailure?
    @ObservationIgnored private let manager: any LocalDiagnosticsManaging
    @ObservationIgnored private var pendingRecording: Task<Void, Never>?

    init(manager: any LocalDiagnosticsManaging) {
        self.manager = manager
    }

    func load() async {
        state = .loading
        do {
            if let history = try await manager.load() {
                state = history.records.isEmpty ? .empty : .ready(history)
            } else {
                state = .empty
            }
        } catch {
            state = .failed(Self.classify(error))
        }
    }

    func record(
        event: LocalDiagnosticEventCode,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) async {
        switch await manager.record(
            event: event,
            result: result,
            failure: failure
        ) {
        case .recorded(let history):
            state = history.records.isEmpty ? .empty : .ready(history)
        case .failed:
            isHistoryIncomplete = true
        }
    }

    func enqueueRecord(
        event: LocalDiagnosticEventCode,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) {
        let predecessor = pendingRecording
        pendingRecording = Task { [weak self] in
            await predecessor?.value
            await self?.record(event: event, result: result, failure: failure)
        }
    }

    func performAndRecord(
        _ event: LocalDiagnosticEventCode,
        failure: LocalDiagnosticFailure = .unknown,
        operation: @MainActor () async -> Bool
    ) async -> Bool {
        let outcome = await operation()
        enqueueRecord(
            event: event,
            result: outcome ? .succeeded : .failed,
            failure: outcome ? nil : failure
        )
        return outcome
    }

    @discardableResult
    func clear() async -> Bool {
        guard !isClearing else { return false }
        isClearing = true
        clearFailure = nil
        defer { isClearing = false }
        await pendingRecording?.value
        pendingRecording = nil
        do {
            try await manager.clear()
            state = .empty
            isHistoryIncomplete = false
            return true
        } catch {
            clearFailure = Self.classify(error)
            return false
        }
    }

    private static func classify(_ error: Error) -> LocalDiagnosticsAvailabilityFailure {
        if let keyError = error as? LocalDiagnosticsKeyProviderError {
            switch keyError {
            case .keychainLocked: return .keychainLocked
            case .missing, .malformed: return .unrecoverable
            case .accessDenied, .unsafeStorage, .osStatus, .storage,
                 .randomGenerationFailed:
                return .unavailable
            }
        }
        if let repositoryError = error as? EncryptedLocalDiagnosticsRepositoryError {
            switch repositoryError {
            case .unsupportedSchema: return .incompatible
            case .decryptionFailed, .corruptState, .stateTooLarge, .unsafeStorage:
                return .unrecoverable
            case .encryptionFailed, .storage: return .unavailable
            }
        }
        return .unavailable
    }
}
