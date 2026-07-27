import CryptoKit
import Foundation

public enum AdvisorReportOrigin: String, Codable, Equatable, Sendable {
    case manual
    case automatic
}

public enum AdvisorReportNewsParticipation: String, CaseIterable, Equatable, Hashable, Sendable {
    case any
    case withNews
    case financeOnly
}

public struct AdvisorReportHistoryQuery: Equatable, Sendable {
    public let generatedFrom: Date?
    public let generatedBefore: Date?
    public let origin: AdvisorReportOrigin?
    public let newsParticipation: AdvisorReportNewsParticipation
    public let text: String

    public init(
        generatedFrom: Date? = nil,
        generatedBefore: Date? = nil,
        origin: AdvisorReportOrigin? = nil,
        newsParticipation: AdvisorReportNewsParticipation = .any,
        text: String = ""
    ) throws {
        let normalizedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasValidRange: Bool
        if let generatedFrom, let generatedBefore {
            hasValidRange = generatedFrom < generatedBefore
        } else {
            hasValidRange = true
        }
        guard generatedFrom.map(BusinessDateValidator.isSupportedUTCInstant) ?? true,
              generatedBefore.map(BusinessDateValidator.isSupportedUTCInstant) ?? true,
              hasValidRange,
              normalizedText.utf8.count <= 512,
              !normalizedText.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              }) else {
            throw AdvisorReportHistoryError.invalidField("history.query")
        }
        self.generatedFrom = generatedFrom
        self.generatedBefore = generatedBefore
        self.origin = origin
        self.newsParticipation = newsParticipation
        self.text = normalizedText
    }

    static let all = try! AdvisorReportHistoryQuery()

    var isUnfiltered: Bool {
        generatedFrom == nil && generatedBefore == nil && origin == nil
            && newsParticipation == .any && text.isEmpty
    }

    func matches(_ summary: AdvisorReportHistorySummary) -> Bool {
        if let generatedFrom, summary.generatedAt < generatedFrom { return false }
        if let generatedBefore, summary.generatedAt >= generatedBefore { return false }
        if let origin, summary.origin != origin { return false }
        switch newsParticipation {
        case .any: break
        case .withNews where summary.newsItemCount == 0: return false
        case .financeOnly where summary.newsItemCount > 0: return false
        case .withNews, .financeOnly: break
        }
        return true
    }
}

enum AdvisorReportHistoryDateFilter {
    static func startOfBeijingDay(
        for selection: Date,
        displayedIn displayTimeZone: TimeZone
    ) throws -> Date {
        var displayCalendar = Calendar(identifier: .gregorian)
        displayCalendar.timeZone = displayTimeZone
        let components = displayCalendar.dateComponents([.year, .month, .day], from: selection)

        guard let beijingTimeZone = TimeZone(identifier: "Asia/Shanghai") else {
            throw AdvisorReportHistoryError.invalidField("history.query.timeZone")
        }
        var beijingCalendar = Calendar(identifier: .gregorian)
        beijingCalendar.timeZone = beijingTimeZone
        guard let result = beijingCalendar.date(from: components) else {
            throw AdvisorReportHistoryError.invalidField("history.query.date")
        }
        return result
    }

    static func dayAfterBeijingDay(
        for selection: Date,
        displayedIn displayTimeZone: TimeZone
    ) throws -> Date {
        let start = try startOfBeijingDay(for: selection, displayedIn: displayTimeZone)
        guard let beijingTimeZone = TimeZone(identifier: "Asia/Shanghai") else {
            throw AdvisorReportHistoryError.invalidField("history.query.timeZone")
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = beijingTimeZone
        guard let result = calendar.date(byAdding: .day, value: 1, to: start) else {
            throw AdvisorReportHistoryError.invalidField("history.query.date")
        }
        return result
    }
}

enum AdvisorReportHistoryError: Error, Equatable, Sendable {
    case invalidField(String)
    case capacityReached(maximumReports: Int)
    case notFound
    case corruptRecord
}

public struct AdvisorReportHistorySummary: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    let generatedAt: Date
    let origin: AdvisorReportOrigin
    let providerID: String
    let modelID: String
    let newsItemCount: Int
    let sourceLedgerRevision: Int
    let exactInputDigest: String
    let semanticInputDigest: String?
    let semanticInputChanged: Bool?

