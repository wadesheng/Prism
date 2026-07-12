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
    static var storageDirectoryDisplayName: String {
        "Application Support/\(storageDirectoryName)"
    }

    static var keyProtectionDisplayName: String {
#if PRISM_DISTRIBUTION_DATA_PROTECTION_KEYCHAIN
        "账本与缓存密钥保存在 macOS Data Protection Keychain。"
#else
        "此开发构建使用隔离的 owner-only 本地密钥文件，不读取正式发行数据。"
#endif
    }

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

    struct LocalDiagnosticsRuntime: Sendable {
        let manager: any LocalDiagnosticsManaging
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
        let resolvedKeyProvider = keyProvider ?? defaultLedgerKeyProvider(
            applicationSupportURL: applicationSupportURL,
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
        storageRootURL(applicationSupportURL: applicationSupportURL)
            .appending(path: "prism.sqlite3")
    }

    static func marketCacheURL(applicationSupportURL: URL) -> URL {
        storageRootURL(applicationSupportURL: applicationSupportURL)
            .appending(path: "market-cache.enc")
    }

    static func intelligenceCacheURL(applicationSupportURL: URL) -> URL {
        storageRootURL(applicationSupportURL: applicationSupportURL)
            .appending(path: "intelligence-cache.enc")
    }

    static func localDiagnosticsURL(applicationSupportURL: URL) -> URL {
        storageRootURL(applicationSupportURL: applicationSupportURL)
            .appending(path: "diagnostics.enc")
    }

    private static func storageRootURL(applicationSupportURL: URL) -> URL {
        applicationSupportURL.appending(
            path: storageDirectoryName,
            directoryHint: .isDirectory
        )
    }

    static var storageDirectoryName: String {
#if PRISM_DISTRIBUTION_DATA_PROTECTION_KEYCHAIN
        "Prism"
#else
        "Prism Development"
#endif
    }

    private static func developmentKeyURL(
        applicationSupportURL: URL,
        name: String
    ) -> URL {
        storageRootURL(applicationSupportURL: applicationSupportURL)
            .appending(path: "DevelopmentKeys", directoryHint: .isDirectory)
            .appending(path: name)
    }

    private static func defaultLedgerKeyProvider(
        applicationSupportURL: URL,
        createIfMissing: Bool
    ) -> any LedgerKeyProvider {
#if PRISM_DISTRIBUTION_DATA_PROTECTION_KEYCHAIN
        KeychainLedgerKeyProvider(createIfMissing: createIfMissing)
#else
        DevelopmentFileKeyProvider(
            fileURL: developmentKeyURL(
                applicationSupportURL: applicationSupportURL,
                name: "ledger.key"
            ),
            createIfMissing: createIfMissing
        )
#endif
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

    static func makeLocalDiagnosticsRuntime(
        fileManager: FileManager = .default
    ) async throws -> LocalDiagnosticsRuntime {
        guard let applicationSupportURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try await makeLocalDiagnosticsRuntime(
            applicationSupportURL: applicationSupportURL
        )
    }

    static func recoverLocalDiagnosticsRuntime(
        fileManager: FileManager = .default
    ) async throws -> LocalDiagnosticsRuntime {
        guard let applicationSupportURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        let diagnosticsURL = localDiagnosticsURL(applicationSupportURL: applicationSupportURL)
        let manager = defaultLocalDiagnosticsKeyManager(
            applicationSupportURL: applicationSupportURL,
            createIfMissing: false
        )
        try await EncryptedLocalDiagnosticsRepository.discardUnrecoverableStorage(
            fileURL: diagnosticsURL,
            deleteKey: { try manager.deleteKey() }
        )
        return try await makeLocalDiagnosticsRuntime(
            applicationSupportURL: applicationSupportURL
        )
    }

    static func makeLocalDiagnosticsRuntime(
        applicationSupportURL: URL,
        keyManager: (any LocalDiagnosticsKeyManaging)? = nil,
        replacementKeyManager: (@Sendable () -> any LocalDiagnosticsKeyManaging)? = nil,
        appVersion: String? = nil
    ) async throws -> LocalDiagnosticsRuntime {
        let diagnosticsURL = localDiagnosticsURL(
            applicationSupportURL: applicationSupportURL
        )
        let initialKeyManager = keyManager ?? defaultLocalDiagnosticsKeyManager(
            applicationSupportURL: applicationSupportURL,
            createIfMissing: !FileManager.default.fileExists(
                atPath: diagnosticsURL.path
            )
        )
        let replacementFactory: @Sendable () -> any LocalDiagnosticsKeyManaging
        if let replacementKeyManager {
            replacementFactory = replacementKeyManager
        } else if keyManager != nil {
            replacementFactory = { initialKeyManager }
        } else {
            replacementFactory = {
                defaultLocalDiagnosticsKeyManager(
                    applicationSupportURL: applicationSupportURL,
                    createIfMissing: true
                )
            }
        }
        let repository = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: diagnosticsURL,
            keyManager: initialKeyManager
        )
        let resolvedVersion = boundedAppVersion(
            appVersion ?? Bundle.main.object(
                forInfoDictionaryKey: "CFBundleShortVersionString"
            ) as? String ?? "development"
        )
        let manager = LocalDiagnosticsRecorder(
            repository: repository,
            keyManager: initialKeyManager,
            reopenRepository: {
                try await EncryptedLocalDiagnosticsRepository.open(
                    fileURL: diagnosticsURL,
                    keyManager: replacementFactory()
                )
            },
            appVersion: resolvedVersion
        )
        return LocalDiagnosticsRuntime(manager: manager)
    }

    static func makeIntelligenceRuntime(
        applicationSupportURL: URL,
        keyProvider: (any IntelligenceCacheKeyProvider)? = nil
    ) async throws -> IntelligenceRuntime {
        let cacheURL = intelligenceCacheURL(applicationSupportURL: applicationSupportURL)
        let resolvedKeyProvider = keyProvider ?? defaultIntelligenceKeyProvider(
            applicationSupportURL: applicationSupportURL,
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
        let resolvedKeyProvider = keyProvider ?? defaultMarketKeyProvider(
            applicationSupportURL: applicationSupportURL,
            createIfMissing: !FileManager.default.fileExists(atPath: cacheURL.path)
        )
        let repository = try await EncryptedMarketCacheRepository.open(
            fileURL: cacheURL,
            keyProvider: resolvedKeyProvider
        )
        return MarketDataRuntime(cacheRepository: repository)
    }

    private static func defaultMarketKeyProvider(
        applicationSupportURL: URL,
        createIfMissing: Bool
    ) -> any MarketCacheKeyProvider {
#if PRISM_DISTRIBUTION_DATA_PROTECTION_KEYCHAIN
        KeychainMarketCacheKeyProvider(createIfMissing: createIfMissing)
#else
        DevelopmentFileKeyProvider(
            fileURL: developmentKeyURL(
                applicationSupportURL: applicationSupportURL,
                name: "market-cache.key"
            ),
            createIfMissing: createIfMissing
        )
#endif
    }

    private static func defaultIntelligenceKeyProvider(
        applicationSupportURL: URL,
        createIfMissing: Bool
    ) -> any IntelligenceCacheKeyProvider {
#if PRISM_DISTRIBUTION_DATA_PROTECTION_KEYCHAIN
        KeychainIntelligenceCacheKeyProvider(createIfMissing: createIfMissing)
#else
        DevelopmentFileKeyProvider(
            fileURL: developmentKeyURL(
                applicationSupportURL: applicationSupportURL,
                name: "intelligence-cache.key"
            ),
            createIfMissing: createIfMissing
        )
#endif
    }

    private static func defaultLocalDiagnosticsKeyManager(
        applicationSupportURL: URL,
        createIfMissing: Bool
    ) -> any LocalDiagnosticsKeyManaging {
#if PRISM_DISTRIBUTION_DATA_PROTECTION_KEYCHAIN
        KeychainLocalDiagnosticsKeyManager(createIfMissing: createIfMissing)
#else
        DevelopmentLocalDiagnosticsKeyManager(
            fileURL: developmentKeyURL(
                applicationSupportURL: applicationSupportURL,
                name: "diagnostics.key"
            ),
            createIfMissing: createIfMissing
        )
#endif
    }

    private static func boundedAppVersion(_ value: String) -> String {
        let normalized = value.precomposedStringWithCanonicalMapping
        guard normalized == value,
              !value.isEmpty,
              Data(value.utf8).count <= LocalDiagnosticRecord.maximumAppVersionBytes,
              value.trimmingCharacters(in: .whitespacesAndNewlines) == value else {
            return "development"
        }
        return value
    }

    static func classify(_ error: Error) -> AppBootstrapFailure {
        if let keyError = error as? DevelopmentFileKeyProviderError {
            switch keyError {
            case .missing, .malformed: return .keyMissingOrMalformed
            case .insecurePermissions, .unsafeFile: return .accessDenied
            case .storage: return .storageUnavailable
            case .randomGenerationFailed: return .encryptionUnavailable
            }
        }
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
    private static let diagnosticsLogger = UnifiedLocalDiagnosticsLogger()

    private(set) var store: AppStore?
    private(set) var marketDataController: MarketDataController?
    private(set) var marketDataFailureMessage: String?
    private(set) var isPreparingMarketData = false
    private(set) var intelligenceController: HoldingsIntelligenceController?
    private(set) var intelligenceFailureMessage: String?
    private(set) var isPreparingIntelligence = false
    private(set) var localDiagnosticsController: LocalDiagnosticsController?
    private(set) var localDiagnosticsFailureMessage: String?
    private(set) var isPreparingLocalDiagnostics = false
    private(set) var failure: AppBootstrapFailure?
    private(set) var isLoading = false
    private(set) var localDataDeletionState: LocalDataDeletionState = .idle
    @ObservationIgnored private let makeStore: @MainActor () async throws -> AppStore
    @ObservationIgnored private let makeMarketDataRuntime: @Sendable () async throws
        -> AppBootstrap.MarketDataRuntime
    @ObservationIgnored private let makeIntelligenceRuntime: @Sendable () async throws
        -> AppBootstrap.IntelligenceRuntime
    @ObservationIgnored private let makeLocalDiagnosticsRuntime: @Sendable () async throws
        -> AppBootstrap.LocalDiagnosticsRuntime
    @ObservationIgnored private let recoverLocalDiagnosticsRuntime: @Sendable () async throws
        -> AppBootstrap.LocalDiagnosticsRuntime
    @ObservationIgnored private var marketDataRuntime: AppBootstrap.MarketDataRuntime?
    @ObservationIgnored private var marketDataPreparationGeneration: UInt64 = 0
    @ObservationIgnored private var intelligenceRuntime: AppBootstrap.IntelligenceRuntime?
    @ObservationIgnored private var localDiagnosticsRuntime: AppBootstrap.LocalDiagnosticsRuntime?
    @ObservationIgnored private var intelligencePreparationGeneration: UInt64 = 0
    @ObservationIgnored private var hasRecordedAppLaunch = false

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
        },
        makeLocalDiagnosticsRuntime: @escaping @Sendable () async throws
            -> AppBootstrap.LocalDiagnosticsRuntime = {
                try await AppBootstrap.makeLocalDiagnosticsRuntime()
        },
        recoverLocalDiagnosticsRuntime: @escaping @Sendable () async throws
            -> AppBootstrap.LocalDiagnosticsRuntime = {
                try await AppBootstrap.recoverLocalDiagnosticsRuntime()
        }
    ) {
        self.makeStore = makeStore
        self.makeMarketDataRuntime = makeMarketDataRuntime
        self.makeIntelligenceRuntime = makeIntelligenceRuntime
        self.makeLocalDiagnosticsRuntime = makeLocalDiagnosticsRuntime
        self.recoverLocalDiagnosticsRuntime = recoverLocalDiagnosticsRuntime
    }

    func retry() async {
        guard localDataDeletionState == .idle else { return }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        if localDiagnosticsController == nil {
            await prepareLocalDiagnostics()
        }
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
            await recordDiagnostic(
                event: .ledgerOpened,
                result: .succeeded,
                failure: nil
            )
        } catch {
            store = nil
            failure = AppBootstrap.classify(error)
            await recordDiagnostic(
                event: .ledgerOpened,
                result: .failed,
                failure: Self.localDiagnosticFailure(for: self.failure)
            )
            Self.logger.error("Bootstrap failed: \(self.failure?.rawValue ?? "unknown", privacy: .public)")
        }
    }

    func deleteAllLocalData(using service: CompleteLocalDataDeletionService) async -> Bool {
        guard localDataDeletionState != .deleting else { return false }
        localDataDeletionState = .deleting
        await Self.diagnosticsLogger.logLifecycle(
            event: .allLocalDataDeletionStarted,
            result: .succeeded,
            failure: nil
        )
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
        localDiagnosticsController = nil
        localDiagnosticsRuntime = nil
        store = nil
        failure = nil
        await Task.yield()
        do {
            try await service.deleteAll()
            localDataDeletionState = .completed
            await Self.diagnosticsLogger.logLifecycle(
                event: .allLocalDataDeletionFinished,
                result: .succeeded,
                failure: nil
            )
            return true
        } catch LocalDataDeletionError.incomplete(let components) {
            localDataDeletionState = .failed(components)
            await Self.diagnosticsLogger.logLifecycle(
                event: .allLocalDataDeletionFinished,
                result: .failed,
                failure: .storageUnavailable
            )
            return false
        } catch {
            localDataDeletionState = .failed(Set(LocalDataDeletionComponent.allCases))
            await Self.diagnosticsLogger.logLifecycle(
                event: .allLocalDataDeletionFinished,
                result: .failed,
                failure: .unknown
            )
            return false
        }
    }

    func prepareLocalDiagnostics() async {
        guard localDiagnosticsController == nil else {
            await localDiagnosticsController?.load()
            await recordAppLaunchIfNeeded()
            return
        }
        guard !isPreparingLocalDiagnostics else { return }
        isPreparingLocalDiagnostics = true
        defer { isPreparingLocalDiagnostics = false }
        do {
            let runtime = try await makeLocalDiagnosticsRuntime()
            let controller = LocalDiagnosticsController(manager: runtime.manager)
            localDiagnosticsRuntime = runtime
            localDiagnosticsController = controller
            localDiagnosticsFailureMessage = nil
            await controller.load()
            await recordAppLaunchIfNeeded()
        } catch {
            localDiagnosticsRuntime = nil
            localDiagnosticsController = nil
            localDiagnosticsFailureMessage =
                "本地诊断初始化失败；财务账本仍可正常使用。"
        }
    }

    func discardUnavailableLocalDiagnostics() async -> Bool {
        guard localDiagnosticsController == nil,
              !isPreparingLocalDiagnostics else { return false }
        isPreparingLocalDiagnostics = true
        defer { isPreparingLocalDiagnostics = false }
        do {
            let runtime = try await recoverLocalDiagnosticsRuntime()
            let controller = LocalDiagnosticsController(manager: runtime.manager)
            localDiagnosticsRuntime = runtime
            localDiagnosticsController = controller
            localDiagnosticsFailureMessage = nil
            await controller.load()
            await recordAppLaunchIfNeeded()
            return true
        } catch {
            localDiagnosticsFailureMessage =
                "无法清除并重建本地诊断；财务账本仍可正常使用。"
            return false
        }
    }

    func recordDiagnostic(
        event: LocalDiagnosticEventCode,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) async {
        localDiagnosticsController?.enqueueRecord(
            event: event,
            result: result,
            failure: failure
        )
    }

    func performAuditedOperation(
        event: LocalDiagnosticEventCode,
        failure: LocalDiagnosticFailure = .unknown,
        operation: @MainActor () async -> Bool
    ) async -> Bool {
        if let localDiagnosticsController {
            return await localDiagnosticsController.performAndRecord(
                event,
                failure: failure,
                operation: operation
            )
        }
        return await operation()
    }

    private func recordAppLaunchIfNeeded() async {
        guard !hasRecordedAppLaunch,
              localDiagnosticsController != nil else { return }
        hasRecordedAppLaunch = true
        await recordDiagnostic(
            event: .appLaunched,
            result: .succeeded,
            failure: nil
        )
    }

    private static func localDiagnosticFailure(
        for failure: AppBootstrapFailure?
    ) -> LocalDiagnosticFailure {
        switch failure {
        case .keychainLocked: .keychainLocked
        case .accessDenied: .accessDenied
        case .keyMissingOrMalformed: .keyMissingOrMalformed
        case .databaseCorrupt, .decryptionFailed: .dataCorrupt
        case .incompatibleSchema: .incompatibleFormat
        case .storageFull: .storageFull
        case .storageUnavailable: .storageUnavailable
        case .dataTooLarge: .dataCorrupt
        case .encryptionUnavailable: .diagnosticWriteFailed
        case nil: .unknown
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
                    quoteAccess: quoteAccess,
                    diagnosticsRecorder: diagnosticsRecordingHandler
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
                serviceFactory: factory,
                diagnosticsRecorder: diagnosticsRecordingHandler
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

    private var diagnosticsRecordingHandler: LocalDiagnosticsRecordingHandler? {
        guard let controller = localDiagnosticsController else { return nil }
        return { [weak controller] event, result, failure in
            controller?.enqueueRecord(
                event: event,
                result: result,
                failure: failure
            )
        }
    }
}

enum LocalDataDeletionState: Equatable, Sendable {
    case idle
    case deleting
    case failed(Set<LocalDataDeletionComponent>)
    case completed
}
