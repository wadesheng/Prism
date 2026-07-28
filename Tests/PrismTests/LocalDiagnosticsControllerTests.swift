import Darwin
import Foundation
import Testing
@testable import Prism

@Suite("Non-authoritative local diagnostics controller")
struct LocalDiagnosticsControllerTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_500)

    @Test("Controller exposes empty, ready, corrupt, and unavailable states")
    @MainActor
    func loadStates() async throws {
        let empty = LocalDiagnosticsController(manager: StubDiagnosticsManager(load: .success(nil)))
        await empty.load()
        #expect(empty.state == .empty)

        let history = try makeHistory(revision: 0)
        let ready = LocalDiagnosticsController(
            manager: StubDiagnosticsManager(load: .success(history))
        )
        await ready.load()
        #expect(ready.state == .ready(history))

        let storageFailed = LocalDiagnosticsController(
            manager: StubDiagnosticsManager(load: .failure(
                LocalDiagnosticsKeyProviderError.storage(EIO)
            ))
        )
        await storageFailed.load()
        #expect(storageFailed.state == .failed(.unavailable))

        let corrupt = LocalDiagnosticsController(
            manager: StubDiagnosticsManager(load: .failure(
                EncryptedLocalDiagnosticsRepositoryError.decryptionFailed
            ))
        )
        await corrupt.load()
        #expect(corrupt.state == .failed(.unrecoverable))

        let unavailable = LocalDiagnosticsController(
            manager: StubDiagnosticsManager(load: .failure(TestFailure.expected))
        )
        await unavailable.load()
        #expect(unavailable.state == .failed(.unavailable))
    }

    @Test("Financial operation runs once and remains successful when diagnostics fail")
    @MainActor
    func operationOutcomeIsAuthoritative() async {
        let manager = StubDiagnosticsManager(
            load: .success(nil),
            record: .failed(.diagnosticWriteFailed)
        )
        let controller = LocalDiagnosticsController(manager: manager)
        var financialCalls = 0

        let result = await controller.performAndRecord(.backupCreated) {
            financialCalls += 1
            return true
        }

        #expect(result)
        #expect(financialCalls == 1)
        await manager.waitForRecordCall()
        #expect(controller.isHistoryIncomplete)
        #expect(await manager.recordCalls == 1)
        #expect(await manager.lastResult == .succeeded)
    }

    @Test("Enqueuing diagnostics returns before persistent recording finishes")
    @MainActor
    func enqueueIsNonBlocking() async {
        let manager = BlockingDiagnosticsManager()
        let controller = LocalDiagnosticsController(manager: manager)

        controller.enqueueRecord(
            event: .assetImported,
            result: .succeeded,
            failure: nil
        )
        await manager.waitUntilStarted()
        #expect(await manager.isBlocked)
        await manager.release()
        await Task.yield()
    }

    @Test("Recorder retries one diagnostic CAS conflict and retains only newest one hundred")
    func recorderCASAndRetention() async throws {
        let existing = try (0..<LocalDiagnosticsHistory.maximumRecords).map { offset in
            try LocalDiagnosticRecord(
                id: UUID(uuidString: String(
                    format: "00000000-0000-0000-0000-%012d",
                    offset
                ))!,
                occurredAt: now.addingTimeInterval(TimeInterval(-offset - 1)),
                eventCode: .marketDataRefreshed,
                result: .succeeded,
                failure: nil,
                appVersion: "1.0.0"
            )
        }
        let repository = CASConflictDiagnosticsRepository(
            current: try LocalDiagnosticsHistory(revision: 0, records: existing)
        )
        let recorder = LocalDiagnosticsRecorder(
            repository: repository,
            keyManager: FixedLocalDiagnosticsKeyManager(key: Data(repeating: 1, count: 32)),
            reopenRepository: { repository },
            appVersion: "1.0.0",
            now: { self.now },
            logger: RecordingDiagnosticsLogger()
        )

        let outcome = await recorder.record(
            event: .backupCreated,
            result: .succeeded,
            failure: nil
        )

        guard case .recorded(let history) = outcome else {
            Issue.record("Expected a recorded history")
            return
        }
        #expect(await repository.saveCalls == 2)
        #expect(history.revision == 1)
        #expect(history.records.count == LocalDiagnosticsHistory.maximumRecords)
        #expect(history.records.first?.eventCode == .backupCreated)
        #expect(history.records.last?.id != existing.last?.id)
    }

    @Test("Clear removes history, rotates the exact key, and reopens before success")
    func clearRotation() async throws {
        let original = MemoryDiagnosticsRepository(history: try makeHistory(revision: 0))
        let replacement = MemoryDiagnosticsRepository(history: nil)
        let keyManager = RecordingDiagnosticsKeyManager()
        let recorder = LocalDiagnosticsRecorder(
            repository: original,
            keyManager: keyManager,
            reopenRepository: { replacement },
            appVersion: "1.0.0",
            now: { self.now },
            logger: RecordingDiagnosticsLogger()
        )

        try await recorder.clear()

        #expect(await original.clearCalls == 1)
        #expect(keyManager.deleteCalls == 1)
        #expect(try await recorder.load() == nil)
        let outcome = await recorder.record(
            event: .appLaunched,
            result: .succeeded,
            failure: nil
        )
        guard case .recorded = outcome else {
            Issue.record("Expected replacement repository to accept records")
            return
        }
        #expect(await replacement.saveCalls == 1)
    }

    private func makeHistory(revision: Int) throws -> LocalDiagnosticsHistory {
        try LocalDiagnosticsHistory(
            revision: revision,
            records: [try LocalDiagnosticRecord(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                occurredAt: now,
                eventCode: .ledgerOpened,
                result: .succeeded,
                failure: nil,
                appVersion: "1.0.0"
            )]
        )
    }
}

