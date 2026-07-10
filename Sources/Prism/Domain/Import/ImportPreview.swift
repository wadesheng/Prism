import Foundation

public enum ImportValidationError: Error, Equatable, Sendable {
    case emptyFile
    case invalidSourceName
    case parseFailure(CSVParseError)
    case missingRequiredHeaders([String])
    case duplicateHeader(String)
    case fieldCount(expected: Int, actual: Int)
    case missingValue(field: String)
    case invalidValue(field: String, value: String)
    case negativeValue(field: String)
    case duplicateFingerprint(String)
}

public enum ImportWarning: Equatable, Sendable {
    case unknownHeader(String)
}

public struct ValidImportRow: Equatable, Sendable {
    public let sourceRow: Int
    public let asset: Asset
    public let valuation: Valuation
    public let fingerprint: String

    public init(sourceRow: Int, asset: Asset, valuation: Valuation, fingerprint: String) {
        self.sourceRow = sourceRow
        self.asset = asset
        self.valuation = valuation
        self.fingerprint = fingerprint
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
    public let duplicateFingerprints: [String]

    public init(
        validRows: [ValidImportRow] = [],
        invalidRows: [InvalidImportRow] = [],
        globalErrors: [ImportValidationError] = [],
        warnings: [ImportWarning] = [],
        duplicateFingerprints: [String] = []
    ) {
        self.validRows = validRows
        self.invalidRows = invalidRows
        self.globalErrors = globalErrors
        self.warnings = warnings
        self.duplicateFingerprints = duplicateFingerprints
    }
}
