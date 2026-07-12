import Foundation

public enum AdvisorReportKeyProviderError: Error, Equatable, Sendable {
    case missing
    case malformed
    case keychainLocked
    case accessDenied
    case unsafeStorage
    case storage(Int32)
    case osStatus(Int32)
    case randomGenerationFailed(Int32)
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

public struct KeychainAdvisorReportKeyProvider: AdvisorReportKeyProvider {
    public static let defaultService = "com.wadesheng.Prism.advisor-report-key"
    public static let defaultAccount = "primary"

    private let provider: KeychainLedgerKeyProvider

    public init(
        service: String = Self.defaultService,
        account: String = Self.defaultAccount,
        createIfMissing: Bool = true
    ) {
        provider = KeychainLedgerKeyProvider(
            service: service,
            account: account,
            createIfMissing: createIfMissing
        )
    }

    init(
        service: String = Self.defaultService,
        account: String = Self.defaultAccount,
        client: any LedgerKeychainClient,
        randomBytes: @escaping @Sendable (Int) throws -> Data,
        createIfMissing: Bool = true
    ) {
        provider = KeychainLedgerKeyProvider(
            service: service,
            account: account,
            client: client,
            randomBytes: randomBytes,
            createIfMissing: createIfMissing
        )
    }

    public func key() throws -> Data {
        do {
            return try provider.key()
        } catch let error as LedgerKeyProviderError {
            switch error {
            case .missing: throw AdvisorReportKeyProviderError.missing
            case .malformed: throw AdvisorReportKeyProviderError.malformed
            case .keychainLocked: throw AdvisorReportKeyProviderError.keychainLocked
            case .accessDenied: throw AdvisorReportKeyProviderError.accessDenied
            case .osStatus(let status): throw AdvisorReportKeyProviderError.osStatus(status)
            case .randomGenerationFailed(let status):
                throw AdvisorReportKeyProviderError.randomGenerationFailed(status)
            }
        }
    }
}

public struct DevelopmentAdvisorReportKeyProvider: AdvisorReportKeyProvider {
    public static let relativePath = "DevelopmentKeys/advisor-report.key"
    private let provider: DevelopmentFileKeyProvider

    public init(storageRoot: URL, createIfMissing: Bool = true) {
        provider = DevelopmentFileKeyProvider(
            fileURL: storageRoot.appending(path: Self.relativePath),
            createIfMissing: createIfMissing
        )
    }

    init(
        storageRoot: URL,
        createIfMissing: Bool = true,
        randomBytes: @escaping @Sendable (Int) throws -> Data
    ) {
        provider = DevelopmentFileKeyProvider(
            fileURL: storageRoot.appending(path: Self.relativePath),
            createIfMissing: createIfMissing,
            randomBytes: randomBytes
        )
    }

    public func key() throws -> Data {
        do {
            return try provider.key()
        } catch let error as DevelopmentFileKeyProviderError {
            switch error {
            case .missing: throw AdvisorReportKeyProviderError.missing
            case .malformed: throw AdvisorReportKeyProviderError.malformed
            case .insecurePermissions, .unsafeFile:
                throw AdvisorReportKeyProviderError.unsafeStorage
            case .storage(let code): throw AdvisorReportKeyProviderError.storage(code)
            case .randomGenerationFailed(let status):
                throw AdvisorReportKeyProviderError.randomGenerationFailed(status)
            }
        }
    }
}
