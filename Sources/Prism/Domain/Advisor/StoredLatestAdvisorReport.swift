import CryptoKit
import Foundation

public enum AdvisorReportStaleField: String, Codable, Equatable, Sendable {
    case sourceLedgerRevision
    case formulaVersion
    case generatedAt
    case inputDigest
    case rendererVersion
    case audit
}

public enum StoredLatestAdvisorReportError: Error, Equatable, Sendable {
    case invalidField(String)
    case unsupportedSchema(Int)
    case reportTooLarge(maximumBytes: Int)
    case stale(AdvisorReportStaleField)
    case corruptReport
}

public struct AdvisorReportMetadata: Codable, Equatable, Sendable {
    public let sourceLedgerRevision: Int
    public let formulaVersion: String
    public let generatedAt: Date
    public let inputDigest: String
    public let rendererVersion: Int
    public let reportDigest: String

    init(report: AdvisorReport, reportData: Data) throws {
        try self.init(
            sourceLedgerRevision: report.sourceLedgerRevision,
            formulaVersion: report.catalog.formulaVersion,
            generatedAt: report.audit.generatedAt,
            inputDigest: report.audit.inputDigest,
            rendererVersion: report.rendererVersion,
            reportDigest: Self.digest(reportData)
        )
    }

    private init(
        sourceLedgerRevision: Int,
        formulaVersion: String,
        generatedAt: Date,
        inputDigest: String,
        rendererVersion: Int,
        reportDigest: String
    ) throws {
        guard sourceLedgerRevision >= 0 else {
            throw StoredLatestAdvisorReportError.invalidField("metadata.sourceLedgerRevision")
        }
        guard formulaVersion == formulaVersion.trimmingCharacters(in: .whitespacesAndNewlines),
              (1...128).contains(formulaVersion.utf8.count),
              formulaVersion.rangeOfCharacter(from: .controlCharacters) == nil,
              formulaVersion.rangeOfCharacter(from: .newlines) == nil else {
            throw StoredLatestAdvisorReportError.invalidField("metadata.formulaVersion")
        }
        guard BusinessDateValidator.isSupportedUTCInstant(generatedAt) else {
            throw StoredLatestAdvisorReportError.invalidField("metadata.generatedAt")
        }
        guard AdvisorReportValidation.isSHA256(inputDigest) else {
            throw StoredLatestAdvisorReportError.invalidField("metadata.inputDigest")
        }
        guard AdvisorTemplateRenderer.supportedVersions.contains(rendererVersion) else {
            throw StoredLatestAdvisorReportError.invalidField("metadata.rendererVersion")
        }
        guard AdvisorReportValidation.isSHA256(reportDigest) else {
            throw StoredLatestAdvisorReportError.invalidField("metadata.reportDigest")
        }
        self.sourceLedgerRevision = sourceLedgerRevision
        self.formulaVersion = formulaVersion
        self.generatedAt = generatedAt
        self.inputDigest = inputDigest
        self.rendererVersion = rendererVersion
        self.reportDigest = reportDigest
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case sourceLedgerRevision, formulaVersion, generatedAt, inputDigest, rendererVersion
        case reportDigest
    }

    public init(from decoder: Decoder) throws {
        try StoredAdvisorValidation.requireExactKeys(
            decoder,
            CodingKeys.allCases.map(\.rawValue),
            field: "metadata"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            sourceLedgerRevision: values.decode(Int.self, forKey: .sourceLedgerRevision),
            formulaVersion: values.decode(String.self, forKey: .formulaVersion),
            generatedAt: values.decode(Date.self, forKey: .generatedAt),
            inputDigest: values.decode(String.self, forKey: .inputDigest),
            rendererVersion: values.decode(Int.self, forKey: .rendererVersion),
            reportDigest: values.decode(String.self, forKey: .reportDigest)
        )
    }

    fileprivate static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

public struct StoredLatestAdvisorReport: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let maximumReportBytes = 128 * 1_024

    public let schemaVersion: Int
    public let metadata: AdvisorReportMetadata
    public let audit: AdvisorAuditMetadata
    public let reportData: Data

