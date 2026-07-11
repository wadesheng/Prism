import Foundation
import Observation
import OSLog
import SQLite3

enum AppBootstrapFailure: String, Equatable, Sendable {
    case keychainLocked
    case accessDenied
    case keyMissingOrMalformed
    case databaseCorrupt
    case decryptionFailed
    case incompatibleSchema
    case storageUnavailable
    case storageFull
    case dataTooLarge
    case encryptionUnavailable

    var isRetryable: Bool {
        self == .keychainLocked || self == .storageUnavailable || self == .storageFull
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
        case .storageFull:
            return "磁盘空间不足。请释放空间后重试。"
        case .dataTooLarge:
            return "账本数据超过安全大小限制。请联系支持。"
        case .encryptionUnavailable:
            return "系统加密服务不可用。请重启 Mac；若问题持续请联系支持。"
        }
    }
}

enum AppBootstrap {
    struct MarketDataRuntime: Sendable {
        let cacheRepository: any MarketCacheRepository

        func makeRefreshService(
            quoteProvider: (any QuoteProvider)? = nil,
            fxProvider: (any FXRateProvider)? = nil
        ) -> MarketRefreshService {
            MarketRefreshService(
                quoteProvider: quoteProvider,
                fxProvider: fxProvider,
                cacheRepository: cacheRepository
            )
        }
    }

    struct IntelligenceRuntime: Sendable {
        let repository: any IntelligenceRepository

        func makeRefreshService(
            sources: [NewsSourceDescriptor],
            httpClient: any HTTPClient = URLSessionHTTPClient(),
            ollamaConfiguration: OllamaConfiguration? = nil,
            retentionPolicy: IntelligenceRetentionPolicy = .standard
        ) -> HoldingsIntelligenceService {
            let narrativeProvider = ollamaConfiguration.map {
                OllamaBriefProvider(
                    httpClient: httpClient,
                    configuration: $0
                ) as any BriefNarrativeProviding
            }
            return HoldingsIntelligenceService(
                repository: repository,
                provider: RSSAtomNewsProvider(
                    httpClient: httpClient,
                    userAgent: AppBootstrap.intelligenceUserAgent
                ),
                narrativeProvider: narrativeProvider,
                retentionPolicy: retentionPolicy,
                configuredSources: sources
            )
        }
    }

    static var intelligenceUserAgent: String {
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "development"
        return "Prism/\(version) (+https://github.com/wadesheng/Prism)"
    }

    @MainActor
    static func makeStore(
        fileManager: FileManager = .default,
        keyProvider: (any LedgerKeyProvider)? = nil
    ) async throws -> AppStore {
        guard let applicationSupportURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try await makeStore(
            applicationSupportURL: applicationSupportURL,
            keyProvider: keyProvider,
            fileManager: fileManager
        )
    }

