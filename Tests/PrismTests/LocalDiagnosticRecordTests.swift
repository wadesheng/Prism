import Foundation
import Testing
@testable import Prism

@Suite("Bounded local diagnostic records")
struct LocalDiagnosticRecordTests {
    private let olderDate = Date(timeIntervalSince1970: 1_700_000_000)
    private let newerDate = Date(timeIntervalSince1970: 1_700_000_100)

    @Test("Event codes are fixed and exhaustive")
    func fixedEventCodes() {
        #expect(LocalDiagnosticEventCode.allCases.map(\.rawValue) == [
            "app_launched",
            "ledger_opened",
            "backup_created",
            "backup_restored",
            "asset_imported",
            "market_data_refreshed",
            "intelligence_refreshed",
            "daily_brief_generated",
            "action_plan_saved",
            "periodic_report_generated",
            "all_local_data_deleted",
        ])
    }

    @Test("History validates and canonicalizes newest first with a stable tie break")
    func boundedCanonicalHistory() throws {
        let oldest = try makeRecord(
            id: "00000000-0000-0000-0000-000000000001",
            occurredAt: olderDate,
            eventCode: .ledgerOpened
        )
        let tieLaterID = try makeRecord(
            id: "00000000-0000-0000-0000-000000000003",
            occurredAt: newerDate,
            eventCode: .backupCreated
        )
        let tieEarlierID = try makeRecord(
            id: "00000000-0000-0000-0000-000000000002",
            occurredAt: newerDate,
            eventCode: .backupRestored
        )

        let history = try LocalDiagnosticsHistory(
            revision: 0,
            records: [oldest, tieLaterID, tieEarlierID]
        )

        #expect(history.records.map(\.id) == [
            tieEarlierID.id, tieLaterID.id, oldest.id,
        ])
    }

    @Test("Result and fixed failure classification must agree")
    func resultFailureConsistency() throws {
        #expect(throws: LocalDiagnosticValidationError.invalidResultFailure) {
            _ = try makeRecord(
                result: .succeeded,
                failure: .storageUnavailable
            )
        }
        #expect(throws: LocalDiagnosticValidationError.invalidResultFailure) {
            _ = try makeRecord(result: .failed, failure: nil)
        }
        #expect(throws: LocalDiagnosticValidationError.invalidResultFailure) {
            _ = try makeRecord(result: .incomplete, failure: nil)
        }
        #expect(try makeRecord(result: .failed, failure: .keychainLocked).failure == .keychainLocked)
        #expect(try makeRecord(result: .incomplete, failure: .diagnosticWriteFailed).result == .incomplete)
    }

    @Test("Record rejects unsupported versions, unsafe text, and future instants")
    func recordBounds() throws {
        #expect(throws: LocalDiagnosticValidationError.invalidFormatVersion) {
            _ = try makeRecord(formatVersion: 2)
        }
        #expect(throws: LocalDiagnosticValidationError.invalidAppVersion) {
            _ = try makeRecord(appVersion: "")
        }
        #expect(throws: LocalDiagnosticValidationError.invalidAppVersion) {
            _ = try makeRecord(appVersion: String(repeating: "版", count: 30))
        }
        #expect(throws: LocalDiagnosticValidationError.invalidOccurredAt) {
            _ = try makeRecord(occurredAt: Date().addingTimeInterval(3_600))
        }
    }

    @Test("History rejects invalid revisions, duplicate IDs, and more than one hundred records")
    func historyBounds() throws {
        let record = try makeRecord()
        #expect(throws: LocalDiagnosticValidationError.invalidRevision) {
            _ = try LocalDiagnosticsHistory(revision: -1, records: [])
        }
        #expect(throws: LocalDiagnosticValidationError.duplicateRecord) {
            _ = try LocalDiagnosticsHistory(revision: 0, records: [record, record])
        }
        let oversized = try (0...LocalDiagnosticsHistory.maximumRecords).map { offset in
            try makeRecord(
                id: String(format: "00000000-0000-0000-0000-%012d", offset),
                occurredAt: olderDate.addingTimeInterval(TimeInterval(offset))
            )
        }
        #expect(throws: LocalDiagnosticValidationError.tooManyRecords) {
            _ = try LocalDiagnosticsHistory(revision: 0, records: oversized)
        }
    }

    @Test("Codable decoding revalidates immutable fields and unknown enum values")
    func codableTampering() throws {
        let record = try makeRecord()
        let encoded = try JSONEncoder().encode(record)
        #expect(try JSONDecoder().decode(LocalDiagnosticRecord.self, from: encoded) == record)

        try expectDecodeFailure(encoded) { $0["formatVersion"] = 9 }
        try expectDecodeFailure(encoded) { $0["eventCode"] = "arbitrary_message" }
        try expectDecodeFailure(encoded) { $0["result"] = "failed" }
        try expectDecodeFailure(encoded) { $0["occurredAt"] = 99_999_999_999.0 }
    }

    private func makeRecord(
        id: String = "00000000-0000-0000-0000-000000000001",
        formatVersion: Int = LocalDiagnosticRecord.currentFormatVersion,
        occurredAt: Date? = nil,
        eventCode: LocalDiagnosticEventCode = .appLaunched,
        result: LocalDiagnosticResult = .succeeded,
        failure: LocalDiagnosticFailure? = nil,
        appVersion: String = "1.0.0"
    ) throws -> LocalDiagnosticRecord {
        try LocalDiagnosticRecord(
            id: UUID(uuidString: id)!,
            formatVersion: formatVersion,
            occurredAt: occurredAt ?? olderDate,
            eventCode: eventCode,
            result: result,
            failure: failure,
            appVersion: appVersion
        )
    }

    private func expectDecodeFailure(
        _ encoded: Data,
        mutate: (inout [String: Any]) -> Void
    ) throws {
        var object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        mutate(&object)
        let tampered = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: (any Error).self) {
            _ = try JSONDecoder().decode(LocalDiagnosticRecord.self, from: tampered)
        }
    }
}
