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

public struct ValidImportRow: Equatable, Sendable {
    public let sourceRow: Int
    public let asset: Asset
    public let valuation: Valuation
    public let identityFingerprint: String?
    public let candidateFingerprint: String
    public let duplicateDisposition: DuplicateDisposition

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

public struct InvalidImportRow: Equatable, Sendable {
    public let sourceRow: Int
    public let rawFields: [String]
    public let errors: [ImportValidationError]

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

    public init(
        validRows: [ValidImportRow] = [],
        invalidRows: [InvalidImportRow] = [],
        globalErrors: [ImportValidationError] = [],
        warnings: [ImportWarning] = [],
        confirmedDuplicateFingerprints: [String] = [],
        candidateDuplicateFingerprints: [String] = []
    ) {
        self.validRows = validRows
        self.invalidRows = invalidRows
        self.globalErrors = globalErrors
        self.warnings = warnings
        self.confirmedDuplicateFingerprints = confirmedDuplicateFingerprints
        self.candidateDuplicateFingerprints = candidateDuplicateFingerprints
    }
}
