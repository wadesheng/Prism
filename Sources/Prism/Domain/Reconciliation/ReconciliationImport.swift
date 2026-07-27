import Foundation

public enum ReconciliationColumn: String, CaseIterable, Codable, Hashable, Sendable {
    case reconciliationDate
    case currency
    case balance
    case source

    public var isRequired: Bool {
        self != .source
    }
}

public enum ReconciliationColumnMappingError: Error, Equatable, Sendable {
    case missingRequiredColumn(ReconciliationColumn)
    case duplicateSourceColumn(Int)
    case invalidSourceColumn(Int)
}

public struct ReconciliationColumnMapping: Codable, Equatable, Hashable, Sendable {
    public static let maximumSourceColumnCount = 64

    public let assignments: [ReconciliationColumn: Int]

    public init(assignments: [ReconciliationColumn: Int]) throws {
        for column in ReconciliationColumn.allCases where column.isRequired {
            guard assignments[column] != nil else {
                throw ReconciliationColumnMappingError.missingRequiredColumn(column)
            }
        }
        var used: Set<Int> = []
        for index in assignments.values {
            guard (0..<Self.maximumSourceColumnCount).contains(index) else {
                throw ReconciliationColumnMappingError.invalidSourceColumn(index)
            }
            guard used.insert(index).inserted else {
                throw ReconciliationColumnMappingError.duplicateSourceColumn(index)
            }
        }
        self.assignments = assignments
    }

    private enum CodingKeys: String, CodingKey {
        case assignments
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            assignments: container.decode(
                [ReconciliationColumn: Int].self,
                forKey: .assignments
            )
        )
    }
}

public enum ReconciliationDateFormat: String, CaseIterable, Codable, Sendable {
    case yearMonthDayHyphen
    case yearMonthDaySlash
    case iso8601
}

public enum ReconciliationNumberFormat: String, CaseIterable, Codable, Sendable {
    case decimalPoint
    case decimalComma
}

public enum ReconciliationMappingTemplateError: Error, Equatable, Sendable {
    case invalidName
    case invalidSourceLabel
    case invalidVersion
    case invalidCreatedAt
    case duplicateVersionID(UUID)
    case invalidVersionSequence(templateID: UUID, expected: Int, actual: Int)
    case duplicateActiveName(String)
    case historyLimitExceeded
}

public struct ReconciliationMappingTemplateVersion:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public let id: UUID
    public let templateID: UUID
    public let version: Int
    public let name: String
    public let mapping: ReconciliationColumnMapping
    public let dateFormat: ReconciliationDateFormat
    public let numberFormat: ReconciliationNumberFormat
    public let sourceLabel: String?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        templateID: UUID = UUID(),
        version: Int,
        name: String,
        mapping: ReconciliationColumnMapping,
        dateFormat: ReconciliationDateFormat,
        numberFormat: ReconciliationNumberFormat,
        sourceLabel: String?,
        createdAt: Date
    ) throws {
        let name = normalizedLedgerName(name)
        guard !name.isEmpty,
              name.utf8.count <= 128,
              name.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw ReconciliationMappingTemplateError.invalidName
        }
        guard version > 0 else {
            throw ReconciliationMappingTemplateError.invalidVersion
        }
        let normalizedSource = sourceLabel.map(normalizedLedgerName)
        guard normalizedSource?.utf8.count ?? 0 <= 128,
              normalizedSource?.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw ReconciliationMappingTemplateError.invalidSourceLabel
        }
        let milliseconds = (createdAt.timeIntervalSince1970 * 1_000).rounded(.towardZero)
        guard milliseconds.isFinite,
              let canonicalMilliseconds = Int64(exactly: milliseconds) else {
            throw ReconciliationMappingTemplateError.invalidCreatedAt
        }
        self.id = id
        self.templateID = templateID
        self.version = version
        self.name = name
        self.mapping = mapping
        self.dateFormat = dateFormat
        self.numberFormat = numberFormat
        self.sourceLabel = normalizedSource.flatMap { $0.isEmpty ? nil : $0 }
        self.createdAt = Date(
            timeIntervalSince1970: Double(canonicalMilliseconds) / 1_000
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, templateID, version, name, mapping, dateFormat, numberFormat
        case sourceLabel, createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            templateID: container.decode(UUID.self, forKey: .templateID),
            version: container.decode(Int.self, forKey: .version),
            name: container.decode(String.self, forKey: .name),
            mapping: container.decode(ReconciliationColumnMapping.self, forKey: .mapping),
            dateFormat: container.decode(ReconciliationDateFormat.self, forKey: .dateFormat),
            numberFormat: container.decode(
                ReconciliationNumberFormat.self,
                forKey: .numberFormat
            ),
            sourceLabel: container.decodeIfPresent(String.self, forKey: .sourceLabel),
            createdAt: container.decode(Date.self, forKey: .createdAt)
        )
    }
}

