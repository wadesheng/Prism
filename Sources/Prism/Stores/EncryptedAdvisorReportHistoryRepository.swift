import CryptoKit
import Darwin
import Foundation
import SQLite3

@_silgen_name("flock")
private func prismAdvisorHistoryFlock(_ descriptor: Int32, _ operation: Int32) -> Int32

actor EncryptedAdvisorReportHistoryRepository: AdvisorReportHistoryRepository {
    static let fileName = "advisor-history.enc"
    static let maximumReports = 5_000
    static let defaultMaximumRecordBytes = 256 * 1_024
    private static let maximumSummaryCiphertextBytes = 8 * 1_024
    private static let authenticatedDigestBytes = 32

    private static let schemaVersion = 1
    private static let zeroDigest = Data(repeating: 0, count: 32)
    private static let associatedDataPrefix = "PrismAdvisorHistoryRecordV1"

    private let connection: AdvisorHistorySQLiteConnection
    private let encryptionKey: SymmetricKey
    private let epochAnchor: any AdvisorReportEpochAnchor
    private let maximumRecordBytes: Int
    private let reportLimit: Int
    private let fileLock: AdvisorHistoryAdvisoryFileLock
    private let preparedDatabase: AdvisorHistoryPreparedFile
    private let preparedJournal: AdvisorHistoryPreparedFile
    private let databaseURL: URL
    private let journalURL: URL

    private init(
        connection: AdvisorHistorySQLiteConnection,
        key: Data,
        epochAnchor: any AdvisorReportEpochAnchor,
        maximumRecordBytes: Int,
        reportLimit: Int,
        fileLock: AdvisorHistoryAdvisoryFileLock,
        preparedDatabase: AdvisorHistoryPreparedFile,
        preparedJournal: AdvisorHistoryPreparedFile,
        databaseURL: URL,
        journalURL: URL
    ) {
        self.connection = connection
        encryptionKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: key),
            salt: Data("PrismAdvisorHistorySaltV1".utf8),
            info: Data("com.wadesheng.Prism.advisor-history.records.v1".utf8),
            outputByteCount: 32
        )
        self.epochAnchor = epochAnchor
        self.maximumRecordBytes = maximumRecordBytes
        self.reportLimit = reportLimit
        self.fileLock = fileLock
        self.preparedDatabase = preparedDatabase
        self.preparedJournal = preparedJournal
        self.databaseURL = databaseURL
        self.journalURL = journalURL
    }

    static func open(
        databaseURL: URL,
        keyProvider: any AdvisorReportKeyProvider,
        epochAnchor: any AdvisorReportEpochAnchor,
        maximumRecordBytes: Int = defaultMaximumRecordBytes,
        maximumReports: Int = maximumReports
    ) async throws -> EncryptedAdvisorReportHistoryRepository {
        guard maximumRecordBytes > 0, (1...Self.maximumReports).contains(maximumReports) else {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
        let key = try keyProvider.key()
        guard key.count == 32 else { throw AdvisorReportKeyProviderError.malformed }
        let parent = databaseURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parent,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try Self.requireOwnerOnlyDirectory(parent)
        let resolvedDatabaseURL = parent.resolvingSymlinksInPath()
            .appending(path: databaseURL.lastPathComponent)
        let preparedFile = try Self.prepareOwnerOnlyDatabaseFile(resolvedDatabaseURL)
        let journalURL = URL(fileURLWithPath: resolvedDatabaseURL.path + "-journal")
        let preparedJournal = try Self.prepareOwnerOnlyDatabaseFile(journalURL)
        let fileLock = try AdvisorHistoryAdvisoryFileLock(
            url: URL(fileURLWithPath: resolvedDatabaseURL.path + ".lock")
        )
        let connection = try AdvisorHistorySQLiteConnection(databaseURL: resolvedDatabaseURL)
        try preparedFile.verifyStillReferences(resolvedDatabaseURL)
        let repository = EncryptedAdvisorReportHistoryRepository(
            connection: connection,
            key: key,
            epochAnchor: epochAnchor,
            maximumRecordBytes: maximumRecordBytes,
            reportLimit: maximumReports,
            fileLock: fileLock,
            preparedDatabase: preparedFile,
            preparedJournal: preparedJournal,
            databaseURL: resolvedDatabaseURL,
            journalURL: journalURL
        )
        do {
            try await repository.initialize()
            return repository
        } catch {
            connection.invalidate()
            throw error
        }
    }

    func append(_ record: AdvisorReportHistoryRecord) async throws {
        try Task.checkCancellation()
        let encodedRecord = try canonicalData(record)
        let encodedSummary = try canonicalData(record.summary)
        guard encodedRecord.count <= maximumRecordBytes else {
            throw AdvisorReportHistoryRepositoryError.recordTooLarge(
                maximumBytes: maximumRecordBytes
            )
        }
        let storageID = Self.storageID(record.id)
        let sealedRecord = try seal(encodedRecord, kind: "record", id: storageID)
        let sealedSummary = try seal(encodedSummary, kind: "summary", id: storageID)
        let sealedSearch = try seal(
            try searchData(record),
            kind: "search",
            id: storageID
        )
        try withSecureStoreLock {
        try connection.execute("BEGIN IMMEDIATE", operation: "begin history append")
        var prior: AdvisorReportEpochToken?
        var committed = false
        var pendingAnchorStored = false
        do {
            prior = try reconcileAnchor()
            let total = try rowCount()
            guard total < reportLimit else {
                throw AdvisorReportHistoryRepositoryError.capacityReached(
                    maximumReports: reportLimit
                )
            }
            let sequence = try nextSequence()
            let digest = try contentDigest(
                appending: (
                    sequence: sequence,
                    id: storageID,
                    summary: sealedSummary,
                    record: sealedRecord
                ),
                excludingIDs: []
            )
            let pending = try AdvisorReportEpochToken(
                generation: (prior?.generation ?? 0) + 1,
                ciphertextDigest: digest
            )
            pendingAnchorStored = true
            try epochAnchor.store(try AdvisorReportEpochState(
                current: prior,
                previous: nil,
                commitPhase: .pending,
                pending: pending
            ))
            let insert = try connection.prepare(
                """
                INSERT INTO advisor_reports
                    (sequence, report_id, summary_ciphertext, summary_digest,
                     record_ciphertext, record_digest)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                operation: "prepare history append"
            )
            try insert.bind(Int64(sequence), at: 1, operation: "bind history sequence")
            try insert.bind(storageID, at: 2, operation: "bind history id")
            try insert.bind(sealedSummary, at: 3, operation: "bind history summary")
            try insert.bind(Self.digest(sealedSummary), at: 4, operation: "bind summary digest")
            try insert.bind(sealedRecord, at: 5, operation: "bind history record")
            try insert.bind(Self.digest(sealedRecord), at: 6, operation: "bind record digest")
            do {
                try insert.requireDone(operation: "append history record")
            } catch let error as AdvisorReportHistoryRepositoryError {
                if case .database(_, let code) = error,
                   code & 0xff == SQLITE_CONSTRAINT {
                    throw AdvisorReportHistoryRepositoryError.duplicateRecord
                }
                throw error
            }
            let searchInsert = try connection.prepare(
                "INSERT INTO advisor_report_search (report_id, search_ciphertext) VALUES (?, ?)",
                operation: "prepare history search append"
            )
            try searchInsert.bind(storageID, at: 1, operation: "bind history search id")
            try searchInsert.bind(sealedSearch, at: 2, operation: "bind history search")
            try searchInsert.requireDone(operation: "append history search")
            let update = try connection.prepare(
                "UPDATE history_metadata SET generation = ?, chain_digest = ? WHERE id = 1",
                operation: "prepare history metadata update"
            )
            try update.bind(Int64(pending.generation), at: 1, operation: "bind history generation")
            try update.bind(digest, at: 2, operation: "bind history digest")
            try update.requireDone(operation: "update history metadata")
            try connection.execute("COMMIT", operation: "commit history append")
            committed = true
            do {
                try epochAnchor.store(try AdvisorReportEpochState(
                    current: pending,
                    previous: prior,
                    commitPhase: .stable,
                    pending: nil
                ))
            } catch {
                throw AdvisorReportHistoryRepositoryError.uncertainState
            }
        } catch {
            if !committed {
                try recoverFailedMutation(
                    prior: prior,
                    pendingAnchorStored: pendingAnchorStored,
                    operation: "history append"
                )
            }
            throw error
        }
        }
    }

    func close() async {
        connection.invalidate()
    }

    func page(offset: Int, limit: Int) async throws -> AdvisorReportHistoryPage {
        try await page(query: .all, offset: offset, limit: limit)
    }

    func page(
        query: AdvisorReportHistoryQuery,
        offset: Int,
        limit: Int
    ) async throws -> AdvisorReportHistoryPage {
        guard offset >= 0, (1...100).contains(limit) else {
            throw AdvisorReportHistoryRepositoryError.invalidPage
        }
        return try withReadTransaction {
            let snapshotGeneration = try metadataToken()?.generation ?? 0
            let statement = try connection.prepare(
                """
                SELECT r.sequence, r.report_id, r.summary_ciphertext, r.summary_digest,
                       s.search_ciphertext
                FROM advisor_reports r
                LEFT JOIN advisor_report_search s ON s.report_id = r.report_id
                """,
                operation: "prepare filtered history page"
            )
            var matches: [(sequence: Int, summary: AdvisorReportHistorySummary)] = []
            var scannedCount = 0
            while try statement.step(operation: "read filtered history page") == SQLITE_ROW {
                scannedCount += 1
                guard scannedCount <= reportLimit else {
                    throw AdvisorReportHistoryRepositoryError.corruptState
                }
                guard let sequence = Int(exactly: statement.int64(at: 0)) else {
                    throw AdvisorReportHistoryRepositoryError.corruptState
                }
                let storageID = try Self.validatedStorageID(statement, at: 1)
                let summaryCiphertext = try statement.data(
                    at: 2,
                    maximumBytes: Self.maximumSummaryCiphertextBytes
                )
                guard Self.digest(summaryCiphertext) == (try statement.data(
                    at: 3,
                    maximumBytes: Self.authenticatedDigestBytes
                )) else {
                    throw AdvisorReportHistoryRepositoryError.corruptState
                }
                let summary = try historyDecoder().decode(
                    AdvisorReportHistorySummary.self,
                    from: open(summaryCiphertext, kind: "summary", id: storageID)
                )
                guard Self.storageID(summary.id) == storageID, query.matches(summary) else {
                    if Self.storageID(summary.id) != storageID {
                        throw AdvisorReportHistoryRepositoryError.corruptState
                    }
                    continue
                }
                if !query.text.isEmpty {
                    let searchCiphertext = try statement.data(
                        at: 4,
                        maximumBytes: maximumRecordBytes + 64
                    )
                    let searchData = try open(
                        searchCiphertext,
                        kind: "search",
                        id: storageID
                    )
                    guard let searchableText = String(data: searchData, encoding: .utf8) else {
                        throw AdvisorReportHistoryRepositoryError.corruptState
                    }
                    guard WorkspaceSearch.matches(
                        query: query.text,
                        fields: [searchableText]
                    ) else { continue }
                }
                matches.append((sequence, summary))
            }
            matches.sort {
                if $0.summary.generatedAt != $1.summary.generatedAt {
                    return $0.summary.generatedAt > $1.summary.generatedAt
                }
                return $0.sequence > $1.sequence
            }
            let reports = matches.dropFirst(offset).prefix(limit).map(\.summary)
            let matchedCount = matches.count
            let consumed = offset + reports.count
            return AdvisorReportHistoryPage(
                reports: reports,
                nextOffset: consumed < matchedCount ? consumed : nil,
                totalCount: matchedCount,
                snapshotGeneration: snapshotGeneration
            )
        }
    }

    func load(id: String) async throws -> AdvisorReportHistoryRecord? {
        guard AdvisorReportHistorySummary.isHistoryID(id) else {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
        return try withReadTransaction {
            let statement = try connection.prepare(
                "SELECT record_ciphertext, record_digest FROM advisor_reports WHERE report_id = ?",
                operation: "prepare history detail"
            )
            let storageID = Self.storageID(id)
            try statement.bind(storageID, at: 1, operation: "bind history detail id")
            guard try statement.step(operation: "read history detail") == SQLITE_ROW else {
                return nil
            }
            let ciphertext = try statement.data(
                at: 0,
                maximumBytes: maximumRecordBytes + 64
            )
            guard Self.digest(ciphertext) == (try statement.data(
                at: 1,
                maximumBytes: Self.authenticatedDigestBytes
            )) else {
                throw AdvisorReportHistoryRepositoryError.corruptState
            }
            let data = try open(ciphertext, kind: "record", id: storageID)
            let record = try historyDecoder().decode(AdvisorReportHistoryRecord.self, from: data)
            guard record.id == id else { throw AdvisorReportHistoryRepositoryError.corruptState }
            return record
        }
    }

    func enumerateExportRecords(
        _ visit: @escaping @Sendable (AdvisorReportHistoryRecord) throws -> Void
    ) async throws {
        try Task.checkCancellation()
        try withReadTransaction {
            let summaryStatement = try connection.prepare(
                """
                SELECT sequence, report_id, summary_ciphertext, summary_digest
                FROM advisor_reports
                """,
                operation: "prepare history export order"
            )
            var orderedIDs: [(sequence: Int, id: String, generatedAt: Date)] = []
            while try summaryStatement.step(operation: "read history export order") == SQLITE_ROW {
                try Task.checkCancellation()
                guard orderedIDs.count < reportLimit,
                      let sequence = Int(exactly: summaryStatement.int64(at: 0)) else {
                    throw AdvisorReportHistoryRepositoryError.corruptState
                }
                let storageID = try Self.validatedStorageID(summaryStatement, at: 1)
                let ciphertext = try summaryStatement.data(
                    at: 2,
                    maximumBytes: Self.maximumSummaryCiphertextBytes
                )
                guard Self.digest(ciphertext) == (try summaryStatement.data(
                    at: 3,
                    maximumBytes: Self.authenticatedDigestBytes
                )) else {
                    throw AdvisorReportHistoryRepositoryError.corruptState
                }
                let summary = try historyDecoder().decode(
                    AdvisorReportHistorySummary.self,
                    from: open(ciphertext, kind: "summary", id: storageID)
                )
                guard Self.storageID(summary.id) == storageID else {
                    throw AdvisorReportHistoryRepositoryError.corruptState
                }
                orderedIDs.append((sequence, storageID, summary.generatedAt))
            }
            orderedIDs.sort {
                if $0.generatedAt != $1.generatedAt {
                    return $0.generatedAt > $1.generatedAt
                }
                return $0.sequence > $1.sequence
            }
            let recordStatement = try connection.prepare(
                "SELECT record_ciphertext, record_digest FROM advisor_reports WHERE report_id = ?",
                operation: "prepare streamed history export record"
            )
            for ordered in orderedIDs {
                try Task.checkCancellation()
                try recordStatement.reset(operation: "reset streamed history export record")
                try recordStatement.bind(
                    ordered.id,
                    at: 1,
                    operation: "bind streamed history export record"
                )
                guard try recordStatement.step(
                    operation: "read streamed history export record"
                ) == SQLITE_ROW else {
                    throw AdvisorReportHistoryRepositoryError.uncertainState
                }
                let ciphertext = try recordStatement.data(
                    at: 0,
                    maximumBytes: maximumRecordBytes + 64
                )
                guard Self.digest(ciphertext) == (try recordStatement.data(
                    at: 1,
                    maximumBytes: Self.authenticatedDigestBytes
                )) else {
                    throw AdvisorReportHistoryRepositoryError.corruptState
                }
                let record = try historyDecoder().decode(
                    AdvisorReportHistoryRecord.self,
                    from: open(ciphertext, kind: "record", id: ordered.id)
                )
                guard Self.storageID(record.id) == ordered.id else {
                    throw AdvisorReportHistoryRepositoryError.corruptState
                }
                try visit(record)
            }
        }
    }

    func latest() async throws -> AdvisorReportHistoryRecord? {
        try withReadTransaction {
            let statement = try connection.prepare(
                "SELECT report_id, record_ciphertext, record_digest FROM advisor_reports ORDER BY sequence DESC LIMIT 1",
                operation: "prepare latest history detail"
            )
            guard try statement.step(operation: "read latest history detail") == SQLITE_ROW else {
                return nil
            }
            let storageID = try Self.validatedStorageID(statement, at: 0)
            let ciphertext = try statement.data(
                at: 1,
                maximumBytes: maximumRecordBytes + 64
            )
            guard Self.digest(ciphertext) == (try statement.data(
                at: 2,
                maximumBytes: Self.authenticatedDigestBytes
            )) else {
                throw AdvisorReportHistoryRepositoryError.corruptState
            }
            let data = try open(ciphertext, kind: "record", id: storageID)
            let record = try historyDecoder().decode(AdvisorReportHistoryRecord.self, from: data)
            guard Self.storageID(record.id) == storageID else {
                throw AdvisorReportHistoryRepositoryError.corruptState
            }
            return record
        }
    }

    func count() async throws -> Int {
        try withReadTransaction { try rowCount() }
    }

    func ensureCapacity() async throws {
        guard try await count() < reportLimit else {
            throw AdvisorReportHistoryRepositoryError.capacityReached(
                maximumReports: reportLimit
            )
        }
    }

    func replaceAll(with records: [AdvisorReportHistoryRecord]) async throws {
        guard records.count <= reportLimit,
              Set(records.map(\.id)).count == records.count else {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
        struct PreparedRecord {
            let sequence: Int
            let id: String
            let summary: Data
            let record: Data
            let search: Data
        }
        let prepared: [PreparedRecord] = try records.enumerated().map { index, record in
            _ = try record.storedReport.restoreArchived()
            let encodedRecord = try canonicalData(record)
            let encodedSummary = try canonicalData(record.summary)
            guard encodedRecord.count <= maximumRecordBytes else {
                throw AdvisorReportHistoryRepositoryError.recordTooLarge(
                    maximumBytes: maximumRecordBytes
                )
            }
            let id = Self.storageID(record.id)
            return try PreparedRecord(
                sequence: index + 1,
                id: id,
                summary: seal(encodedSummary, kind: "summary", id: id),
                record: seal(encodedRecord, kind: "record", id: id),
                search: seal(try searchData(record), kind: "search", id: id)
            )
        }
        var hasher = SHA256()
        for record in prepared {
            Self.updateManifest(
                &hasher,
                sequence: record.sequence,
                id: record.id,
                summary: record.summary,
                record: record.record
            )
        }
        let digest = prepared.isEmpty ? Self.zeroDigest : Data(hasher.finalize())

        try withSecureStoreLock {
        try connection.execute("BEGIN IMMEDIATE", operation: "begin whole history restore")
        var prior: AdvisorReportEpochToken?
        var committed = false
        var pendingAnchorStored = false
        do {
            prior = try reconcileAnchor()
            let pending = try AdvisorReportEpochToken(
                generation: (prior?.generation ?? 0) + 1,
                ciphertextDigest: digest
            )
            pendingAnchorStored = true
            try epochAnchor.store(try AdvisorReportEpochState(
                current: prior,
                previous: nil,
                commitPhase: .pending,
                pending: pending
            ))
            try connection.execute(
                "DELETE FROM advisor_report_search",
                operation: "clear restored history search"
            )
            try connection.execute(
                "DELETE FROM advisor_reports",
                operation: "clear restored history records"
            )
            let recordInsert = try connection.prepare(
                """
                INSERT INTO advisor_reports
                    (sequence, report_id, summary_ciphertext, summary_digest,
                     record_ciphertext, record_digest)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                operation: "prepare restored history record"
            )
            let searchInsert = try connection.prepare(
                "INSERT INTO advisor_report_search (report_id, search_ciphertext) VALUES (?, ?)",
                operation: "prepare restored history search"
            )
            for record in prepared {
                try recordInsert.bind(
                    Int64(record.sequence), at: 1,
                    operation: "bind restored history sequence"
                )
                try recordInsert.bind(record.id, at: 2, operation: "bind restored history id")
                try recordInsert.bind(
                    record.summary, at: 3,
                    operation: "bind restored history summary"
                )
                try recordInsert.bind(
                    Self.digest(record.summary), at: 4,
                    operation: "bind restored history summary digest"
                )
                try recordInsert.bind(
                    record.record, at: 5,
                    operation: "bind restored history record"
                )
                try recordInsert.bind(
                    Self.digest(record.record), at: 6,
                    operation: "bind restored history record digest"
                )
                try recordInsert.requireDone(operation: "insert restored history record")
                try recordInsert.reset(operation: "reset restored history record")
                try searchInsert.bind(record.id, at: 1, operation: "bind restored search id")
                try searchInsert.bind(
                    record.search, at: 2,
                    operation: "bind restored search content"
                )
                try searchInsert.requireDone(operation: "insert restored history search")
                try searchInsert.reset(operation: "reset restored history search")
            }
            let update = try connection.prepare(
                "UPDATE history_metadata SET generation = ?, chain_digest = ? WHERE id = 1",
                operation: "prepare whole history restore metadata"
            )
            try update.bind(
                Int64(pending.generation), at: 1,
                operation: "bind whole history restore generation"
            )
            try update.bind(digest, at: 2, operation: "bind whole history restore digest")
            try update.requireDone(operation: "update whole history restore metadata")
            try connection.execute("COMMIT", operation: "commit whole history restore")
            committed = true
            do {
                try epochAnchor.store(try AdvisorReportEpochState(
                    current: pending,
                    previous: prior,
                    commitPhase: .stable,
                    pending: nil
                ))
            } catch {
                throw AdvisorReportHistoryRepositoryError.committedStateUncertain
            }
        } catch {
            if !committed {
                try recoverFailedMutation(
                    prior: prior,
                    pendingAnchorStored: pendingAnchorStored,
                    operation: "whole history restore"
                )
            }
            throw error
        }
        }
    }

    func remove(id: String) async throws {
        try await remove(ids: [id])
    }

    func remove(ids: [String]) async throws {
        guard !ids.isEmpty, ids.count <= reportLimit, Set(ids).count == ids.count,
              ids.allSatisfy(AdvisorReportHistorySummary.isHistoryID) else {
            throw AdvisorReportHistoryRepositoryError.invalidDeletion
        }
        let storageIDs = Set(ids.map(Self.storageID))
        try withSecureStoreLock {
        try connection.execute("BEGIN IMMEDIATE", operation: "begin history rollback")
        var prior: AdvisorReportEpochToken?
        var committed = false
        var pendingAnchorStored = false
        do {
            prior = try reconcileAnchor()
            let lookup = try connection.prepare(
                "SELECT 1 FROM advisor_reports WHERE report_id = ?",
                operation: "prepare history rollback lookup"
            )
            for storageID in storageIDs {
                try lookup.bind(storageID, at: 1, operation: "bind history rollback id")
                guard try lookup.step(operation: "read history rollback record") == SQLITE_ROW else {
                    throw AdvisorReportHistoryRepositoryError.notFound
                }
                try lookup.reset(operation: "reset history rollback lookup")
            }
            let digest = try contentDigest(appending: nil, excludingIDs: storageIDs)
            let pending = try AdvisorReportEpochToken(
                generation: (prior?.generation ?? 0) + 1,
                ciphertextDigest: digest
            )
            pendingAnchorStored = true
            try epochAnchor.store(try AdvisorReportEpochState(
                current: prior,
                previous: nil,
                commitPhase: .pending,
                pending: pending
            ))
            let deletion = try connection.prepare(
                "DELETE FROM advisor_reports WHERE report_id = ?",
                operation: "prepare history rollback delete"
            )
            let searchDeletion = try connection.prepare(
                "DELETE FROM advisor_report_search WHERE report_id = ?",
                operation: "prepare history search rollback delete"
            )
            for storageID in storageIDs {
                try searchDeletion.bind(
                    storageID,
                    at: 1,
                    operation: "bind history search rollback delete id"
                )
                try searchDeletion.requireDone(operation: "delete history search rollback record")
                try searchDeletion.reset(operation: "reset history search rollback delete")
                try deletion.bind(storageID, at: 1, operation: "bind history rollback delete id")
                try deletion.requireDone(operation: "delete history rollback record")
                try deletion.reset(operation: "reset history rollback delete")
            }
            let update = try connection.prepare(
                "UPDATE history_metadata SET generation = ?, chain_digest = ? WHERE id = 1",
                operation: "prepare history rollback metadata"
            )
            try update.bind(Int64(pending.generation), at: 1, operation: "bind rollback generation")
            try update.bind(digest, at: 2, operation: "bind rollback digest")
            try update.requireDone(operation: "update history rollback metadata")
            try connection.execute("COMMIT", operation: "commit history rollback")
            committed = true
            do {
                try epochAnchor.store(try AdvisorReportEpochState(
                    current: pending,
                    previous: prior,
                    commitPhase: .stable,
                    pending: nil
                ))
            } catch {
                throw AdvisorReportHistoryRepositoryError.uncertainState
            }
        } catch {
            if !committed {
                try recoverFailedMutation(
                    prior: prior,
                    pendingAnchorStored: pendingAnchorStored,
                    operation: "history rollback"
                )
            }
            throw error
        }
        }
    }

    private func initialize() throws {
        try withSecureStoreLock {
        try connection.execute(
            "PRAGMA journal_mode = PERSIST",
            operation: "configure persistent history journal"
        )
        try preparedJournal.verifyStillReferences(journalURL)
        try connection.execute("PRAGMA synchronous = FULL", operation: "configure history sync")
        try connection.execute(
            """
            CREATE TABLE IF NOT EXISTS history_metadata (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                schema_version INTEGER NOT NULL,
                generation INTEGER NOT NULL,
                chain_digest BLOB NOT NULL
            )
            """,
            operation: "create history metadata"
        )
        try connection.execute(
            """
            CREATE TABLE IF NOT EXISTS advisor_reports (
                sequence INTEGER PRIMARY KEY,
                report_id TEXT NOT NULL UNIQUE,
                summary_ciphertext BLOB NOT NULL,
                summary_digest BLOB NOT NULL CHECK (length(summary_digest) = 32),
                record_ciphertext BLOB NOT NULL,
                record_digest BLOB NOT NULL CHECK (length(record_digest) = 32)
            )
            """,
            operation: "create history records"
        )
        try connection.execute(
            """
            CREATE TABLE IF NOT EXISTS advisor_report_search (
                report_id TEXT PRIMARY KEY,
                search_ciphertext BLOB NOT NULL
            )
            """,
            operation: "create history search index"
        )
        try connection.execute(
            """
            INSERT OR IGNORE INTO history_metadata
                (id, schema_version, generation, chain_digest)
            VALUES (1, 1, 0, zeroblob(32))
            """,
            operation: "initialize history metadata"
        )
        let schema = try connection.scalarInt(
            "SELECT schema_version FROM history_metadata WHERE id = 1",
            operation: "read history schema"
        )
        guard schema == Self.schemaVersion else {
            throw AdvisorReportHistoryRepositoryError.unsupportedSchema(schema)
        }
        try connection.execute("BEGIN IMMEDIATE", operation: "begin initial history verification")
        do {
            _ = try reconcileAnchor()
            try synchronizeSearchIndex()
            try connection.execute("COMMIT", operation: "commit initial history verification")
        } catch {
            try? connection.execute("ROLLBACK", operation: "rollback initial history verification")
            throw error
        }
        }
    }

    private func reconcileForRead() throws {
        _ = try withReadTransaction { () }
    }

    private func withReadTransaction<Value>(_ body: () throws -> Value) throws -> Value {
        try fileLock.acquireExclusiveLock()
        defer { fileLock.releaseExclusiveLock() }
        try verifySecureStoreFiles()
        try connection.execute("BEGIN", operation: "begin history read")
        let value: Value
        do {
            _ = try reconcileAnchor()
            value = try body()
            try connection.execute("COMMIT", operation: "commit history read")
        } catch {
            try? connection.execute("ROLLBACK", operation: "rollback history read")
            throw error
        }
        try verifySecureStoreFiles()
        return value
    }

    private func withSecureStoreLock<Value>(_ body: () throws -> Value) throws -> Value {
        try fileLock.acquireExclusiveLock()
        defer { fileLock.releaseExclusiveLock() }
        try verifySecureStoreFiles()
        let value = try body()
        try verifySecureStoreFiles()
        return value
    }

    private func verifySecureStoreFiles() throws {
        try preparedDatabase.verifyStillReferences(databaseURL)
        try preparedJournal.verifyStillReferences(journalURL)
    }

    private func reconcileAnchor() throws -> AdvisorReportEpochToken? {
        let databaseToken = try metadataToken()
        if let databaseToken {
            guard try contentDigest(appending: nil, excludingIDs: [])
                    == databaseToken.ciphertextDigest else {
                throw AdvisorReportHistoryRepositoryError.corruptState
            }
        } else if try hasAnyRows() {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
        guard let state = try epochAnchor.load() else {
            guard databaseToken == nil else {
                throw AdvisorReportHistoryRepositoryError.replayDetected
            }
            try epochAnchor.store(try AdvisorReportEpochState(
                current: nil,
                previous: nil,
                commitPhase: .stable,
                pending: nil
            ))
            return nil
        }
        switch state.commitPhase {
        case .stable:
            guard Self.matches(databaseToken, state.current) else {
                throw AdvisorReportHistoryRepositoryError.replayDetected
            }
            return state.current
        case .pending:
            if Self.matches(databaseToken, state.pending), let pending = state.pending {
                try epochAnchor.store(try AdvisorReportEpochState(
                    current: pending,
                    previous: state.current,
                    commitPhase: .stable,
                    pending: nil
                ))
                return pending
            }
            if Self.matches(databaseToken, state.current) {
                try epochAnchor.store(try AdvisorReportEpochState(
                    current: state.current,
                    previous: nil,
                    commitPhase: .stable,
                    pending: nil
                ))
                return state.current
            }
            throw AdvisorReportHistoryRepositoryError.uncertainState
        }
    }

    private func metadataToken() throws -> AdvisorReportEpochToken? {
        let statement = try connection.prepare(
            "SELECT generation, chain_digest FROM history_metadata WHERE id = 1",
            operation: "prepare history metadata read"
        )
        guard try statement.step(operation: "read history metadata") == SQLITE_ROW,
              let generation = Int(exactly: statement.int64(at: 0)) else {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
        let digest = try statement.data(
            at: 1,
            maximumBytes: Self.authenticatedDigestBytes
        )
        guard digest.count == 32 else {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
        if generation == 0 {
            guard digest == Self.zeroDigest else {
                throw AdvisorReportHistoryRepositoryError.corruptState
            }
            return nil
        }
        return try AdvisorReportEpochToken(generation: generation, ciphertextDigest: digest)
    }

    private func rowCount() throws -> Int {
        try connection.scalarInt(
            "SELECT COUNT(*) FROM advisor_reports",
            operation: "count history reports"
        )
    }

    private func hasAnyRows() throws -> Bool {
        let statement = try connection.prepare(
            "SELECT 1 FROM advisor_reports LIMIT 1",
            operation: "prepare history existence check"
        )
        return try statement.step(operation: "check history existence") == SQLITE_ROW
    }

    private func recoverFailedMutation(
        prior: AdvisorReportEpochToken?,
        pendingAnchorStored: Bool,
        operation: String
    ) throws {
        if connection.isAutocommitEnabled {
            guard !pendingAnchorStored else {
                // SQLite has already ended the transaction, so a failed COMMIT may
                // nevertheless have reached disk. Preserve the pending anchor.
                throw AdvisorReportHistoryRepositoryError.uncertainState
            }
            return
        }
        do {
            try connection.execute("ROLLBACK", operation: "rollback \(operation)")
        } catch {
            connection.invalidate()
            throw AdvisorReportHistoryRepositoryError.uncertainState
        }
        guard connection.isAutocommitEnabled else {
            connection.invalidate()
            throw AdvisorReportHistoryRepositoryError.uncertainState
        }
        if pendingAnchorStored {
            do {
                let restored = try reconcileAnchor()
                guard Self.matches(restored, prior) else {
                    throw AdvisorReportHistoryRepositoryError.uncertainState
                }
            } catch {
                connection.invalidate()
                throw AdvisorReportHistoryRepositoryError.uncertainState
            }
        }
    }

    private func nextSequence() throws -> Int {
        let current = try connection.scalarInt(
            "SELECT COALESCE(MAX(sequence), 0) FROM advisor_reports",
            operation: "read history sequence"
        )
        guard current < Int.max else {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
        return current + 1
    }

    private func canonicalData<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return try encoder.encode(value)
    }

    private func searchData(_ record: AdvisorReportHistoryRecord) throws -> Data {
        let data = Data(record.localRenderedSearchFields.joined(separator: "\n").utf8)
        guard data.count <= maximumRecordBytes else {
            throw AdvisorReportHistoryRepositoryError.recordTooLarge(
                maximumBytes: maximumRecordBytes
            )
        }
        return data
    }

    private func synchronizeSearchIndex() throws {
        try connection.execute(
            """
            DELETE FROM advisor_report_search
            WHERE report_id NOT IN (SELECT report_id FROM advisor_reports)
            """,
            operation: "remove orphaned history search rows"
        )
        let missing = try connection.prepare(
            """
            SELECT r.report_id, r.record_ciphertext, r.record_digest
            FROM advisor_reports r
            LEFT JOIN advisor_report_search s ON s.report_id = r.report_id
            WHERE s.report_id IS NULL
            ORDER BY r.sequence ASC
            """,
            operation: "prepare missing history search rows"
        )
        let insert = try connection.prepare(
            "INSERT INTO advisor_report_search (report_id, search_ciphertext) VALUES (?, ?)",
            operation: "prepare history search backfill"
        )
        var backfilledCount = 0
        while try missing.step(operation: "read missing history search row") == SQLITE_ROW {
            backfilledCount += 1
            guard backfilledCount <= reportLimit else {
                throw AdvisorReportHistoryRepositoryError.corruptState
            }
            let storageID = try Self.validatedStorageID(missing, at: 0)
            let ciphertext = try missing.data(
                at: 1,
                maximumBytes: maximumRecordBytes + 64
            )
            guard Self.digest(ciphertext) == (try missing.data(
                at: 2,
                maximumBytes: Self.authenticatedDigestBytes
            )) else {
                throw AdvisorReportHistoryRepositoryError.corruptState
            }
            let record = try historyDecoder().decode(
                AdvisorReportHistoryRecord.self,
                from: open(ciphertext, kind: "record", id: storageID)
            )
            guard Self.storageID(record.id) == storageID else {
                throw AdvisorReportHistoryRepositoryError.corruptState
            }
            let sealedSearch = try seal(
                try searchData(record),
                kind: "search",
                id: storageID
            )
            try insert.bind(storageID, at: 1, operation: "bind history search backfill id")
            try insert.bind(sealedSearch, at: 2, operation: "bind history search backfill")
            try insert.requireDone(operation: "insert history search backfill")
            try insert.reset(operation: "reset history search backfill")
        }
    }

    private func historyDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }

    private func seal(_ data: Data, kind: String, id: String) throws -> Data {
        do {
            return try ChaChaPoly.seal(
                data,
                using: encryptionKey,
                authenticating: associatedData(kind: kind, id: id)
            ).combined
        } catch {
            throw AdvisorReportHistoryRepositoryError.encryptionFailed
        }
    }

    private func open(_ data: Data, kind: String, id: String) throws -> Data {
        do {
            return try ChaChaPoly.open(
                try ChaChaPoly.SealedBox(combined: data),
                using: encryptionKey,
                authenticating: associatedData(kind: kind, id: id)
            )
        } catch {
            throw AdvisorReportHistoryRepositoryError.decryptionFailed
        }
    }

    private func associatedData(kind: String, id: String) -> Data {
        Data("\(Self.associatedDataPrefix)|\(kind)|\(id)".utf8)
    }

    private func contentDigest(
        appending: (sequence: Int, id: String, summary: Data, record: Data)?,
        excludingIDs: Set<String>
    ) throws -> Data {
        let statement = try connection.prepare(
            """
            SELECT sequence, report_id, summary_digest, record_digest
            FROM advisor_reports
            ORDER BY sequence ASC
            """,
            operation: "prepare history content manifest"
        )
        var hasher = SHA256()
        var rowCount = 0
        var scannedRowCount = 0
        while try statement.step(operation: "read history content manifest") == SQLITE_ROW {
            scannedRowCount += 1
            guard scannedRowCount <= reportLimit else {
                throw AdvisorReportHistoryRepositoryError.corruptState
            }
            let id = try Self.validatedStorageID(statement, at: 1)
            if excludingIDs.contains(id) { continue }
            guard let sequence = Int(exactly: statement.int64(at: 0)) else {
                throw AdvisorReportHistoryRepositoryError.corruptState
            }
            Self.updateManifest(
                &hasher,
                sequence: sequence,
                id: id,
                summary: try statement.data(
                    at: 2,
                    maximumBytes: Self.authenticatedDigestBytes
                ),
                record: try statement.data(
                    at: 3,
                    maximumBytes: Self.authenticatedDigestBytes
                )
            )
            rowCount += 1
        }
        if let appending {
            Self.updateManifest(
                &hasher,
                sequence: appending.sequence,
                id: appending.id,
                summary: appending.summary,
                record: appending.record
            )
            rowCount += 1
        }
        return rowCount == 0 ? Self.zeroDigest : Data(hasher.finalize())
    }

    private static func updateManifest(
        _ hasher: inout SHA256,
        sequence: Int,
        id: String,
        summary: Data,
        record: Data
    ) {
        hasher.update(data: Data("history-row-v1|\(sequence)|\(id)|".utf8))
        hasher.update(data: summary.count == 32 ? summary : Self.digest(summary))
        hasher.update(data: record.count == 32 ? record : Self.digest(record))
    }

    private static func digest(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    private static func storageID(_ historyID: String) -> String {
        SHA256.hash(data: Data(historyID.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    private static func validatedStorageID(
        _ statement: AdvisorHistorySQLiteStatement,
        at index: Int32
    ) throws -> String {
        let value = try statement.text(at: index, maximumBytes: 64)
        guard value.utf8.count == 64,
              value.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
        return value
    }

    private static func matches(
        _ lhs: AdvisorReportEpochToken?,
        _ rhs: AdvisorReportEpochToken?
    ) -> Bool {
        lhs == rhs
    }

    private static func requireOwnerOnlyDirectory(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard values.isDirectory == true, values.isSymbolicLink != true,
              (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else {
            throw AdvisorReportHistoryRepositoryError.insecurePermissions
        }
    }

    private static func prepareOwnerOnlyDatabaseFile(
        _ url: URL
    ) throws -> AdvisorHistoryPreparedFile {
        var descriptor = url.path.withCString {
            Darwin.open($0, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
        }
        if descriptor < 0, errno == ENOENT {
            descriptor = url.path.withCString {
                Darwin.open($0, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            }
        }
        guard descriptor >= 0 else {
            throw AdvisorReportHistoryRepositoryError.insecurePermissions
        }
        do { return try AdvisorHistoryPreparedFile(descriptor: descriptor) }
        catch {
            Darwin.close(descriptor)
            throw error
        }
    }

}

private final class AdvisorHistoryPreparedFile {
    private let descriptor: Int32
    private let device: dev_t
    private let inode: ino_t

    init(descriptor: Int32) throws {
        var status = stat()
        guard fstat(descriptor, &status) == 0,
              (status.st_mode & S_IFMT) == S_IFREG,
              (status.st_mode & 0o777) == 0o600,
              status.st_uid == getuid() else {
            throw AdvisorReportHistoryRepositoryError.insecurePermissions
        }
        self.descriptor = descriptor
        device = status.st_dev
        inode = status.st_ino
    }

    deinit { Darwin.close(descriptor) }

    func verifyStillReferences(_ url: URL) throws {
        var status = stat()
        guard url.path.withCString({ Darwin.lstat($0, &status) }) == 0,
              (status.st_mode & S_IFMT) == S_IFREG,
              status.st_dev == device,
              status.st_ino == inode,
              (status.st_mode & 0o777) == 0o600,
              status.st_uid == getuid() else {
            throw AdvisorReportHistoryRepositoryError.insecurePermissions
        }
    }
}

private final class AdvisorHistoryAdvisoryFileLock: @unchecked Sendable {
    private let descriptor: Int32
    private let url: URL
    private let device: dev_t
    private let inode: ino_t

    init(url: URL) throws {
        var descriptor = url.path.withCString {
            Darwin.open($0, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
        }
        if descriptor < 0, errno == ENOENT {
            descriptor = url.path.withCString {
                Darwin.open($0, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            }
        }
        guard descriptor >= 0 else {
            throw AdvisorReportHistoryRepositoryError.insecurePermissions
        }
        var status = stat()
        guard fstat(descriptor, &status) == 0,
              (status.st_mode & S_IFMT) == S_IFREG,
              (status.st_mode & 0o777) == 0o600,
              status.st_uid == getuid() else {
            Darwin.close(descriptor)
            throw AdvisorReportHistoryRepositoryError.insecurePermissions
        }
        self.descriptor = descriptor
        self.url = url
        device = status.st_dev
        inode = status.st_ino
    }

    deinit { Darwin.close(descriptor) }

    func acquireExclusiveLock() throws {
        try verifyPath()
        guard prismAdvisorHistoryFlock(descriptor, LOCK_EX) == 0 else {
            throw AdvisorReportHistoryRepositoryError.database(
                operation: "lock history store",
                code: errno
            )
        }
        do {
            try verifyPath()
        } catch {
            releaseExclusiveLock()
            throw error
        }
    }

    func releaseExclusiveLock() {
        _ = prismAdvisorHistoryFlock(descriptor, LOCK_UN)
    }

    private func verifyPath() throws {
        var status = stat()
        guard url.path.withCString({ Darwin.lstat($0, &status) }) == 0,
              (status.st_mode & S_IFMT) == S_IFREG,
              status.st_dev == device,
              status.st_ino == inode,
              (status.st_mode & 0o777) == 0o600,
              status.st_uid == getuid() else {
            throw AdvisorReportHistoryRepositoryError.insecurePermissions
        }
    }
}

private final class AdvisorHistorySQLiteConnection: @unchecked Sendable {
    private var handle: OpaquePointer?

    init(databaseURL: URL) throws {
        var opened: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(databaseURL.path, &opened, flags, nil)
        guard result == SQLITE_OK, let opened else {
            let code = opened.map(sqlite3_extended_errcode) ?? result
            if let opened { sqlite3_close_v2(opened) }
            throw AdvisorReportHistoryRepositoryError.database(operation: "open history", code: code)
        }
        handle = opened
        _ = sqlite3_extended_result_codes(opened, 1)
        _ = sqlite3_busy_timeout(opened, 5_000)
    }

    deinit { invalidate() }

    func invalidate() {
        if let handle { sqlite3_close_v2(handle); self.handle = nil }
    }

    var isAutocommitEnabled: Bool {
        guard let handle else { return true }
        return sqlite3_get_autocommit(handle) != 0
    }

    func execute(_ sql: String, operation: String) throws {
        guard let handle else { throw AdvisorReportHistoryRepositoryError.corruptState }
        let result = sqlite3_exec(handle, sql, nil, nil, nil)
        guard result == SQLITE_OK else {
            throw AdvisorReportHistoryRepositoryError.database(
                operation: operation,
                code: sqlite3_extended_errcode(handle)
            )
        }
    }

    func prepare(_ sql: String, operation: String) throws -> AdvisorHistorySQLiteStatement {
        guard let handle else { throw AdvisorReportHistoryRepositoryError.corruptState }
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else {
            throw AdvisorReportHistoryRepositoryError.database(
                operation: operation,
                code: sqlite3_extended_errcode(handle)
            )
        }
        return AdvisorHistorySQLiteStatement(handle: statement)
    }

    func scalarInt(_ sql: String, operation: String) throws -> Int {
        let statement = try prepare(sql, operation: "prepare \(operation)")
        guard try statement.step(operation: operation) == SQLITE_ROW,
              let value = Int(exactly: statement.int64(at: 0)) else {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
        return value
    }
}

private final class AdvisorHistorySQLiteStatement {
    private let handle: OpaquePointer
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(handle: OpaquePointer) { self.handle = handle }
    deinit { sqlite3_finalize(handle) }

    func bind(_ value: Int64, at index: Int32, operation: String) throws {
        try require(sqlite3_bind_int64(handle, index, value), operation: operation)
    }

    func bind(_ value: String, at index: Int32, operation: String) throws {
        let result = value.withCString {
            sqlite3_bind_text(handle, index, $0, -1, Self.transient)
        }
        try require(result, operation: operation)
    }

    func bind(_ value: Data, at index: Int32, operation: String) throws {
        let result = value.withUnsafeBytes {
            sqlite3_bind_blob(handle, index, $0.baseAddress, Int32(value.count), Self.transient)
        }
        try require(result, operation: operation)
    }

    func step(operation: String) throws -> Int32 {
        let result = sqlite3_step(handle)
        guard result == SQLITE_ROW || result == SQLITE_DONE else {
            throw AdvisorReportHistoryRepositoryError.database(
                operation: operation,
                code: sqlite3_extended_errcode(sqlite3_db_handle(handle))
            )
        }
        return result
    }

    func requireDone(operation: String) throws {
        guard try step(operation: operation) == SQLITE_DONE else {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
    }

    func reset(operation: String) throws {
        try require(sqlite3_reset(handle), operation: operation)
        try require(sqlite3_clear_bindings(handle), operation: operation)
    }

    func int64(at index: Int32) -> Int64 { sqlite3_column_int64(handle, index) }

    func text(at index: Int32, maximumBytes: Int) throws -> String {
        guard sqlite3_column_type(handle, index) == SQLITE_TEXT,
              let value = sqlite3_column_text(handle, index) else {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
        let count = sqlite3_column_bytes(handle, index)
        guard count >= 0, Int(count) <= maximumBytes,
              let text = String(
                  bytes: UnsafeBufferPointer(start: value, count: Int(count)),
                  encoding: .utf8
              ) else {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
        return text
    }

    func data(at index: Int32, maximumBytes: Int) throws -> Data {
        guard sqlite3_column_type(handle, index) == SQLITE_BLOB else {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
        let count = sqlite3_column_bytes(handle, index)
        guard count >= 0, Int(count) <= maximumBytes else {
            throw AdvisorReportHistoryRepositoryError.ciphertextTooLarge(
                maximumBytes: maximumBytes
            )
        }
        guard count > 0 else { return Data() }
        guard let bytes = sqlite3_column_blob(handle, index) else {
            throw AdvisorReportHistoryRepositoryError.corruptState
        }
        return Data(bytes: bytes, count: Int(count))
    }

    private func require(_ result: Int32, operation: String) throws {
        guard result == SQLITE_OK else {
            throw AdvisorReportHistoryRepositoryError.database(
                operation: operation,
                code: sqlite3_extended_errcode(sqlite3_db_handle(handle))
            )
        }
    }
}
