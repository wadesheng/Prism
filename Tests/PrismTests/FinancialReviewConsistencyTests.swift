import Foundation
import Testing
@testable import Prism

private struct ReviewConsistencyClock:
    AppClock
{
    let value: Date

    func now() -> Date {
        value
    }
}

private final class ReviewConsistencyMutableClock:
    AppClock,
    @unchecked Sendable
{
    private let lock = NSLock()
    private var value: Date

    init(value: Date) {
        self.value = value
    }

    func now() -> Date {
        lock.withLock { value }
    }

    func set(_ value: Date) {
        lock.withLock {
            self.value = value
        }
    }
}

private actor ReviewConsistencyRepository:
    LedgerRepository
{
    private var snapshot: LedgerSnapshot

    init(snapshot: LedgerSnapshot) {
        self.snapshot = snapshot
    }

    func load() async throws
        -> LedgerSnapshot
    {
        snapshot
    }

    func save(
        _ proposed: LedgerSnapshot,
        expectedRevision: Int
    ) async throws {
        guard snapshot.revision
                == expectedRevision else {
            throw LedgerRepositoryError
                .staleRevision(
                    current:
                        snapshot.revision,
                    attempted:
                        expectedRevision
                )
        }
        snapshot = proposed
    }
}

@Suite(
    "Financial review and month-end consistency"
)
struct FinancialReviewConsistencyTests {
    private let utc =
        TimeZone(secondsFromGMT: 0)!

