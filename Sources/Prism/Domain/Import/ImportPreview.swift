import Foundation

public enum ImportValidationError: Error, Equatable, Sendable {
    case emptyFile
    case invalidSourceID
    case invalidSourceDisplayName
    case parseFailure(CSVParseError)
    case missingRequiredHeaders([String])
    case duplicateHeader(String)
    case fieldCount(expected: Int, actual: Int)
    case missingValue(field: String)
    case invalidValue(field: String, value: String)
    case negativeValue(field: String)
    case duplicateFingerprint(String)
    case unknownAccountName(String)
    case ambiguousAccountName(String)
    case mappedColumnOutOfRange(column: AssetImportColumn, index: Int)
}

public enum AssetImportColumn: String, CaseIterable, Codable, Hashable, Sendable {
    case name, category, market, currency, liquidity
    case currentValue, valuationDate, costBasis, quantity, externalId, accountName

    public var isRequired: Bool {
        switch self {
        case .name, .category, .market, .currency, .liquidity,
             .currentValue, .valuationDate:
            true
        case .costBasis, .quantity, .externalId, .accountName:
            false
        }
    }
}

public enum AssetImportMappingError: Error, Equatable, Sendable {
    case missingRequiredColumn(AssetImportColumn)
    case duplicateSourceColumn(Int)
    case invalidSourceColumn(Int)
}

public struct AssetImportMapping: Codable, Equatable, Hashable, Sendable {
    public static let currentVersion = 1
    public static let maximumSourceColumnCount = 64
    public static let standard = AssetImportMapping(uncheckedAssignments: Dictionary(
        uniqueKeysWithValues: AssetImportColumn.allCases
            .filter { $0 != .accountName }
            .enumerated()
            .map { ($1, $0) }
    ))

    public let assignments: [AssetImportColumn: Int]

    public init(assignments: [AssetImportColumn: Int]) throws {
        for column in AssetImportColumn.allCases where column.isRequired {
            guard assignments[column] != nil else {
                throw AssetImportMappingError.missingRequiredColumn(column)
            }
        }
        var used = Set<Int>()
        for index in assignments.values {
            guard (0..<Self.maximumSourceColumnCount).contains(index) else {
                throw AssetImportMappingError.invalidSourceColumn(index)
            }
            guard used.insert(index).inserted else {
                throw AssetImportMappingError.duplicateSourceColumn(index)
            }
        }
        self.assignments = assignments
    }

    private init(uncheckedAssignments: [AssetImportColumn: Int]) {
        assignments = uncheckedAssignments
    }

    private enum CodingKeys: String, CodingKey { case assignments }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            assignments: container.decode([AssetImportColumn: Int].self, forKey: .assignments)
        )
    }
}

public enum AssetImportProposalError: Error, Equatable, Sendable {
    case previewHasGlobalErrors
    case sourceMismatch
    case noAcceptedRows
    case tooManyAcceptedRows(maximum: Int, actual: Int)
    case unselectedSourceRow(Int)
    case duplicateActiveFileFingerprint(String)
}

public struct AssetImportProposal: Equatable, Sendable {
    public let batch: ImportBatch

    public init(batch: ImportBatch) {
        self.batch = batch
    }
}

public struct ImportSource: Equatable, Sendable {
    public let id: String
    public let displayName: String

    public init(id: String, displayName: String) {
        self.id = id
        self.displayName = displayName
    }
}

public enum DuplicateDisposition: Equatable, Sendable {
    case unique
    case possibleDuplicate
}

public enum ImportWarning: Equatable, Sendable {
    case unknownHeader(String)
}

public struct ValidImportRow: Equatable, Identifiable, Sendable {
    public let sourceRow: Int
    public let asset: Asset
    public let valuation: Valuation
    public let identityFingerprint: String?
    public let candidateFingerprint: String
    public let duplicateDisposition: DuplicateDisposition
    public var id: Int { sourceRow }

    public init(
        sourceRow: Int,
        asset: Asset,
        valuation: Valuation,
        identityFingerprint: String?,
        candidateFingerprint: String,
        duplicateDisposition: DuplicateDisposition
    ) {
        self.sourceRow = sourceRow
        self.asset = asset
        self.valuation = valuation
        self.identityFingerprint = identityFingerprint
        self.candidateFingerprint = candidateFingerprint
        self.duplicateDisposition = duplicateDisposition
    }
}

public struct InvalidImportRow: Equatable, Identifiable, Sendable {
    public let sourceRow: Int
    public let rawFields: [String]
    public let errors: [ImportValidationError]
    public var id: Int { sourceRow }

    public init(sourceRow: Int, rawFields: [String], errors: [ImportValidationError]) {
        self.sourceRow = sourceRow
        self.rawFields = rawFields
        self.errors = errors
    }
}

public struct ImportPreview: Equatable, Sendable {
    public let validRows: [ValidImportRow]
    public let invalidRows: [InvalidImportRow]
    public let globalErrors: [ImportValidationError]
    public let warnings: [ImportWarning]
    public let confirmedDuplicateFingerprints: [String]
    public let candidateDuplicateFingerprints: [String]
    public let mapping: AssetImportMapping
    public let sourceID: String?
    public let sourceDisplayName: String?

    public init(
        validRows: [ValidImportRow] = [],
        invalidRows: [InvalidImportRow] = [],
        globalErrors: [ImportValidationError] = [],
        warnings: [ImportWarning] = [],
        confirmedDuplicateFingerprints: [String] = [],
        candidateDuplicateFingerprints: [String] = [],
        mapping: AssetImportMapping = .standard,
        sourceID: String? = nil,
        sourceDisplayName: String? = nil
    ) {
        self.validRows = validRows
        self.invalidRows = invalidRows
        self.globalErrors = globalErrors
        self.warnings = warnings
        self.confirmedDuplicateFingerprints = confirmedDuplicateFingerprints
        self.candidateDuplicateFingerprints = candidateDuplicateFingerprints
        self.mapping = mapping
        self.sourceID = sourceID
        self.sourceDisplayName = sourceDisplayName
    }
}