    public init(report: AdvisorReport) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let encoded = try encoder.encode(report)
        guard encoded.count <= Self.maximumReportBytes else {
            throw StoredLatestAdvisorReportError.reportTooLarge(
                maximumBytes: Self.maximumReportBytes
            )
        }
        schemaVersion = Self.currentSchemaVersion
        metadata = try AdvisorReportMetadata(report: report, reportData: encoded)
        audit = report.audit
        reportData = encoded
    }

    public func restore(against input: AdvisorAnalysisInput) throws -> AdvisorReport {
        do {
            guard AdvisorReportMetadata.digest(reportData) == metadata.reportDigest else {
                throw StoredLatestAdvisorReportError.corruptReport
            }
            try AdvisorReport.validatePersistenceIntegrity(
                from: reportData,
                sourceLedgerRevision: metadata.sourceLedgerRevision,
                formulaVersion: metadata.formulaVersion,
                generatedAt: metadata.generatedAt,
                inputDigest: metadata.inputDigest,
                rendererVersion: metadata.rendererVersion,
                audit: audit
            )
        } catch {
            throw StoredLatestAdvisorReportError.corruptReport
        }
        guard input.sourceLedgerRevision == metadata.sourceLedgerRevision else {
            throw StoredLatestAdvisorReportError.stale(.sourceLedgerRevision)
        }
        guard input.formulaVersion == metadata.formulaVersion else {
            throw StoredLatestAdvisorReportError.stale(.formulaVersion)
        }
        guard input.generatedAt == metadata.generatedAt else {
            throw StoredLatestAdvisorReportError.stale(.generatedAt)
        }
        let hasNewsInput: Bool
        let validationInput: AdvisorAnalysisInput
        do {
            hasNewsInput = try AdvisorReport.hasPersistedNewsInput(reportData)
            let coverage = try AdvisorReport.persistedNewsCoverage(reportData)
            if !hasNewsInput, input.canonicalDigest == metadata.inputDigest {
                validationInput = input
            } else {
                validationInput = try coverage.map {
                    try input.applyingNewsCoverage($0)
                } ?? input
            }
        } catch {
            throw StoredLatestAdvisorReportError.corruptReport
        }
        if !hasNewsInput, validationInput.canonicalDigest != metadata.inputDigest {
            throw StoredLatestAdvisorReportError.stale(.inputDigest)
        }
        guard audit.generatedAt == metadata.generatedAt,
              audit.inputDigest == metadata.inputDigest else {
            throw StoredLatestAdvisorReportError.corruptReport
        }
        let report: AdvisorReport
        do {
            report = if hasNewsInput {
                try AdvisorReport.decodeSnapshotBacked(
                    from: reportData,
                    against: validationInput,
                    audit: audit
                )
            } else {
                try AdvisorReport.decode(
                    from: reportData,
                    against: validationInput,
                    audit: audit
                )
            }
        } catch {
            throw StoredLatestAdvisorReportError.corruptReport
        }
        guard report.rendererVersion == metadata.rendererVersion else {
            throw StoredLatestAdvisorReportError.corruptReport
        }
        guard report.sourceLedgerRevision == metadata.sourceLedgerRevision,
              report.catalog.formulaVersion == metadata.formulaVersion,
              report.audit == audit else {
            throw StoredLatestAdvisorReportError.corruptReport
        }
        return report
    }

    func restoreArchived() throws -> AdvisorReport {
        do {
            guard AdvisorReportMetadata.digest(reportData) == metadata.reportDigest else {
                throw StoredLatestAdvisorReportError.corruptReport
            }
            try AdvisorReport.validatePersistenceIntegrity(
                from: reportData,
                sourceLedgerRevision: metadata.sourceLedgerRevision,
                formulaVersion: metadata.formulaVersion,
                generatedAt: metadata.generatedAt,
                inputDigest: metadata.inputDigest,
                rendererVersion: metadata.rendererVersion,
                audit: audit
            )
            return try AdvisorReport.decodeArchived(from: reportData, audit: audit)
        } catch {
            throw StoredLatestAdvisorReportError.corruptReport
        }
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, metadata, audit, reportData
    }

    public init(from decoder: Decoder) throws {
        try StoredAdvisorValidation.requireExactKeys(
            decoder,
            CodingKeys.allCases.map(\.rawValue),
            field: "storedLatestAdvisorReport"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let version = try values.decode(Int.self, forKey: .schemaVersion)
        guard version == Self.currentSchemaVersion else {
            throw StoredLatestAdvisorReportError.unsupportedSchema(version)
        }
        let data = try values.decode(Data.self, forKey: .reportData)
        guard data.count <= Self.maximumReportBytes else {
            throw StoredLatestAdvisorReportError.reportTooLarge(
                maximumBytes: Self.maximumReportBytes
            )
        }
        schemaVersion = version
        metadata = try values.decode(AdvisorReportMetadata.self, forKey: .metadata)
        audit = try values.decode(AdvisorAuditMetadata.self, forKey: .audit)
        reportData = data
    }
}

private enum StoredAdvisorValidation {
    static func requireExactKeys(
        _ decoder: Decoder,
        _ expectedKeys: [String],
        field: String
    ) throws {
        let values = try decoder.container(keyedBy: StoredAdvisorDynamicCodingKey.self)
        guard Set(values.allKeys.map(\.stringValue)) == Set(expectedKeys) else {
            throw StoredLatestAdvisorReportError.invalidField("\(field).codingKeys")
        }
    }
}

private struct StoredAdvisorDynamicCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
        intValue = nil
    }

    init?(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }
}
