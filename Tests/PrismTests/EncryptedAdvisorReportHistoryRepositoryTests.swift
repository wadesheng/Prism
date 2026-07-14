import Darwin
import Foundation
import SQLite3
import Testing
@testable import Prism

@Suite("Encrypted Advisor Report History repository")
struct EncryptedAdvisorReportHistoryRepositoryTests {
    private let key = Data(repeating: 0x73, count: 32)

    @Test("Append preserves multiple reports and pages newest summaries first")
    func appendAndPage() async throws {
        let root = temporaryRoot("advisor-history-page")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: root.appending(path: "advisor-history.enc"),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: InMemoryAdvisorReportEpochAnchor()
        )
        let first = try record(
            date: Date(timeIntervalSince1970: 1_900_000_000),
            id: UUID(uuidString: "a2000000-0000-0000-0000-000000000001")!
        )
        let second = try record(
            date: Date(timeIntervalSince1970: 1_900_086_400),
            id: UUID(uuidString: "a2000000-0000-0000-0000-000000000002")!
        )

        try await repository.append(first)
        try await repository.append(second)
        let firstPage = try await repository.page(offset: 0, limit: 1)
        let secondPage = try await repository.page(offset: 1, limit: 1)

        #expect(firstPage.reports.map(\.id) == [second.id])
        #expect(firstPage.nextOffset == 1)
        #expect(firstPage.totalCount == 2)
        #expect(secondPage.reports.map(\.id) == [first.id])
        #expect(secondPage.nextOffset == nil)
        #expect(try await repository.load(id: first.id) == first)
        #expect(try await repository.load(id: second.id) == second)
        #expect(try await repository.latest() == second)
    }

    @Test("Page generation changes when another repository instance appends")
    func pageGenerationDetectsConcurrentAppend() async throws {
        let root = temporaryRoot("advisor-history-page-generation")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "advisor-history.enc")
        let anchor = InMemoryAdvisorReportEpochAnchor()
        let reader = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        let writer = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        try await writer.append(
            record(date: Date(timeIntervalSince1970: 1_900_000_000), id: UUID())
        )
        try await writer.append(
            record(date: Date(timeIntervalSince1970: 1_900_000_001), id: UUID())
        )
        let firstPage = try await reader.page(offset: 0, limit: 1)

        try await writer.append(
            record(date: Date(timeIntervalSince1970: 1_900_000_002), id: UUID())
        )
        let shiftedPage = try await reader.page(offset: 1, limit: 1)

        #expect(firstPage.snapshotGeneration != shiftedPage.snapshotGeneration)
        #expect(firstPage.totalCount == 2)
        #expect(shiftedPage.totalCount == 3)
    }

    @Test("History filters date origin and local rendered body without changing newest-first order")
    func filteredHistoryPage() async throws {
        let root = temporaryRoot("advisor-history-filter")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: root.appending(path: "advisor-history.enc"),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: InMemoryAdvisorReportEpochAnchor()
        )
        let firstDate = Date(timeIntervalSince1970: 1_900_000_000)
        let secondDate = Date(timeIntervalSince1970: 1_900_000_100)
        let thirdDate = Date(timeIntervalSince1970: 1_900_000_200)
        let first = try record(date: firstDate, id: UUID(), origin: .manual)
        let second = try record(date: secondDate, id: UUID(), origin: .automatic)
        let third = try record(date: thirdDate, id: UUID(), origin: .manual)
        try await repository.append(first)
        try await repository.append(second)
        try await repository.append(third)

        let page = try await repository.page(
            query: try AdvisorReportHistoryQuery(
                generatedFrom: secondDate,
                generatedBefore: thirdDate,
                origin: .automatic,
                newsParticipation: .any,
                text: "流动性证据"
            ),
            offset: 0,
            limit: 50
        )

        #expect(page.reports.map(\.id) == [second.id])
        #expect(page.totalCount == 1)
        #expect(page.nextOffset == nil)
    }

    @Test("History pages sort by generated time even when records arrive out of order")
    func generatedTimeOrdering() async throws {
        let root = temporaryRoot("advisor-history-generated-order")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: root.appending(path: "advisor-history.enc"),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: InMemoryAdvisorReportEpochAnchor()
        )
        let newest = try record(
            date: Date(timeIntervalSince1970: 1_900_000_200),
            id: UUID()
        )
        let oldest = try record(
            date: Date(timeIntervalSince1970: 1_900_000_000),
            id: UUID()
        )
        try await repository.append(newest)
        try await repository.append(oldest)

        let unfiltered = try await repository.page(offset: 0, limit: 50)
        let filtered = try await repository.page(
            query: try AdvisorReportHistoryQuery(origin: .manual),
            offset: 0,
            limit: 50
        )

        #expect(unfiltered.reports.map(\.id) == [newest.id, oldest.id])
        #expect(filtered.reports.map(\.id) == [newest.id, oldest.id])
    }

    @Test("Export snapshot returns every validated record in generated-time order")
    func exportSnapshot() async throws {
        let root = temporaryRoot("advisor-history-export-snapshot")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: root.appending(path: "advisor-history.enc"),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: InMemoryAdvisorReportEpochAnchor()
        )
        let newest = try record(
            date: Date(timeIntervalSince1970: 1_900_000_200),
            id: UUID()
        )
        let oldest = try record(
            date: Date(timeIntervalSince1970: 1_900_000_000),
            id: UUID()
        )
        try await repository.append(newest)
        try await repository.append(oldest)

        let collector = AdvisorHistoryExportCollector()
        try await repository.enumerateExportRecords { collector.append($0) }

        #expect(collector.records == [newest, oldest])
    }

    @Test("Whole-history restore replaces every report without merging")
    func replaceAllHistory() async throws {
        let root = temporaryRoot("advisor-history-whole-restore")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: root.appending(path: "advisor-history.enc"),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: InMemoryAdvisorReportEpochAnchor()
        )
        let previous = try record(
            date: Date(timeIntervalSince1970: 1_900_000_000),
            id: UUID()
        )
        let restored = try record(
            date: Date(timeIntervalSince1970: 1_800_000_000),
            id: UUID()
        )
        let restoredLatest = try record(
            date: Date(timeIntervalSince1970: 1_850_000_000),
            id: UUID()
        )
        try await repository.append(previous)

        try await repository.replaceAll(with: [restored, restoredLatest])

        #expect(try await repository.count() == 2)
        #expect(try await repository.load(id: previous.id) == nil)
        #expect(try await repository.load(id: restored.id) == restored)
        #expect(try await repository.latest() == restoredLatest)
    }

    @Test("Whole-history restore identifies a post-commit anchor failure")
    func replaceAllPostCommitFailure() async throws {
        let root = temporaryRoot("advisor-history-whole-restore-anchor")
        defer { try? FileManager.default.removeItem(at: root) }
        let anchor = FailNextStableHistoryAnchor()
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: root.appending(path: "advisor-history.enc"),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        let restored = try record(
            date: Date(timeIntervalSince1970: 1_850_000_000),
            id: UUID()
        )
        anchor.failNextStableStore()

        await #expect(throws: AdvisorReportHistoryRepositoryError.committedStateUncertain) {
            try await repository.replaceAll(with: [restored])
        }
        #expect(try await repository.load(id: restored.id) == restored)
    }

    @Test("Local body search includes origin and the Beijing list date")
    func originAndBeijingDateSearch() async throws {
        let root = temporaryRoot("advisor-history-visible-metadata-search")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: root.appending(path: "advisor-history.enc"),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: InMemoryAdvisorReportEpochAnchor()
        )
        let generatedAt = Date(timeIntervalSince1970: 1_900_000_000)
        let saved = try record(date: generatedAt, id: UUID(), origin: .automatic)
        try await repository.append(saved)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"

        let originPage = try await repository.page(
            query: try AdvisorReportHistoryQuery(text: "每日自动"),
            offset: 0,
            limit: 50
        )
        let datePage = try await repository.page(
            query: try AdvisorReportHistoryQuery(text: formatter.string(from: generatedAt)),
            offset: 0,
            limit: 50
        )

        #expect(originPage.reports.map(\.id) == [saved.id])
        #expect(datePage.reports.map(\.id) == [saved.id])
    }

    @Test("History distinguishes reports with cited news from finance-only reports")
    func newsParticipationFilter() async throws {
        let root = temporaryRoot("advisor-history-news-filter")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: root.appending(path: "advisor-history.enc"),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: InMemoryAdvisorReportEpochAnchor()
        )
        let finance = try record(
            date: Date(timeIntervalSince1970: 1_900_000_000),
            id: UUID()
        )
        let news = try recordWithNews(
            date: Date(timeIntervalSince1970: 1_900_000_001),
            id: UUID()
        )
        try await repository.append(finance)
        try await repository.append(news)

        let withNews = try await repository.page(
            query: try AdvisorReportHistoryQuery(newsParticipation: .withNews),
            offset: 0,
            limit: 50
        )
        let financeOnly = try await repository.page(
            query: try AdvisorReportHistoryQuery(newsParticipation: .financeOnly),
            offset: 0,
            limit: 50
        )

        #expect(withNews.reports.map(\.id) == [news.id])
        #expect(financeOnly.reports.map(\.id) == [finance.id])
    }

    @Test("Existing report history backfills the encrypted local search index once")
    func searchIndexBackfill() async throws {
        let root = temporaryRoot("advisor-history-search-backfill")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "advisor-history.enc")
        let anchor = InMemoryAdvisorReportEpochAnchor()
        let original = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        let saved = try record(
            date: Date(timeIntervalSince1970: 1_900_000_000),
            id: UUID()
        )
        try await original.append(saved)
        try executeSQL("DROP TABLE advisor_report_search", databaseURL: databaseURL)

        let reopened = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        let page = try await reopened.page(
            query: try AdvisorReportHistoryQuery(text: "整体财务结构"),
            offset: 0,
            limit: 50
        )

        #expect(page.reports.map(\.id) == [saved.id])
    }

    @Test("Capacity rejects before mutation and never evicts")
    func capacityNeverEvicts() async throws {
        let root = temporaryRoot("advisor-history-capacity")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: root.appending(path: "advisor-history.enc"),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: InMemoryAdvisorReportEpochAnchor(),
            maximumReports: 2
        )
        let first = try record(date: Date(timeIntervalSince1970: 1_900_000_000), id: UUID())
        let second = try record(date: Date(timeIntervalSince1970: 1_900_000_001), id: UUID())
        try await repository.append(first)
        try await repository.append(second)

        await #expect(throws: AdvisorReportHistoryRepositoryError.capacityReached(maximumReports: 2)) {
            try await repository.ensureCapacity()
        }
        await #expect(throws: AdvisorReportHistoryRepositoryError.capacityReached(maximumReports: 2)) {
            try await repository.append(
                record(date: Date(timeIntervalSince1970: 1_900_000_002), id: UUID())
            )
        }
        #expect(try await repository.count() == 2)
        #expect(try await repository.load(id: first.id) == first)
        #expect(try await repository.load(id: second.id) == second)
    }

    @Test("Exact rollback removal preserves every other report")
    func exactRollbackRemoval() async throws {
        let root = temporaryRoot("advisor-history-rollback")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: root.appending(path: "advisor-history.enc"),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: InMemoryAdvisorReportEpochAnchor()
        )
        let first = try record(date: Date(timeIntervalSince1970: 1_900_000_000), id: UUID())
        let second = try record(date: Date(timeIntervalSince1970: 1_900_000_001), id: UUID())
        try await repository.append(first)
        try await repository.append(second)

        try await repository.remove(id: second.id)

        #expect(try await repository.load(id: second.id) == nil)
        #expect(try await repository.load(id: first.id) == first)
        #expect(try await repository.latest() == first)
    }

    @Test("Batch deletion is atomic and removes only explicitly identified reports")
    func atomicBatchDeletion() async throws {
        let root = temporaryRoot("advisor-history-batch-delete")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: root.appending(path: "advisor-history.enc"),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: InMemoryAdvisorReportEpochAnchor()
        )
        let first = try record(date: Date(timeIntervalSince1970: 1_900_000_000), id: UUID())
        let second = try record(date: Date(timeIntervalSince1970: 1_900_000_001), id: UUID())
        let third = try record(date: Date(timeIntervalSince1970: 1_900_000_002), id: UUID())
        try await repository.append(first)
        try await repository.append(second)
        try await repository.append(third)

        await #expect(throws: AdvisorReportHistoryRepositoryError.notFound) {
            try await repository.remove(
                ids: [first.id, AdvisorReportHistorySummary.historyID(UUID())]
            )
        }
        #expect(try await repository.count() == 3)

        try await repository.remove(ids: [first.id, third.id])

        #expect(try await repository.count() == 1)
        #expect(try await repository.load(id: first.id) == nil)
        #expect(try await repository.load(id: second.id) == second)
        #expect(try await repository.load(id: third.id) == nil)
    }

    @Test("History is encrypted at rest and the wrong key cannot read details")
    func encryptionAtRest() async throws {
        let root = temporaryRoot("advisor-history-encryption")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "advisor-history.enc")
        let anchor = InMemoryAdvisorReportEpochAnchor()
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        let saved = try record(date: Date(timeIntervalSince1970: 1_900_000_000), id: UUID())
        try await repository.append(saved)
        let bytes = try Data(contentsOf: databaseURL)
        #expect(bytes.range(of: Data(saved.id.utf8)) == nil)
        #expect(bytes.range(of: Data(saved.summary.modelID.utf8)) == nil)

        let wrongKeyRepository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedAdvisorReportKeyProvider(key: Data(repeating: 0x19, count: 32)),
            epochAnchor: anchor
        )
        await #expect(throws: AdvisorReportHistoryRepositoryError.decryptionFailed) {
            _ = try await wrongKeyRepository.latest()
        }
    }

    @Test("Concurrent writers serialize without losing either report")
    func concurrentWriters() async throws {
        let root = temporaryRoot("advisor-history-concurrent")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "advisor-history.enc")
        let anchor = InMemoryAdvisorReportEpochAnchor()
        let firstRepository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        let secondRepository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        let first = try record(date: Date(timeIntervalSince1970: 1_900_000_000), id: UUID())
        let second = try record(date: Date(timeIntervalSince1970: 1_900_000_001), id: UUID())

        async let firstWrite: Void = firstRepository.append(first)
        async let secondWrite: Void = secondRepository.append(second)
        _ = try await (firstWrite, secondWrite)

        #expect(try await firstRepository.count() == 2)
        #expect(try await firstRepository.load(id: first.id) == first)
        #expect(try await firstRepository.load(id: second.id) == second)
    }

    @Test("A second instance cannot reconcile another writer's in-flight pending anchor")
    func pendingAnchorIsCrossInstanceAtomic() async throws {
        let root = temporaryRoot("advisor-history-pending-lock")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "advisor-history.enc")
        let anchor = BlockingPendingHistoryAnchor()
        let writer = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        let reader = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        let saved = try record(date: Date(timeIntervalSince1970: 1_900_000_000), id: UUID())
        let write = Task { try await writer.append(saved) }
        await anchor.waitUntilPendingStore()
        let probe = HistoryReadProbe()
        let read = Task {
            await probe.markStarted()
            let value = try await reader.count()
            await probe.markFinished()
            return value
        }
        await probe.waitUntilStarted()
        for _ in 0..<20 { await Task.yield() }
        #expect(!(await probe.isFinished))

        anchor.releasePendingStore()

        try await write.value
        #expect(try await read.value == 1)
        #expect(try anchor.load()?.commitPhase == .stable)
    }

    @Test("Ciphertext tampering fails authentication and files remain owner-only")
    func tamperAndPermissions() async throws {
        let root = temporaryRoot("advisor-history-tamper")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "advisor-history.enc")
        let anchor = InMemoryAdvisorReportEpochAnchor()
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        let saved = try record(date: Date(timeIntervalSince1970: 1_900_000_000), id: UUID())
        try await repository.append(saved)
        let directoryMode = (try FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions] as? NSNumber)?.intValue
        #expect(directoryMode == 0o700)
        for path in [databaseURL.path, databaseURL.path + "-journal", databaseURL.path + ".lock"] {
            let mode = (try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue
            #expect(mode == 0o600)
        }

        try executeSQL(
            "UPDATE advisor_reports SET record_ciphertext = zeroblob(length(record_ciphertext))",
            databaseURL: databaseURL
        )
        let reader = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        await #expect(throws: AdvisorReportHistoryRepositoryError.corruptState) {
            _ = try await reader.load(id: saved.id)
        }
    }

    @Test("Silent row deletion or reordering is rejected by the authenticated manifest")
    func manifestDetectsRowSetTampering() async throws {
        for (name, mutation) in [
            ("delete", "DELETE FROM advisor_reports WHERE sequence = 1"),
            ("reorder", "UPDATE advisor_reports SET sequence = sequence + 100 WHERE sequence = 1"),
        ] {
            let root = temporaryRoot("advisor-history-manifest-\(name)")
            defer { try? FileManager.default.removeItem(at: root) }
            let databaseURL = root.appending(path: "advisor-history.enc")
            let anchor = InMemoryAdvisorReportEpochAnchor()
            let repository = try await EncryptedAdvisorReportHistoryRepository.open(
                databaseURL: databaseURL,
                keyProvider: FixedAdvisorReportKeyProvider(key: key),
                epochAnchor: anchor
            )
            try await repository.append(
                record(date: Date(timeIntervalSince1970: 1_900_000_000), id: UUID())
            )
            try await repository.append(
                record(date: Date(timeIntervalSince1970: 1_900_000_001), id: UUID())
            )

            try executeSQL(mutation, databaseURL: databaseURL)

            await #expect(throws: AdvisorReportHistoryRepositoryError.corruptState) {
                _ = try await EncryptedAdvisorReportHistoryRepository.open(
                    databaseURL: databaseURL,
                    keyProvider: FixedAdvisorReportKeyProvider(key: key),
                    epochAnchor: anchor
                )
            }
        }
    }

    @Test("Unsafe existing database paths are rejected before SQLite opens them")
    func unsafeDatabasePathRejected() async throws {
        for suffix in ["", "-journal"] {
            let root = temporaryRoot("advisor-history-unsafe-path\(suffix)")
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(
                at: root,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let target = root.appending(path: "target")
            try Data("must-not-change".utf8).write(to: target)
            let databaseURL = root.appending(path: "advisor-history.enc")
            if suffix.isEmpty {
                try FileManager.default.createSymbolicLink(
                    at: databaseURL,
                    withDestinationURL: target
                )
            } else {
                try FileManager.default.createSymbolicLink(
                    at: URL(fileURLWithPath: databaseURL.path + suffix),
                    withDestinationURL: target
                )
            }

            await #expect(throws: AdvisorReportHistoryRepositoryError.insecurePermissions) {
                _ = try await EncryptedAdvisorReportHistoryRepository.open(
                    databaseURL: databaseURL,
                    keyProvider: FixedAdvisorReportKeyProvider(key: key),
                    epochAnchor: InMemoryAdvisorReportEpochAnchor()
                )
            }
            #expect(try Data(contentsOf: target) == Data("must-not-change".utf8))
        }
    }

    @Test("Replacing the persistent journal after open is rejected before another write")
    func runtimeJournalReplacementRejected() async throws {
        let root = temporaryRoot("advisor-history-runtime-journal")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "advisor-history.enc")
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: InMemoryAdvisorReportEpochAnchor()
        )
        try await repository.append(
            record(date: Date(timeIntervalSince1970: 1_900_000_000), id: UUID())
        )
        let journalURL = URL(fileURLWithPath: databaseURL.path + "-journal")
        let target = root.appending(path: "journal-target")
        try Data("must-not-change".utf8).write(to: target)
        try FileManager.default.removeItem(at: journalURL)
        try FileManager.default.createSymbolicLink(at: journalURL, withDestinationURL: target)

        await #expect(throws: AdvisorReportHistoryRepositoryError.insecurePermissions) {
            try await repository.append(
                record(date: Date(timeIntervalSince1970: 1_900_000_001), id: UUID())
            )
        }
        #expect(try Data(contentsOf: target) == Data("must-not-change".utf8))
    }

    @Test("Oversized ciphertext is rejected before allocating the SQLite blob")
    func oversizedCiphertextRejected() async throws {
        for (column, size, expectedMaximum) in [
            ("summary_ciphertext", 9_000, 8 * 1_024),
            ("record_ciphertext", 300_000, 256 * 1_024 + 64),
        ] {
            let root = temporaryRoot("advisor-history-oversized-\(column)")
            defer { try? FileManager.default.removeItem(at: root) }
            let databaseURL = root.appending(path: "advisor-history.enc")
            let anchor = InMemoryAdvisorReportEpochAnchor()
            let repository = try await EncryptedAdvisorReportHistoryRepository.open(
                databaseURL: databaseURL,
                keyProvider: FixedAdvisorReportKeyProvider(key: key),
                epochAnchor: anchor
            )
            let saved = try record(
                date: Date(timeIntervalSince1970: 1_900_000_000),
                id: UUID()
            )
            try await repository.append(saved)
            try executeSQL(
                "UPDATE advisor_reports SET \(column) = zeroblob(\(size))",
                databaseURL: databaseURL
            )
            let reader = try await EncryptedAdvisorReportHistoryRepository.open(
                databaseURL: databaseURL,
                keyProvider: FixedAdvisorReportKeyProvider(key: key),
                epochAnchor: anchor
            )

            await #expect(throws: AdvisorReportHistoryRepositoryError.ciphertextTooLarge(
                maximumBytes: expectedMaximum
            )) {
                if column == "summary_ciphertext" {
                    _ = try await reader.page(offset: 0, limit: 50)
                } else {
                    _ = try await reader.load(id: saved.id)
                }
            }
        }
    }

    @Test("Storage IDs are bounded and validated before manifest authentication")
    func malformedStorageIDRejectedBeforeAllocation() async throws {
        for (name, expression) in [
            ("oversized", "lower(hex(zeroblob(65)))"),
            ("invalid", "replace(hex(zeroblob(32)), '00', 'GG')"),
        ] {
            let root = temporaryRoot("advisor-history-id-\(name)")
            defer { try? FileManager.default.removeItem(at: root) }
            let databaseURL = root.appending(path: "advisor-history.enc")
            let anchor = InMemoryAdvisorReportEpochAnchor()
            let repository = try await EncryptedAdvisorReportHistoryRepository.open(
                databaseURL: databaseURL,
                keyProvider: FixedAdvisorReportKeyProvider(key: key),
                epochAnchor: anchor
            )
            try await repository.append(
                record(date: Date(timeIntervalSince1970: 1_900_000_000), id: UUID())
            )
            try executeSQL(
                "UPDATE advisor_reports SET report_id = \(expression)",
                databaseURL: databaseURL
            )

            await #expect(throws: AdvisorReportHistoryRepositoryError.corruptState) {
                _ = try await EncryptedAdvisorReportHistoryRepository.open(
                    databaseURL: databaseURL,
                    keyProvider: FixedAdvisorReportKeyProvider(key: key),
                    epochAnchor: anchor
                )
            }
        }
    }

    @Test("An older database generation is rejected as replay")
    func replayRejected() async throws {
        let root = temporaryRoot("advisor-history-replay")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "advisor-history.enc")
        let anchor = InMemoryAdvisorReportEpochAnchor()
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        try await repository.append(record(date: Date(timeIntervalSince1970: 1_900_000_000), id: UUID()))
        let firstToken = try #require(anchor.load()?.current)
        try await repository.append(record(date: Date(timeIntervalSince1970: 1_900_000_001), id: UUID()))

        try replayDatabase(databaseURL, token: firstToken)

        await #expect(throws: AdvisorReportHistoryRepositoryError.replayDetected) {
            _ = try await EncryptedAdvisorReportHistoryRepository.open(
                databaseURL: databaseURL,
                keyProvider: FixedAdvisorReportKeyProvider(key: key),
                epochAnchor: anchor
            )
        }
    }

    private func record(
        date: Date,
        id: UUID,
        origin: AdvisorReportOrigin = .manual
    ) throws -> AdvisorReportHistoryRecord {
        let fixture = try latestAdvisorFixture(generatedAt: date)
        return try AdvisorReportHistoryRecord(
            id: id,
            origin: origin,
            report: fixture.1,
            input: fixture.0
        )
    }

    private func recordWithNews(
        date: Date,
        id: UUID
    ) throws -> AdvisorReportHistoryRecord {
        let fact = try AdvisorTestSupport.newsFact()
        let input = try AdvisorTestSupport.input(
            officialNewsItemIDs: [fact.newsItemID],
            officialNewsFacts: [fact],
            generatedAt: date
        )
        let candidateObject: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": [
                "templateID": "overallBalance", "metricIDs": ["balance.netWorth"],
                "allocationIDs": [], "goalIDs": [], "officialNewsItemIDs": [],
            ],
            "support": [[
                "templateID": "newsSourceFact", "metricIDs": [],
                "allocationIDs": [], "goalIDs": [],
                "officialNewsItemIDs": [fact.newsItemID],
            ]],
            "counterevidence": [], "advantages": [], "risks": [], "dataGaps": [],
            "scenarios": [], "plans": [], "triggers": [], "reviewConditions": [],
            "confidence": 0.4,
        ]
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: candidateObject, options: [.sortedKeys])
        )
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        let audit = try AdvisorAuditMetadata(
            providerID: OpenAIAdvisorConfiguration.providerID,
            requestModelID: OpenAIAdvisorConfiguration.requestModelID,
            responseModelID: OpenAIAdvisorConfiguration.requestModelID,
            promptVersion: OpenAIAdvisorRequestFactory.promptVersion,
            generatedAt: date,
            validationStatus: .validated,
            inputDigest: input.canonicalDigest
        )
        let evidence = try AdvisorReportNewsEvidenceSnapshot(
            cloudFact: fact,
            sourceName: "Example Authority",
            originalURL: URL(string: "https://example.gov/releases/1")!,
            attributionText: "Source: Example Authority",
            licenseID: "EXAMPLE-OFFICIAL"
        )
        let report = try AdvisorReport.finalize(
            guarded: guarded,
            audit: audit,
            labelSnapshot: .notRecorded,
            availableNewsEvidence: [evidence],
            newsCoverage: AdvisorNewsCoverage(
                status: .included,
                briefItemCount: 1,
                selectedCount: 1,
                permissionExcludedCount: 0,
                byteBudgetExcludedCount: 0,
                failedSourceCount: 0
            )
        )
        return try AdvisorReportHistoryRecord(
            id: id,
            origin: .manual,
            report: report,
            input: input
        )
    }

    private func temporaryRoot(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
    }


    private func executeSQL(_ sql: String, databaseURL: URL) throws {
        var database: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              let database else { throw AdvisorReportHistoryRepositoryError.corruptState }
        defer { sqlite3_close_v2(database) }
        guard sqlite3_exec(database, "PRAGMA journal_mode=OFF", nil, nil, nil) == SQLITE_OK,
              sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
    }

    private func replayDatabase(_ databaseURL: URL, token: AdvisorReportEpochToken) throws {
        var database: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              let database else { throw AdvisorReportHistoryRepositoryError.corruptState }
        defer { sqlite3_close_v2(database) }
        guard sqlite3_exec(database, "PRAGMA journal_mode=OFF", nil, nil, nil) == SQLITE_OK,
              sqlite3_exec(
            database,
            "BEGIN IMMEDIATE; DELETE FROM advisor_reports WHERE sequence > 1;",
            nil, nil, nil
        ) == SQLITE_OK else { throw AdvisorReportHistoryRepositoryError.corruptState }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(
            database,
            "UPDATE history_metadata SET generation = ?, chain_digest = ? WHERE id = 1",
            -1,
            &statement,
            nil
        ) == SQLITE_OK, let statement else { throw AdvisorReportHistoryRepositoryError.corruptState }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_int64(statement, 1, Int64(token.generation)) == SQLITE_OK,
              token.ciphertextDigest.withUnsafeBytes({
                  sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32($0.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
              }) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_DONE,
              sqlite3_exec(database, "COMMIT", nil, nil, nil) == SQLITE_OK else {
            _ = sqlite3_exec(database, "ROLLBACK", nil, nil, nil)
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
    }
}

private final class BlockingPendingHistoryAnchor: AdvisorReportEpochAnchor, @unchecked Sendable {
    private let lock = NSLock()
    private let release = DispatchSemaphore(value: 0)
    private var state: AdvisorReportEpochState?
    private var pendingSeen = false
    private var pendingContinuation: CheckedContinuation<Void, Never>?

    func load() throws -> AdvisorReportEpochState? { lock.withLock { state } }

    func store(_ state: AdvisorReportEpochState) throws {
        var continuation: CheckedContinuation<Void, Never>?
        let shouldBlock = lock.withLock {
            self.state = state
            guard state.commitPhase == .pending else { return false }
            pendingSeen = true
            continuation = pendingContinuation
            pendingContinuation = nil
            return true
        }
        continuation?.resume()
        if shouldBlock { release.wait() }
    }

    func waitUntilPendingStore() async {
        if lock.withLock({ pendingSeen }) { return }
        await withCheckedContinuation { continuation in
            let resumeNow = lock.withLock {
                if pendingSeen { return true }
                pendingContinuation = continuation
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }

    func releasePendingStore() { release.signal() }
}

private final class FailNextStableHistoryAnchor: AdvisorReportEpochAnchor,
    @unchecked Sendable {
    private let lock = NSLock()
    private var state: AdvisorReportEpochState?
    private var shouldFailStable = false

    func load() throws -> AdvisorReportEpochState? { lock.withLock { state } }

    func store(_ state: AdvisorReportEpochState) throws {
        try lock.withLock {
            if state.commitPhase == .stable, shouldFailStable {
                shouldFailStable = false
                throw AdvisorReportEpochAnchorError.keychainLocked
            }
            self.state = state
        }
    }

    func failNextStableStore() {
        lock.withLock { shouldFailStable = true }
    }
}

private actor HistoryReadProbe {
    private var started = false
    private var finished = false
    private var continuation: CheckedContinuation<Void, Never>?
    var isFinished: Bool { finished }
    func markStarted() {
        started = true
        continuation?.resume()
        continuation = nil
    }
    func markFinished() { finished = true }
    func waitUntilStarted() async {
        guard !started else { return }
        await withCheckedContinuation { continuation = $0 }
    }
}
