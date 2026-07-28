import Foundation

public enum AdvisorReportKeyProviderError: Error, Equatable, Sendable {
    case missing
    case malformed
    case migrationConflict
    case unsafeStorage
    case storage(Int32)
    case cryptographyUnavailable
}

public protocol AdvisorReportKeyProvider: Sendable {
    func key() throws -> Data
}

public struct FixedAdvisorReportKeyProvider: AdvisorReportKeyProvider {
    private let value: Data

    public init(key: Data) { value = key }

    public func key() throws -> Data {
        guard value.count == 32 else { throw AdvisorReportKeyProviderError.malformed }
        return value
    }
}

public struct LocalDatabaseAdvisorReportKeyProvider: AdvisorReportKeyProvider {
    static let legacyRelativePath = "DevelopmentKeys/advisor-report.key"

    private let provider: LocalDatabaseKeyMaterialProvider

    public init(
        databaseURL: URL,
        legacyFileURL: URL? = nil,
        createIfMissing: Bool = true
    ) {
        provider = LocalDatabaseKeyMaterialProvider(
            databaseURL: databaseURL,
            name: "advisor-report",
            legacyFileURL: legacyFileURL,
            createIfMissing: createIfMissing
        )
    }

    init(
        databaseURL: URL,
        legacyFileURL: URL? = nil,
        createIfMissing: Bool = true,
        randomBytes: @escaping @Sendable () -> Data
    ) {
        provider = LocalDatabaseKeyMaterialProvider(
            databaseURL: databaseURL,
            name: "advisor-report",
            legacyFileURL: legacyFileURL,
            createIfMissing: createIfMissing,
            randomBytes: randomBytes
        )
    }

    public func key() throws -> Data {
        do {
            return try provider.key()
        } catch let error as LocalDatabaseKeyMaterialError {
            switch error {
            case .missing: throw AdvisorReportKeyProviderError.missing
            case .malformed: throw AdvisorReportKeyProviderError.malformed
            case .migrationConflict: throw AdvisorReportKeyProviderError.migrationConflict
            case .unsafeStorage: throw AdvisorReportKeyProviderError.unsafeStorage
            case .storage(let code): throw AdvisorReportKeyProviderError.storage(code)
            case .cryptographyUnavailable:
                throw AdvisorReportKeyProviderError.cryptographyUnavailable
            }
        }
    }
}
