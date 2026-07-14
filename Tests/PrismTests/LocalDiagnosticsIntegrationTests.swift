import Foundation
import Testing
@testable import Prism

@Suite("Local diagnostics operation integration")
struct LocalDiagnosticsIntegrationTests {
    private enum Failure: Error { case expected }

    @Test("Bootstrap records app launch once and the final ledger-open result")
    @MainActor
    func bootstrapEvents() async throws {
        let store = try makeStore()
        let manager = IntegrationDiagnosticsManager()
        let context = SharedAppContext(
            makeStore: { store },
            makeLocalDiagnosticsRuntime: {
                AppBootstrap.LocalDiagnosticsRuntime(manager: manager)
            }
        )

        await context.retry()
        await manager.waitForEventCount(2)

        #expect(context.store === store)
        #expect(await manager.events == [
            IntegrationDiagnosticEvent(.appLaunched, .succeeded, nil),
            IntegrationDiagnosticEvent(.ledgerOpened, .succeeded, nil),
        ])
    }

    @Test("Ledger failure is audited without hiding or retrying the store failure")
    @MainActor
    func failedLedgerOpen() async {
        let manager = IntegrationDiagnosticsManager()
        var storeCalls = 0
        let context = SharedAppContext(
            makeStore: {
                storeCalls += 1
                throw Failure.expected
            },
            makeLocalDiagnosticsRuntime: {
                AppBootstrap.LocalDiagnosticsRuntime(manager: manager)
            }
        )

        await context.retry()
        await manager.waitForEventCount(2)

        #expect(storeCalls == 1)
        #expect(context.failure == .storageUnavailable)
        #expect(await manager.events.last == IntegrationDiagnosticEvent(
            .ledgerOpened,
            .failed,
            .storageUnavailable
        ))
    }

    @Test("Audited financial operation runs once and keeps its result when recording fails")
    @MainActor
    func financialResultRemainsAuthoritative() async throws {
        let store = try makeStore()
        let manager = IntegrationDiagnosticsManager(failsRecording: true)
        let context = SharedAppContext(
            makeStore: { store },
            makeLocalDiagnosticsRuntime: {
                AppBootstrap.LocalDiagnosticsRuntime(manager: manager)
            }
        )
        await context.retry()
        var operationCalls = 0

        let succeeded = await context.performAuditedOperation(
            event: .backupRestored,
            failure: .validationFailed
        ) {
            operationCalls += 1
            return true
        }
        await manager.waitForEventCount(3)
        while context.localDiagnosticsController?.isHistoryIncomplete != true {
            await Task.yield()
        }

        #expect(succeeded)
        #expect(operationCalls == 1)
        #expect(context.localDiagnosticsController?.isHistoryIncomplete == true)
    }

    @Test("Backups and readable exports contain no local diagnostic history")
    func exportIsolation() throws {
        let snapshot = try minimalSnapshot()
        let forbidden = [
            "diagnostics", "app_launched", "backup_created",
            "00000000-0000-0000-0000-000000000099",
        ]
        let backup = try PrismBackupService().seal(
            snapshot: snapshot,
            passphrase: "a-local-test-passphrase",
            exportedAt: snapshot.updatedAt
        )
        let opened = try PrismBackupService().open(
            backup,
            passphrase: "a-local-test-passphrase"
        )
        let decodedBackup = String(
            decoding: try JSONEncoder().encode(opened),
            as: UTF8.self
        )
        let json = String(
            decoding: try ReadableLedgerExportService().json(
                snapshot: snapshot,
                advisorReportHistory: [],
                exportedAt: snapshot.updatedAt
            ),
            as: UTF8.self
        )
        let csv = String(
            decoding: try ReadableLedgerExportService().csv(snapshot: snapshot),
            as: UTF8.self
        )
        let report = try PeriodicReportGenerator(
            timeZone: TimeZone(secondsFromGMT: 0)!
        ).generate(
            kind: .monthly,
            ledger: snapshot,
            generatedAt: snapshot.updatedAt,
            baseline: nil
        )
        let markdown = String(
            decoding: try PeriodicReportMarkdownExporter().export(report),
            as: UTF8.self
        )

        for output in [decodedBackup, json, csv, markdown] {
            for value in forbidden {
                #expect(!output.contains(value))
            }
        }
    }

    @MainActor
    private func makeStore() throws -> AppStore {
        AppStore(repository: InMemoryLedgerRepository(snapshot: try minimalSnapshot()))
    }

    private func minimalSnapshot() throws -> LedgerSnapshot {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        return try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: date),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: date
        )
    }
}

private struct IntegrationDiagnosticEvent: Equatable, Sendable {
    let event: LocalDiagnosticEventCode
    let result: LocalDiagnosticResult
    let failure: LocalDiagnosticFailure?

    init(
        _ event: LocalDiagnosticEventCode,
        _ result: LocalDiagnosticResult,
        _ failure: LocalDiagnosticFailure?
    ) {
        self.event = event
        self.result = result
        self.failure = failure
    }
}

private actor IntegrationDiagnosticsManager: LocalDiagnosticsManaging {
    private let failsRecording: Bool
    private var history: LocalDiagnosticsHistory?
    private(set) var events: [IntegrationDiagnosticEvent] = []
    private var waiters: [(Int, CheckedContinuation<Void, Never>)] = []

    init(failsRecording: Bool = false) {
        self.failsRecording = failsRecording
    }

    func load() async throws -> LocalDiagnosticsHistory? { history }

    func record(
        event: LocalDiagnosticEventCode,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) async -> LocalDiagnosticRecordingOutcome {
        events.append(IntegrationDiagnosticEvent(event, result, failure))
        let ready = waiters.filter { events.count >= $0.0 }
        waiters.removeAll { events.count >= $0.0 }
        ready.forEach { $0.1.resume() }
        if failsRecording { return .failed(.diagnosticWriteFailed) }
        do {
            let revision = (history?.revision ?? -1) + 1
            let record = try LocalDiagnosticRecord(
                id: UUID(),
                occurredAt: Date(timeIntervalSince1970: 1_700_000_100 + Double(revision)),
                eventCode: event,
                result: result,
                failure: failure,
                appVersion: "1.0.0"
            )
            history = try LocalDiagnosticsHistory(
                revision: revision,
                records: [record] + (history?.records ?? [])
            )
            return .recorded(history!)
        } catch {
            return .failed(.diagnosticWriteFailed)
        }
    }

    func clear() async throws { history = nil }

    func waitForEventCount(_ count: Int) async {
        if events.count >= count { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }
}
