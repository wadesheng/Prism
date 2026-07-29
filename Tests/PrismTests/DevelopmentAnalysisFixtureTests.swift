import Foundation
import Testing
@testable import Prism

@Suite("Development release scenarios")
struct DevelopmentAnalysisFixtureTests {
    @Test(
        "Named and legacy environments resolve only supported scenarios"
    )
    func environmentSelection() {
        #expect(
            DevelopmentAnalysisFixture.scenario(
                environment: [
                    DevelopmentAnalysisFixture
                        .scenarioEnvironmentKey:
                        "empty",
                ]
            ) == .empty
        )
        #expect(
            DevelopmentAnalysisFixture.scenario(
                environment: [
                    DevelopmentAnalysisFixture
                        .scenarioEnvironmentKey:
                        "cloud-unavailable",
                ]
            ) == .cloudUnavailable
        )
        #expect(
            DevelopmentAnalysisFixture.scenario(
                environment: [
                    DevelopmentAnalysisFixture
                        .scenarioEnvironmentKey:
                        "monthly-review",
                ]
            ) == .monthlyReview
        )
        #expect(
            DevelopmentAnalysisFixture.scenario(
                environment: [
                    DevelopmentAnalysisFixture
                        .legacyEnvironmentKey:
                        "1",
                ]
            ) == .complete
        )
        #expect(
            DevelopmentAnalysisFixture.scenario(
                environment: [
                    DevelopmentAnalysisFixture
                        .scenarioEnvironmentKey:
                        "unsupported",
                ]
            ) == nil
        )
    }

    @Test(
        "Five scenarios provide deterministic visible ledger states"
    )
    func scenarioSnapshots() throws {
        let empty =
            try DevelopmentAnalysisFixture
                .snapshot(for: .empty)
        #expect(empty.portfolio.activeAssets.isEmpty)
        #expect(
            empty.portfolio
                .activeLiabilities.isEmpty
        )
        let emptyProgress = try #require(
            empty.onboardingProgress
        )
        #expect(emptyProgress.step == 0)
        #expect(emptyProgress.path == nil)

        let partial =
            try DevelopmentAnalysisFixture
                .snapshot(for: .partial)
        #expect(
            partial.portfolio
                .activeAssets.count == 1
        )
        #expect(
            partial.portfolio
                .valuations.isEmpty
        )
        #expect(
            DataCompletionPresenter().items(
                for: partial,
                referenceDate:
                    PreviewData
                        .completeAnalysisReferenceDate
            ).contains {
                $0.requirement == .blocking
                    && !$0.actionTitle.isEmpty
                    && !$0
                        .completionCondition
                        .isEmpty
            }
        )

        let complete =
            try DevelopmentAnalysisFixture
                .snapshot(for: .complete)
        #expect(
            complete.portfolio
                .activeAssets.count >= 3
        )
        #expect(
            complete.longTermWealthHistory
                .primaryScenarioVersionID
                != nil
        )

        let stale =
            try DevelopmentAnalysisFixture
                .snapshot(for: .stale)
        #expect(
            DataCompletionPresenter().items(
                for: stale,
                referenceDate:
                    PreviewData
                        .completeAnalysisReferenceDate
            ).contains {
                $0.status == .pendingUpdate
            }
        )

        let cloudUnavailable =
            try DevelopmentAnalysisFixture
                .snapshot(
                    for: .cloudUnavailable
                )
        #expect(
            cloudUnavailable.portfolio
                == complete.portfolio
        )
        #expect(
            cloudUnavailable
                .reportingCurrency
                == complete.reportingCurrency
        )
        #expect(
            cloudUnavailable.revision
                == complete.revision
        )
        #expect(
            DevelopmentReleaseScenario
                .cloudUnavailable
                .forcesCloudUnavailable
        )
        #expect(
            !DevelopmentReleaseScenario
                .complete
                .forcesCloudUnavailable
        )
    }

    @Test(
        "Complete Debug reset keeps planning results current and the analysis summary complete"
    )
    @MainActor
    func completeResetPreservesDerivedResults()
        async throws
    {
        let now = PreviewData
            .completeAnalysisReferenceDate
        let empty = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate:
                        now.addingTimeInterval(
                            -60
                        )
            ),
            reportingCurrency: .cny,
            revision: 41,
            updatedAt:
                now.addingTimeInterval(-60)
        )
        let store = AppStore(
            repository:
                InMemoryLedgerRepository(
                    snapshot: empty
                ),
            clock:
                DevelopmentScenarioClock(
                    value: now
                )
        )
        await store.load()

        #expect(
            await DevelopmentAnalysisFixture
                .resetLedger(
                    in: store,
                    to: .complete
                )
        )
        let restored = try #require(
            store.snapshot
        )
        #expect(restored.revision == 42)
        let analysisDate = try #require(
            FinancialDate.businessDate(
                from: now,
                timeZone: .gmt
            )
        )
        let forecast = try #require(
            restored.cashSafetyForecastHistory
                .forecasts.last
        )
        #expect(
            forecast.analysisDate
                == analysisDate
        )
        #expect(
            forecast.reportingCurrency
                == restored.reportingCurrency
        )
        #expect(
            forecast.baselineID
                == restored
                .monthEndBaselineHistory
                .baselines.last?.id
        )
        #expect(
            Set(forecast.eventVersionIDs)
                == Set(
                    restored
                        .expectedCashEventHistory
                        .latest.map(\.id)
                )
        )
        #expect(
            forecast.sourceLedgerRevision
                == restored.revision
        )
        #expect(
            CashSafetyForecastSelector()
                .availability(
                    in: restored,
                    referenceDate: now,
                    timeZone: .gmt
                )
                == .current(forecast)
        )

        let primaryID = try #require(
            restored.longTermWealthHistory
                .primaryScenarioVersionID
        )
        let primaryScenario = try #require(
            restored.longTermWealthHistory
                .scenarios.first {
                    $0.id == primaryID
                }
        )
        let primaryProjection = try #require(
            restored.longTermWealthHistory
                .projections.last {
                    $0.scenarioVersionID
                        == primaryID
                }
        )
        let primaryBaseline = try #require(
            restored.monthEndBaselineHistory
                .baselines.first {
                    $0.id
                        == primaryScenario
                        .baselineID
                }
        )
        #expect(
            primaryBaseline.sourceLedgerRevision
                == restored.revision
        )
        #expect(
            primaryScenario
                .sourceLedgerRevision
                == restored.revision
        )
        #expect(
            primaryProjection
                .sourceLedgerRevision
                == restored.revision
        )
        let dashboard =
            DashboardPresenter().present(
                restored,
                referenceDate: now
            )
        #expect(
            dashboard.cashSafety?.forecastID
                == forecast.id
        )
        #expect(
            !dashboard
                .cashSafetyNeedsRecalculation
        )
        #expect(
            dashboard.longTerm?
                .scenarioVersionID
                == primaryID
        )
        #expect(
            dashboard.longTerm?.status
                != .notGenerated
        )

        let evidence =
            try PreviewData
                .completeAnalysisEvidence(
                    snapshot: restored,
                    referenceDate: now
                )
        let report = try AnalysisPipeline().run(
            ledger: restored,
            referenceDate: now,
            staleAfterDays: 30,
            evidence: evidence
        )
        let completionItems =
            DataCompletionPresenter().items(
                for: restored,
                referenceDate: now,
                analysisEvidence: evidence
            )
        let planningFreshnessReminders =
            FinancialReminderEngine().evaluate(
                ledger: restored,
                referenceDate: now,
                timeZone: .gmt
            ).filter {
                $0.kind == .cashForecastStale
                    || $0.kind
                        == .longTermBaselineStale
                    || $0.kind
                        == .longTermScenarioReview
            }
        let summary =
            AnalysisSummaryPresenter().present(
                report: report,
                ledger: restored,
                dataCompletionItems:
                    completionItems,
                reminders:
                    planningFreshnessReminders
            )
        #expect(report.status == .complete)
        #expect(completionItems.isEmpty)
        #expect(
            planningFreshnessReminders
                .isEmpty
        )
        #expect(summary.state == .complete)
    }

    @Test(
        "Monthly-review scenario can complete review and freeze a new baseline"
    )
    @MainActor
    func monthlyReviewJourney() async throws {
        let snapshot =
            try DevelopmentAnalysisFixture
                .snapshot(
                    for: .monthlyReview
                )
        let now = Date(
            timeIntervalSince1970:
                1_785_300_000
        )
        let store = AppStore(
            repository:
                InMemoryLedgerRepository(
                    snapshot: snapshot
                ),
            clock:
                DevelopmentScenarioClock(
                    value: now
                )
        )
        await store.load()
        let period =
            try FinancialReviewPeriod(
                start: FinancialDate(
                    year: 2026,
                    month: 6,
                    day: 1
                ),
                end: FinancialDate(
                    year: 2026,
                    month: 6,
                    day: 30
                )
            )
        let timeZone = try #require(
            TimeZone(
                identifier:
                    "Asia/Shanghai"
            )
        )

        #expect(
            await store.startFinancialReview(
                period: period,
                timeZone: timeZone
            )
        )
        var session = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(for: period)
        )
        var progress = try #require(
            store.snapshot?
                .financialReviewProgress(
                    for: session
                )
        )
        #expect(progress.totalCount == 3)
        #expect(progress.completedCount == 0)

        #expect(
            await store
                .confirmFinancialReviewFact(
                    sessionID: session.id,
                    accountID:
                        try #require(
                            session
                                .initialAccountIDs
                                .first
                        )
                )
        )
        #expect(
            await store
                .confirmFinancialReviewAssetFact(
                    sessionID: session.id,
                    assetID:
                        try #require(
                            session
                                .initialAssetIDs
                                .first
                        )
                )
        )
        let liabilityID = try #require(
            session.initialLiabilityIDs.first
        )
        let liability = try #require(
            store.snapshot?.portfolio
                .liabilities.first {
                    $0.id == liabilityID
                }
        )
        let liabilityPreview =
            try store
                .previewLiabilityReconciliation(
                    LiabilityReconciliationInput(
                        liabilityID:
                            liability.id,
                        asOf: period.end,
                        balance: Money(
                            liability.balance.amount
                                - 1_000,
                            currency:
                                liability.balance
                                    .currency
                        ),
                        sourceLabel:
                            "六月月末复核"
                    ),
                    timeZone: timeZone
                )
        #expect(
            await store
                .confirmLiabilityReconciliation(
                    liabilityPreview
                )
        )

        session = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.first {
                    $0.id == session.id
                }
        )
        progress = try #require(
            store.snapshot?
                .financialReviewProgress(
                    for: session
                )
        )
        #expect(session.status == .completed)
        #expect(progress.isComplete)
        #expect(
            await store.freezeMonthEndBaseline(
                cutoff: period.end,
                reportingCurrency: .cny,
                reviewSessionID: session.id,
                at: now
            )
        )
        #expect(
            store.snapshot?
                .monthEndBaselineHistory
                .baselines.last?.status
                == .complete
        )
    }
}

private struct DevelopmentScenarioClock:
    AppClock
{
    let value: Date

    func now() -> Date {
        value
    }
}
