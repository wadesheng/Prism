import Foundation

enum DevelopmentReleaseScenario:
    String,
    CaseIterable,
    Sendable
{
    case empty
    case partial
    case complete
    case stale
    case cloudUnavailable =
        "cloud-unavailable"
    case monthlyReview =
        "monthly-review"

    var forcesCloudUnavailable: Bool {
        self == .cloudUnavailable
    }
}

enum DevelopmentAnalysisFixture {
    static let scenarioEnvironmentKey =
        "PRISM_RELEASE_SCENARIO"
    static let legacyEnvironmentKey =
        "PRISM_LOAD_COMPLETE_ANALYSIS_FIXTURE"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var
        didResetLedger = false
    nonisolated(unsafe) private static var
        didResetHistory = false

    static var selectedScenario:
        DevelopmentReleaseScenario?
    {
#if DEBUG
        scenario(
            environment:
                ProcessInfo.processInfo
                .environment
        )
#else
        nil
#endif
    }

    static var isEnabled: Bool {
        selectedScenario != nil
    }

    static var forcesCloudUnavailable:
        Bool
    {
        selectedScenario?
            .forcesCloudUnavailable
            == true
    }

    static func makeIsolatedAdvisorDefaults()
        -> (
            defaults: UserDefaults,
            domain: String
        )
    {
        let domain =
            "com.wadesheng.Prism."
            + "DevelopmentCloudUnavailable."
            + UUID().uuidString
        guard let defaults =
            UserDefaults(suiteName: domain)
        else {
            preconditionFailure(
                "Unable to create isolated "
                    + "development defaults"
            )
        }
        defaults.removePersistentDomain(
            forName: domain
        )
        return (defaults, domain)
    }

    static func scenario(
        environment: [String: String]
    ) -> DevelopmentReleaseScenario? {
        if let rawValue =
            environment[
                scenarioEnvironmentKey
            ] {
            return DevelopmentReleaseScenario(
                rawValue: rawValue
            )
        }
        guard environment[
            legacyEnvironmentKey
        ] == "1" else {
            return nil
        }
        return .complete
    }

    static func snapshot(
        for scenario:
            DevelopmentReleaseScenario
    ) throws -> LedgerSnapshot {
        switch scenario {
        case .empty:
            return try emptySnapshot()
        case .partial:
            return try partialSnapshot()
        case .complete,
             .cloudUnavailable:
            return try PreviewData
                .completeAnalysisSnapshot()
        case .stale:
            return try staleSnapshot()
        case .monthlyReview:
            return try monthlyReviewSnapshot()
        }
    }

    @MainActor
    static func resetLedgerIfRequested(
        in store: AppStore
    ) async {
        guard consumeLedgerReset(),
              let scenario = selectedScenario
        else {
            return
        }
        _ = await resetLedger(
            in: store,
            to: scenario
        )
    }

    @MainActor
    @discardableResult
    static func resetLedger(
        in store: AppStore,
        to scenario:
            DevelopmentReleaseScenario
    ) async -> Bool {
        guard let current = store.snapshot,
              let snapshot = try? resetSnapshot(
                  for: scenario,
                  currentRevision:
                      current.revision
              )
        else {
            return false
        }
        return await store.restoreLedger(
            from: snapshot
        )
    }

    static func consumeHistoryReset()
        -> Bool
    {
        guard isEnabled else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        guard !didResetHistory else {
            return false
        }
        didResetHistory = true
        return true
    }

    private static func consumeLedgerReset()
        -> Bool
    {
        guard isEnabled else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        guard !didResetLedger else {
            return false
        }
        didResetLedger = true
        return true
    }

    private static func resetSnapshot(
        for scenario:
            DevelopmentReleaseScenario,
        currentRevision: Int
    ) throws -> LedgerSnapshot {
        let (
            restoredRevision,
            overflow
        ) = currentRevision
            .addingReportingOverflow(1)
        guard !overflow else {
            throw AppStoreError
                .revisionOverflow
        }
        switch scenario {
        case .complete,
             .cloudUnavailable:
            return try PreviewData
                .completeAnalysisSnapshot(
                    revision:
                        restoredRevision
                )
        case .empty,
             .partial,
             .stale,
             .monthlyReview:
            return try snapshot(
                for: scenario
            )
        }
    }