public struct ReconciliationMappingTemplateHistory:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public static let maximumVersionCount = 1_000
    public static let empty = try! ReconciliationMappingTemplateHistory()

    public let versions: [ReconciliationMappingTemplateVersion]

    public init(versions: [ReconciliationMappingTemplateVersion] = []) throws {
        guard versions.count <= Self.maximumVersionCount else {
            throw ReconciliationMappingTemplateError.historyLimitExceeded
        }
        let ordered = versions.sorted {
            if $0.templateID != $1.templateID {
                return $0.templateID.uuidString < $1.templateID.uuidString
            }
            return $0.version < $1.version
        }
        var versionIDs: Set<UUID> = []
        var nextVersionByTemplateID: [UUID: Int] = [:]
        for version in ordered {
            guard versionIDs.insert(version.id).inserted else {
                throw ReconciliationMappingTemplateError.duplicateVersionID(version.id)
            }
            let expected = nextVersionByTemplateID[version.templateID, default: 1]
            guard version.version == expected else {
                throw ReconciliationMappingTemplateError.invalidVersionSequence(
                    templateID: version.templateID,
                    expected: expected,
                    actual: version.version
                )
            }
            nextVersionByTemplateID[version.templateID] = expected + 1
        }
        var activeNames: Set<String> = []
        for latest in Self.latestVersions(in: ordered) {
            let key = ledgerNameComparisonKey(latest.name)
            guard activeNames.insert(key).inserted else {
                throw ReconciliationMappingTemplateError.duplicateActiveName(latest.name)
            }
        }
        self.versions = ordered
    }

    public var latestVersions: [ReconciliationMappingTemplateVersion] {
        Self.latestVersions(in: versions).sorted {
            let comparison = $0.name.localizedCaseInsensitiveCompare($1.name)
            if comparison != .orderedSame {
                return comparison == .orderedAscending
            }
            return $0.templateID.uuidString < $1.templateID.uuidString
        }
    }

    public func latestVersion(
        for templateID: UUID
    ) -> ReconciliationMappingTemplateVersion? {
        versions.last { $0.templateID == templateID }
    }

    private static func latestVersions(
        in versions: [ReconciliationMappingTemplateVersion]
    ) -> [ReconciliationMappingTemplateVersion] {
        Dictionary(grouping: versions, by: \.templateID).values.compactMap(\.last)
    }

    private enum CodingKeys: String, CodingKey {
        case versions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let versions = try prismDecodeBoundedArray(
            ReconciliationMappingTemplateVersion.self,
            from: container,
            forKey: .versions,
            maximumCount: Self.maximumVersionCount,
            description: "Reconciliation mapping template history exceeds its limit."
        )
        try self.init(versions: versions)
    }
}

public enum ReconciliationImportAuditError: Error, Equatable, Sendable {
    case invalidFileFingerprint
    case invalidSnapshotFingerprint
    case invalidSourceText
}

public struct ReconciliationImportAudit: Codable, Equatable, Hashable, Sendable {
    public let fileFingerprint: String
    public let normalizedSnapshotFingerprint: String
    public let mappingTemplateVersionID: UUID?
    public let sourceLabel: String?
    public let sourceValue: String?