    @MainActor
    static func makeStore(
        applicationSupportURL: URL,
        keyProvider: (any LedgerKeyProvider)? = nil,
        fileManager: FileManager = .default
    ) async throws -> AppStore {
        let now = Date()
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: now
        )
        let ledgerURL = databaseURL(applicationSupportURL: applicationSupportURL)
        let resolvedKeyProvider = keyProvider ?? KeychainLedgerKeyProvider(
            createIfMissing: !fileManager.fileExists(atPath: ledgerURL.path)
        )
        let repository = try await Task.detached(priority: .userInitiated) {
            try await EncryptedSQLiteLedgerRepository.open(
                databaseURL: ledgerURL,
                keyProvider: resolvedKeyProvider,
                initialSnapshot: snapshot
            )
        }.value
        return AppStore(repository: repository)
    }

    static func databaseURL(applicationSupportURL: URL) -> URL {
        applicationSupportURL
            .appending(path: "Prism", directoryHint: .isDirectory)
            .appending(path: "prism.sqlite3")
    }

    static func marketCacheURL(applicationSupportURL: URL) -> URL {
        applicationSupportURL
            .appending(path: "Prism", directoryHint: .isDirectory)
            .appending(path: "market-cache.enc")
    }

    static func intelligenceCacheURL(applicationSupportURL: URL) -> URL {
        applicationSupportURL
            .appending(path: "Prism", directoryHint: .isDirectory)
            .appending(path: "intelligence-cache.enc")
    }

    static func makeMarketDataRuntime(
        fileManager: FileManager = .default,
        keyProvider: (any MarketCacheKeyProvider)? = nil
    ) async throws -> MarketDataRuntime {
        guard let applicationSupportURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try await makeMarketDataRuntime(
            applicationSupportURL: applicationSupportURL,
            keyProvider: keyProvider
        )
    }

    static func makeIntelligenceRuntime(
        fileManager: FileManager = .default,
        keyProvider: (any IntelligenceCacheKeyProvider)? = nil
    ) async throws -> IntelligenceRuntime {
        guard let applicationSupportURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try await makeIntelligenceRuntime(
            applicationSupportURL: applicationSupportURL,
            keyProvider: keyProvider
        )
    }

    static func makeIntelligenceRuntime(
        applicationSupportURL: URL,
        keyProvider: (any IntelligenceCacheKeyProvider)? = nil
    ) async throws -> IntelligenceRuntime {
        let cacheURL = intelligenceCacheURL(applicationSupportURL: applicationSupportURL)
        let resolvedKeyProvider = keyProvider ?? KeychainIntelligenceCacheKeyProvider(
            createIfMissing: !FileManager.default.fileExists(atPath: cacheURL.path)
        )
        let repository = try await EncryptedIntelligenceRepository.open(
            fileURL: cacheURL,
            keyProvider: resolvedKeyProvider
        )
        return IntelligenceRuntime(repository: repository)
    }

    static func makeMarketDataRuntime(
        applicationSupportURL: URL,
        keyProvider: (any MarketCacheKeyProvider)? = nil
    ) async throws -> MarketDataRuntime {
        let cacheURL = marketCacheURL(applicationSupportURL: applicationSupportURL)
        let resolvedKeyProvider = keyProvider ?? KeychainMarketCacheKeyProvider(
            createIfMissing: !FileManager.default.fileExists(atPath: cacheURL.path)
        )
        let repository = try await EncryptedMarketCacheRepository.open(
            fileURL: cacheURL,
            keyProvider: resolvedKeyProvider
        )
        return MarketDataRuntime(cacheRepository: repository)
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
            case .database(_, let code):
                return classifySQLiteCode(code)
            case .stateTooLarge:
                return .dataTooLarge
            case .encryptionFailed:
                return .encryptionUnavailable
            case .transactionRecoveryFailed(let original, _):
                return classifyTransactionFailure(original)
            case .connectionUnavailable:
                return .storageUnavailable
            case .storage:
                return .storageUnavailable
            }
        }
        return .storageUnavailable
    }

    private static func classifySQLiteCode(_ code: Int32) -> AppBootstrapFailure {
        let ioErrorShortRead: Int32 = SQLITE_IOERR | (2 << 8)
        let ioErrorData: Int32 = SQLITE_IOERR | (32 << 8)
        let ioErrorCorruptFileSystem: Int32 = SQLITE_IOERR | (33 << 8)
        if code == ioErrorShortRead || code == ioErrorData || code == ioErrorCorruptFileSystem {
            return .databaseCorrupt
        }
        if code == SQLITE_TOOBIG {
            return .dataTooLarge
        }
        switch code & 0xff {
        case SQLITE_BUSY, SQLITE_LOCKED, SQLITE_IOERR, SQLITE_CANTOPEN:
            return .storageUnavailable
        case SQLITE_FULL:
            return .storageFull
        case SQLITE_CORRUPT, SQLITE_NOTADB, SQLITE_SCHEMA:
            return .databaseCorrupt
        default:
            return .databaseCorrupt
        }
    }

    private static func classifyTransactionFailure(
        _ failure: EncryptedSQLiteTransactionOriginalFailure
    ) -> AppBootstrapFailure {
        switch failure {
        case .database(let code): return classifySQLiteCode(code)
        case .stateTooLarge: return .dataTooLarge
        case .encryptionFailed: return .encryptionUnavailable
        case .corruptState, .other: return .databaseCorrupt
        }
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
    private(set) var marketDataController: MarketDataController?
    private(set) var marketDataFailureMessage: String?
    private(set) var isPreparingMarketData = false
    private(set) var intelligenceController: HoldingsIntelligenceController?
    private(set) var intelligenceFailureMessage: String?
    private(set) var isPreparingIntelligence = false
    private(set) var failure: AppBootstrapFailure?
    private(set) var isLoading = false
    @ObservationIgnored private let makeStore: @MainActor () async throws -> AppStore
    @ObservationIgnored private let makeMarketDataRuntime: @Sendable () async throws
        -> AppBootstrap.MarketDataRuntime
    @ObservationIgnored private let makeIntelligenceRuntime: @Sendable () async throws
        -> AppBootstrap.IntelligenceRuntime
    @ObservationIgnored private var marketDataRuntime: AppBootstrap.MarketDataRuntime?
    @ObservationIgnored private var marketDataPreparationGeneration: UInt64 = 0
    @ObservationIgnored private var intelligenceRuntime: AppBootstrap.IntelligenceRuntime?
    @ObservationIgnored private var intelligencePreparationGeneration: UInt64 = 0

    init(
        makeStore: @escaping @MainActor () async throws -> AppStore = {
            try await AppBootstrap.makeStore()
        },
        makeMarketDataRuntime: @escaping @Sendable () async throws
            -> AppBootstrap.MarketDataRuntime = {
                try await AppBootstrap.makeMarketDataRuntime()
        },
        makeIntelligenceRuntime: @escaping @Sendable () async throws
            -> AppBootstrap.IntelligenceRuntime = {
                try await AppBootstrap.makeIntelligenceRuntime()
        }
    ) {
        self.makeStore = makeStore
        self.makeMarketDataRuntime = makeMarketDataRuntime
        self.makeIntelligenceRuntime = makeIntelligenceRuntime
    }

    func retry() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let resolvedStore = try await makeStore()
            if store !== resolvedStore {
                marketDataPreparationGeneration &+= 1
                intelligencePreparationGeneration &+= 1
                isPreparingMarketData = false
                isPreparingIntelligence = false
                await marketDataController?.stopScheduling()
                await intelligenceController?.stopScheduling()
                marketDataController = nil
                intelligenceController = nil
                marketDataRuntime = nil
                intelligenceRuntime = nil
            }
            store = resolvedStore
            failure = nil
        } catch {
            store = nil
            failure = AppBootstrap.classify(error)
            Self.logger.error("Bootstrap failed: \(self.failure?.rawValue ?? "unknown", privacy: .public)")
        }
    }

    func prepareMarketData(
        providerPreferences: MarketDataProviderPreferences,
        keyStore: any ProviderAPIKeyManaging = KeychainProviderAPIKeyStore(),
        httpClient: any HTTPClient = URLSessionHTTPClient()
    ) async {
        guard let store else { return }
        marketDataPreparationGeneration &+= 1
        let generation = marketDataPreparationGeneration
        isPreparingMarketData = true
        defer {
            if generation == marketDataPreparationGeneration {
                isPreparingMarketData = false
            }
        }
        do {
            let runtime: AppBootstrap.MarketDataRuntime
            if let marketDataRuntime {
                runtime = marketDataRuntime
            } else {
                runtime = try await makeMarketDataRuntime()
                guard generation == marketDataPreparationGeneration,
                      self.store === store else { return }
                marketDataRuntime = runtime
            }
            guard generation == marketDataPreparationGeneration,
                  self.store === store else { return }
            let fxProvider = try ECBReferenceFXProvider(httpClient: httpClient)
            let quoteProvider: (any QuoteProvider)?
            let quoteAccess: MarketQuoteAccess
            if let entitlement = providerPreferences.entitlement {
                quoteProvider = try TwelveDataQuoteProvider(
                    httpClient: httpClient,
                    keyStore: keyStore,
                    entitlement: entitlement
                )
                quoteAccess = .configured
            } else {
                quoteProvider = nil
                quoteAccess = .unlicensed
            }
            let service = runtime.makeRefreshService(
                quoteProvider: quoteProvider,
                fxProvider: fxProvider
            )
            if let marketDataController {
                let applied = await marketDataController.replaceService(
                    service,
                    quoteAccess: quoteAccess,
                    if: {
                        generation == self.marketDataPreparationGeneration
                            && self.store === store
                    }
                )
                guard applied else { return }
            } else {
                guard generation == marketDataPreparationGeneration,
                      self.store === store else { return }
                marketDataController = MarketDataController(
                    store: store,
                    service: service,
                    quoteAccess: quoteAccess
                )
            }
            marketDataFailureMessage = nil
        } catch {
            if generation == marketDataPreparationGeneration {
                marketDataFailureMessage = "行情缓存或 Provider 初始化失败；本地账本仍可正常使用。"
            }
        }
    }

    func prepareIntelligence(
        sources: [NewsSourceDescriptor] = OfficialNewsSources.all,
        ollamaConfiguration: OllamaConfiguration? = nil,
        retentionPolicy: IntelligenceRetentionPolicy = .standard,
        httpClient: any HTTPClient = URLSessionHTTPClient()
    ) async {
        guard let store else { return }
        intelligencePreparationGeneration &+= 1
        let generation = intelligencePreparationGeneration
        isPreparingIntelligence = true
        defer {
            if generation == intelligencePreparationGeneration {
                isPreparingIntelligence = false
            }
        }
        do {
            let runtime: AppBootstrap.IntelligenceRuntime
            if let intelligenceRuntime {
                runtime = intelligenceRuntime
            } else {
                runtime = try await makeIntelligenceRuntime()
                guard generation == intelligencePreparationGeneration,
                      self.store === store else { return }
                intelligenceRuntime = runtime
            }
            guard generation == intelligencePreparationGeneration,
                  self.store === store else { return }
            let factory: @Sendable ([NewsSourceDescriptor])
                -> any HoldingsIntelligenceRefreshing = { configuredSources in
                    runtime.makeRefreshService(
                        sources: configuredSources,
                        httpClient: httpClient,
                        ollamaConfiguration: ollamaConfiguration,
                        retentionPolicy: retentionPolicy
                    )
            }
            let service = factory(sources)
            if let intelligenceController {
                await intelligenceController.stopScheduling()
            }
            guard generation == intelligencePreparationGeneration,
                  self.store === store else { return }
            intelligenceController = HoldingsIntelligenceController(
                store: store,
                service: service,
                serviceFactory: factory
            )
            intelligenceFailureMessage = nil
        } catch {
            if generation == intelligencePreparationGeneration {
                intelligenceFailureMessage = "持仓情报初始化失败；本地账本仍可正常使用。"
            }
        }
    }

    func clearIntelligenceCache() async -> Bool {
        intelligencePreparationGeneration &+= 1
        await intelligenceController?.stopScheduling()
        intelligenceController = nil
        guard let intelligenceRuntime else {
            intelligenceFailureMessage = "资讯缓存尚未初始化。"
            return false
        }
        do {
            try await intelligenceRuntime.repository.clear()
            intelligenceFailureMessage = nil
            return true
        } catch {
            intelligenceFailureMessage = "无法清除资讯缓存；财务账本未受影响。"
            return false
        }
    }
}
