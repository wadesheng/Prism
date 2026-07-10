import Foundation
import Observation
import OSLog

enum AppBootstrapFailure: String, Equatable, Sendable {
    case keychainLocked
    case accessDenied
    case keyMissingOrMalformed
    case databaseCorrupt
    case decryptionFailed
    case incompatibleSchema
    case storageUnavailable

    var isRetryable: Bool {
        self == .keychainLocked || self == .storageUnavailable
    }

    var message: String {
        switch self {
        case .keychainLocked:
            return "请解锁 Mac 后重试。"
        case .accessDenied:
            return "Prism 无法访问钥匙串。请检查系统权限后联系支持。"
        case .keyMissingOrMalformed:
            return "账本密钥缺失或无效。请恢复备份或联系支持。"
        case .databaseCorrupt, .decryptionFailed:
            return "加密账本无法验证。请恢复备份或联系支持。"
        case .incompatibleSchema:
            return "此账本需要更新版本的 Prism。请先升级应用。"
        case .storageUnavailable:
            return "本地存储暂时不可用。请检查磁盘空间与权限后重试。"
        }
    }
}

enum AppBootstrap {
    @MainActor
    static func makeStore(
        fileManager: FileManager = .default,
        keyProvider: (any LedgerKeyProvider)? = nil
    ) async throws -> AppStore {
        let now = Date()
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: now
        )
        guard let applicationSupportURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        let ledgerURL = databaseURL(applicationSupportURL: applicationSupportURL)
        let resolvedKeyProvider = keyProvider ?? KeychainLedgerKeyProvider(
            createIfMissing: !fileManager.fileExists(atPath: ledgerURL.path)
        )
        let repository = try await EncryptedSQLiteLedgerRepository.open(
            databaseURL: ledgerURL,
            keyProvider: resolvedKeyProvider,
            initialSnapshot: snapshot
        )
        return AppStore(repository: repository)
    }

    static func databaseURL(applicationSupportURL: URL) -> URL {
        applicationSupportURL
            .appending(path: "Prism", directoryHint: .isDirectory)
            .appending(path: "prism.sqlite3")
    }

    static func classify(_ error: Error) -> AppBootstrapFailure {
        if let keyError = error as? LedgerKeyProviderError {
            switch keyError {
            case .keychainLocked: return .keychainLocked
            case .accessDenied: return .accessDenied
            case .missing, .malformed: return .keyMissingOrMalformed
            case .osStatus, .randomGenerationFailed: return .storageUnavailable
            }
        }
        if let repositoryError = error as? EncryptedSQLiteLedgerRepositoryError {
            switch repositoryError {
            case .unsupportedSchema: return .incompatibleSchema
            case .decryptionFailed: return .decryptionFailed
            case .corruptState: return .databaseCorrupt
            case .database, .stateTooLarge, .transactionRecoveryFailed,
                 .connectionUnavailable, .encryptionFailed:
                return .storageUnavailable
            }
        }
        return .storageUnavailable
    }
}

@MainActor
@Observable
final class SharedAppContext {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Prism",
        category: "Bootstrap"
    )

    private(set) var store: AppStore?
    private(set) var failure: AppBootstrapFailure?
    private(set) var isLoading = false
    @ObservationIgnored private let makeStore: @MainActor () async throws -> AppStore

    init(
        makeStore: @escaping @MainActor () async throws -> AppStore = {
            try await AppBootstrap.makeStore()
        }
    ) {
        self.makeStore = makeStore
    }

    func retry() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            store = try await makeStore()
            failure = nil
        } catch {
            store = nil
            failure = AppBootstrap.classify(error)
            Self.logger.error("Bootstrap failed: \(self.failure?.rawValue ?? "unknown", privacy: .public)")
        }
    }
}