    init(
        id: String,
        generatedAt: Date,
        origin: AdvisorReportOrigin,
        providerID: String = OpenAIAdvisorConfiguration.providerID,
        modelID: String,
        newsItemCount: Int,
        sourceLedgerRevision: Int,
        exactInputDigest: String,
        semanticInputDigest: String?,
        semanticInputChanged: Bool? = nil
    ) throws {
        guard Self.isHistoryID(id),
              BusinessDateValidator.isSupportedUTCInstant(generatedAt),
              CloudAdvisorProviderID(rawValue: providerID) != nil,
              (1...256).contains(modelID.utf8.count),
              modelID == modelID.trimmingCharacters(in: .whitespacesAndNewlines),
              (0...20).contains(newsItemCount), sourceLedgerRevision >= 0,
              AdvisorReportValidation.isSHA256(exactInputDigest),
              semanticInputDigest == nil
                || AdvisorReportValidation.isSHA256(semanticInputDigest!) else {
            throw AdvisorReportHistoryError.invalidField("history.summary")
        }
        self.id = id
        self.generatedAt = generatedAt
        self.origin = origin
        self.providerID = providerID
        self.modelID = modelID
        self.newsItemCount = newsItemCount
        self.sourceLedgerRevision = sourceLedgerRevision
        self.exactInputDigest = exactInputDigest
        self.semanticInputDigest = semanticInputDigest
        self.semanticInputChanged = semanticInputChanged
    }

    static func historyID(_ uuid: UUID) -> String {
        "advisor-history:\(uuid.uuidString.lowercased())"
    }

    static func isHistoryID(_ value: String) -> Bool {
        let prefix = "advisor-history:"
        return value.hasPrefix(prefix)
            && UUID(uuidString: String(value.dropFirst(prefix.count))) != nil
            && value == value.lowercased()
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, generatedAt, origin, providerID, modelID, newsItemCount, sourceLedgerRevision
        case exactInputDigest, semanticInputDigest, semanticInputChanged
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder,
            keys: CodingKeys.allCases.map(\.rawValue),
            field: "history.summary"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: values.decode(String.self, forKey: .id),
            generatedAt: values.decode(Date.self, forKey: .generatedAt),
            origin: values.decode(AdvisorReportOrigin.self, forKey: .origin),
            providerID: values.decode(String.self, forKey: .providerID),
            modelID: values.decode(String.self, forKey: .modelID),
            newsItemCount: values.decode(Int.self, forKey: .newsItemCount),
            sourceLedgerRevision: values.decode(Int.self, forKey: .sourceLedgerRevision),
            exactInputDigest: values.decode(String.self, forKey: .exactInputDigest),
            semanticInputDigest: values.decodeIfPresent(
                String.self,
                forKey: .semanticInputDigest
            ),
            semanticInputChanged: values.decodeIfPresent(
                Bool.self,
                forKey: .semanticInputChanged
            )
        )
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(generatedAt, forKey: .generatedAt)
        try values.encode(origin, forKey: .origin)
        try values.encode(providerID, forKey: .providerID)
        try values.encode(modelID, forKey: .modelID)
        try values.encode(newsItemCount, forKey: .newsItemCount)
        try values.encode(sourceLedgerRevision, forKey: .sourceLedgerRevision)
        try values.encode(exactInputDigest, forKey: .exactInputDigest)
        try values.encodeIfPresent(semanticInputDigest, forKey: .semanticInputDigest)
        if semanticInputDigest == nil { try values.encodeNil(forKey: .semanticInputDigest) }
        try values.encodeIfPresent(semanticInputChanged, forKey: .semanticInputChanged)
        if semanticInputChanged == nil { try values.encodeNil(forKey: .semanticInputChanged) }
    }
}

public struct AdvisorReportHistoryRecord: Codable, Equatable, Sendable, Identifiable {
    static let currentSchemaVersion = 2

    let schemaVersion: Int
    public let id: String
    let origin: AdvisorReportOrigin
    let exactInputDigest: String
    let semanticInputDigest: String?
    let semanticInputChanged: Bool?
    let legacyReportID: String?
    let storedReport: StoredLatestAdvisorReport
    let presentation: AdvisorReportPresentation?
    let summary: AdvisorReportHistorySummary