    @Test(
        "Historical scope ignores future evidence; account and asset confirmations plus a new liability balance freeze traceably"
    )
    @MainActor
    func noChangeConfirmationJourney()
        async throws
    {
        let fixture = try makeFixture()
        let store = AppStore(
            repository:
                ReviewConsistencyRepository(
                    snapshot:
                        fixture.ledger
                ),
            clock: ReviewConsistencyClock(
                value: fixture.reviewAt
            )
        )
        await store.load()

        #expect(
            await store.startFinancialReview(
                period: fixture.period,
                timeZone: utc
            )
        )
        let started = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: fixture.period
                )
        )
        #expect(
            started.initialAccountIDs
                == [fixture.account.id]
        )
        #expect(
            started.initialAssetIDs
                == [
                    fixture
                        .unassignedAsset.id,
                ]
        )
        #expect(
            started.initialLiabilityIDs
                == [fixture.liability.id]
        )
        #expect(
            await store
                .confirmFinancialReviewFact(
                    sessionID: started.id,
                    accountID:
                        fixture.account.id,
                    timeZone: utc
                )
        )
        #expect(
            await store
                .confirmFinancialReviewAssetFact(
                    sessionID: started.id,
                    assetID:
                        fixture
                            .unassignedAsset.id,
                    timeZone: utc
                )
        )
        let liabilityObservationID =
            try await recordCutoffLiabilityBalance(
                in: store,
                fixture: fixture
            )
        let completed = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.first {
                    $0.id == started.id
                }
        )
        let completedRevision = try #require(
            store.snapshot?.revision
        )
        #expect(completed.status == .completed)
        #expect(
            completed
                .completionLedgerRevision
                == completedRevision
        )
        #expect(
            store.snapshot?
                .financialReviewProgress(
                    for: completed
                ).isComplete == true
        )
        #expect(
            completed.confirmations
                .map(\.subjectKind.rawValue)
                .sorted()
                == [
                    "account",
                    "asset",
                ]
        )

        #expect(
            await store.freezeMonthEndBaseline(
                cutoff: fixture.cutoff,
                reportingCurrency: .cny,
                reviewSessionID:
                    completed.id,
                at: fixture.reviewAt
            )
        )
        let baseline = try #require(
            store.snapshot?
                .monthEndBaselineHistory
                .baselines.last
        )
        let accountAssetFact =
            try #require(
                baseline.assets.first {
                    $0.id
                        == fixture
                            .accountAsset.id
                }
            )
        let unassignedAssetFact =
            try #require(
                baseline.assets.first {
                    $0.id
                        == fixture
                            .unassignedAsset.id
                }
            )
        let liabilityFact =
            try #require(
                baseline.liabilities.first {
                    $0.id
                        == fixture.liability.id
                }
            )

        #expect(baseline.status == .complete)
        #expect(
            accountAssetFact.status
                == .confirmed
        )
        #expect(
            accountAssetFact
                .reviewConfirmation?
                .subjectKind == .account
        )
        #expect(
            accountAssetFact
                .reviewConfirmation?
                .subjectID
                == fixture.account.id
        )
        #expect(
            unassignedAssetFact.status
                == .confirmed
        )
        #expect(
            unassignedAssetFact
                .reviewConfirmation?
                .subjectKind == .asset
        )
        #expect(
            liabilityFact.status
                == .reconciled
        )
        #expect(
            liabilityFact
                .reviewConfirmation == nil
        )
        #expect(
            accountAssetFact.valuation?.id
                == fixture
                    .accountOldValuation.id
        )
        #expect(
            unassignedAssetFact
                .valuation?.id
                == fixture
                    .unassignedOldValuation
                    .id
        )
        #expect(
            liabilityFact.observation?.id
                == liabilityObservationID
        )
        #expect(
            try JSONDecoder().decode(
                LedgerSnapshot.self,
                from: JSONEncoder().encode(
                    try #require(
                        store.snapshot
                    )
                )
            ).monthEndBaselineHistory
                == store.snapshot?
                    .monthEndBaselineHistory
        )
    }

    @Test(
        "Late-entered June account, asset, and liability facts complete and freeze the June review"
    )
    @MainActor
    func lateEnteredFactsCompleteReview()
        async throws
    {
        let fixture = try makeFixture()
        let store = AppStore(
            repository:
                ReviewConsistencyRepository(
                    snapshot:
                        fixture.ledger
                ),
            clock: ReviewConsistencyClock(
                value: fixture.reviewAt
            )
        )
        await store.load()
        #expect(
            await store.startFinancialReview(
                period: fixture.period,
                timeZone: utc
            )
        )
        let session = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: fixture.period
                )
        )

        let accountPreview =
            try store
                .previewManualCashReconciliation(
                    ManualCashReconciliationInput(
                        accountID:
                            fixture.account.id,
                        asOf: fixture.cutoff,
                        balance: Money(
                            79_000,
                            currency: .cny
                        )
                    ),
                    timeZone: utc
                )
        #expect(
            await store
                .confirmManualCashReconciliation(
                    accountPreview
                )
        )
        let assetValuation = try Valuation(
            assetID:
                fixture.unassignedAsset.id,
            value: Money(
                22_000,
                currency: .cny
            ),
            asOf:
                fixture.cutoff.utcStartDate,
            source: "六月月末估值",
            method: .manual
        )
        await store.updateAsset(
            fixture.unassignedAsset,
            valuation: assetValuation,
            reviewCadence: .monthly
        )
        let liabilityPreview =
            try store
                .previewLiabilityReconciliation(
                    LiabilityReconciliationInput(
                        liabilityID:
                            fixture.liability.id,
                        asOf: fixture.cutoff,
                        balance: Money(
                            3_500,
                            currency: .cny
                        ),
                        sourceLabel:
                            "六月月末账单"
                    ),
                    timeZone: utc
                )
        #expect(
            await store
                .confirmLiabilityReconciliation(
                    liabilityPreview
                )
        )

        let completed = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.first {
                    $0.id == session.id
                }
        )
        #expect(completed.status == .completed)
        #expect(
            completed.confirmations.isEmpty
        )
        #expect(
            store.snapshot?
                .financialReviewProgress(
                    for: completed
                ).completedCount == 3
        )
        #expect(
            await store.freezeMonthEndBaseline(
                cutoff: fixture.cutoff,
                reportingCurrency: .cny,
                reviewSessionID:
                    completed.id,
                timeZone: utc,
                at: fixture.reviewAt
            )
        )
        let baseline = try #require(
            store.snapshot?
                .monthEndBaselineHistory
                .effective(
                    cutoff:
                        fixture.cutoff,
                    reportingCurrency: .cny
                )
        )
        #expect(baseline.status == .complete)
        let expectedAccountBalance =
            try Money(
                79_000,
                currency: .cny
            )
        #expect(
            baseline.assets.first {
                $0.id
                    == fixture.accountAsset.id
            }?.valuation?.value
                == expectedAccountBalance
        )
        #expect(
            baseline.assets.first {
                $0.id
                    == fixture
                        .unassignedAsset.id
            }?.valuation?.id
                == assetValuation.id
        )
        #expect(
            baseline.liabilities.first {
                $0.id == fixture.liability.id
            }?.observation?.id
                == liabilityPreview
                    .observation.id
        )
        let expectedNetWorth =
            try Money(
                97_500,
                currency: .cny
            )
        #expect(
            baseline.coverage.netWorth
                == expectedNetWorth
        )
    }

    @Test(
        "A completed review cannot authorize a baseline after a later fact correction, and the same period starts a new revision-bound review"
    )
    @MainActor
    func completedReviewBecomesStale()
        async throws
    {
        let fixture = try makeFixture()
        let store = AppStore(
            repository:
                ReviewConsistencyRepository(
                    snapshot:
                        fixture.ledger
                ),
            clock: ReviewConsistencyClock(
                value: fixture.reviewAt
            )
        )
        await store.load()
        #expect(
            await store.startFinancialReview(
                period: fixture.period,
                timeZone: utc
            )
        )
        let started = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: fixture.period
                )
        )
        #expect(
            await store
                .confirmFinancialReviewFact(
                    sessionID: started.id,
                    accountID:
                        fixture.account.id
                )
        )
        #expect(
            await store
                .confirmFinancialReviewAssetFact(
                    sessionID: started.id,
                    assetID:
                        fixture
                            .unassignedAsset.id
                )
        )
        _ = try await recordCutoffLiabilityBalance(
            in: store,
            fixture: fixture
        )
        let completed = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.first {
                    $0.id == started.id
                }
        )
        let completionRevision =
            try #require(
                completed
                    .completionLedgerRevision
            )

        let correctedValuation =
            try Valuation(
                assetID:
                    fixture
                        .unassignedAsset.id,
                value: Money(
                    21_500,
                    currency: .cny
                ),
                asOf:
                    fixture.cutoff
                        .utcStartDate,
                source:
                    "补录月末估值",
                method: .manual
            )
        await store.updateAsset(
            fixture.unassignedAsset,
            valuation:
                correctedValuation,
            reviewCadence: .monthly
        )
        let correctedRevision =
            try #require(
                store.snapshot?.revision
            )
        #expect(
            correctedRevision
                == completionRevision + 1
        )

        #expect(
            !(await store
                .freezeMonthEndBaseline(
                    cutoff: fixture.cutoff,
                    reportingCurrency: .cny,
                    reviewSessionID:
                        completed.id,
                    at: fixture.reviewAt
                ))
        )
        #expect(
            store.lastError
                == .staleFinancialReview(
                    expected:
                        completionRevision,
                    actual:
                        correctedRevision
                )
        )
        #expect(
            store.snapshot?
                .monthEndBaselineHistory
                .baselines.isEmpty == true
        )

        #expect(
            await store.startFinancialReview(
                period: fixture.period,
                timeZone: utc
            )
        )
        let replacement = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: fixture.period
                )
        )
        #expect(replacement.id != completed.id)
        #expect(
            replacement
                .sourceLedgerRevision
                == correctedRevision
        )
        #expect(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.count == 2
        )
    }

    @Test(
        "A corrected June baseline can regenerate its June report after July without rewriting or cross-linking report history"
    )
    @MainActor
    func correctedJuneReportRemainsTargetedAfterJuly()
        async throws
    {
        let fixture = try makeFixture()
        let ledger = try reviewLedger(
            assets: [
                fixture.unassignedAsset,
            ],
            valuations: [
                fixture
                    .unassignedOldValuation,
                fixture
                    .unassignedFutureValuation,
            ],
            liabilities: [],
            updatedAt:
                fixture.may31.utcStartDate,
            reviewAt: fixture.reviewAt
        )
        let clock =
            ReviewConsistencyMutableClock(
                value: fixture.reviewAt
            )
        let store = AppStore(
            repository:
                ReviewConsistencyRepository(
                    snapshot: ledger
                ),
            clock: clock
        )
        await store.load()

        #expect(
            await store.startFinancialReview(
                period: fixture.period,
                timeZone: utc
            )
        )
        let juneV1Review = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: fixture.period
                )
        )
        #expect(
            await store
                .confirmFinancialReviewAssetFact(
                    sessionID:
                        juneV1Review.id,
                    assetID:
                        fixture
                            .unassignedAsset.id,
                    timeZone: utc
                )
        )
        let completedJuneV1Review =
            try #require(
                store.snapshot?
                    .financialReviewSessionHistory
                    .sessions.first {
                        $0.id
                            == juneV1Review.id
                    }
            )
        #expect(
            completedJuneV1Review.status
                == .completed
        )
        #expect(
            await store.freezeMonthEndBaseline(
                cutoff: fixture.cutoff,
                reportingCurrency: .cny,
                reviewSessionID:
                    completedJuneV1Review.id,
                timeZone: utc,
                at: fixture.reviewAt
            )
        )
        let juneV1 = try #require(
            store.snapshot?
                .monthEndBaselineHistory
                .effective(
                    cutoff:
                        fixture.cutoff,
                    reportingCurrency: .cny
                )
        )
        let juneV1ReportAt =
            fixture.reviewAt
                .addingTimeInterval(60)
        #expect(
            await store
                .generatePeriodicReport(
                    kind: .monthly,
                    at: juneV1ReportAt,
                    timeZone: utc,
                    monthEndBaselineID:
                        juneV1.id
                )
        )
        let juneV1Report = try #require(
            store.snapshot?
                .reportHistory
                .reports.first {
                    $0.monthEndBaselineID
                        == juneV1.id
                }
        )

        let correctedJuneValuation =
            try Valuation(
                assetID:
                    fixture
                        .unassignedAsset.id,
                value: Money(
                    21_500,
                    currency: .cny
                ),
                asOf:
                    fixture.cutoff
                        .utcStartDate,
                source:
                    "六月月末更正估值",
                method: .manual
            )
        let juneCorrectionAt =
            fixture.reviewAt
                .addingTimeInterval(120)
        clock.set(juneCorrectionAt)
        await store.updateAsset(
            fixture.unassignedAsset,
            valuation:
                correctedJuneValuation,
            reviewCadence: .monthly
        )
        let staleRevision = try #require(
            store.snapshot?.revision
        )
        #expect(
            !(await store
                .freezeMonthEndBaseline(
                    cutoff: fixture.cutoff,
                    reportingCurrency: .cny,
                    correcting: juneV1.id,
                    reviewSessionID:
                        completedJuneV1Review.id,
                    timeZone: utc,
                    at: juneCorrectionAt
                ))
        )
        #expect(
            store.lastError
                == .staleFinancialReview(
                    expected:
                        try #require(
                            completedJuneV1Review
                                .completionLedgerRevision
                        ),
                    actual: staleRevision
                )
        )

        #expect(
            await store.startFinancialReview(
                period: fixture.period,
                timeZone: utc
            )
        )
        let juneV2Review = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.last {
                    $0.period == fixture.period
                        && $0.id
                            != completedJuneV1Review.id
                }
        )
        #expect(
            juneV2Review.status
                == .completed
        )
        #expect(
            juneV2Review
                .completionLedgerRevision
                == store.snapshot?.revision
        )
        let didFreezeJuneV2 =
            await store.freezeMonthEndBaseline(
                cutoff: fixture.cutoff,
                reportingCurrency: .cny,
                correcting: juneV1.id,
                reviewSessionID:
                    juneV2Review.id,
                timeZone: utc,
                at: juneCorrectionAt
            )
        #expect(
            didFreezeJuneV2,
            "June v2 freeze failed: \(String(describing: store.lastError))"
        )
        let juneV2 = try #require(
            store.snapshot?
                .monthEndBaselineHistory
                .effective(
                    cutoff:
                        fixture.cutoff,
                    reportingCurrency: .cny
                )
        )
        #expect(
            juneV2.correctsBaselineID
                == juneV1.id
        )
        #expect(
            juneV2.coverage.netWorth
                == (try Money(
                    21_500,
                    currency: .cny
                ))
        )

        let julyCutoff =
            try FinancialDate(
                year: 2026,
                month: 7,
                day: 31
            )
        let julyPeriod =
            try FinancialReviewPeriod(
                start: FinancialDate(
                    year: 2026,
                    month: 7,
                    day: 1
                ),
                end: julyCutoff
            )
        let julyFreezeAt =
            fixture.reviewAt
                .addingTimeInterval(240)
        clock.set(julyFreezeAt)
        #expect(
            await store.startFinancialReview(
                period: julyPeriod,
                timeZone: utc
            )
        )
        let julyReview = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.last {
                    $0.period == julyPeriod
                }
        )
        #expect(julyReview.status == .completed)
        let didFreezeJuly =
            await store.freezeMonthEndBaseline(
                cutoff: julyCutoff,
                reportingCurrency: .cny,
                reviewSessionID:
                    julyReview.id,
                timeZone: utc,
                at: julyFreezeAt
            )
        #expect(
            didFreezeJuly,
            "July freeze failed: \(String(describing: store.lastError))"
        )
        let julyBaseline = try #require(
            store.snapshot?
                .monthEndBaselineHistory
                .effective(
                    cutoff: julyCutoff,
                    reportingCurrency: .cny
                )
        )
        let julyReportAt =
            fixture.reviewAt
                .addingTimeInterval(300)
        #expect(
            await store
                .generatePeriodicReport(
                    kind: .monthly,
                    at: julyReportAt,
                    timeZone: utc,
                    monthEndBaselineID:
                        julyBaseline.id
                )
        )
        let julyReport = try #require(
            store.snapshot?
                .reportHistory
                .reports.first {
                    $0.monthEndBaselineID
                        == julyBaseline.id
                }
        )

        let juneV2ReportAt =
            fixture.reviewAt
                .addingTimeInterval(360)
        #expect(
            await store
                .generatePeriodicReport(
                    kind: .monthly,
                    at: juneV2ReportAt,
                    timeZone: utc,
                    monthEndBaselineID:
                        juneV2.id
                )
        )
        let reports = try #require(
            store.snapshot?
                .reportHistory.reports
        )
        let persistedJuneV1Report =
            try #require(
                reports.first {
                    $0.id == juneV1Report.id
                }
            )
        let persistedJulyReport =
            try #require(
                reports.first {
                    $0.id == julyReport.id
                }
            )
        let juneV2Report =
            try #require(
                reports.first {
                    $0.monthEndBaselineID
                        == juneV2.id
                }
            )

        #expect(reports.count == 3)
        #expect(
            persistedJuneV1Report
                .monthEndBaselineID
                == juneV1.id
        )
        #expect(
            persistedJulyReport
                .monthEndBaselineID
                == julyBaseline.id
        )
        #expect(
            persistedJulyReport
                .comparison?
                .baselineReportID
                == persistedJuneV1Report.id
        )
        #expect(
            juneV2Report
                .monthEndBaselineID
                == juneV2.id
        )
        #expect(
            juneV2Report.period
                == persistedJuneV1Report
                    .period
        )
        #expect(
            juneV2Report
                .snapshot.netWorth
                == juneV2
                    .coverage.netWorth
        )
        #expect(
            juneV2Report.comparison == nil
        )
        #expect(
            juneV2Report
                .comparison?
                .baselineReportID
                != persistedJulyReport.id
        )
    }

    @Test(
        "No-change confirmation cannot hide missing valuation or FX, and liability requires a new balance"
    )
    @MainActor
    func confirmationRequiresUsableFacts()
        async throws
    {
        let fixture = try makeFixture()
        let missingAsset = try Asset(
            name: "缺估值资产",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let missingAssetStore = AppStore(
            repository:
                ReviewConsistencyRepository(
                    snapshot:
                        try reviewLedger(
                            assets:
                                [missingAsset],
                            valuations: [],
                            liabilities: [],
                            updatedAt:
                                fixture.may31
                                    .utcStartDate,
                            reviewAt:
                                fixture.reviewAt
                        )
                ),
            clock: ReviewConsistencyClock(
                value: fixture.reviewAt
            )
        )
        await missingAssetStore.load()
        #expect(
            await missingAssetStore
                .startFinancialReview(
                    period: fixture.period,
                    timeZone: utc
                )
        )
        let missingAssetSession =
            try #require(
                missingAssetStore.snapshot?
                    .financialReviewSessionHistory
                    .openSession(
                        for: fixture.period
                    )
            )
        let missingAssetRevision =
            try #require(
                missingAssetStore
                    .snapshot?.revision
            )
        #expect(
            !(await missingAssetStore
                .confirmFinancialReviewAssetFact(
                    sessionID:
                        missingAssetSession.id,
                    assetID:
                        missingAsset.id,
                    timeZone: utc
                ))
        )
        #expect(
            missingAssetStore.lastError
                == .financialReviewConfirmationBlocked(
                    .asset,
                    missingAsset.id,
                    .missingValuation
                )
        )
        #expect(
            missingAssetStore.snapshot?
                .revision
                == missingAssetRevision
        )

        let usdAsset = try Asset(
            name: "缺汇率资产",
            category: .cash,
            market: .unitedStates,
            currency: .usd,
            liquidity: .high
        )
        let usdValuation = try Valuation(
            assetID: usdAsset.id,
            value: Money(
                100,
                currency: .usd
            ),
            asOf:
                fixture.may31
                    .utcStartDate,
            source: "五月估值",
            method: .manual
        )
        let missingFXStore = AppStore(
            repository:
                ReviewConsistencyRepository(
                    snapshot:
                        try reviewLedger(
                            assets: [usdAsset],
                            valuations:
                                [usdValuation],
                            liabilities: [],
                            updatedAt:
                                fixture.may31
                                    .utcStartDate,
                            reviewAt:
                                fixture.reviewAt
                        )
                ),
            clock: ReviewConsistencyClock(
                value: fixture.reviewAt
            )
        )
        await missingFXStore.load()
        #expect(
            await missingFXStore
                .startFinancialReview(
                    period: fixture.period,
                    timeZone: utc
                )
        )
        let missingFXSession = try #require(
            missingFXStore.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: fixture.period
                )
        )
        let missingFXRevision = try #require(
            missingFXStore.snapshot?.revision
        )
        #expect(
            !(await missingFXStore
                .confirmFinancialReviewAssetFact(
                    sessionID:
                        missingFXSession.id,
                    assetID: usdAsset.id,
                    timeZone: utc
                ))
        )
        #expect(
            missingFXStore.lastError
                == .financialReviewConfirmationBlocked(
                    .asset,
                    usdAsset.id,
                    .missingExchangeRate
                )
        )
        #expect(
            missingFXStore.snapshot?.revision
                == missingFXRevision
        )

        let liability = try Liability(
            name: "缺历史余额负债",
            kind: .creditCard,
            balance: Money(
                1_000,
                currency: .cny
            ),
            annualInterestRate: .zero
        )
        let missingLiabilityStore =
            AppStore(
                repository:
                    ReviewConsistencyRepository(
                        snapshot:
                            try reviewLedger(
                                assets: [],
                                valuations: [],
                                liabilities:
                                    [liability],
                                updatedAt:
                                    try FinancialDate(
                                        year: 2026,
                                        month: 7,
                                        day: 31
                                    ).utcStartDate,
                                reviewAt:
                                    fixture.reviewAt
                            )
                    ),
                clock:
                    ReviewConsistencyClock(
                        value:
                            fixture.reviewAt
                    )
            )
        await missingLiabilityStore.load()
        #expect(
            await missingLiabilityStore
                .startFinancialReview(
                    period: fixture.period,
                    timeZone: utc
                )
        )
        let missingLiabilitySession =
            try #require(
                missingLiabilityStore
                    .snapshot?
                    .financialReviewSessionHistory
                    .openSession(
                        for: fixture.period
                    )
            )
        #expect(
            missingLiabilityStore
                .snapshot?
                .financialReviewProgress(
                    for:
                        missingLiabilitySession
                ).remainingLiabilityIDs
                == [liability.id]
        )
        #expect(
            !(await missingLiabilityStore
                .freezeMonthEndBaseline(
                    cutoff:
                        fixture.cutoff,
                    reportingCurrency: .cny,
                    reviewSessionID:
                        missingLiabilitySession
                            .id,
                    timeZone: utc,
                    at: fixture.reviewAt
                ))
        )
        #expect(
            missingLiabilityStore.lastError
                == .financialReviewNotComplete(
                    missingLiabilitySession.id
                )
        )
        let forgedConfirmation =
            try FinancialReviewFactConfirmation(
                subjectKind: .liability,
                subjectID: liability.id,
                evidenceLedgerRevision: 1,
                confirmedAt:
                    fixture.reviewAt
            )
        #expect(
            throws:
                FinancialReviewSessionError
                    .confirmationOutsideScope(
                        liability.id
                    )
        ) {
            try FinancialReviewSession(
                period: fixture.period,
                initialAccountIDs: [],
                initialLiabilityIDs:
                    [liability.id],
                sourceLedgerRevision: 0,
                status: .inProgress,
                startedAt:
                    fixture.reviewAt,
                confirmations:
                    [forgedConfirmation]
            )
        }
    }

    @Test(
        "Shanghai month end stays open until local midnight, then the prior month can freeze immediately"
    )
    @MainActor
    func shanghaiMonthEndBoundary()
        async throws
    {
        let timeZone = try #require(
            TimeZone(
                identifier: "Asia/Shanghai"
            )
        )
        var calendar =
            Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let beforeMidnight = try #require(
            calendar.date(
                from: DateComponents(
                    year: 2026,
                    month: 6,
                    day: 30,
                    hour: 23,
                    minute: 59
                )
            )
        )
        let afterMidnight = try #require(
            calendar.date(
                from: DateComponents(
                    year: 2026,
                    month: 7,
                    day: 1,
                    minute: 1
                )
            )
        )
        let cutoff = try FinancialDate(
            year: 2026,
            month: 6,
            day: 30
        )
        let period = try FinancialReviewPeriod(
            start: FinancialDate(
                year: 2026,
                month: 6,
                day: 1
            ),
            end: cutoff
        )
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate:
                        beforeMidnight
                ),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt:
                try FinancialDate(
                    year: 2026,
                    month: 5,
                    day: 31
                ).utcStartDate
        )
        let beforeStore = AppStore(
            repository:
                ReviewConsistencyRepository(
                    snapshot: ledger
                ),
            clock:
                ReviewConsistencyClock(
                    value: beforeMidnight
                )
        )
        await beforeStore.load()
        #expect(
            !(await beforeStore
                .startFinancialReview(
                    period: period,
                    timeZone: timeZone
                ))
        )
        #expect(
            beforeStore.snapshot?.revision == 0
        )

        let afterStore = AppStore(
            repository:
                ReviewConsistencyRepository(
                    snapshot: ledger
                ),
            clock:
                ReviewConsistencyClock(
                    value: afterMidnight
                )
        )
        await afterStore.load()
        #expect(
            await afterStore
                .startFinancialReview(
                    period: period,
                    timeZone: timeZone
                )
        )
        let session = try #require(
            afterStore.snapshot?
                .financialReviewSessionHistory
                .sessions.last
        )
        #expect(session.status == .completed)
        #expect(
            await afterStore
                .freezeMonthEndBaseline(
                    cutoff: cutoff,
                    reportingCurrency: .cny,
                    reviewSessionID:
                        session.id,
                    timeZone: timeZone,
                    at: afterMidnight
                )
        )
        #expect(
            afterStore.snapshot?
                .monthEndBaselineHistory
                .effective(
                    cutoff: cutoff,
                    reportingCurrency: .cny
                ) != nil
        )
    }

    @Test(
        "A Shanghai July 1 valuation cannot complete June, while June 30 evidence completes and freezes in the same session time zone"
    )
    @MainActor
    func shanghaiEvidenceBoundaryMatchesFreeze()
        async throws
    {
        let fixture = try makeFixture()
        let shanghai = try #require(
            TimeZone(
                identifier: "Asia/Shanghai"
            )
        )
        var localCalendar =
            Calendar(identifier: .gregorian)
        localCalendar.timeZone = shanghai
        let julyFirst = try #require(
            localCalendar.date(
                from: DateComponents(
                    year: 2026,
                    month: 7,
                    day: 1
                )
            )
        )
        let juneThirtieth =
            try #require(
                localCalendar.date(
                    from: DateComponents(
                        year: 2026,
                        month: 6,
                        day: 30,
                        hour: 12
                    )
                )
            )
        let ledger = try reviewLedger(
            assets: [
                fixture.unassignedAsset,
            ],
            valuations: [
                fixture
                    .unassignedOldValuation,
            ],
            liabilities: [],
            updatedAt:
                fixture.may31.utcStartDate,
            reviewAt: fixture.reviewAt
        )
        let store = AppStore(
            repository:
                ReviewConsistencyRepository(
                    snapshot: ledger
                ),
            clock: ReviewConsistencyClock(
                value: fixture.reviewAt
            )
        )
        await store.load()

        #expect(
            await store.startFinancialReview(
                period: fixture.period,
                timeZone: shanghai
            )
        )
        let started = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: fixture.period
                )
        )
        #expect(
            started.timeZoneIdentifier
                == shanghai.identifier
        )

        let julyValuation = try Valuation(
            assetID:
                fixture.unassignedAsset.id,
            value: Money(
                21_000,
                currency: .cny
            ),
            asOf: julyFirst,
            source: "上海 7 月 1 日零点",
            method: .manual
        )
        await store.updateAsset(
            fixture.unassignedAsset,
            valuation: julyValuation,
            reviewCadence: .monthly
        )
        let stillOpen = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: fixture.period
                )
        )
        #expect(
            store.snapshot?
                .financialReviewProgress(
                    for: stillOpen
                ).remainingAssetIDs
                == [
                    fixture
                        .unassignedAsset.id,
                ]
        )

        let juneValuation = try Valuation(
            assetID:
                fixture.unassignedAsset.id,
            value: Money(
                20_500,
                currency: .cny
            ),
            asOf: juneThirtieth,
            source: "上海 6 月 30 日余额",
            method: .manual
        )
        await store.updateAsset(
            fixture.unassignedAsset,
            valuation: juneValuation,
            reviewCadence: .monthly
        )
        let completed = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.first {
                    $0.id == started.id
                }
        )
        #expect(completed.status == .completed)
        #expect(
            store.snapshot?
                .financialReviewProgress(
                    for: completed
                ).isComplete == true
        )
        #expect(
            await store.freezeMonthEndBaseline(
                cutoff: fixture.cutoff,
                reportingCurrency: .cny,
                reviewSessionID:
                    completed.id,
                // The persisted session zone is the
                // source of truth, even if a caller
                // later supplies another zone.
                timeZone: utc,
                at: fixture.reviewAt
            )
        )
        let fact = try #require(
            store.snapshot?
                .monthEndBaselineHistory
                .effective(
                    cutoff: fixture.cutoff,
                    reportingCurrency: .cny
                )?.assets.first
        )
        #expect(
            fact.valuation?.id
                == juneValuation.id
        )
    }

    @Test(
        "Undoing evidence after review completion keeps the ledger valid, makes the old review stale, and allows a replacement"
    )
    @MainActor
    func undoCompletedReviewEvidenceStartsReplacement()
        async throws
    {
        let fixture = try makeFixture()
        let ledger = try reviewLedger(
            assets: [],
            valuations: [],
            liabilities: [
                fixture.liability,
            ],
            updatedAt:
                fixture.may31.utcStartDate,
            reviewAt: fixture.reviewAt
        )
        let store = AppStore(
            repository:
                ReviewConsistencyRepository(
                    snapshot: ledger
                ),
            clock: ReviewConsistencyClock(
                value: fixture.reviewAt
            )
        )
        await store.load()
        #expect(
            await store.startFinancialReview(
                period: fixture.period,
                timeZone: utc
            )
        )
        let started = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: fixture.period
                )
        )
        #expect(
            started.initialLiabilityIDs
                == [fixture.liability.id]
        )
        let liabilityPreview =
            try store
                .previewLiabilityReconciliation(
                    LiabilityReconciliationInput(
                        liabilityID:
                            fixture.liability.id,
                        asOf: fixture.cutoff,
                        balance:
                            fixture.liability
                                .balance,
                        sourceLabel:
                            "六月月末账单"
                    ),
                    timeZone: utc
                )
        #expect(
            await store
                .confirmLiabilityReconciliation(
                    liabilityPreview
                )
        )
        let completed = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.first {
                    $0.id == started.id
                }
        )
        let completedRevision =
            try #require(
                completed
                    .completionLedgerRevision
            )
        #expect(completed.status == .completed)

        #expect(
            await store.undoReconciliation(
                recordID:
                    liabilityPreview.recordID
            ),
            "Undo failed: \(String(describing: store.lastError))"
        )
        let undoneSnapshot = try #require(
            store.snapshot
        )
        #expect(
            undoneSnapshot.revision
                == completedRevision + 1
        )
        #expect(
            undoneSnapshot
                .financialReviewSessionHistory
                .sessions.first {
                    $0.id == completed.id
                }?.status == .completed
        )
        #expect(
            undoneSnapshot
                .financialReviewProgress(
                    for: completed
                ).isComplete == false
        )
        #expect(
            !(await store
                .freezeMonthEndBaseline(
                    cutoff: fixture.cutoff,
                    reportingCurrency: .cny,
                    reviewSessionID:
                        completed.id,
                    timeZone: utc,
                    at: fixture.reviewAt
                ))
        )
        #expect(
            store.lastError
                == .staleFinancialReview(
                    expected:
                        completedRevision,
                    actual:
                        undoneSnapshot
                            .revision
                )
        )

        #expect(
            await store.startFinancialReview(
                period: fixture.period,
                timeZone: utc
            )
        )
        let replacement = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: fixture.period
                )
        )
        #expect(replacement.id != completed.id)
        #expect(
            replacement.sourceLedgerRevision
                == undoneSnapshot.revision
        )
    }

    @Test(
        "An August review of June USD facts completes and freezes after saving a dated manual cutoff FX rate"
    )
    @MainActor
    func foreignCurrencyEvidenceRequiresCutoffFX()
        async throws
    {
        let fixture = try makeFixture()
        let account = try Account(
            name: "美元退休账户",
            type: .bank,
            baseCurrency: .usd,
            purpose: .retirement,
            accessibility: .restricted
        )
        let accountAsset = try Asset(
            name: "账户美元现金",
            category: .cash,
            market: .notApplicable,
            currency: .usd,
            liquidity: .high,
            accountID: account.id
        )
        let unassignedAsset = try Asset(
            name: "美元备用金",
            category: .cash,
            market: .notApplicable,
            currency: .usd,
            liquidity: .high
        )
        let liability = try Liability(
            name: "美元信用卡",
            kind: .creditCard,
            balance: Money(
                500,
                currency: .usd
            ),
            annualInterestRate: .zero
        )
        let accountOldValuation =
            try Valuation(
                assetID: accountAsset.id,
                value: Money(
                    1_000,
                    currency: .usd
                ),
                asOf:
                    fixture.may31
                        .utcStartDate,
                source: "五月美元余额",
                method: .manual
            )
        let assetOldValuation =
            try Valuation(
                assetID:
                    unassignedAsset.id,
                value: Money(
                    2_000,
                    currency: .usd
                ),
                asOf:
                    fixture.may31
                        .utcStartDate,
                source: "五月美元估值",
                method: .manual
            )
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [
                    accountAsset,
                    unassignedAsset,
                ],
                liabilities: [liability],
                valuations: [
                    accountOldValuation,
                    assetOldValuation,
                ]
            ),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate:
                        fixture.reviewAt
                ),
            reportingCurrency: .cny,
            accounts: [account],
            revision: 0,
            updatedAt:
                fixture.may31
                    .utcStartDate
        )
        let store = AppStore(
            repository:
                ReviewConsistencyRepository(
                    snapshot: ledger
                ),
            clock: ReviewConsistencyClock(
                value: fixture.reviewAt
            )
        )
        await store.load()
        #expect(
            await store.startFinancialReview(
                period: fixture.period,
                timeZone: utc
            )
        )
        let started = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: fixture.period
                )
        )
        #expect(
            started.initialAccountIDs
                == [account.id]
        )
        #expect(
            started.initialAssetIDs
                == [unassignedAsset.id]
        )
        #expect(
            started.initialLiabilityIDs
                == [liability.id]
        )

        let accountPreview =
            try store
                .previewManualCashReconciliation(
                    ManualCashReconciliationInput(
                        accountID: account.id,
                        asOf: fixture.cutoff,
                        balance: Money(
                            1_100,
                            currency: .usd
                        )
                    ),
                    timeZone: utc
                )
        #expect(
            await store
                .confirmManualCashReconciliation(
                    accountPreview
                )
        )
        let assetValuation = try Valuation(
            assetID: unassignedAsset.id,
            value: Money(
                2_100,
                currency: .usd
            ),
            asOf:
                fixture.cutoff.utcStartDate,
            source: "六月美元估值",
            method: .manual
        )
        await store.updateAsset(
            unassignedAsset,
            valuation: assetValuation,
            reviewCadence: .monthly
        )
        let liabilityPreview =
            try store
                .previewLiabilityReconciliation(
                    LiabilityReconciliationInput(
                        liabilityID:
                            liability.id,
                        asOf: fixture.cutoff,
                        balance: Money(
                            450,
                            currency: .usd
                        ),
                        sourceLabel:
                            "六月美元账单"
                    ),
                    timeZone: utc
                )
        #expect(
            await store
                .confirmLiabilityReconciliation(
                    liabilityPreview
                )
        )

        let withoutFX = try #require(
            store.snapshot
        )
        let stillOpen = try #require(
            withoutFX
                .financialReviewSessionHistory
                .openSession(
                    for: fixture.period
                )
        )
        let blockedProgress =
            withoutFX
                .financialReviewProgress(
                    for: stillOpen
                )
        #expect(
            blockedProgress
                .remainingAccountIDs
                == [account.id]
        )
        #expect(
            blockedProgress
                .remainingAssetIDs
                == [unassignedAsset.id]
        )
        #expect(
            blockedProgress
                .remainingLiabilityIDs
                == [liability.id]
        )

        let rate = try ExchangeRate(
            base: .usd,
            quote: .cny,
            rate: 7,
            asOf:
                fixture.cutoff
                    .utcStartDate,
            source: "六月月末参考汇率"
        )
        #expect(
            await store
                .recordManualExchangeRate(
                    rate
                )
        )
        let withFX = try #require(
            store.snapshot
        )
        #expect(
            withFX.revision
                == withoutFX.revision + 1
        )
        #expect(
            withFX.exchangeRateBook
                .rates.contains(rate)
        )
        let completed = try #require(
            withFX
                .financialReviewSessionHistory
                .sessions.first {
                    $0.id == started.id
                }
        )
        #expect(completed.status == .completed)
        #expect(
            completed
                .completionLedgerRevision
                == withFX.revision
        )

        #expect(
            await store
                .freezeMonthEndBaseline(
                    cutoff: fixture.cutoff,
                    reportingCurrency: .cny,
                    reviewSessionID:
                        completed.id,
                    timeZone: utc,
                    at: withFX.updatedAt
                )
        )
        #expect(
            store.snapshot?
                .monthEndBaselineHistory
                .effective(
                    cutoff: fixture.cutoff,
                    reportingCurrency: .cny
                )?.status == .complete
        )
    }

    @Test(
        "A due retirement child valuation routes to editing, then explicit account fact confirmation completes the review"
    )
    @MainActor
    func unsupportedAccountChildThenConfirmation()
        async throws
    {
        let fixture = try makeFixture()
        let account = try Account(
            name: "退休账户",
            type: .retirement,
            baseCurrency: .cny,
            purpose: .retirement,
            accessibility: .restricted
        )
        let asset = try Asset(
            name: "退休账户资产",
            category: .pension,
            market: .notApplicable,
            currency: .cny,
            liquidity: .low,
            accountID: account.id
        )
        let oldValuation = try Valuation(
            assetID: asset.id,
            value: Money(
                300_000,
                currency: .cny
            ),
            asOf:
                fixture.may31.utcStartDate,
            source: "五月估值",
            method: .manual
        )
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [asset],
                valuations: [oldValuation]
            ),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate:
                        fixture.reviewAt
                ),
            reportingCurrency: .cny,
            reviewCadenceHistory:
                ReviewCadenceHistory(
                    settings: [
                        try ReviewCadenceSetting(
                            subjectID: account.id,
                            subjectKind:
                                .account,
                            version: 1,
                            cadence: .monthly,
                            configuredAt:
                                fixture.may31
                                    .utcStartDate
                        ),
                    ]
                ),
            accounts: [account],
            revision: 0,
            updatedAt:
                fixture.may31.utcStartDate
        )
        let store = AppStore(
            repository:
                ReviewConsistencyRepository(
                    snapshot: ledger
                ),
            clock: ReviewConsistencyClock(
                value: fixture.reviewAt
            )
        )
        await store.load()
        #expect(
            await store.startFinancialReview(
                period: fixture.period,
                timeZone: utc
            )
        )
        let started = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: fixture.period
                )
        )
        let startedSnapshot =
            try #require(
                store.snapshot
            )
        #expect(
            FinancialReviewEvidenceActionResolver()
                .resolve(
                    subject:
                        FinancialReviewSubject(
                            kind: .account,
                            id: account.id
                    ),
                    review: started,
                    snapshot:
                        startedSnapshot,
                    availableAt:
                        fixture.reviewAt
                )
                == .target(
                    .assetValuation(
                        asset.id
                    )
                )
        )

        let cutoffValuation = try Valuation(
            assetID: asset.id,
            value: Money(
                310_000,
                currency: .cny
            ),
            asOf:
                fixture.cutoff.utcStartDate,
            source: "六月估值",
            method: .manual
        )
        await store.updateAsset(
            asset,
            valuation: cutoffValuation,
            reviewCadence: nil
        )
        let awaitingConfirmation =
            try #require(
                store.snapshot?
                    .financialReviewSessionHistory
                    .openSession(
                        for: fixture.period
                    )
            )
        #expect(
            store.snapshot?
                .financialReviewProgress(
                    for:
                        awaitingConfirmation
                ).remainingAccountIDs
                == [account.id]
        )
        #expect(
            await store
                .confirmFinancialReviewFact(
                    sessionID:
                        awaitingConfirmation.id,
                    accountID: account.id,
                    timeZone: utc
                )
        )
        let completed = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.first {
                    $0.id
                        == started.id
                }
        )
        #expect(
            completed.status == .completed
        )
        #expect(
            completed.confirmations
                .map(\.subjectKind)
                == [.account]
        )
    }

    @Test(
        "A cadence due exactly on the cutoff is due rather than carried forward as not due"
    )
    func cutoffDayIsDue() throws {
        let fixture = try makeFixture()
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [
                    fixture
                        .unassignedAsset,
                ],
                valuations: [
                    fixture
                        .unassignedOldValuation,
                ]
            ),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate:
                        fixture.reviewAt
                ),
            reportingCurrency: .cny,
            reviewCadenceHistory:
                ReviewCadenceHistory(
                    settings: [
                        try ReviewCadenceSetting(
                            subjectID:
                                fixture
                                    .unassignedAsset
                                    .id,
                            subjectKind:
                                .unassignedAsset,
                            version: 1,
                            cadence: .monthly,
                            configuredAt:
                                fixture
                                    .may31
                                    .utcStartDate
                        ),
                    ]
                ),
            revision: 0,
            updatedAt:
                fixture.may31
                    .utcStartDate
        )

        let baseline =
            try MonthEndBaselineBuilder()
                .build(
                    ledger: ledger,
                    cutoff: fixture.cutoff,
                    reportingCurrency: .cny,
                    createdAt:
                        fixture.reviewAt
                )

        #expect(
            baseline.assets.first?.status
                == .due
        )
        #expect(
            baseline.status == .incomplete
        )
    }

    private func reviewLedger(
        assets: [Asset],
        valuations: [Valuation],
        liabilities: [Liability],
        updatedAt: Date,
        reviewAt: Date
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(
                assets: assets,
                liabilities: liabilities,
                valuations: valuations
            ),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: reviewAt
                ),
            reportingCurrency: .cny,
            liabilityBalanceHistory: .empty,
            revision: 0,
            updatedAt: updatedAt
        )
    }

    private func replacing(
        exchangeRateBook: ExchangeRateBook,
        in snapshot: LedgerSnapshot,
        updatedAt: Date
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: snapshot.portfolio,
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
                snapshot
                    .longTermWealthHistory,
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
                snapshot
                    .referencedAccountIDs,
            revision: snapshot.revision + 1,
            updatedAt: updatedAt,
            restoredHistorySourceRevisionCeiling:
                snapshot
                    .restoredHistorySourceRevisionCeiling,
            restoredHistorySourceUpdatedAt:
                snapshot
                    .restoredHistorySourceUpdatedAt
        )
    }

    @MainActor
    private func recordCutoffLiabilityBalance(
        in store: AppStore,
        fixture: ReviewConsistencyFixture
    ) async throws -> UUID {
        let preview =
            try store
                .previewLiabilityReconciliation(
                    LiabilityReconciliationInput(
                        liabilityID:
                            fixture.liability.id,
                        asOf: fixture.cutoff,
                        balance:
                            fixture.liability
                                .balance,
                        sourceLabel:
                            "六月月末账单"
                    ),
                    timeZone: utc
                )
        #expect(
            await store
                .confirmLiabilityReconciliation(
                    preview
                )
        )
        return preview.observation.id
    }

    private func makeFixture() throws
        -> ReviewConsistencyFixture
    {
        let may31 = try FinancialDate(
            year: 2026,
            month: 5,
            day: 31
        )
        let cutoff = try FinancialDate(
            year: 2026,
            month: 6,
            day: 30
        )
        let july31 = try FinancialDate(
            year: 2026,
            month: 7,
            day: 31
        )
        let reviewAt = try FinancialDate(
            year: 2026,
            month: 8,
            day: 3
        ).utcStartDate
        let period = try FinancialReviewPeriod(
            start: FinancialDate(
                year: 2026,
                month: 6,
                day: 1
            ),
            end: cutoff
        )
        let account = try Account(
            name: "工资账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility:
                .immediatelyAvailable
        )
        let accountAsset = try Asset(
            name: "账户现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: account.id
        )
        let unassignedAsset = try Asset(
            name: "备用现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let liability = try Liability(
            name: "信用卡待还",
            kind: .creditCard,
            balance: Money(
                3_800,
                currency: .cny
            ),
            annualInterestRate: .zero
        )
        let accountOldValuation =
            try Valuation(
                assetID: accountAsset.id,
                value: Money(
                    80_000,
                    currency: .cny
                ),
                asOf: may31.utcStartDate,
                source: "五月余额",
                method: .manual
            )
        let accountFutureValuation =
            try Valuation(
                assetID: accountAsset.id,
                value: Money(
                    81_000,
                    currency: .cny
                ),
                asOf:
                    july31.utcStartDate,
                source: "七月余额",
                method: .manual
            )
        let unassignedOldValuation =
            try Valuation(
                assetID:
                    unassignedAsset.id,
                value: Money(
                    20_000,
                    currency: .cny
                ),
                asOf: may31.utcStartDate,
                source: "五月估值",
                method: .manual
            )
        let unassignedFutureValuation =
            try Valuation(
                assetID:
                    unassignedAsset.id,
                value: Money(
                    24_000,
                    currency: .cny
                ),
                asOf:
                    july31.utcStartDate,
                source: "七月估值",
                method: .manual
            )
        let accountSnapshot =
            try ReconciliationSnapshot(
                accountID: account.id,
                asOf: july31,
                balance:
                    accountFutureValuation
                        .value,
                sourceType: .manualCash
            )
        let accountChange =
            try ReconciliationCandidateChange(
                asset: accountAsset,
                valuation:
                    accountFutureValuation,
                createsAsset: false,
                previousBalance:
                    accountOldValuation.value,
                previousEvidenceDate:
                    may31.utcStartDate,
                balanceDifference:
                    try accountFutureValuation
                        .value.subtracting(
                            accountOldValuation
                                .value
                        ),
                reconciliationDate:
                    july31
            )
        let futureAccountRecord =
            try ReconciliationRecord(
                id: UUID(),
                accountID: account.id,
                status: .reconciled,
                snapshot: accountSnapshot,
                confirmedChange:
                    accountChange,
                sourceLedgerRevision: 0,
                resultLedgerRevision: 1,
                createdAt:
                    july31.utcStartDate
            )
        let liabilityOldObservation =
            try LiabilityBalanceObservation(
                liabilityID: liability.id,
                asOf: may31,
                balance: liability.balance,
                sourceType: .creation,
                sourceLabel: nil,
                createdAt:
                    may31.utcStartDate
            )
        let liabilityFutureObservation =
            try LiabilityBalanceObservation(
                liabilityID: liability.id,
                asOf: july31,
                balance: liability.balance,
                sourceType:
                    .manualReconciliation,
                sourceLabel: "七月账单",
                createdAt:
                    july31.utcStartDate
            )
        let futureLiabilityRecord =
            try LiabilityReconciliationRecord(
                liabilityID: liability.id,
                observationID:
                    liabilityFutureObservation.id,
                previousObservationID:
                    liabilityOldObservation.id,
                balanceDifference:
                    Money.zero(
                        currency: .cny
                    ),
                sourceLedgerRevision: 1,
                resultLedgerRevision: 2,
                createdAt:
                    july31.utcStartDate
            )
        let settings =
            try [
                ReviewCadenceSetting(
                    subjectID: account.id,
                    subjectKind: .account,
                    version: 1,
                    cadence: .monthly,
                    configuredAt:
                        may31.utcStartDate
                ),
                ReviewCadenceSetting(
                    subjectID:
                        unassignedAsset.id,
                    subjectKind:
                        .unassignedAsset,
                    version: 1,
                    cadence: .monthly,
                    configuredAt:
                        may31.utcStartDate
                ),
                ReviewCadenceSetting(
                    subjectID:
                        liability.id,
                    subjectKind: .liability,
                    version: 1,
                    cadence: .monthly,
                    configuredAt:
                        may31.utcStartDate
                ),
            ]
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [
                    accountAsset,
                    unassignedAsset,
                ],
                liabilities: [liability],
                valuations: [
                    accountOldValuation,
                    accountFutureValuation,
                    unassignedOldValuation,
                    unassignedFutureValuation,
                ]
            ),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate:
                        july31.utcStartDate
                ),
            reportingCurrency: .cny,
            reconciliationHistory:
                ReconciliationHistory(
                    records: [
                        futureAccountRecord,
                    ]
                ),
            liabilityBalanceHistory:
                LiabilityBalanceHistory(
                    observations: [
                        liabilityOldObservation,
                        liabilityFutureObservation,
                    ],
                    reconciliationRecords: [
                        futureLiabilityRecord,
                    ]
                ),
            reviewCadenceHistory:
                ReviewCadenceHistory(
                    settings: settings
                ),
            accounts: [account],
            revision: 2,
            updatedAt:
                july31.utcStartDate
        )
        return ReviewConsistencyFixture(
            ledger: ledger,
            period: period,
            cutoff: cutoff,
            may31: may31,
            reviewAt: reviewAt,
            account: account,
            accountAsset: accountAsset,
            unassignedAsset:
                unassignedAsset,
            liability: liability,
            accountOldValuation:
                accountOldValuation,
            unassignedOldValuation:
                unassignedOldValuation,
            unassignedFutureValuation:
                unassignedFutureValuation,
            liabilityOldObservation:
                liabilityOldObservation
        )
    }
}

private struct ReviewConsistencyFixture {
    let ledger: LedgerSnapshot
    let period: FinancialReviewPeriod
    let cutoff: FinancialDate
    let may31: FinancialDate
    let reviewAt: Date
    let account: Account
    let accountAsset: Asset
    let unassignedAsset: Asset
    let liability: Liability
    let accountOldValuation: Valuation
    let unassignedOldValuation:
        Valuation
    let unassignedFutureValuation:
        Valuation
    let liabilityOldObservation:
        LiabilityBalanceObservation
}
