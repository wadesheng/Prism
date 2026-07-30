import Foundation
import Observation
import OSLog
import SQLite3

enum AppBootstrapFailure: String, Equatable, Sendable {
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
        self == .storageUnavailable || self == .storageFull
    }

    var message: String {
        switch self {
        case .accessDenied:
            return "Prism 无法安全访问本地数据库。请检查文件权限后联系支持。"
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
        "凭据与存储密钥保存在 owner-only 本地 SQLite 数据库，不使用 macOS 钥匙串。"
    }

    struct MarketDataRuntime: Sendable {
        let cacheRepository: any MarketCacheRepository

        func makeRefreshService(
            quoteProvider: (any QuoteProvider)? = nil,
            directoryProvider:
                (any SecurityDirectoryProvider)? = nil,
            fxProvider: (any FXRateProvider)? = nil
        ) -> MarketRefreshService {
            MarketRefreshService(
                quoteProvider: quoteProvider,
                directoryProvider:
                    directoryProvider,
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
            retentionPolicy: IntelligenceRetentionPolicy = .standard
        ) -> HoldingsIntelligenceService {
            return HoldingsIntelligenceService(
                repository: repository,
                provider: RSSAtomNewsProvider(
                    httpClient: httpClient,
                    userAgent: AppBootstrap.intelligenceUserAgent
                ),
                retentionPolicy: retentionPolicy,
                configuredSources: sources
            )
        }
    }

    struct LocalDiagnosticsRuntime: Sendable {
        let manager: any LocalDiagnosticsManaging
    }

    struct AdvisorRuntime: Sendable {
        let credentials: any AdvisorCredentialManaging
        let provider: any AdvisorCandidateProviding
        let repository: (any LatestAdvisorReportRepository)?
        let historyRepository: (any AdvisorReportHistoryRepository)?
        let service: any AdvisorAnalysisServicing
        let controller: AdvisorAnalysisController

        init(
            credentials: any AdvisorCredentialManaging,
            provider: any AdvisorCandidateProviding,
            repository: any LatestAdvisorReportRepository,
            service: any AdvisorAnalysisServicing,
            controller: AdvisorAnalysisController
        ) {
            self.credentials = credentials
            self.provider = provider
            self.repository = repository
            historyRepository = nil
            self.service = service
            self.controller = controller
        }

        init(
            credentials: any AdvisorCredentialManaging,
            provider: any AdvisorCandidateProviding,
            historyRepository: any AdvisorReportHistoryRepository,
            service: any AdvisorAnalysisServicing,
            controller: AdvisorAnalysisController
        ) {
            self.credentials = credentials
            self.provider = provider
            repository = nil
            self.historyRepository = historyRepository
            self.service = service
            self.controller = controller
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
        let ledgerExists = try LocalDatabaseValueStore.containsTable(
            "ledger_state",
            at: ledgerURL
        )
        let resolvedKeyProvider = keyProvider ?? defaultLedgerKeyProvider(
            applicationSupportURL: applicationSupportURL,
            createIfMissing: !ledgerExists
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

    static func advisorReportURL(applicationSupportURL: URL) -> URL {
        storageRootURL(applicationSupportURL: applicationSupportURL)
            .appending(path: EncryptedLatestAdvisorReportRepository.fileName)
    }

    static func advisorReportHistoryURL(applicationSupportURL: URL) -> URL {
        storageRootURL(applicationSupportURL: applicationSupportURL)
            .appending(path: EncryptedAdvisorReportHistoryRepository.fileName)
    }

    private static func storageRootURL(applicationSupportURL: URL) -> URL {
        applicationSupportURL.appending(
            path: storageDirectoryName,
            directoryHint: .isDirectory
        )
    }

    static var storageDirectoryName: String {
#if PRISM_DISTRIBUTION_RELEASE
        return "Prism"
#elseif PRISM_LOCAL_PERSONAL_RELEASE
        return "Prism Local"
#else
        return DevelopmentAnalysisFixture.isEnabled
            ? "Prism Analysis QA"
            : "Prism Development"
#endif
    }

    private static func legacyKeyURL(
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
        LocalDatabaseLedgerKeyProvider(
            databaseURL: databaseURL(applicationSupportURL: applicationSupportURL),
            legacyFileURL: legacyKeyURL(
                applicationSupportURL: applicationSupportURL,
                name: "ledger.key"
            ),
            createIfMissing: createIfMissing
        )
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

    @MainActor
    static func makeAdvisorRuntime(
        store: AppStore,
        fileManager: FileManager = .default
    ) async throws -> AdvisorRuntime {
        guard let applicationSupportURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        let localDatabaseURL = databaseURL(
            applicationSupportURL: applicationSupportURL
        )
        return try await makeAdvisorRuntime(
            applicationSupportURL: applicationSupportURL,
            store: store,
            epochAnchor: LocalDatabaseAdvisorReportEpochAnchor(
                databaseURL: localDatabaseURL
            ),
            historyEpochAnchor: LocalDatabaseAdvisorReportEpochAnchor(
                databaseURL: localDatabaseURL,
                history: true
            )
        )
    }

    @MainActor
    static func makeAdvisorRuntime(
        applicationSupportURL: URL,
        store: AppStore,
        credentials: (any AdvisorCredentialManaging)? = nil,
        deepSeekCredentials: (any AdvisorCredentialManaging)? = nil,
        providerPreferences: CloudAdvisorProviderPreferences? = nil,
        httpClient: any HTTPClient = URLSessionHTTPClient(redirectPolicy: .rejectAll),
        keyProvider: (any AdvisorReportKeyProvider)? = nil,
        epochAnchor: (any AdvisorReportEpochAnchor)? = nil,
        historyEpochAnchor: (any AdvisorReportEpochAnchor)? = nil,
        newsEvidenceLoader: (any AdvisorNewsEvidenceLoading)? = nil,
        clock: any AppClock = SystemAppClock(),
        timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai")!,
        developmentScenario: DevelopmentReleaseScenario? =
            DevelopmentAnalysisFixture.selectedScenario
    ) async throws -> AdvisorRuntime {
        let storageRoot = storageRootURL(applicationSupportURL: applicationSupportURL)
        let localDatabaseURL = databaseURL(
            applicationSupportURL: applicationSupportURL
        )
        let usesUnavailableFixture =
            developmentScenario?
                .forcesCloudUnavailable
                == true
        let isolatedDefaults =
            usesUnavailableFixture
                ? DevelopmentAnalysisFixture
                    .makeIsolatedAdvisorDefaults()
                : nil
        let resolvedProviderPreferences:
            CloudAdvisorProviderPreferences
        if let isolatedDefaults {
            let preferences =
                CloudAdvisorProviderPreferences(
                    defaults:
                        isolatedDefaults.defaults,
                    defaultSelection:
                        .openAIResponses
                )
            preferences.confirmUse(
                of: .openAIResponses,
                at: PreviewData
                    .completeAnalysisReferenceDate
            )
            resolvedProviderPreferences =
                preferences
        } else {
            resolvedProviderPreferences =
                providerPreferences
                ?? CloudAdvisorProviderPreferences()
        }
        let resolvedCredentials:
            any AdvisorCredentialManaging
        if usesUnavailableFixture {
            resolvedCredentials =
                DevelopmentUnavailableAdvisorCredentialStore()
        } else if let credentials {
            resolvedCredentials = credentials
        } else {
            resolvedCredentials =
                LocalDatabaseOpenAIAdvisorCredentialStore(
                    databaseURL:
                        localDatabaseURL
                )
        }
        let resolvedDeepSeekCredentials:
            any AdvisorCredentialManaging
        if usesUnavailableFixture {
            resolvedDeepSeekCredentials =
                DevelopmentUnavailableAdvisorCredentialStore()
        } else if let deepSeekCredentials {
            resolvedDeepSeekCredentials =
                deepSeekCredentials
        } else {
            resolvedDeepSeekCredentials =
                LocalDatabaseDeepSeekAdvisorCredentialStore(
                    databaseURL: localDatabaseURL
                )
        }
        let reportURL = advisorReportURL(applicationSupportURL: applicationSupportURL)
        let historyURL = advisorReportHistoryURL(applicationSupportURL: applicationSupportURL)
        let resolvedKeyProvider = keyProvider ?? defaultAdvisorReportKeyProvider(
            storageRoot: storageRoot,
            createIfMissing: !FileManager.default.fileExists(atPath: reportURL.path)
                && !FileManager.default.fileExists(atPath: historyURL.path)
        )
        let legacyRepository: (any LatestAdvisorReportRepository)?
        if FileManager.default.fileExists(atPath: reportURL.path) {
            let resolvedLegacyAnchor = epochAnchor
                ?? LocalDatabaseAdvisorReportEpochAnchor(
                    databaseURL: localDatabaseURL
                )
            let opened = try await Task.detached(priority: .userInitiated) {
                try await EncryptedLatestAdvisorReportRepository.open(
                    storageDirectory: storageRoot,
                    keyProvider: resolvedKeyProvider,
                    epochAnchor: resolvedLegacyAnchor
                )
            }.value
            if let legacy = try await opened.load() {
                _ = try AdvisorReportHistoryRecord(migrating: legacy)
            }
            legacyRepository = opened
        } else {
            legacyRepository = nil
        }
        let resolvedHistoryAnchor = historyEpochAnchor ?? epochAnchor
            ?? LocalDatabaseAdvisorReportEpochAnchor(
                databaseURL: localDatabaseURL,
                history: true
            )
        let historyRepository = try await Task.detached(priority: .userInitiated) {
            try await EncryptedAdvisorReportHistoryRepository.open(
                databaseURL: historyURL,
                keyProvider: resolvedKeyProvider,
                epochAnchor: resolvedHistoryAnchor
            )
        }.value
        if let legacyRepository {
            try await AdvisorReportHistoryMigrator.migrateIfNeeded(
                legacyRepository: legacyRepository,
                historyRepository: historyRepository,
                legacyFileURL: reportURL
            )
        }
        if DevelopmentAnalysisFixture.consumeHistoryReset() {
            try await historyRepository.replaceAll(with: [])
        }
        let openAIProvider = OpenAIResponsesAdvisorProvider(
            credentials: resolvedCredentials,
            httpClient: httpClient,
            requestFactory: OpenAIAdvisorRequestFactory(
                endpointState:
                    resolvedProviderPreferences
                    .openAIEndpointState
            )
        )
        let deepSeekProvider = DeepSeekChatAdvisorProvider(
            credentials: resolvedDeepSeekCredentials,
            httpClient: httpClient
        )
        let selectedProvider =
            SelectedAdvisorCandidateProvider(
                selection:
                    resolvedProviderPreferences
                    .selectionState,
                openAI: openAIProvider,
                deepSeek: deepSeekProvider
            )
        let provider:
            any AdvisorCandidateProviding =
                usesUnavailableFixture
                ? DevelopmentUnavailableAdvisorProvider(
                    providerID:
                        selectedProvider
                        .providerID
                )
                : selectedProvider
        let analysisEvidenceState = AdvisorAnalysisEvidenceState()
        let resolvedNewsEvidenceLoader: any AdvisorNewsEvidenceLoading
        if let newsEvidenceLoader {
            resolvedNewsEvidenceLoader = newsEvidenceLoader
        } else if let intelligenceRuntime = try? await makeIntelligenceRuntime(
            applicationSupportURL: applicationSupportURL
        ) {
            resolvedNewsEvidenceLoader = RepositoryAdvisorNewsEvidenceLoader(
                repository: intelligenceRuntime.repository
            )
        } else {
            resolvedNewsEvidenceLoader = FinanceOnlyAdvisorNewsEvidenceLoader()
        }
        let service = AdvisorAnalysisService(
            provider: provider,
            historyRepository: historyRepository,
            currentLedger: { @MainActor [weak store] in store?.snapshot },
            inputBuilder: DefaultAdvisorAnalysisInputBuilder(
                analysisEvidenceState: analysisEvidenceState
            ),
            newsEvidenceLoader: resolvedNewsEvidenceLoader,
            clock: clock,
            timeZone: timeZone
        )
        let dailyPreferences =
            AdvisorDailyAnalysisPreferences(
                defaults:
                    isolatedDefaults?
                        .defaults
                        ?? .standard,
                providerID:
                    resolvedProviderPreferences
                    .selectedProvider?
                    .rawValue
            )
        let dailyJournal =
            AdvisorDailyExecutionJournal(
                defaults:
                    isolatedDefaults?
                        .defaults
                        ?? .standard,
                clock: clock
            )
        if let isolatedDefaults {
            isolatedDefaults.defaults
                .removePersistentDomain(
                    forName:
                        isolatedDefaults.domain
                )
        }
        let controller = AdvisorAnalysisController(
            credentialsByProvider: [
                .openAIResponses: resolvedCredentials,
                .deepSeekChatCompletions: resolvedDeepSeekCredentials,
            ],
            providerPreferences:
                resolvedProviderPreferences,
            provider: provider,
            service: service,
            dailyPreferences: dailyPreferences,
            dailyJournal: dailyJournal,
            analysisEvidenceState: analysisEvidenceState,
            clock: clock
        )
        return AdvisorRuntime(
            credentials: resolvedCredentials,
            provider: provider,
            historyRepository: historyRepository,
            service: service,
            controller: controller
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
        LocalDatabaseMarketCacheKeyProvider(
            databaseURL: databaseURL(applicationSupportURL: applicationSupportURL),
            legacyFileURL: legacyKeyURL(
                applicationSupportURL: applicationSupportURL,
                name: "market-cache.key"
            ),
            createIfMissing: createIfMissing
        )
    }

    private static func defaultIntelligenceKeyProvider(
        applicationSupportURL: URL,
        createIfMissing: Bool
    ) -> any IntelligenceCacheKeyProvider {
        LocalDatabaseIntelligenceCacheKeyProvider(
            databaseURL: databaseURL(applicationSupportURL: applicationSupportURL),
            legacyFileURL: legacyKeyURL(
                applicationSupportURL: applicationSupportURL,
                name: "intelligence-cache.key"
            ),
            createIfMissing: createIfMissing
        )
    }

    private static func defaultAdvisorReportKeyProvider(
        storageRoot: URL,
        createIfMissing: Bool
    ) -> any AdvisorReportKeyProvider {
        LocalDatabaseAdvisorReportKeyProvider(
            databaseURL: storageRoot.appending(path: "prism.sqlite3"),
            legacyFileURL: storageRoot.appending(
                path: LocalDatabaseAdvisorReportKeyProvider.legacyRelativePath
            ),
            createIfMissing: createIfMissing
        )
    }

    private static func defaultLocalDiagnosticsKeyManager(
        applicationSupportURL: URL,
        createIfMissing: Bool
    ) -> any LocalDiagnosticsKeyManaging {
        LocalDatabaseDiagnosticsKeyManager(
            databaseURL: databaseURL(applicationSupportURL: applicationSupportURL),
            legacyFileURL: legacyKeyURL(
                applicationSupportURL: applicationSupportURL,
                name: "diagnostics.key"
            ),
            createIfMissing: createIfMissing
        )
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
        if let keyError = error as? LedgerKeyProviderError {
            switch keyError {
            case .missing, .malformed, .migrationConflict:
                return .keyMissingOrMalformed
            case .unsafeStorage:
                return .accessDenied
            case .storage(let code):
                return classifySQLiteCode(code)
            case .cryptographyUnavailable:
                return .encryptionUnavailable
            }
        }
        if let databaseError = error as? LocalDatabaseValueStoreError {
            switch databaseError {
            case .invalidIdentifier, .valueTooLarge, .corruptValue:
                return .databaseCorrupt
            case .cryptographyUnavailable:
                return .encryptionUnavailable
            case .unsafeStorage:
                return .accessDenied
            case .storage(_, let code):
                return classifySQLiteCode(code)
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
    private struct AdvisorPreparation {
        let id: UInt64
        let task: Task<AppBootstrap.AdvisorRuntime, Error>
    }
    private struct StorePreparation { let id: UInt64; let task: Task<AppStore, Error> }
    private struct DiagnosticsPreparation { let id: UInt64; let task: Task<AppBootstrap.LocalDiagnosticsRuntime, Error> }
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
    private(set) var advisorController: AdvisorAnalysisController?
    private(set) var advisorFailureMessage: String?
    private(set) var isPreparingAdvisor = false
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
    @ObservationIgnored private let makeAdvisorRuntime: @MainActor (AppStore) async throws
        -> AppBootstrap.AdvisorRuntime
    @ObservationIgnored private var marketDataRuntime: AppBootstrap.MarketDataRuntime?
    @ObservationIgnored private var stockDirectoryProvider:
        (any SecurityDirectoryProvider)?
    @ObservationIgnored private var stockQuoteProvider:
        (any QuoteProvider)?
    @ObservationIgnored private var marketDataPreparationGeneration: UInt64 = 0
    @ObservationIgnored private var intelligenceRuntime: AppBootstrap.IntelligenceRuntime?
    @ObservationIgnored private var localDiagnosticsRuntime: AppBootstrap.LocalDiagnosticsRuntime?
    @ObservationIgnored private var intelligencePreparationGeneration: UInt64 = 0
    @ObservationIgnored private var advisorRuntime: AppBootstrap.AdvisorRuntime?
    @ObservationIgnored private var advisorPreparationGeneration: UInt64 = 0
    @ObservationIgnored private var advisorPreparation: AdvisorPreparation?
    @ObservationIgnored private var isShuttingDown = false
    @ObservationIgnored private var shutdownTask: Task<Void, Never>?
    @ObservationIgnored private var backupRestoreTask: Task<Bool, Never>?
    @ObservationIgnored private var localDataDeletionTask: Task<Bool, Never>?
    @ObservationIgnored private var localDataDeletionGeneration: UInt64 = 0
    @ObservationIgnored private var filePreparationGeneration: UInt64 = 0
    @ObservationIgnored private var storePreparation: StorePreparation?
    @ObservationIgnored private var marketPreparations: [UUID: Task<AppBootstrap.MarketDataRuntime, Error>] = [:]
    @ObservationIgnored private var intelligencePreparations: [UUID: Task<AppBootstrap.IntelligenceRuntime, Error>] = [:]
    @ObservationIgnored private var diagnosticsPreparation: DiagnosticsPreparation?
    @ObservationIgnored private var hasRecordedAppLaunch = false
    @ObservationIgnored private var isRestoringBackup = false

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
        },
        makeAdvisorRuntime: @escaping @MainActor (AppStore) async throws
            -> AppBootstrap.AdvisorRuntime = { store in
                try await AppBootstrap.makeAdvisorRuntime(store: store)
        }
    ) {
        self.makeStore = makeStore
        self.makeMarketDataRuntime = makeMarketDataRuntime
        self.makeIntelligenceRuntime = makeIntelligenceRuntime
        self.makeLocalDiagnosticsRuntime = makeLocalDiagnosticsRuntime
        self.recoverLocalDiagnosticsRuntime = recoverLocalDiagnosticsRuntime
        self.makeAdvisorRuntime = makeAdvisorRuntime
    }

    func retry() async {
        guard !isShuttingDown, !isRestoringBackup else { return }
        guard localDataDeletionState == .idle else { return }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        if localDiagnosticsController == nil {
            await prepareLocalDiagnostics()
        }
        guard !isShuttingDown, localDataDeletionState == .idle else { return }
        do {
            filePreparationGeneration &+= 1
            let id = filePreparationGeneration
            let preparation = StorePreparation(id: id, task: Task { try await makeStore() })
            storePreparation = preparation
            let resolvedStore = try await preparation.task.value
            if storePreparation?.id == id { storePreparation = nil }
            guard !isShuttingDown, localDataDeletionState == .idle else { return }
            if store !== resolvedStore {
                marketDataPreparationGeneration &+= 1
                intelligencePreparationGeneration &+= 1
                isPreparingMarketData = false
                isPreparingIntelligence = false
                advisorPreparationGeneration &+= 1
                isPreparingAdvisor = false
                await marketDataController?.stopScheduling()
                await intelligenceController?.stopScheduling()
                await cancelAdvisorPreparation()
                await advisorController?.shutdown()
                marketDataController = nil
                stockDirectoryProvider = nil
                stockQuoteProvider = nil
                intelligenceController = nil
                marketDataRuntime = nil
                intelligenceRuntime = nil
                advisorController = nil
                advisorRuntime = nil
            }
            store = resolvedStore
            failure = nil
            await recordDiagnostic(
                event: .ledgerOpened,
                result: .succeeded,
                failure: nil
            )
        } catch {
            guard !isShuttingDown, localDataDeletionState == .idle else { return }
            await cancelAdvisorPreparation()
            await advisorController?.shutdown()
            advisorPreparationGeneration &+= 1
            isPreparingAdvisor = false
            advisorController = nil
            advisorRuntime = nil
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
        if let localDataDeletionTask { return await localDataDeletionTask.value }
        guard !isShuttingDown, !isRestoringBackup,
              localDataDeletionState != .deleting,
              localDataDeletionState != .completed else { return false }
        localDataDeletionGeneration &+= 1
        let id = localDataDeletionGeneration
        localDataDeletionState = .deleting
        let task = Task { @MainActor [weak self] in
            await self?.performDeleteAllLocalData(using: service) ?? false
        }
        localDataDeletionTask = task
        let result = await task.value
        if localDataDeletionGeneration == id { localDataDeletionTask = nil }
        return result
    }

    private func performDeleteAllLocalData(
        using service: CompleteLocalDataDeletionService
    ) async -> Bool {
        await Self.diagnosticsLogger.logLifecycle(
            event: .allLocalDataDeletionStarted,
            result: .succeeded,
            failure: nil
        )
        marketDataPreparationGeneration &+= 1
        intelligencePreparationGeneration &+= 1
        advisorPreparationGeneration &+= 1
        isPreparingMarketData = false
        isPreparingIntelligence = false
        isPreparingAdvisor = false
        await cancelFilePreparations()
        await marketDataController?.stopScheduling()
        await intelligenceController?.stopScheduling()
        await cancelAdvisorPreparation()
        await advisorController?.shutdown()
        await advisorRuntime?.historyRepository?.close()
        await store?.close()
        marketDataController = nil
        stockDirectoryProvider = nil
        stockQuoteProvider = nil
        intelligenceController = nil
        marketDataRuntime = nil
        intelligenceRuntime = nil
        advisorController = nil
        advisorRuntime = nil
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
        guard !isShuttingDown, localDataDeletionState == .idle else { return }
        guard localDiagnosticsController == nil else {
            await localDiagnosticsController?.load()
            await recordAppLaunchIfNeeded()
            return
        }
        guard !isPreparingLocalDiagnostics else { return }
        isPreparingLocalDiagnostics = true
        defer { isPreparingLocalDiagnostics = false }
        do {
            filePreparationGeneration &+= 1
            let id = filePreparationGeneration
            let preparation = DiagnosticsPreparation(
                id: id, task: Task { try await makeLocalDiagnosticsRuntime() }
            )
            diagnosticsPreparation = preparation
            let runtime = try await preparation.task.value
            if diagnosticsPreparation?.id == id { diagnosticsPreparation = nil }
            guard !isShuttingDown, localDataDeletionState == .idle else { return }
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

    func prepareAdvisor() async {
        guard !isShuttingDown, !isRestoringBackup,
              localDataDeletionState == .idle else { return }
        guard let store, store.snapshot != nil else { return }
        if advisorController != nil || advisorPreparation != nil { return }
        advisorPreparationGeneration &+= 1
        let generation = advisorPreparationGeneration
        let factory = makeAdvisorRuntime
        let preparation = AdvisorPreparation(
            id: generation,
            task: Task { try await factory(store) }
        )
        advisorPreparation = preparation
        isPreparingAdvisor = true
        defer {
            if advisorPreparation?.id == generation {
                advisorPreparation = nil
            }
            if generation == advisorPreparationGeneration {
                isPreparingAdvisor = false
            }
        }
        do {
            let runtime = try await preparation.task.value
            let ownsPreparation = advisorPreparation?.id == generation
            guard generation == advisorPreparationGeneration,
                  ownsPreparation,
                  self.store === store else {
                if ownsPreparation {
                    await runtime.controller.shutdown()
                }
                return
            }
            advisorPreparation = nil
            advisorRuntime = runtime
            advisorController = runtime.controller
            runtime.controller.configureDailyBriefRefresh { [weak self] in
                await self?.intelligenceController?.refresh()
            }
            advisorFailureMessage = nil
            await runtime.controller.refreshKeyStatus()
            await runtime.controller.restoreLatest()
            guard generation == advisorPreparationGeneration,
                  self.store === store else {
                await runtime.controller.shutdown()
                if advisorController === runtime.controller {
                    advisorController = nil
                    advisorRuntime = nil
                }
                return
            }
        } catch {
            if generation == advisorPreparationGeneration {
                advisorRuntime = nil
                advisorController = nil
                advisorFailureMessage = "云端财务分析初始化失败；本地账本仍可正常使用。"
                let category = Self.advisorInitializationFailureCategory(error)
                Self.logger.error(
                    "Advisor initialization failed: \(category, privacy: .public)"
                )
            }
        }
    }

    private static func advisorInitializationFailureCategory(_ error: any Error) -> String {
        if let error = error as? AdvisorReportHistoryRepositoryError {
            return "history.\(String(describing: error))"
        }
        if let error = error as? AdvisorReportEpochAnchorError {
            return "epoch-anchor.\(String(describing: error))"
        }
        if let error = error as? AdvisorReportKeyProviderError {
            return "report-key.\(String(describing: error))"
        }
        if let error = error as? LocalDatabaseValueStoreError {
            return "local-database.\(String(describing: error))"
        }
        return "other.\(String(reflecting: type(of: error)))"
    }

    func makeCoordinatedBackupPayload(
        exportedAt: Date = Date()
    ) async throws -> PrismBackupPayload {
        guard !isShuttingDown, !isRestoringBackup,
              localDataDeletionState == .idle,
              let store else {
            throw BackupWorkflowValidationError.ledgerUnavailable
        }
        if advisorController == nil {
            await prepareAdvisor()
        }
        guard let controller = advisorController,
              let historyRepository = advisorRuntime?.historyRepository else {
            throw AdvisorAnalysisServiceError.storageFailure
        }
        return try await controller.withGenerationPausedForBackup {
            try await store.withBackupSnapshot { snapshot in
                let collector = AdvisorBackupHistoryCollector()
                try await historyRepository.enumerateExportRecords { record in
                    collector.append(record)
                }
                return PrismBackupPayload(
                    version: PrismBackupService.payloadVersion,
                    exportedAt: exportedAt,
                    snapshot: snapshot,
                    advisorReportHistory: Array(collector.records.reversed())
                )
            }
        }
    }

    func restoreCoordinatedBackup(_ payload: PrismBackupPayload) async -> Bool {
        if let backupRestoreTask { return await backupRestoreTask.value }
        let task = Task { @MainActor [weak self] in
            await self?.performCoordinatedBackupRestore(payload) ?? false
        }
        backupRestoreTask = task
        let result = await task.value
        backupRestoreTask = nil
        return result
    }

    private func performCoordinatedBackupRestore(
        _ payload: PrismBackupPayload
    ) async -> Bool {
        guard !isShuttingDown, !isRestoringBackup,
              localDataDeletionState == .idle else {
            return false
        }
        if advisorRuntime?.historyRepository == nil {
            await prepareAdvisor()
        }
        guard let originalStore = store,
              let originalSnapshot = originalStore.snapshot,
              let originalHistory = advisorRuntime?.historyRepository else {
            return false
        }
        do {
            try PrismBackupService.validate(payload)
        } catch {
            return false
        }

        isRestoringBackup = true
        defer { isRestoringBackup = false }
        marketDataPreparationGeneration &+= 1
        intelligencePreparationGeneration &+= 1
        advisorPreparationGeneration &+= 1
        isPreparingMarketData = false
        isPreparingIntelligence = false
        isPreparingAdvisor = false
        await cancelFilePreparations()
        await marketDataController?.stopScheduling()
        await intelligenceController?.stopScheduling()
        await cancelAdvisorPreparation()
        await advisorController?.shutdown()
        await originalHistory.close()
        await originalStore.close()
        marketDataController = nil
        stockDirectoryProvider = nil
        stockQuoteProvider = nil
        intelligenceController = nil
        marketDataRuntime = nil
        intelligenceRuntime = nil
        advisorController = nil
        advisorRuntime = nil
        store = nil

        do {
            let replacementStore = try await makeStore()
            await replacementStore.load()
            guard replacementStore.snapshot != nil else { return false }
            let replacementRuntime = try await makeAdvisorRuntime(replacementStore)
            let restoredLedger = await replacementStore.restoreLedger(
                from: payload.snapshot
            )
            var succeeded = restoredLedger
            var replacedWholeState = false
            if restoredLedger {
                do {
                    guard let history = replacementRuntime.historyRepository else {
                        throw AdvisorAnalysisServiceError.storageFailure
                    }
                    try await history.replaceAll(with: payload.advisorReportHistory)
                    replacedWholeState = true
                } catch AdvisorReportHistoryRepositoryError.committedStateUncertain {
                    // Both imported stores are committed. Keep them paired, but do not
                    // claim success until the epoch anchor can reconcile on a later read.
                    succeeded = false
                    replacedWholeState = true
                } catch {
                    succeeded = false
                    _ = await replacementStore.restoreLedger(from: originalSnapshot)
                }
            }
            if replacedWholeState {
                await replacementRuntime.controller.resetDailyAutomationForLedgerReplacement()
            }
            store = replacementStore
            advisorRuntime = replacementRuntime
            advisorController = replacementRuntime.controller
            replacementRuntime.controller.configureDailyBriefRefresh { [weak self] in
                await self?.intelligenceController?.refresh()
            }
            advisorFailureMessage = nil
            await replacementRuntime.controller.refreshKeyStatus()
            await replacementRuntime.controller.restoreLatest()
            return succeeded
        } catch {
            failure = AppBootstrap.classify(error)
            return false
        }
    }

    func shutdown() async {
        if let shutdownTask {
            await shutdownTask.value
            return
        }
        isShuttingDown = true
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performShutdown()
        }
        shutdownTask = task
        await task.value
    }

    private func performShutdown() async {
        _ = await backupRestoreTask?.value
        backupRestoreTask = nil
        marketDataPreparationGeneration &+= 1
        intelligencePreparationGeneration &+= 1
        advisorPreparationGeneration &+= 1
        isPreparingMarketData = false
        isPreparingIntelligence = false
        isPreparingAdvisor = false
        await cancelFilePreparations()
        await cancelAdvisorPreparation()
        await advisorController?.shutdown()
        await advisorRuntime?.historyRepository?.close()
        await store?.close()
        store = nil
        advisorController = nil
        advisorRuntime = nil
        await marketDataController?.stopScheduling()
        await intelligenceController?.stopScheduling()
        marketDataController = nil
        stockDirectoryProvider = nil
        stockQuoteProvider = nil
        intelligenceController = nil
        marketDataRuntime = nil
        intelligenceRuntime = nil
        _ = await localDataDeletionTask?.value
    }

    private func cancelAdvisorPreparation() async {
        guard let preparation = advisorPreparation else { return }
        advisorPreparation = nil
        preparation.task.cancel()
        if case .success(let runtime) = await preparation.task.result {
            await runtime.controller.shutdown()
        }
    }

    private func cancelFilePreparations() async {
        filePreparationGeneration &+= 1
        let store = storePreparation; storePreparation = nil; store?.task.cancel()
        let markets = Array(marketPreparations.values); marketPreparations.removeAll()
        markets.forEach { $0.cancel() }
        let intelligences = Array(intelligencePreparations.values)
        intelligencePreparations.removeAll(); intelligences.forEach { $0.cancel() }
        let diagnostics = diagnosticsPreparation; diagnosticsPreparation = nil
        diagnostics?.task.cancel()
        if let store { _ = await store.task.result }
        for task in markets { _ = await task.result }
        for task in intelligences { _ = await task.result }
        if let diagnostics { _ = await diagnostics.task.result }
    }

    func discardUnavailableLocalDiagnostics() async -> Bool {
        guard !isShuttingDown, localDataDeletionState == .idle,
              localDiagnosticsController == nil,
              !isPreparingLocalDiagnostics else { return false }
        isPreparingLocalDiagnostics = true
        defer { isPreparingLocalDiagnostics = false }
        do {
            filePreparationGeneration &+= 1
            let id = filePreparationGeneration
            let preparation = DiagnosticsPreparation(
                id: id, task: Task { try await recoverLocalDiagnosticsRuntime() }
            )
            diagnosticsPreparation = preparation
            let runtime = try await preparation.task.value
            if diagnosticsPreparation?.id == id { diagnosticsPreparation = nil }
            guard !isShuttingDown, localDataDeletionState == .idle else { return false }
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
        keyStore: any ProviderAPIKeyManaging = LocalDatabaseProviderAPIKeyStore(),
        httpClient: any HTTPClient = URLSessionHTTPClient()
    ) async {
        guard !isShuttingDown, !isRestoringBackup,
              localDataDeletionState == .idle else { return }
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
                let id = UUID()
                let task = Task { try await makeMarketDataRuntime() }
                marketPreparations[id] = task
                runtime = try await task.value
                marketPreparations[id] = nil
                guard generation == marketDataPreparationGeneration,
                      !isShuttingDown, localDataDeletionState == .idle,
                      self.store === store else { return }
                marketDataRuntime = runtime
            }
            guard generation == marketDataPreparationGeneration,
                  self.store === store else { return }
            let fxProvider = try ECBReferenceFXProvider(httpClient: httpClient)
            let quoteProvider: (any QuoteProvider)?
            let directoryProvider: (any SecurityDirectoryProvider)?
            let quoteAccess: MarketQuoteAccess
            if let entitlement = providerPreferences.entitlement {
                quoteProvider = try TwelveDataQuoteProvider(
                    httpClient: httpClient,
                    keyStore: keyStore,
                    entitlement: entitlement
                )
                directoryProvider = try TwelveDataSecurityDirectoryProvider(
                    httpClient: httpClient,
                    keyStore: keyStore,
                    entitlement: entitlement
                )
                quoteAccess = .configured
            } else {
                quoteProvider = nil
                directoryProvider = nil
                quoteAccess = .unlicensed
            }
            let service = runtime.makeRefreshService(
                quoteProvider: quoteProvider,
                directoryProvider:
                    directoryProvider,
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
            stockQuoteProvider = quoteProvider
            stockDirectoryProvider = directoryProvider
            marketDataFailureMessage = nil
        } catch {
            if generation == marketDataPreparationGeneration {
                stockQuoteProvider = nil
                stockDirectoryProvider = nil
                marketDataFailureMessage = "行情缓存或行情服务初始化失败；本地账本仍可正常使用。"
            }
        }
    }

    func makeStockPositionCreationController() -> StockPositionCreationController? {
        guard let store,
              let stockDirectoryProvider,
              let stockQuoteProvider else {
            return nil
        }
        return StockPositionCreationController(
            store: store,
            directoryProvider: stockDirectoryProvider,
            quoteProvider: stockQuoteProvider
        )
    }

    func prepareIntelligence(
        sources: [NewsSourceDescriptor] = OfficialNewsSources.all,
        retentionPolicy: IntelligenceRetentionPolicy = .standard,
        httpClient: any HTTPClient = URLSessionHTTPClient()
    ) async {
        guard !isShuttingDown, !isRestoringBackup,
              localDataDeletionState == .idle else { return }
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
                let id = UUID()
                let task = Task { try await makeIntelligenceRuntime() }
                intelligencePreparations[id] = task
                runtime = try await task.value
                intelligencePreparations[id] = nil
                guard generation == intelligencePreparationGeneration,
                      !isShuttingDown, localDataDeletionState == .idle,
                      self.store === store else { return }
                intelligenceRuntime = runtime
            }
            guard generation == intelligencePreparationGeneration,
                  self.store === store else { return }
            let factory: @Sendable ([NewsSourceDescriptor])
                -> any HoldingsIntelligenceManaging = { configuredSources in
                    runtime.makeRefreshService(
                        sources: configuredSources,
                        httpClient: httpClient,
                        retentionPolicy: retentionPolicy
                    )
            }
            let service = factory(sources)
            if let intelligenceController {
                await intelligenceController.stopScheduling()
            }
            guard generation == intelligencePreparationGeneration,
                  self.store === store else { return }
            let controller = HoldingsIntelligenceController(
                store: store,
                service: service,
                serviceFactory: factory,
                diagnosticsRecorder: diagnosticsRecordingHandler
            )
            try await controller.restore()
            guard generation == intelligencePreparationGeneration,
                  self.store === store else { return }
            intelligenceController = controller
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

private final class AdvisorBackupHistoryCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [AdvisorReportHistoryRecord] = []

    var records: [AdvisorReportHistoryRecord] {
        lock.withLock { storage }
    }

    func append(_ record: AdvisorReportHistoryRecord) {
        lock.withLock { storage.append(record) }
    }
}

enum LocalDataDeletionState: Equatable, Sendable {
    case idle
    case deleting
    case failed(Set<LocalDataDeletionComponent>)
    case completed
}