    init(
        id: UUID,
        origin: AdvisorReportOrigin,
        report: AdvisorReport,
        input: AdvisorAnalysisInput,
        semanticInputChanged: Bool? = nil
    ) throws {
        guard report.audit.inputDigest == input.canonicalDigest else {
            throw AdvisorReportHistoryError.invalidField("history.exactInputDigest")
        }
        let historyID = AdvisorReportHistorySummary.historyID(id)
        let semanticInputDigest = try input.semanticDigest()
        let stored = try StoredLatestAdvisorReport(report: report)
        let presentation = AdvisorReportPresentation(report: report)
        let summary = try AdvisorReportHistorySummary(
            id: historyID,
            generatedAt: report.audit.generatedAt,
            origin: origin,
            providerID: report.audit.providerID,
            modelID: report.audit.responseModelID,
            newsItemCount: report.newsEvidence.count,
            sourceLedgerRevision: report.sourceLedgerRevision,
            exactInputDigest: input.canonicalDigest,
            semanticInputDigest: semanticInputDigest,
            semanticInputChanged: semanticInputChanged
        )
        self.schemaVersion = Self.currentSchemaVersion
        self.id = historyID
        self.origin = origin
        exactInputDigest = input.canonicalDigest
        self.semanticInputDigest = semanticInputDigest
        self.semanticInputChanged = semanticInputChanged
        legacyReportID = nil
        storedReport = stored
        self.presentation = presentation
        self.summary = summary
    }

    init(migrating storedReport: StoredLatestAdvisorReport) throws {
        let actualDigest = SHA256.hash(data: storedReport.reportData)
            .map { String(format: "%02x", $0) }.joined()
        guard actualDigest == storedReport.metadata.reportDigest,
              storedReport.audit.generatedAt == storedReport.metadata.generatedAt,
              storedReport.audit.inputDigest == storedReport.metadata.inputDigest else {
            throw AdvisorReportHistoryError.corruptRecord
        }
        let legacyID = try Self.legacyReportID(from: storedReport.reportData)
        let historyID = AdvisorReportHistorySummary.historyID(
            Self.deterministicMigrationUUID(reportDigest: actualDigest)
        )
        let archivedReport = try storedReport.restoreArchived()
        let newsCount = archivedReport.newsEvidence.count
        let summary = try AdvisorReportHistorySummary(
            id: historyID,
            generatedAt: storedReport.metadata.generatedAt,
            origin: .manual,
            providerID: storedReport.audit.providerID,
            modelID: storedReport.audit.responseModelID,
            newsItemCount: newsCount,
            sourceLedgerRevision: storedReport.metadata.sourceLedgerRevision,
            exactInputDigest: storedReport.metadata.inputDigest,
            semanticInputDigest: nil,
            semanticInputChanged: nil
        )
        schemaVersion = Self.currentSchemaVersion
        id = historyID
        origin = .manual
        exactInputDigest = storedReport.metadata.inputDigest
        semanticInputDigest = nil
        semanticInputChanged = nil
        legacyReportID = legacyID
        self.storedReport = storedReport
        presentation = AdvisorReportPresentation(report: archivedReport)
        self.summary = summary
    }

    private static func legacyReportID(from data: Data) throws -> String {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = object["id"] as? String,
              AdvisorReportValidation.isStableID(id) else {
            throw AdvisorReportHistoryError.corruptRecord
        }
        return id
    }