    private static func emptySnapshot()
        throws -> LedgerSnapshot
    {
        let date = PreviewData
            .completeAnalysisReferenceDate
        return try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: date
                ),
            reportingCurrency: .cny,
            onboardingProgress:
                OnboardingProgress(),
            revision: 0,
            updatedAt: date
        )
    }

    private static func partialSnapshot()
        throws -> LedgerSnapshot
    {
        let date = PreviewData
            .completeAnalysisReferenceDate
        let asset = try Asset(
            id: UUID(
                uuidString:
                    "72000000-0000-0000-0000-000000000001"
            )!,
            name:
                "尚未补充估值的全球指数基金（用于验证长中文、最小窗口和直接补数路径）",
            category: .fund,
            market: .unitedStates,
            currency: .cny,
            liquidity: .medium
        )
        return try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [asset]
            ),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: date
                ),
            reportingCurrency: .cny,
            revision: 1,
            updatedAt: date
        )
    }

    private static func staleSnapshot()
        throws -> LedgerSnapshot
    {
        let complete = try PreviewData
            .completeAnalysisSnapshot()
        let staleDate = PreviewData
            .completeAnalysisReferenceDate
            .addingTimeInterval(
                -90 * 86_400
            )
        let valuations = try complete
            .portfolio.valuations.map {
                try Valuation(
                    id: $0.id,
                    assetID: $0.assetID,
                    value: $0.value,
                    asOf: staleDate,
                    source:
                        "过期数据视觉验收样例",
                    method: $0.method,
                    note: $0.note
                )
            }
        let rates = try complete
            .exchangeRateBook.rates.map {
                try ExchangeRate(
                    base: $0.base,
                    quote: $0.quote,
                    rate: $0.rate,
                    asOf: staleDate,
                    source:
                        "过期数据视觉验收样例"
                )
            }
        return try replacing(
            complete,
            portfolio: Portfolio(
                assets:
                    complete.portfolio.assets,
                liabilities:
                    complete.portfolio
                    .liabilities,
                valuations: valuations
            ),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: rates,
                    snapshotDate: staleDate
                )
        )
    }

    private static func monthlyReviewSnapshot()
        throws -> LedgerSnapshot
    {
        let configuredAt = Date(
            timeIntervalSince1970:
                1_777_608_000
        )
        let evidenceAt = Date(
            timeIntervalSince1970:
                1_780_200_000
        )
        let evidenceDate =
            try FinancialDate(
                year: 2026,
                month: 5,
                day: 31
            )
        let account = try Account(
            id: UUID(
                uuidString:
                    "73000000-0000-0000-0000-000000000001"
            )!,
            name: "月度复核测试账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility:
                .immediatelyAvailable
        )
        let asset = try Asset(
            id: UUID(
                uuidString:
                    "73000000-0000-0000-0000-000000000002"
            )!,
            name: "月度复核未归属现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let valuation = try Valuation(
            id: UUID(
                uuidString:
                    "73000000-0000-0000-0000-000000000003"
            )!,
            assetID: asset.id,
            value: Money(
                210_000,
                currency: .cny
            ),
            asOf: evidenceAt,
            source: "2026 年 5 月月末事实",
            method: .manual
        )
        let liability = try Liability(
            id: UUID(
                uuidString:
                    "73000000-0000-0000-0000-000000000004"
            )!,
            name: "月度复核住房贷款",
            kind: .mortgage,
            balance: Money(
                50_000,
                currency: .cny
            ),
            annualInterestRate: 0.032,
            monthlyPayment: Money(
                3_000,
                currency: .cny
            )
        )
        let observation =
            try LiabilityBalanceObservation(
                id: UUID(
                    uuidString:
                        "73000000-0000-0000-0000-000000000005"
                )!,
                liabilityID: liability.id,
                asOf: evidenceDate,
                balance: liability.balance,
                sourceType: .creation,
                sourceLabel:
                    "2026 年 5 月月末事实",
                createdAt: evidenceAt
            )
        let cadenceHistory =
            try ReviewCadenceHistory(
                settings: [
                    ReviewCadenceSetting(
                        subjectID: account.id,
                        subjectKind: .account,
                        version: 1,
                        cadence: .monthly,
                        configuredAt:
                            configuredAt
                    ),
                    ReviewCadenceSetting(
                        subjectID: asset.id,
                        subjectKind:
                            .unassignedAsset,
                        version: 1,
                        cadence: .monthly,
                        configuredAt:
                            configuredAt
                    ),
                    ReviewCadenceSetting(
                        subjectID:
                            liability.id,
                        subjectKind:
                            .liability,
                        version: 1,
                        cadence: .monthly,
                        configuredAt:
                            configuredAt
                    ),
                ]
            )
        return try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [asset],
                liabilities: [liability],
                valuations: [valuation]
            ),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: evidenceAt
                ),
            reportingCurrency: .cny,
            liabilityBalanceHistory:
                LiabilityBalanceHistory(
                    observations:
                        [observation]
                ),
            reviewCadenceHistory:
                cadenceHistory,
            accounts: [account],
            revision: 3,
            updatedAt: evidenceAt
        )
    }

    private static func replacing(
        _ snapshot: LedgerSnapshot,
        portfolio: Portfolio,
        exchangeRateBook: ExchangeRateBook
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: portfolio,
            exchangeRateBook:
                exchangeRateBook,
            reportingCurrency:
                snapshot.reportingCurrency,
            analysisInputState:
                snapshot.analysisInputState,
            importHistory:
                snapshot.importHistory,
            reportHistory:
                snapshot.reportHistory,
            actionPlanHistory:
                snapshot.actionPlanHistory,
            reconciliationHistory:
                snapshot.reconciliationHistory,
            reconciliationMappingTemplateHistory:
                snapshot
                .reconciliationMappingTemplateHistory,
            liabilityBalanceHistory:
                snapshot
                .liabilityBalanceHistory,
            securitiesReconciliationHistory:
                snapshot
                .securitiesReconciliationHistory,
            reviewCadenceHistory:
                snapshot.reviewCadenceHistory,
            positionReconciliationAdjustmentHistory:
                snapshot
                .positionReconciliationAdjustmentHistory,
            reconciliationWorkflowHistory:
                snapshot
                .reconciliationWorkflowHistory,
            monthEndBaselineHistory:
                snapshot
                .monthEndBaselineHistory,
            expectedCashEventHistory:
                snapshot
                .expectedCashEventHistory,
            expectedCashOccurrenceHistory:
                snapshot
                .expectedCashOccurrenceHistory,
            cashSafetyForecastHistory:
                snapshot
                .cashSafetyForecastHistory,
            longTermWealthHistory:
                snapshot.longTermWealthHistory,
            financialReviewSessionHistory:
                snapshot
                .financialReviewSessionHistory,
            onboardingProgress:
                snapshot.onboardingProgress,
            institutions:
                snapshot.institutions,
            accounts: snapshot.accounts,
            transfers: snapshot.transfers,
            referencedInstitutionIDs:
                snapshot
                .referencedInstitutionIDs,
            referencedAccountIDs:
                snapshot.referencedAccountIDs,
            revision: snapshot.revision,
            updatedAt: snapshot.updatedAt,
            restoredHistorySourceRevisionCeiling:
                snapshot
                .restoredHistorySourceRevisionCeiling,
            restoredHistorySourceUpdatedAt:
                snapshot
                .restoredHistorySourceUpdatedAt
        )
    }
}

