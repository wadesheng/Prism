import Foundation
import Testing
@testable import Prism

@Suite("Advisor report history migration")
struct AdvisorReportHistoryMigratorTests {
    private let key = Data(repeating: 0x42, count: 32)

    @Test("Legacy latest is inserted and reread before its files are removed")
    func successfulMigration() async throws {
        let root = temporaryRoot("advisor-history-migration")
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: InMemoryAdvisorReportEpochAnchor()
        )
        let fixture = try latestAdvisorFixture()
        _ = try await legacy.save(fixture.1)
        let legacyURL = root.appending(path: EncryptedLatestAdvisorReportRepository.fileName)
        let history = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: root.appending(path: EncryptedAdvisorReportHistoryRepository.fileName),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: InMemoryAdvisorReportEpochAnchor()
        )

        try await AdvisorReportHistoryMigrator.migrateIfNeeded(
            legacyRepository: legacy,
            historyRepository: history,
            legacyFileURL: legacyURL
        )

        let migrated = try #require(await history.latest())
        let expectedStored = try StoredLatestAdvisorReport(report: fixture.1)
        #expect(migrated.legacyReportID == fixture.1.id)
        #expect(migrated.storedReport == expectedStored)
        #expect(migrated.presentation == AdvisorReportPresentation(report: fixture.1))
        #expect(!FileManager.default.fileExists(atPath: legacyURL.path))
        #expect(!FileManager.default.fileExists(
            atPath: root.appending(path: ".advisor-latest.lock").path
        ))

        try await AdvisorReportHistoryMigrator.migrateIfNeeded(
            legacyRepository: legacy,
            historyRepository: history,
            legacyFileURL: legacyURL
        )
        #expect(try await history.count() == 1)
    }

    @Test("A corrupt legacy file is retained and migration fails closed")
    func corruptLegacyRetained() async throws {
        let root = temporaryRoot("advisor-history-corrupt-migration")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let legacyURL = root.appending(path: EncryptedLatestAdvisorReportRepository.fileName)
        try Data("corrupt".utf8).write(to: legacyURL)
        let history = AdvisorServiceHistoryRepositoryForMigration()

        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.decryptionFailed) {
            try await AdvisorReportHistoryMigrator.migrateIfNeeded(
                legacyRepository: CorruptLegacyAdvisorRepository(),
                historyRepository: history,
                legacyFileURL: legacyURL
            )
        }
        #expect(FileManager.default.fileExists(atPath: legacyURL.path))
        #expect(try await history.count() == 0)
    }

    private func temporaryRoot(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
    }
}

private actor AdvisorServiceHistoryRepositoryForMigration: AdvisorReportHistoryRepository {
    private var records: [AdvisorReportHistoryRecord] = []
    func append(_ record: AdvisorReportHistoryRecord) async throws { records.append(record) }
    func page(offset: Int, limit: Int) async throws -> AdvisorReportHistoryPage {
        AdvisorReportHistoryPage(reports: [], nextOffset: nil, totalCount: records.count)
    }
    func page(
        query: AdvisorReportHistoryQuery,
        offset: Int,
        limit: Int
    ) async throws -> AdvisorReportHistoryPage {
        let matches = records.reversed().filter {
            query.matches($0.summary)
                && (query.text.isEmpty || WorkspaceSearch.matches(
                    query: query.text,
                    fields: $0.localRenderedSearchFields
                ))
        }
        let page = Array(matches.dropFirst(offset).prefix(limit))
        let consumed = offset + page.count
        return AdvisorReportHistoryPage(
            reports: page.map(\.summary),
            nextOffset: consumed < matches.count ? consumed : nil,
            totalCount: matches.count
        )
    }
    func load(id: String) async throws -> AdvisorReportHistoryRecord? { records.first { $0.id == id } }
    func latest() async throws -> AdvisorReportHistoryRecord? { records.last }
    func count() async throws -> Int { records.count }
    func ensureCapacity() async throws {}
    func remove(ids: [String]) async throws { records.removeAll { ids.contains($0.id) } }
}

private actor CorruptLegacyAdvisorRepository: LatestAdvisorReportRepository {
    func snapshot() async throws -> AdvisorReportRepositorySnapshot { throw failure }
    func load() async throws -> StoredLatestAdvisorReport? { throw failure }
    func save(_ report: AdvisorReport) async throws -> AdvisorReportWriteReceipt { throw failure }
    func save(_ stored: StoredLatestAdvisorReport) async throws -> AdvisorReportWriteReceipt { throw failure }
    func save(_ stored: StoredLatestAdvisorReport, expected anchor: AdvisorReportReadAnchor) async throws -> AdvisorReportWriteReceipt { throw failure }
    func rollback(expected receipt: AdvisorReportWriteReceipt, restoring previous: StoredLatestAdvisorReport?) async throws { throw failure }
    func clear() async throws { throw failure }
    private var failure: EncryptedLatestAdvisorReportRepositoryError { .decryptionFailed }
}
