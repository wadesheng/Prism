import Foundation

final class AdvisorReportStreamingJSONWriter: @unchecked Sendable {
    private let destinationURL: URL
    private let temporaryURL: URL
    private let handle: FileHandle
    private let recordIndent: String
    private let footer: Data
    private let lock = NSLock()
    private var reportIDs: Set<String> = []
    private var reportCount = 0
    private var isClosed = false

    static func standalone(
        destinationURL: URL,
        exportedAt: Date
    ) throws -> AdvisorReportStreamingJSONWriter {
        let date = try encodedScalar(
            AdvisorReportExportJSONCoding.canonicalDate(exportedAt)
        )
        let format = try encodedScalar(AdvisorReportHistoryExportEnvelope.formatIdentifier)
        let header = """
        {
          "exportedAt" : \(date),
          "format" : \(format),
          "formatVersion" : \(AdvisorReportHistoryExportEnvelope.currentVersion),
          "reports" : [
        """
        return try AdvisorReportStreamingJSONWriter(
            destinationURL: destinationURL,
            header: Data(header.utf8),
            recordIndent: "    ",
            footer: Data("\n  ]\n}\n".utf8)
        )
    }

    static func readableLedger(
        destinationURL: URL,
        snapshot: LedgerSnapshot,
        exportedAt: Date
    ) throws -> AdvisorReportStreamingJSONWriter {
        let canonicalDate = try AdvisorReportExportJSONCoding.canonicalDate(exportedAt)
        let date = try encodedScalar(canonicalDate)
        let historyFormat = try encodedScalar(
            AdvisorReportHistoryExportEnvelope.formatIdentifier
        )
        let ledgerFormat = try encodedScalar(ReadableLedgerExportEnvelope.formatIdentifier)
        let snapshotEncoder = ReadableLedgerExportService.jsonEncoder()
        snapshotEncoder.outputFormatting = [
            .prettyPrinted, .sortedKeys, .withoutEscapingSlashes,
        ]
        let snapshotData = try snapshotEncoder.encode(snapshot)
        let snapshotJSON = try indented(snapshotData, with: "  ")
        let header = """
        {
          "advisorReportHistory" : {
            "exportedAt" : \(date),
            "format" : \(historyFormat),
            "formatVersion" : \(AdvisorReportHistoryExportEnvelope.currentVersion),
            "reports" : [
        """
        let footer = """

            ]
          },
          "exportedAt" : \(date),
          "format" : \(ledgerFormat),
          "formatVersion" : \(ReadableLedgerExportEnvelope.currentVersion),
          "snapshot" : \(snapshotJSON)
        }

        """
        return try AdvisorReportStreamingJSONWriter(
            destinationURL: destinationURL,
            header: Data(header.utf8),
            recordIndent: "      ",
            footer: Data(footer.utf8)
        )
    }

    private init(
        destinationURL: URL,
        header: Data,
        recordIndent: String,
        footer: Data
    ) throws {
        guard destinationURL.isFileURL, !destinationURL.lastPathComponent.isEmpty else {
            throw AdvisorReportExportError.invalidHistory
        }
        self.destinationURL = destinationURL
        temporaryURL = destinationURL.deletingLastPathComponent().appending(
            path: ".prism-export-\(UUID().uuidString.lowercased()).tmp"
        )
        self.recordIndent = recordIndent
        self.footer = footer
        let created = FileManager.default.createFile(
            atPath: temporaryURL.path,
            contents: nil,
            attributes: [.posixPermissions: 0o600]
        )
        guard created else { throw CocoaError(.fileWriteUnknown) }
        do {
            handle = try FileHandle(forWritingTo: temporaryURL)
            try handle.write(contentsOf: header)
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
    }

    deinit {
        if !isClosed {
            try? handle.close()
            try? FileManager.default.removeItem(at: temporaryURL)
        }
    }

    func append(_ record: AdvisorReportHistoryRecord) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, reportCount < AdvisorReportHistoryExportEnvelope.maximumReports,
              reportIDs.insert(record.id).inserted else {
            throw AdvisorReportExportError.invalidHistory
        }
        try Task.checkCancellation()
        let encoded = try AdvisorReportExportJSONCoding.encoder().encode(
            AdvisorReportHistoryExportRecord(record: record)
        )
        let recordJSON = try Self.indented(encoded, with: recordIndent)
        if reportCount > 0 { try handle.write(contentsOf: Data(",\n".utf8)) }
        try handle.write(contentsOf: Data(recordJSON.utf8))
        reportCount += 1
    }

    func finish() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { throw AdvisorReportExportError.invalidHistory }
        do {
            try handle.write(contentsOf: footer)
            try handle.synchronize()
            try handle.close()
            isClosed = true
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                _ = try FileManager.default.replaceItemAt(
                    destinationURL,
                    withItemAt: temporaryURL
                )
            } else {
                try FileManager.default.moveItem(at: temporaryURL, to: destinationURL)
            }
        } catch {
            isClosed = true
            try? handle.close()
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return }
        isClosed = true
        try? handle.close()
        try? FileManager.default.removeItem(at: temporaryURL)
    }

    private static func encodedScalar<T: Encodable>(_ value: T) throws -> String {
        let data = try AdvisorReportExportJSONCoding.encoder().encode(value)
        guard let text = String(data: data, encoding: .utf8) else {
            throw AdvisorReportExportError.invalidUTF8
        }
        return text
    }

    private static func indented(_ data: Data, with indent: String) throws -> String {
        guard let text = String(data: data, encoding: .utf8) else {
            throw AdvisorReportExportError.invalidUTF8
        }
        return text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { indent + $0 }
            .joined(separator: "\n")
    }
}

extension AdvisorReportExportService {
    func writeHistoryJSON(
        to destinationURL: URL,
        exportedAt: Date,
        enumerate: @Sendable (_ visit: @escaping @Sendable (
            AdvisorReportHistoryRecord
        ) throws -> Void) async throws -> Void
    ) async throws {
        let writer = try AdvisorReportStreamingJSONWriter.standalone(
            destinationURL: destinationURL,
            exportedAt: exportedAt
        )
        do {
            try await enumerate { try writer.append($0) }
            try Task.checkCancellation()
            try writer.finish()
        } catch {
            writer.cancel()
            throw error
        }
    }
}

extension ReadableLedgerExportService {
    func writeJSON(
        snapshot: LedgerSnapshot,
        to destinationURL: URL,
        exportedAt: Date,
        enumerate: @Sendable (_ visit: @escaping @Sendable (
            AdvisorReportHistoryRecord
        ) throws -> Void) async throws -> Void
    ) async throws {
        let writer = try AdvisorReportStreamingJSONWriter.readableLedger(
            destinationURL: destinationURL,
            snapshot: snapshot,
            exportedAt: exportedAt
        )
        do {
            try await enumerate { try writer.append($0) }
            try Task.checkCancellation()
            try writer.finish()
        } catch {
            writer.cancel()
            throw error
        }
    }
}
