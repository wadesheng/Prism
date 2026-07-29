import Foundation
import Testing
@testable import Prism

private struct ReleaseScenarioClock:
    AppClock
{
    let value: Date
    func now() -> Date { value }
}

@Suite("ReleaseScenarioJourneyTests")
struct ReleaseScenarioJourneyTests {
    private let referenceDate =
        PreviewData.completeAnalysisReferenceDate
    private let fixedScenarios:
        [DevelopmentReleaseScenario] = [
            .empty,
            .partial,
            .complete,
            .stale,
            .cloudUnavailable,
        ]

    @Test(
        "Five fixed release scenarios keep local conclusions and actions usable"
    )
    func scenarioMatrix() throws {
        let empty = try emptySnapshot()
        #expect(
            empty.portfolio.activeAssets
                .isEmpty
        )
        #expect(
            !hasFirstUsefulFact(empty)
        )

        let partial = try partialSnapshot()
        let partialItems =
            DataCompletionPresenter().items(
                for: partial,
                referenceDate: referenceDate
            )
        #expect(
            partialItems.contains {
                $0.requirement == .blocking
                    && !$0.actionTitle.isEmpty
                    && !$0
                        .completionCondition
                        .isEmpty
            }
        )
        #expect(
            partialItems.contains {
                if case .assetValuation =
                    $0.destination {
                    return true
                }
                return false
            }
        )

        let complete =
            try PreviewData
                .completeAnalysisSnapshot()
        let evidence =
            try PreviewData
                .completeAnalysisEvidence(
                    snapshot: complete,
                    referenceDate:
                        referenceDate
                )
        let completeReport =
            try AnalysisPipeline().run(
                ledger: complete,
                referenceDate: referenceDate,
                staleAfterDays: 30,
                evidence: evidence
            )
        let completeSummary =
            AnalysisSummaryPresenter().present(
                report: completeReport,
                ledger: complete,
                dataCompletionItems:
                    DataCompletionPresenter()
                    .items(
                        for: complete,
                        referenceDate:
                            referenceDate,
                        analysisEvidence:
                            evidence
                    ),
                reminders: []
            )
        #expect(
            !completeSummary.conclusion
                .isEmpty
        )
        #expect(
            completeSummary.issues.count <= 3
        )
        #expect(
            complete.longTermWealthHistory
                .primaryScenarioVersionID
                != nil
        )
        #expect(
            !complete.longTermWealthHistory
                .projections.isEmpty
        )

        let staleReference =
            referenceDate.addingTimeInterval(
                90 * 86_400
            )
        let staleItems =
            DataCompletionPresenter().items(
                for: complete,
                referenceDate: staleReference
            )
        #expect(
            staleItems.contains {
                $0.status == .pendingUpdate
                    && !$0.actionTitle.isEmpty
                    && !$0
                        .completionCondition
                        .isEmpty
            }
        )

        let cloudUnavailable =
            AdvisorAnalysisPresentation
                .message(
                    for: .serviceUnavailable
                )
        #expect(
            cloudUnavailable.contains(
                "本地分析不受影响"
            )
        )
        #expect(
            DashboardPresenter().present(
                complete,
                referenceDate:
                    referenceDate
            ).netWorth != .unavailable(
                .calculationFailed
            )
        )
    }

    @Test(
        "Each fixed scenario supports commands, search, deep-link return, and an explicit chart outcome"
    )
    @MainActor
    func interactionAcceptanceMatrix()
        throws
    {
        for scenario in fixedScenarios {
            let snapshot =
                try DevelopmentAnalysisFixture
                    .snapshot(for: scenario)

            try verifyKeyboardCommands(
                scenario: scenario,
                snapshot: snapshot
            )
            try verifySearch(
                scenario: scenario,
                snapshot: snapshot
            )
            try verifyDeepLinkAndReturn(
                scenario: scenario,
                snapshot: snapshot
            )
            try verifyChartOutcome(
                scenario: scenario,
                snapshot: snapshot
            )
        }
    }

    @Test(
        "The long-Chinese fixture exercises searchable presentation at minimum-window layout bounds"
    )
    func longChineseMinimumWindowContract()
        throws
    {
        let snapshot =
            try DevelopmentAnalysisFixture
                .snapshot(for: .partial)
        let asset = try #require(
            snapshot.portfolio
                .activeAssets.first
        )
        #expect(asset.name.count >= 30)

        let searchPresentation =
            AssetWorkspacePresenter().present(
                snapshot,
                query: "长中文、最小窗口",
                referenceDate:
                    referenceDate
            )
        #expect(
            searchPresentation
                .visibleAssets.map(\.id)
                == [asset.id]
        )

        let completionItem =
            try #require(
                DataCompletionPresenter()
                    .items(
                        for: snapshot,
                        referenceDate:
                            referenceDate
                    )
                    .first {
                        $0.destination
                            == .assetValuation(
                                asset.id
                            )
                    }
            )
        #expect(
            completionItem.title
                .contains(asset.name)
        )
        #expect(
            !completionItem.actionTitle
                .isEmpty
        )
        #expect(
            !completionItem
                .completionCondition
                .isEmpty
        )

        #expect(
            PlansWorkspaceLayout.supportsSplit(
                windowWidth: 980,
                navigationWidth: 274
            )
        )
        #expect(
            LongTermWealthChartAxisPresentation
                .annualTableMinimumWidth
                <= PlansWorkspaceLayout
                    .detailMinimumWidth
        )
        #expect(
            AssetEditorLayout.width
                < 980
        )
    }

    @Test(
        "A first fact can continue through completion, review, month end, and report archive"
    )
    @MainActor
    func completeJourney() async throws {
        let utc = try #require(
            TimeZone(secondsFromGMT: 0)
        )
        var calendar = Calendar(
            identifier: .gregorian
        )
        calendar.timeZone = utc
        let valuationDate = try #require(
            calendar.date(
                from: DateComponents(
                    year: 2026,
                    month: 7,
                    day: 31
                )
            )
        )
        let reviewDate = try #require(
            calendar.date(
                from: DateComponents(
                    year: 2026,
                    month: 9,
                    day: 1
                )
            )
        )
        let initial = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate:
                        valuationDate
                ),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: valuationDate
        )
        let store = AppStore(
            repository:
                InMemoryLedgerRepository(
                    snapshot: initial
                ),
            clock: ReleaseScenarioClock(
                value: reviewDate
            )
        )
        await store.load()
        #expect(
            await store.setOnboardingProgress(
                OnboardingProgress(
                    step: 2,
                    path: .manual
                )
            )
        )
        let asset = try Asset(
            name: "首项应急储备",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let valuation = try Valuation(
            assetID: asset.id,
            value: Money(
                210_000,
                currency: .cny
            ),
            asOf: valuationDate,
            source: "发布旅程",
            method: .manual
        )
        await store.addAsset(
            asset,
            initialValuation: valuation,
            reviewCadence: .monthly
        )
        #expect(
            hasFirstUsefulFact(
                try #require(store.snapshot)
            )
        )
        #expect(
            await store.completeOnboarding(
                reportingCurrency: .cny
            )
        )
        #expect(
            store.snapshot?
                .onboardingProgress == nil
        )

        let current =
            try #require(store.snapshot)
        let completionItems =
            DataCompletionPresenter().items(
                for: current,
                referenceDate: reviewDate
            )
        #expect(
            completionItems
                .filter {
                    $0.requirement == .blocking
                }
                .allSatisfy {
                    !$0.actionTitle.isEmpty
                        && !$0
                            .completionCondition
                            .isEmpty
                }
        )
        let report =
            try AnalysisPipeline().run(
                ledger: current,
                referenceDate: reviewDate,
                staleAfterDays: 30,
                evidence: .empty
            )
        let summary =
            AnalysisSummaryPresenter().present(
                report: report,
                ledger: current,
                dataCompletionItems:
                    completionItems,
                reminders: []
            )
        #expect(
            summary.conclusion.contains(
                "210,000"
            )
        )
        #expect(summary.issues.count <= 3)

        let period =
            try FinancialReviewPeriod(
                start: FinancialDate(
                    year: 2026,
                    month: 8,
                    day: 1
                ),
                end: FinancialDate(
                    year: 2026,
                    month: 8,
                    day: 31
                )
            )
        #expect(
            await store.startFinancialReview(
                period: period,
                timeZone: utc
            )
        )
        let session = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(for: period)
        )
        let initialProgress =
            try #require(store.snapshot)
                .financialReviewProgress(
                    for: session
                )
        #expect(initialProgress.totalCount == 1)
        #expect(
            initialProgress.completedCount == 0
        )
        #expect(
            await store
                .confirmFinancialReviewAssetFact(
                    sessionID: session.id,
                    assetID: asset.id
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
            await store.freezeMonthEndBaseline(
                cutoff: period.end,
                reportingCurrency: .cny,
                reviewSessionID:
                    completed.id,
                at: reviewDate
            )
        )
        let baseline = try #require(
            store.snapshot?
                .monthEndBaselineHistory
                .baselines.last
        )
        #expect(baseline.status == .complete)
        #expect(
            await store
                .generatePeriodicReport(
                    kind: .monthly,
                    at: reviewDate
                        .addingTimeInterval(
                            60
                        ),
                    timeZone: utc
                )
        )
        #expect(
            store.snapshot?.reportHistory
                .reports.last?
                .monthEndBaselineID
                == baseline.id
        )
    }

    @MainActor
    private func verifyKeyboardCommands(
        scenario:
            DevelopmentReleaseScenario,
        snapshot: LedgerSnapshot
    ) throws {
        let session = WorkspaceSession()
        let completionCount =
            DataCompletionPresenter().items(
                for: snapshot,
                referenceDate:
                    referenceDate
            ).count
        let items =
            PrismCommandCatalog.items(
                reminderCount:
                    completionCount,
                actions:
                    PrismCommandActions(
                        selectWorkspace: {
                            session.selectSection(
                                $0.defaultSection
                            )
                        },
                        addAsset: {},
                        importAssets: {},
                        reconcileAccount: {},
                        generateReport: {
                            session
                                .selectRecordsMode(
                                    .periodicReports
                                )
                        },
                        refresh: {},
                        openReminders: {
                            session.selectSection(
                                .reminders
                            )
                        }
                    )
            )
        let menuCommands =
            PrismCommandPresentation
                .workspaceNavigation

        #expect(
            menuCommands.count
                == PrimaryWorkspace
                    .allCases.count,
            "scenario \(scenario.rawValue)"
        )

        for (
            workspace,
            menuCommand
        ) in zip(
            PrimaryWorkspace.allCases,
            menuCommands
        ) {
            let paletteItem =
                try #require(
                    items.first {
                        $0.id
                            == "workspace."
                                + workspace
                                    .rawValue
                    }
                )
            let matches = items.filter {
                WorkspaceSearch.matches(
                    query:
                        paletteItem.title,
                    fields:
                        $0.searchFields
                )
            }

            #expect(
                matches.map(\.id)
                    == [paletteItem.id],
                "scenario \(scenario.rawValue)"
            )
            #expect(
                menuCommand.section
                    == workspace
                        .defaultSection,
                "scenario \(scenario.rawValue)"
            )
            #expect(
                paletteItem.shortcut
                    == "⌘\(menuCommand.key)",
                "scenario \(scenario.rawValue)"
            )

            matches[0].action()
            #expect(
                session.section
                    == workspace
                        .defaultSection,
                "scenario \(scenario.rawValue)"
            )
        }

        let reportCommand =
            try #require(
                items.first {
                    $0.id
                        == "operation.report"
                }
            )
        let reportMatches =
            items.filter {
                WorkspaceSearch.matches(
                    query: "生成周期报告",
                    fields:
                        $0.searchFields
                )
            }
        #expect(
            reportMatches.map(\.id)
                == [reportCommand.id],
            "scenario \(scenario.rawValue)"
        )
        session.selectRecordsMode(
            .advisorReports
        )
        reportMatches[0].action()
        #expect(
            session.section == .reports,
            "scenario \(scenario.rawValue)"
        )
        #expect(
            session.recordsMode
                == .periodicReports,
            "scenario \(scenario.rawValue)"
        )

        let reviewCommand =
            try #require(
                items.first {
                    $0.id
                        == "review.reminders"
                }
            )
        #expect(
            reviewCommand.subtitle
                == "\(completionCount) 项由当前事实触发",
            "scenario \(scenario.rawValue)"
        )
        reviewCommand.action()
        #expect(
            session.section == .reminders,
            "scenario \(scenario.rawValue)"
        )
    }

    @MainActor
    private func verifySearch(
        scenario:
            DevelopmentReleaseScenario,
        snapshot: LedgerSnapshot
    ) throws {
        let session =
            WorkspaceSession(
                section: .assets
            )
        let presenter =
            AssetWorkspacePresenter()

        if let asset =
            snapshot.portfolio
                .activeAssets.first {
            let query =
                scenario == .partial
                ? "最小窗口"
                : asset.name
            session.updateCurrentQuery(query)

            let presentation =
                presenter.present(
                    snapshot,
                    query:
                        session.currentQuery,
                    referenceDate:
                        referenceDate
                )
            let globalResults =
                WorkspaceSearch.results(
                    query:
                        session.currentQuery,
                    in: snapshot
                )

            #expect(
                presentation.visibleAssets
                    .contains {
                        $0.id == asset.id
                    },
                "scenario \(scenario.rawValue)"
            )
            #expect(
                globalResults.assets
                    .contains {
                        $0.id == asset.id
                    },
                "scenario \(scenario.rawValue)"
            )
            #expect(
                presenter
                    .reconciledSelection(
                        current: nil,
                        visibleAssets:
                            presentation
                                .visibleAssets
                    ) != nil,
                "scenario \(scenario.rawValue)"
            )
        } else {
            session.updateCurrentQuery(
                "尚不存在的资产"
            )
            let presentation =
                presenter.present(
                    snapshot,
                    query:
                        session.currentQuery,
                    referenceDate:
                        referenceDate
                )

            #expect(
                presentation
                    .visibleAssets.isEmpty,
                "scenario \(scenario.rawValue)"
            )
            #expect(
                presenter
                    .reconciledSelection(
                        current: nil,
                        visibleAssets: []
                    ) == nil,
                "scenario \(scenario.rawValue)"
            )
            #expect(
                WorkspaceSearch.results(
                    query:
                        session.currentQuery,
                    in: snapshot
                ).isEmpty,
                "scenario \(scenario.rawValue)"
            )
        }

        session.updateCurrentQuery(
            "__prism_release_no_match_4f7d9a__"
        )
        let noMatch =
            presenter.present(
                snapshot,
                query:
                    session.currentQuery,
                referenceDate:
                    referenceDate
            )
        #expect(
            noMatch.visibleAssets
                .isEmpty,
            "scenario \(scenario.rawValue)"
        )
        #expect(
            presenter
                .reconciledSelection(
                    current:
                        snapshot.portfolio
                            .activeAssets
                            .first?.id,
                    visibleAssets:
                        noMatch
                            .visibleAssets
                ) == nil,
            "scenario \(scenario.rawValue)"
        )
        #expect(
            WorkspaceSearch.results(
                query:
                    session.currentQuery,
                in: snapshot
            ).isEmpty,
            "scenario \(scenario.rawValue)"
        )
    }

    @MainActor
    private func verifyDeepLinkAndReturn(
        scenario:
            DevelopmentReleaseScenario,
        snapshot: LedgerSnapshot
    ) throws {
        let missingID = try #require(
            UUID(
                uuidString:
                    "78000000-0000-0000-0000-000000000078"
            )
        )
        let asset =
            snapshot.portfolio
                .activeAssets.first
        let targetID = asset?.id
            ?? missingID
        let target =
            WorkspaceTarget
                .assetValuation(targetID)
        let reminderID =
            FinancialReminderID(
                "release-scenario:"
                    + scenario.rawValue
            )
        let session =
            WorkspaceSession(
                section: .reminders
            )
        session.updateReminderFilter(
            .warning
        )
        session.drillDownFromReminder(
            id: reminderID,
            to: target
        )

        #expect(
            session.section == .assets,
            "scenario \(scenario.rawValue)"
        )
        #expect(
            session.ledgerMode == .assets,
            "scenario \(scenario.rawValue)"
        )
        #expect(
            session.consumePendingTarget(
                for: .assets
            ) == target,
            "scenario \(scenario.rawValue)"
        )

        let resolution =
            AssetWorkspacePresenter()
                .resolveTarget(
                    id: targetID,
                    in: snapshot,
                    currentQuery:
                        "__hidden_by_filter__"
                )
        if let asset {
            #expect(
                resolution.outcome
                    == .selected(
                        asset.id
                    ),
                "scenario \(scenario.rawValue)"
            )
            #expect(
                resolution
                    .selectedAssetID
                    == asset.id,
                "scenario \(scenario.rawValue)"
            )
            #expect(
                resolution.query
                    == asset.name,
                "scenario \(scenario.rawValue)"
            )
        } else {
            #expect(
                resolution.outcome
                    == .unavailable(
                        .missing
                    ),
                "scenario \(scenario.rawValue)"
            )
            #expect(
                resolution
                    .selectedAssetID
                    == nil,
                "scenario \(scenario.rawValue)"
            )
        }

        #expect(
            session.returnToSource(),
            "scenario \(scenario.rawValue)"
        )
        #expect(
            session.section
                == .reminders,
            "scenario \(scenario.rawValue)"
        )
        #expect(
            session.reminderFilter
                == .warning,
            "scenario \(scenario.rawValue)"
        )
        #expect(
            session.selectedReminderID
                == reminderID,
            "scenario \(scenario.rawValue)"
        )
        #expect(
            session.currentScrollAnchor
                == .reminder(
                    reminderID
                ),
            "scenario \(scenario.rawValue)"
        )
    }

    private func verifyChartOutcome(
        scenario:
            DevelopmentReleaseScenario,
        snapshot: LedgerSnapshot
    ) throws {
        let history =
            snapshot.longTermWealthHistory
        let hasChart =
            scenario == .complete
                || scenario == .stale
                || scenario
                    == .cloudUnavailable

        guard hasChart else {
            #expect(
                history.projections
                    .isEmpty,
                "scenario \(scenario.rawValue)"
            )
            let unavailableItem =
                try #require(
                    DataCompletionPresenter()
                        .items(
                            for: snapshot,
                            referenceDate:
                                referenceDate
                        )
                        .first {
                            $0.destination
                                == .longTermPlanning
                        }
                )
            #expect(
                unavailableItem
                    .affectedResults
                    .contains(
                        "长期财富曲线"
                    ),
                "scenario \(scenario.rawValue)"
            )
            #expect(
                !unavailableItem
                    .actionTitle.isEmpty,
                "scenario \(scenario.rawValue)"
            )
            #expect(
                !unavailableItem
                    .completionCondition
                    .isEmpty,
                "scenario \(scenario.rawValue)"
            )
            return
        }

        let scenarioID =
            try #require(
                history
                    .primaryScenarioVersionID
            )
        let scenarioVersion =
            try #require(
                history.scenarios.first {
                    $0.id == scenarioID
                }
            )
        let projection =
            try #require(
                history.projections.last {
                    $0.scenarioVersionID
                        == scenarioID
                }
            )
        let firstPoint =
            try #require(
                projection.annual.first
            )
        let lastPoint =
            try #require(
                projection.annual.last
            )
        let axes =
            LongTermWealthChartAxisPresentation(
                yearToAge:
                    Dictionary(
                        uniqueKeysWithValues:
                            projection
                                .annual.map {
                                    (
                                        $0.calendarYear,
                                        $0.age
                                    )
                                }
                    ),
                currency:
                    scenarioVersion
                        .reportingCurrency
            )

        #expect(
            axes.yearDomain
                == (firstPoint.calendarYear...lastPoint.calendarYear),
            "scenario \(scenario.rawValue)"
        )
        #expect(
            axes.yearTicks.first
                == firstPoint
                    .calendarYear,
            "scenario \(scenario.rawValue)"
        )
        #expect(
            axes.yearTicks.last
                == lastPoint
                    .calendarYear,
            "scenario \(scenario.rawValue)"
        )
        #expect(
            axes.longTermChartYearLabel(
                firstPoint.calendarYear
            ) == "\(firstPoint.calendarYear)\n\(firstPoint.age)岁",
            "scenario \(scenario.rawValue)"
        )

        let annualLabel =
            LongTermWealthChartAxisPresentation
                .annualTableLabel(
                    year:
                        firstPoint
                            .calendarYear,
                    age:
                        firstPoint.age
                )
        #expect(
            !annualLabel.contains(",")
                && !annualLabel
                    .contains("\n"),
            "scenario \(scenario.rawValue)"
        )

        let largestMagnitude =
            try #require(
                projection.annual
                    .flatMap {
                        [
                            abs(
                                NSDecimalNumber(
                                    decimal:
                                        $0.nominalNetWorth
                                            .amount
                                ).doubleValue
                            ),
                            abs(
                                NSDecimalNumber(
                                    decimal:
                                        $0.realNetWorth
                                            .amount
                                ).doubleValue
                            ),
                        ]
                    }
                    .max()
            )
        let amountLabel =
            axes.longTermChartAmountLabel(
                largestMagnitude
            )
        #expect(
            amountLabel != "—",
            "scenario \(scenario.rawValue)"
        )
        #expect(
            !amountLabel.uppercased()
                .contains("E"),
            "scenario \(scenario.rawValue)"
        )
        if largestMagnitude
            >= 100_000_000 {
            #expect(
                amountLabel.contains("亿"),
                "scenario \(scenario.rawValue)"
            )
        } else if largestMagnitude
            >= 10_000 {
            #expect(
                amountLabel.contains("万"),
                "scenario \(scenario.rawValue)"
            )
        }
        #expect(
            axes.amountAxisNote.contains(
                scenarioVersion
                    .reportingCurrency
                    .isoCode
            ),
            "scenario \(scenario.rawValue)"
        )
        #expect(
            LongTermWealthChartAxisPresentation
                .timeAxisNote
                .contains(
                    "年份（年龄）"
                )
        )
        #expect(
            LongTermWealthChartAxisPresentation
                .seriesNote
                .contains(
                    "实际购买力"
                )
        )
    }

    private func hasFirstUsefulFact(
        _ snapshot: LedgerSnapshot
    ) -> Bool {
        !snapshot.portfolio.activeAssets
            .isEmpty
            || !snapshot.portfolio
                .activeLiabilities.isEmpty
    }

    private func emptySnapshot()
        throws -> LedgerSnapshot
    {
        try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate:
                        referenceDate
                ),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: referenceDate
        )
    }

    private func partialSnapshot()
        throws -> LedgerSnapshot
    {
        let asset = try Asset(
            name: "缺估值的基金",
            category: .fund,
            market: .mainlandChina,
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
                    snapshotDate:
                        referenceDate
                ),
            reportingCurrency: .cny,
            revision: 1,
            updatedAt: referenceDate
        )
    }
}
