import Foundation
import Testing
@testable import Prism

@Suite("Persistent asset import batches")
struct ImportBatchTests {
    @Test("Batch normalizes metadata and round-trips through validated Codable")
    func batchRoundTrip() throws {
        let row = try importedRow()
        let importedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let batch = try ImportBatch(
            id: UUID(uuidString: "50000000-0000-0000-0000-000000000005")!,
            sourceID: " broker-a ",
            sourceDisplayName: " Broker A ",
            fileName: " positions.csv ",
            fileFingerprint: fingerprint("a"),
            importedAt: importedAt,
            mappingVersion: 1,
            acceptedRows: [row],
            rejectedRowCount: 2,
            warningCount: 1
        )

        #expect(batch.sourceID == "broker-a")
        #expect(batch.sourceDisplayName == "Broker A")
        #expect(batch.fileName == "positions.csv")
        #expect(batch.acceptedRows == [row])
        let decoded = try JSONDecoder().decode(
            ImportBatch.self,
            from: JSONEncoder().encode(batch)
        )
        #expect(decoded == batch)
    }

    @Test("Batch rejects unsafe metadata, invalid fingerprints, rows and counts")
    func batchValidation() throws {
        let row = try importedRow()
        let base = try batch(rows: [row])

        #expect(throws: ImportBatchError.invalidSourceID) {
            try replacing(base, sourceID: " \n ")
        }
        #expect(throws: ImportBatchError.invalidFileName) {
            try replacing(base, fileName: "/Users/person/positions.csv")
        }
        #expect(throws: ImportBatchError.invalidFileFingerprint) {
            try replacing(base, fileFingerprint: "ABC")
        }
        #expect(throws: ImportBatchError.invalidMappingVersion(2)) {
            try replacing(base, mappingVersion: 2)
        }
        #expect(throws: ImportBatchError.invalidAcceptedRowCount(0)) {
            try replacing(base, rows: [])
        }
        #expect(throws: ImportBatchError.invalidRejectedRowCount) {
            try replacing(base, rejectedRowCount: -1)
        }
        #expect(throws: ImportBatchError.invalidRejectedRowCount) {
            try replacing(
                base,
                rejectedRowCount: ImportBatch.maximumSourceRowCount + 1
            )
        }
        #expect(throws: ImportBatchError.invalidWarningCount) {
            try replacing(
                base,
                warningCount: ImportBatch.maximumSourceRowCount + 1
            )
        }

        #expect(throws: ImportBatchError.valuationAssetMismatch) {
            try ImportedAssetRecord(
                sourceRow: 2,
                asset: row.asset,
                valuation: Valuation(
                    assetID: UUID(),
                    value: row.valuation.value,
                    asOf: row.valuation.asOf,
                    source: row.valuation.source,
                    method: row.valuation.method
                ),
                identityFingerprint: row.identityFingerprint,
                candidateFingerprint: row.candidateFingerprint
            )
        }
    }

    @Test("History rejects duplicate active batch, file, object and identity boundaries")
    func historyValidation() throws {
        let firstRow = try importedRow()
        let first = try batch(rows: [firstRow], file: "a.csv", fileHash: fingerprint("a"))
        let secondRow = try importedRow(seed: "2")
        let second = try batch(rows: [secondRow], file: "b.csv", fileHash: fingerprint("b"))

        #expect(try ImportHistory(batches: [first, second]).batches.count == 2)
        #expect(throws: ImportHistoryError.duplicateBatchID(first.id)) {
            try ImportHistory(batches: [first, first])
        }
        let duplicateFile = try replacing(second, fileFingerprint: first.fileFingerprint)
        #expect(throws: ImportHistoryError.duplicateActiveFileFingerprint(first.fileFingerprint)) {
            try ImportHistory(batches: [first, duplicateFile])
        }
        let duplicateObject = try replacing(second, rows: [firstRow])
        #expect(throws: ImportHistoryError.duplicateActiveAssetID(firstRow.asset.id)) {
            try ImportHistory(batches: [first, duplicateObject])
        }

        let reverted = try replacing(
            first,
            revertedAt: Date(timeIntervalSince1970: 1_800_000_100)
        )
        #expect(try ImportHistory(batches: [reverted, duplicateFile]).batches.count == 2)
    }

    @Test("Ledger snapshot defaults absent history to empty and rejects malformed present history")
    func snapshotMigration() throws {
        let row = try importedRow()
        let batch = try batch(rows: [row])
        let snapshot = try ledger(batch: batch, row: row)
        let encoded = try JSONEncoder().encode(snapshot)
        var object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )

        object.removeValue(forKey: "importHistory")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(LedgerSnapshot.self, from: legacy).importHistory == .empty)

        object["importHistory"] = ["batches": "not-an-array"]
        let malformed = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(LedgerSnapshot.self, from: malformed)
        }
    }

    @Test("Every ordinary AppStore mutation preserves import history")
    @MainActor
    func appStorePreservesHistory() async throws {
        let row = try importedRow()
        let batch = try batch(rows: [row])
        let original = try ledger(batch: batch, row: row)
        let repository = InMemoryLedgerRepository(snapshot: original)
        let store = AppStore(repository: repository)
        await store.load()

        #expect(await store.updateReportingCurrency(.usd))
        #expect(store.snapshot?.importHistory == original.importHistory)
        #expect(store.snapshot?.revision == original.revision + 1)
    }

    @Test("Import history survives encrypted reopen without plaintext metadata")
    func encryptedReopen() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "prism-import-history-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let databaseURL = root.appending(path: "ledger.sqlite3")
        let row = try importedRow()
        let batch = try batch(rows: [row], file: "private-positions.csv")
        let initial = try ledger(batch: batch, row: row)
        let key = FixedLedgerKeyProvider(key: Data(repeating: 0x71, count: 32))

        var repository: EncryptedSQLiteLedgerRepository? = try await .open(
            databaseURL: databaseURL,
            keyProvider: key,
            initialSnapshot: initial
        )
        #expect(try await repository?.load().importHistory == initial.importHistory)
        repository = nil

        let reopened = try await EncryptedSQLiteLedgerRepository.open(
            databaseURL: databaseURL,
            keyProvider: key,
            initialSnapshot: initial
        )
        #expect(try await reopened.load().importHistory == initial.importHistory)
        let bytes = try Data(contentsOf: databaseURL)
        #expect(!bytes.contains(Data("private-positions.csv".utf8)))
        #expect(!bytes.contains(Data("Asset 1".utf8)))
    }

    private func ledger(
        batch: ImportBatch,
        row: ImportedAssetRecord
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: [row.asset], valuations: [row.valuation]),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: Date(timeIntervalSince1970: 1_700_000_000)
            ),
            reportingCurrency: .cny,
            importHistory: ImportHistory(batches: [batch]),
            revision: 1,
            updatedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    private func importedRow(seed: String = "1") throws -> ImportedAssetRecord {
        let assetID = UUID(uuidString: "10000000-0000-0000-0000-00000000000\(seed)")!
        let asset = try Asset(
            id: assetID,
            name: "Asset \(seed)",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let valuation = try Valuation(
            id: UUID(uuidString: "20000000-0000-0000-0000-00000000000\(seed)")!,
            assetID: assetID,
            value: Money(100, currency: .cny),
            asOf: Date(timeIntervalSince1970: 1_700_000_000),
            source: "positions.csv",
            method: .manual
        )
        return try ImportedAssetRecord(
            sourceRow: 2,
            asset: asset,
            valuation: valuation,
            identityFingerprint: fingerprint(seed),
            candidateFingerprint: fingerprint(seed == "1" ? "c" : "d")
        )
    }

    private func batch(
        rows: [ImportedAssetRecord],
        file: String = "positions.csv",
        fileHash: String = String(repeating: "a", count: 64)
    ) throws -> ImportBatch {
        try ImportBatch(
            sourceID: "broker",
            sourceDisplayName: "Broker",
            fileName: file,
            fileFingerprint: fileHash,
            importedAt: Date(timeIntervalSince1970: 1_800_000_000),
            mappingVersion: 1,
            acceptedRows: rows,
            rejectedRowCount: 0,
            warningCount: 0
        )
    }

    private func replacing(
        _ batch: ImportBatch,
        sourceID: String? = nil,
        fileName: String? = nil,
        fileFingerprint: String? = nil,
        mappingVersion: Int? = nil,
        rows: [ImportedAssetRecord]? = nil,
        rejectedRowCount: Int? = nil,
        warningCount: Int? = nil,
        revertedAt: Date? = nil
    ) throws -> ImportBatch {
        try ImportBatch(
            id: batch.id,
            sourceID: sourceID ?? batch.sourceID,
            sourceDisplayName: batch.sourceDisplayName,
            fileName: fileName ?? batch.fileName,
            fileFingerprint: fileFingerprint ?? batch.fileFingerprint,
            importedAt: batch.importedAt,
            mappingVersion: mappingVersion ?? batch.mappingVersion,
            acceptedRows: rows ?? batch.acceptedRows,
            rejectedRowCount: rejectedRowCount ?? batch.rejectedRowCount,
            warningCount: warningCount ?? batch.warningCount,
            revertedAt: revertedAt
        )
    }

    private func fingerprint(_ character: String) -> String {
        String(repeating: character, count: 64)
    }
}