private enum TestFailure: Error { case expected }

private actor StubDiagnosticsManager: LocalDiagnosticsManaging {
    private let loadResult: Result<LocalDiagnosticsHistory?, Error>
    private let recordResult: LocalDiagnosticRecordingOutcome
    private(set) var recordCalls = 0
    private(set) var lastResult: LocalDiagnosticResult?
    private var recordWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        load: Result<LocalDiagnosticsHistory?, Error>,
        record: LocalDiagnosticRecordingOutcome = .failed(.diagnosticWriteFailed)
    ) {
        loadResult = load
        recordResult = record
    }

    func load() async throws -> LocalDiagnosticsHistory? { try loadResult.get() }

    func record(
        event: LocalDiagnosticEventCode,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) async -> LocalDiagnosticRecordingOutcome {
        recordCalls += 1
        lastResult = result
        recordWaiters.forEach { $0.resume() }
        recordWaiters.removeAll()
        return recordResult
    }

    func waitForRecordCall() async {
        if recordCalls > 0 { return }
        await withCheckedContinuation { recordWaiters.append($0) }
    }

    func clear() async throws {}
}

private actor BlockingDiagnosticsManager: LocalDiagnosticsManaging {
    private(set) var isBlocked = false
    private var released = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []

    func load() async throws -> LocalDiagnosticsHistory? { nil }

    func record(
        event: LocalDiagnosticEventCode,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) async -> LocalDiagnosticRecordingOutcome {
        isBlocked = true
        startWaiters.forEach { $0.resume() }
        startWaiters.removeAll()
        while !released { await Task.yield() }
        isBlocked = false
        return .failed(.diagnosticWriteFailed)
    }

    func clear() async throws {}

    func waitUntilStarted() async {
        if isBlocked { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    func release() { released = true }
}

private actor CASConflictDiagnosticsRepository: LocalDiagnosticsRepository {
    private var current: LocalDiagnosticsHistory
    private(set) var saveCalls = 0

    init(current: LocalDiagnosticsHistory) { self.current = current }

    func load() async throws -> LocalDiagnosticsHistory? { current }

    func save(
        _ history: LocalDiagnosticsHistory,
        expectedRevision: Int?
    ) async throws {
        saveCalls += 1
        if saveCalls == 1 {
            throw LocalDiagnosticsRepositoryError.staleRevision(
                current: current.revision,
                attempted: expectedRevision
            )
        }
        guard expectedRevision == current.revision else {
            throw LocalDiagnosticsRepositoryError.staleRevision(
                current: current.revision,
                attempted: expectedRevision
            )
        }
        current = history
    }

    func clear() async throws {}
}

private actor MemoryDiagnosticsRepository: LocalDiagnosticsRepository {
    private var history: LocalDiagnosticsHistory?
    private(set) var saveCalls = 0
    private(set) var clearCalls = 0

    init(history: LocalDiagnosticsHistory?) { self.history = history }

    func load() async throws -> LocalDiagnosticsHistory? { history }

    func save(
        _ history: LocalDiagnosticsHistory,
        expectedRevision: Int?
    ) async throws {
        saveCalls += 1
        self.history = history
    }

    func clear() async throws {
        clearCalls += 1
        history = nil
    }
}

private final class RecordingDiagnosticsKeyManager: LocalDiagnosticsKeyManaging, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var deleteCalls = 0

    func key() throws -> Data { Data(repeating: 2, count: 32) }

    func deleteKey() throws {
        lock.withLock { deleteCalls += 1 }
    }
}

private actor RecordingDiagnosticsLogger: LocalDiagnosticsEventLogging {
    func logRecord(
        event: LocalDiagnosticEventCode,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) async {}

    func logLifecycle(
        event: LocalDiagnosticsLifecycleEvent,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) async {}
}