    private static func deterministicMigrationUUID(reportDigest: String) -> UUID {
        let bytes = stride(from: 0, to: 32, by: 2).compactMap { index -> UInt8? in
            let start = reportDigest.index(reportDigest.startIndex, offsetBy: index)
            let end = reportDigest.index(start, offsetBy: 2)
            return UInt8(reportDigest[start..<end], radix: 16)
        }
        precondition(bytes.count == 16)
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, id, origin, exactInputDigest, semanticInputDigest
        case semanticInputChanged
        case legacyReportID, storedReport, presentation, summary
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(schemaVersion, forKey: .schemaVersion)
        try values.encode(id, forKey: .id)
        try values.encode(origin, forKey: .origin)
        try values.encode(exactInputDigest, forKey: .exactInputDigest)
        try values.encode(semanticInputDigest, forKey: .semanticInputDigest)
        try values.encodeIfPresent(semanticInputChanged, forKey: .semanticInputChanged)
        if semanticInputChanged == nil { try values.encodeNil(forKey: .semanticInputChanged) }
        try values.encodeIfPresent(legacyReportID, forKey: .legacyReportID)
        if legacyReportID == nil { try values.encodeNil(forKey: .legacyReportID) }
        try values.encode(storedReport, forKey: .storedReport)
        try values.encodeIfPresent(presentation, forKey: .presentation)
        if presentation == nil { try values.encodeNil(forKey: .presentation) }
        try values.encode(summary, forKey: .summary)
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder,
            keys: CodingKeys.allCases.map(\.rawValue),
            field: "history.record"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        let id = try values.decode(String.self, forKey: .id)
        let origin = try values.decode(AdvisorReportOrigin.self, forKey: .origin)
        let exact = try values.decode(String.self, forKey: .exactInputDigest)
        let semantic = try values.decodeIfPresent(String.self, forKey: .semanticInputDigest)
        let semanticChanged = try values.decodeIfPresent(
            Bool.self,
            forKey: .semanticInputChanged
        )
        let legacy = try values.decodeIfPresent(String.self, forKey: .legacyReportID)
        let stored = try values.decode(StoredLatestAdvisorReport.self, forKey: .storedReport)
        let presentation = try values.decodeIfPresent(
            AdvisorReportPresentation.self,
            forKey: .presentation
        )
        let summary = try values.decode(AdvisorReportHistorySummary.self, forKey: .summary)
        guard schemaVersion == Self.currentSchemaVersion,
              AdvisorReportHistorySummary.isHistoryID(id),
              AdvisorReportValidation.isSHA256(exact),
              semantic == nil || AdvisorReportValidation.isSHA256(semantic!),
              legacy == nil || AdvisorReportValidation.isStableID(legacy!),
              summary.id == id, summary.origin == origin,
              summary.exactInputDigest == exact,
              summary.semanticInputDigest == semantic,
              summary.semanticInputChanged == semanticChanged,
              summary.generatedAt == stored.metadata.generatedAt,
              summary.sourceLedgerRevision == stored.metadata.sourceLedgerRevision,
              summary.providerID == stored.audit.providerID,
              summary.modelID == stored.audit.responseModelID,
              stored.metadata.inputDigest == exact else {
            throw AdvisorReportHistoryError.corruptRecord
        }
        self.schemaVersion = schemaVersion
        self.id = id
        self.origin = origin
        exactInputDigest = exact
        semanticInputDigest = semantic
        semanticInputChanged = semanticChanged
        legacyReportID = legacy
        storedReport = stored
        self.presentation = presentation
        self.summary = summary
    }
}

extension AdvisorReportHistoryRecord {
    var localRenderedSearchFields: [String] {
        var fields = [
            summary.providerID,
            CloudAdvisorProviderID(rawValue: summary.providerID)?.shortName ?? summary.providerID,
            summary.modelID,
            Self.beijingListDate(summary.generatedAt),
        ]
        switch summary.origin {
        case .manual:
            fields.append(contentsOf: ["manual", "Manual", "手动生成"])
        case .automatic:
            fields.append(contentsOf: ["automatic", "Automatic", "每日自动"])
        }
        guard let presentation else { return fields }
        fields.append(contentsOf: [
            presentation.conclusion.summary,
            presentation.accountEvidenceText,
            presentation.newsCoverageText,
            presentation.confidenceText,
            presentation.generatedAtText,
            presentation.ledgerRevisionText,
            presentation.modelText,
        ])
        fields.append(contentsOf: presentation.conclusion.evidence)
        fields.append(contentsOf: presentation.conclusion.newsCitations.flatMap {
            [$0.title, $0.sourceName, $0.attributionText, $0.publishedAtText]
        })
        for section in presentation.sections {
            fields.append(section.title)
            for item in section.items {
                fields.append(item.summary)
                fields.append(contentsOf: item.evidence)
                fields.append(contentsOf: item.newsCitations.flatMap {
                    [$0.title, $0.sourceName, $0.attributionText, $0.publishedAtText]
                })
            }
        }
        return fields
    }

    private static func beijingListDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

public struct AdvisorReportHistoryPage: Equatable, Sendable {
    public let reports: [AdvisorReportHistorySummary]
    public let nextOffset: Int?
    public let totalCount: Int
    public let snapshotGeneration: Int

    public init(
        reports: [AdvisorReportHistorySummary],
        nextOffset: Int?,
        totalCount: Int,
        snapshotGeneration: Int = 0
    ) {
        precondition(snapshotGeneration >= 0)
        self.reports = reports
        self.nextOffset = nextOffset
        self.totalCount = totalCount
        self.snapshotGeneration = snapshotGeneration
    }
}