    public init(
        fileFingerprint: String,
        normalizedSnapshotFingerprint: String,
        mappingTemplateVersionID: UUID?,
        sourceLabel: String?,
        sourceValue: String?
    ) throws {
        guard reconciliationIsSHA256(fileFingerprint) else {
            throw ReconciliationImportAuditError.invalidFileFingerprint
        }
        guard reconciliationIsSHA256(normalizedSnapshotFingerprint) else {
            throw ReconciliationImportAuditError.invalidSnapshotFingerprint
        }
        let sourceLabel = sourceLabel.map(normalizedLedgerName)
        let sourceValue = sourceValue.map(normalizedLedgerName)
        for value in [sourceLabel, sourceValue].compactMap({ $0 }) {
            guard value.utf8.count <= 128,
                  value.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw ReconciliationImportAuditError.invalidSourceText
            }
        }
        self.fileFingerprint = fileFingerprint
        self.normalizedSnapshotFingerprint = normalizedSnapshotFingerprint
        self.mappingTemplateVersionID = mappingTemplateVersionID
        self.sourceLabel = sourceLabel.flatMap { $0.isEmpty ? nil : $0 }
        self.sourceValue = sourceValue.flatMap { $0.isEmpty ? nil : $0 }
    }

    private enum CodingKeys: String, CodingKey {
        case fileFingerprint, normalizedSnapshotFingerprint
        case mappingTemplateVersionID, sourceLabel, sourceValue
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            fileFingerprint: container.decode(String.self, forKey: .fileFingerprint),
            normalizedSnapshotFingerprint: container.decode(
                String.self,
                forKey: .normalizedSnapshotFingerprint
            ),
            mappingTemplateVersionID: container.decodeIfPresent(
                UUID.self,
                forKey: .mappingTemplateVersionID
            ),
            sourceLabel: container.decodeIfPresent(String.self, forKey: .sourceLabel),
            sourceValue: container.decodeIfPresent(String.self, forKey: .sourceValue)
        )
    }
}

func reconciliationIsSHA256(_ value: String) -> Bool {
    value.range(
        of: #"^[0-9a-f]{64}$"#,
        options: .regularExpression
    ) != nil
}

public enum CashReconciliationCSVError: Error, Equatable, Sendable {
    case invalidFileFingerprint
    case invalidTargetAccount
    case invalidSourceLabel
    case emptyFile
    case parseFailure(CSVParseError)
    case mappedColumnOutOfRange(ReconciliationColumn, Int)
    case fieldCount(expected: Int, actual: Int)
    case missingValue(ReconciliationColumn)
    case invalidDate(String)
    case invalidCurrency(String)
    case invalidBalance(String)
    case negativeBalance
    case invalidSourceValue
}

public struct CashReconciliationCSVValidRow: Equatable, Identifiable, Sendable {
    public let sourceRow: Int
    public let input: ManualCashReconciliationInput
    public let sourceValue: String?
    public let normalizedSnapshotFingerprint: String
    public let duplicateDisposition: DuplicateDisposition
    public var id: Int { sourceRow }
}

public struct CashReconciliationCSVInvalidRow: Equatable, Identifiable, Sendable {
    public let sourceRow: Int
    public let retainedMappedFields: [String: String]
    public let errors: [CashReconciliationCSVError]
    public var id: Int { sourceRow }
}

public struct CashReconciliationCSVPreview: Equatable, Sendable {
    public let validRows: [CashReconciliationCSVValidRow]
    public let invalidRows: [CashReconciliationCSVInvalidRow]
    public let globalErrors: [CashReconciliationCSVError]
    public let fileFingerprint: String?
    public let isPreviouslyImportedFile: Bool
    public let mapping: ReconciliationColumnMapping?
    public let dateFormat: ReconciliationDateFormat?
    public let numberFormat: ReconciliationNumberFormat?
    public let sourceLabel: String?

    public init(
        validRows: [CashReconciliationCSVValidRow] = [],
        invalidRows: [CashReconciliationCSVInvalidRow] = [],
        globalErrors: [CashReconciliationCSVError] = [],
        fileFingerprint: String? = nil,
        isPreviouslyImportedFile: Bool = false,
        mapping: ReconciliationColumnMapping? = nil,
        dateFormat: ReconciliationDateFormat? = nil,
        numberFormat: ReconciliationNumberFormat? = nil,
        sourceLabel: String? = nil
    ) {
        self.validRows = validRows
        self.invalidRows = invalidRows
        self.globalErrors = globalErrors
        self.fileFingerprint = fileFingerprint
        self.isPreviouslyImportedFile = isPreviouslyImportedFile
        self.mapping = mapping
        self.dateFormat = dateFormat
        self.numberFormat = numberFormat
        self.sourceLabel = sourceLabel
    }
}