struct DevelopmentUnavailableAdvisorProvider:
    AdvisorCandidateProviding,
    Sendable
{
    let providerID: String

    func generateCandidate(
        for input: AdvisorAnalysisInput
    ) async throws -> AdvisorCandidateResult {
        throw AdvisorProviderError
            .serviceUnavailable
    }

    func testConnection() async throws {
        throw AdvisorProviderError
            .serviceUnavailable
    }
}

final class DevelopmentUnavailableAdvisorCredentialStore:
    AdvisorCredentialManaging,
    CustomStringConvertible,
    @unchecked Sendable
{
    private let lock = NSLock()
    private var value: String? =
        "prism-development-cloud-unavailable"

    var description: String {
        "DevelopmentUnavailableAdvisorCredentialStore(redacted)"
    }

    func apiKey() throws -> String {
        guard let value =
            lock.withLock({ self.value })
        else {
            throw ProviderAPIKeyStoreError
                .missing
        }
        return value
    }

    func save(_ apiKey: String) throws {
        let normalized =
            try FixedProviderAPIKeyStore(
                apiKey: apiKey
            ).apiKey(
                for:
                    OpenAIAdvisorConfiguration
                    .providerID
            )
        lock.withLock {
            value = normalized
        }
    }

    func delete() throws {
        lock.withLock {
            value = nil
        }
    }
}
