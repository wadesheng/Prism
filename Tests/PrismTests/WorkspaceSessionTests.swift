import Foundation
import Testing
@testable import Prism

@Suite("Workspace session")
@MainActor
struct WorkspaceSessionTests {
    @Test("Intelligence authorizes a read write only for the visible selected detail")
    func intelligenceReadWriteFollowsVisibleDetail() {
        let currentEvent = NewsEventTargetID(rawValue: "event-current")
        let otherEvent = NewsEventTargetID(rawValue: "event-other")
        let session = WorkspaceSession(section: .intelligence)

        #expect(session.intelligenceSelection == .todayBrief)
        #expect(session.intelligenceFilter == .all)
        session.selectIntelligenceItem(.event(currentEvent))

        #expect(!session.confirmNewsEventDetailVisible(
            otherEvent,
            visibleEventIDs: [currentEvent, otherEvent]
        ))
        #expect(!session.confirmNewsEventDetailVisible(
            currentEvent,
            visibleEventIDs: [otherEvent]
        ))

        #expect(session.confirmNewsEventDetailVisible(
            currentEvent,
            visibleEventIDs: [currentEvent, otherEvent]
        ))
    }

    @Test("Unread events remain visible only while their new detail stays current")
    func unreadRetentionEndsWhenContextChanges() {
        let firstEvent = NewsEventTargetID(rawValue: "event-first")
        let secondEvent = NewsEventTargetID(rawValue: "event-second")
        let visibleEvents: Set<NewsEventTargetID> = [firstEvent, secondEvent]
        let session = WorkspaceSession(section: .intelligence)

        session.updateIntelligenceFilter(.unread)
        session.selectIntelligenceItem(.event(firstEvent))
        #expect(session.confirmNewsEventDetailVisible(
            firstEvent,
            visibleEventIDs: visibleEvents
        ))
        var readEventIDs: Set<NewsEventTargetID> = [firstEvent]

        #expect(session.shouldIncludeNewsEvent(firstEvent, readEventIDs: readEventIDs))
        #expect(session.temporarilyRetainedReadEventID == firstEvent)

        session.selectIntelligenceItem(.event(secondEvent))

        #expect(!session.shouldIncludeNewsEvent(firstEvent, readEventIDs: readEventIDs))
        #expect(session.shouldIncludeNewsEvent(secondEvent, readEventIDs: readEventIDs))
        #expect(session.temporarilyRetainedReadEventID == nil)

        #expect(session.confirmNewsEventDetailVisible(
            secondEvent,
            visibleEventIDs: visibleEvents
        ))
        readEventIDs.insert(secondEvent)
        #expect(session.shouldIncludeNewsEvent(secondEvent, readEventIDs: readEventIDs))

        session.updateIntelligenceFilter(.all)
        session.updateIntelligenceFilter(.unread)

        #expect(!session.shouldIncludeNewsEvent(firstEvent, readEventIDs: readEventIDs))
        #expect(!session.shouldIncludeNewsEvent(secondEvent, readEventIDs: readEventIDs))
        #expect(session.temporarilyRetainedReadEventID == nil)

        session.reconcileIntelligenceSelection(visibleEventIDs: [])
        #expect(session.intelligenceSelection == .todayBrief)
    }

    @Test("Re-entering intelligence clears unread retention but keeps session reads")
    func reenteringIntelligenceEndsUnreadRetention() {
        let event = NewsEventTargetID(rawValue: "event-reentry")
        let session = WorkspaceSession(section: .intelligence)

        session.updateIntelligenceFilter(.unread)
        session.selectIntelligenceItem(.event(event))
        #expect(session.confirmNewsEventDetailVisible(event, visibleEventIDs: [event]))

        session.endIntelligenceVisit()

        #expect(session.temporarilyRetainedReadEventID == nil)

        session.beginIntelligenceVisit(readEventIDs: [event])

        #expect(session.intelligenceSelection == .todayBrief)
        #expect(!session.shouldIncludeNewsEvent(event, readEventIDs: [event]))
    }

    @Test("Intelligence selection repairs when search, filter, or refresh hides an event")
    func intelligenceSelectionRepairsAgainstVisibleEvents() {
        let currentEvent = NewsEventTargetID(rawValue: "event-current")
        let otherEvent = NewsEventTargetID(rawValue: "event-other")
        let session = WorkspaceSession(section: .intelligence)

        session.selectIntelligenceItem(.event(currentEvent))
        session.reconcileIntelligenceSelection(
            visibleEventIDs: [currentEvent, otherEvent]
        )
        #expect(session.intelligenceSelection == .event(currentEvent))

        session.reconcileIntelligenceSelection(visibleEventIDs: [otherEvent])
        #expect(session.intelligenceSelection == .todayBrief)

        session.selectIntelligenceItem(.event(otherEvent))
        session.selectIntelligenceItem(nil)
        #expect(session.intelligenceSelection == .todayBrief)

        session.selectIntelligenceItem(.event(otherEvent))
        session.reconcileIntelligenceSelection(visibleEventIDs: [])
        #expect(session.intelligenceSelection == .todayBrief)
    }

    @Test("Each workspace keeps its own search query")
    func workspaceQueriesStayIndependent() {
        let session = WorkspaceSession()

        #expect(session.section == .dashboard)
        #expect(session.currentQuery.isEmpty)

        session.selectSection(.assets)
        session.updateCurrentQuery("现金")
        session.selectSection(.intelligence)
        session.updateCurrentQuery("央行")

        #expect(session.currentQuery == "央行")
        #expect(session.query(for: .assets) == "现金")

        session.selectSection(.assets)

        #expect(session.currentQuery == "现金")
        #expect(session.query(for: .intelligence) == "央行")
    }

    @Test("Analysis summary and local metrics preserve independent search scope")
    func analysisModesPreserveIndependentSearchScope() {
        let session = WorkspaceSession(
            section: .analysis
        )

        #expect(session.analysisMode == .summary)
        session.updateCurrentQuery("云端报告")
        session.selectAnalysisMode(.localMetrics)
        session.updateCurrentQuery("收益风险")

        #expect(
            session.analysisQuery(for: .summary)
                == "云端报告"
        )
        #expect(
            session.analysisQuery(
                for: .localMetrics
            ) == "收益风险"
        )

        session.selectAnalysisMode(.summary)
        #expect(session.currentQuery == "云端报告")
    }

    @Test("A delayed search update stays with its originating workspace")
    func delayedQueryUpdatesStayWithOriginatingWorkspace() {
        let session = WorkspaceSession()

        session.selectSection(.assets)
        session.selectSection(.intelligence)
        session.updateQuery("现金", for: .assets)

        #expect(session.currentQuery.isEmpty)
        #expect(session.query(for: .assets) == "现金")
    }

    @Test("Ledger modes retain independent queries and stable selections")
    func ledgerModesRetainContext() {
        let assetID = UUID()
        let accountID = UUID()
        let liabilityID = UUID()
        let session = WorkspaceSession(section: .assets)

        session.selectLedgerMode(.assets)
        session.updateCurrentQuery("现金")
        session.selectLedgerItem(id: assetID, in: .assets)

        session.selectLedgerMode(.accounts)
        session.updateCurrentQuery("招商银行")
        session.selectLedgerItem(id: accountID, in: .accounts)

        session.selectLedgerMode(.liabilities)
        session.updateCurrentQuery("房贷")
        session.selectLedgerItem(id: liabilityID, in: .liabilities)

        #expect(session.currentQuery == "房贷")
        #expect(session.selectedLedgerItemID(for: .liabilities) == liabilityID)

        session.selectLedgerMode(.assets)
        #expect(session.currentQuery == "现金")
        #expect(session.selectedLedgerItemID(for: .assets) == assetID)

        session.selectLedgerMode(.accounts)
        #expect(session.currentQuery == "招商银行")
        #expect(session.selectedLedgerItemID(for: .accounts) == accountID)
    }

    @Test("Plan modes retain independent queries and stable selections")
    func planModesRetainContext() {
        let goalID = UUID()
        let actionPlanID = UUID()
        let session = WorkspaceSession(section: .plans)

        session.selectPlansMode(.goals)
        session.updateCurrentQuery("首付")
        session.selectPlansItem(id: goalID, in: .goals)

        session.selectPlansMode(.actions)
        session.updateCurrentQuery("配置复核")
        session.selectPlansItem(id: actionPlanID, in: .actions)

        #expect(session.currentQuery == "配置复核")
        #expect(session.selectedPlansItemID(for: .actions) == actionPlanID)

        session.selectPlansMode(.goals)
        #expect(session.currentQuery == "首付")
        #expect(session.selectedPlansItemID(for: .goals) == goalID)

        session.selectPlansMode(.actions)
        #expect(session.plansQuery(for: .actions) == "配置复核")
        #expect(session.selectedPlansItemID(for: .actions) == actionPlanID)
    }

    @Test("Typed plan targets switch mode, select their stable ID, and restore source context")
    func typedPlanTargetsSwitchModeAndRestoreSource() {
        let actionPlanID = UUID()
        let goalID = UUID()
        let session = WorkspaceSession(section: .plans)

        session.selectPlansMode(.actions)
        session.updateCurrentQuery("进行中")
        session.selectPlansItem(id: actionPlanID, in: .actions)
        session.drillDown(to: .financialGoal(goalID))

        #expect(session.section == .plans)
        #expect(session.plansMode == .goals)
        #expect(session.selectedPlansItemID(for: .goals) == goalID)
        #expect(session.pendingTarget == .financialGoal(goalID))
        #expect(session.returnContext?.plansMode == .actions)

        session.updatePlansQuery("首套房首付", for: .goals)
        #expect(session.currentQuery == "首套房首付")

        #expect(session.returnToSource())
        #expect(session.plansMode == .actions)
        #expect(session.currentQuery == "进行中")
        #expect(session.selectedPlansItemID(for: .actions) == actionPlanID)

        session.drillDown(to: .actionPlan(actionPlanID))
        #expect(session.plansMode == .actions)
        #expect(session.selectedPlansItemID(for: .actions) == actionPlanID)
    }

    @Test("A typed ledger target switches modes and can restore its source mode")
    func ledgerTargetSwitchesModeAndRestoresSource() {
        let accountID = UUID()
        let liabilityID = UUID()
        let session = WorkspaceSession(section: .assets)

        session.selectLedgerMode(.accounts)
        session.updateCurrentQuery("储蓄")
        session.selectLedgerItem(id: accountID, in: .accounts)
        session.drillDown(to: .liability(liabilityID))

        #expect(session.section == .assets)
        #expect(session.ledgerMode == .liabilities)
        #expect(session.pendingTarget == .liability(liabilityID))
        #expect(session.returnContext?.ledgerMode == .accounts)

        session.updateCurrentQuery("房贷")
        #expect(session.returnToSource())
        #expect(session.ledgerMode == .accounts)
        #expect(session.currentQuery == "储蓄")
        #expect(session.selectedLedgerItemID(for: .accounts) == accountID)
        #expect(session.ledgerQuery(for: .liabilities) == "房贷")
    }

    @Test("A typed drill-down can return to its source context")
    func typedDrillDownPreservesReturnContext() {
        let assetID = UUID()
        let sourceAnchor = WorkspaceScrollAnchor.reminder(
            FinancialReminderID("renewal")
        )
        let session = WorkspaceSession()

        session.selectSection(.reminders)
        session.updateCurrentQuery("本月")
        session.updateCurrentScrollAnchor(sourceAnchor)
        session.drillDown(to: .asset(assetID))

        #expect(session.section == .assets)
        #expect(session.pendingTarget == .asset(assetID))
        #expect(session.returnContext?.section == .reminders)
        #expect(session.returnContext?.query == "本月")
        #expect(session.returnContext?.scrollAnchor == sourceAnchor)

        session.updateCurrentQuery("现金")

        #expect(session.returnToSource())
        #expect(session.section == .reminders)
        #expect(session.currentQuery == "本月")
        #expect(session.currentScrollAnchor == sourceAnchor)
        #expect(session.pendingTarget == nil)
        #expect(session.returnContext == nil)
    }

    @Test("Typed targets open their canonical workspaces")
    func typedTargetsOpenCanonicalWorkspaces() throws {
        let id = try #require(
            UUID(uuidString: "00000000-0000-0000-0000-000000000025")
        )
        let reportID = PeriodicReportTargetID(rawValue: "monthly:2026-07")
        let newsID = NewsEventTargetID(rawValue: "event-25")
        let issueID = DataQualityIssueTargetID(rawValue: "missingValuation:asset:25")
        let occurrenceID = UUID()
        let expectations: [(WorkspaceTarget, AppSection)] = [
            (.asset(id), .assets),
            (.assetValuation(id), .assets),
            (.assetDetails(id), .assets),
            (.account(id), .assets),
            (.liability(id), .assets),
            (.financialGoal(id), .plans),
            (.actionPlan(id), .plans),
            (.periodicReport(reportID), .reports),
            (.newsEvent(newsID), .intelligence),
            (.dataQualityIssue(issueID), .reminders),
            (.cashOccurrence(occurrenceID), .plans),
            (.cashSafety, .plans),
            (.stressScenarioInput, .analysis),
            (
                .analysisInput(.allocation),
                .analysis
            ),
            (.longTermPlanning, .plans),
        ]
        let session = WorkspaceSession()

        for (target, section) in expectations {
            session.selectSection(.dashboard)
            session.drillDown(to: target)

            #expect(session.section == section)
            if case let .periodicReport(id) =
                target {
                #expect(
                    session.recordsMode
                        == .periodicReports
                )
                #expect(
                    session
                        .selectedPeriodicReportID
                        == id
                )
            }
            if case let .newsEvent(id) =
                target {
                #expect(
                    session.recordsMode
                        == .intelligenceEvidence
                )
                #expect(
                    session
                        .intelligenceSelection
                        == .event(id)
                )
            }
            if case .dataQualityIssue = target {
                #expect(session.pendingTarget == nil)
            } else {
                #expect(session.pendingTarget == target)
            }
        }
    }

    @Test("Only the destination workspace can consume a pending target")
    func destinationConsumesPendingTargetOnce() {
        let target = WorkspaceTarget.periodicReport(
            PeriodicReportTargetID(rawValue: "monthly:2026-07")
        )
        let session = WorkspaceSession()

        session.drillDown(to: target)

        #expect(session.consumePendingTarget(for: .plans) == nil)
        #expect(session.pendingTarget == target)
        #expect(session.consumePendingTarget(for: .reports) == target)
        #expect(session.pendingTarget == nil)
        #expect(session.consumePendingTarget(for: .reports) == nil)
    }

    @Test("Typed periodic reports switch every old records mode, select the target, and return")
    func periodicReportTargetSwitchesEveryRecordsMode() {
        let oldReport = PeriodicReportTargetID(
            rawValue: "monthly:old"
        )
        let target = PeriodicReportTargetID(
            rawValue: "monthly:2026-07"
        )

        for oldMode in
            RecordsWorkspaceMode.allCases {
            let session = WorkspaceSession()
            session.selectRecordsMode(oldMode)
            let sourceSection =
                session.section
            session.updateCurrentQuery(
                "source-\(oldMode.rawValue)"
            )
            if oldMode == .periodicReports {
                session.selectPeriodicReport(
                    id: oldReport
                )
            }

            session.drillDown(
                to: .periodicReport(target)
            )

            #expect(session.section == .reports)
            #expect(
                session.recordsMode
                    == .periodicReports
            )
            #expect(
                session.selectedPeriodicReportID
                    == target
            )
            #expect(
                session.returnContext?
                    .recordsMode == oldMode
            )
            #expect(
                session.currentQuery.isEmpty
            )

            #expect(session.returnToSource())
            #expect(
                session.section
                    == sourceSection
            )
            #expect(
                session.recordsMode
                    == oldMode
            )
            #expect(
                session.currentQuery
                    == "source-\(oldMode.rawValue)"
            )
            if oldMode == .periodicReports {
                #expect(
                    session
                        .selectedPeriodicReportID
                        == oldReport
                )
            }
        }
    }

    @Test("Typed news events switch every old records mode, select the target, and return")
    func newsEventTargetSwitchesEveryRecordsMode() {
        let oldEvent = NewsEventTargetID(
            rawValue: "event-old"
        )
        let target = NewsEventTargetID(
            rawValue: "event-2026-07"
        )

        for oldMode in
            RecordsWorkspaceMode.allCases {
            let session = WorkspaceSession()
            session.selectRecordsMode(oldMode)
            let sourceSection =
                session.section
            session.updateCurrentQuery(
                "source-\(oldMode.rawValue)"
            )
            if oldMode
                == .intelligenceEvidence {
                session.updateIntelligenceFilter(
                    .unread
                )
                session.selectIntelligenceItem(
                    .event(oldEvent)
                )
            }

            session.drillDown(
                to: .newsEvent(target)
            )

            #expect(
                session.section
                    == .intelligence
            )
            #expect(
                session.recordsMode
                    == .intelligenceEvidence
            )
            #expect(
                session.intelligenceFilter
                    == .all
            )
            #expect(
                session.intelligenceSelection
                    == .event(target)
            )
            #expect(
                session.returnContext?
                    .recordsMode == oldMode
            )
            #expect(
                session.currentQuery.isEmpty
            )

            #expect(session.returnToSource())
            #expect(
                session.section
                    == sourceSection
            )
            #expect(
                session.recordsMode
                    == oldMode
            )
            #expect(
                session.currentQuery
                    == "source-\(oldMode.rawValue)"
            )
            if oldMode
                == .intelligenceEvidence {
                #expect(
                    session
                        .intelligenceFilter
                        == .unread
                )
                #expect(
                    session
                        .intelligenceSelection
                        == .event(oldEvent)
                )
            }
        }
    }

    @Test("Reminder filter, selection, and anchor survive an asset drill-down")
    func reminderContextSurvivesAssetDrillDown() {
        let reminderID = FinancialReminderID("assetMaturity:asset-26")
        let anchor = WorkspaceScrollAnchor.reminder(reminderID)
        let session = WorkspaceSession(section: .reminders)

        session.updateReminderFilter(.warning)
        session.drillDownFromReminder(id: reminderID, to: .asset(UUID()))

        #expect(session.section == .assets)
        #expect(session.reminderFilter == .warning)
        #expect(session.selectedReminderID == reminderID)

        #expect(session.returnToSource())
        #expect(session.section == .reminders)
        #expect(session.reminderFilter == .warning)
        #expect(session.selectedReminderID == reminderID)
        #expect(session.currentScrollAnchor == anchor)
    }

    @Test("Reminder context survives a cash occurrence drill-down")
    func reminderContextSurvivesCashOccurrenceDrillDown() {
        let reminderID = FinancialReminderID("expectedCashOccurrenceDue:cash-26")
        let occurrenceID = UUID()
        let session = WorkspaceSession(section: .reminders)

        session.updateReminderFilter(.critical)
        session.drillDownFromReminder(
            id: reminderID,
            to: .cashOccurrence(occurrenceID)
        )

        #expect(session.section == .plans)
        #expect(session.pendingTarget == .cashOccurrence(occurrenceID))
        #expect(session.returnToSource())
        #expect(session.section == .reminders)
        #expect(session.reminderFilter == .critical)
        #expect(session.selectedReminderID == reminderID)
        #expect(
            session.currentScrollAnchor
                == .reminder(reminderID)
        )
    }

    @Test("Analysis summary can open a reminder and return to analysis")
    func analysisSummaryOpensReminderAndRestoresAnalysis() {
        let reminderID = FinancialReminderID(
            "emergencyFund:analysis-summary"
        )
        let session = WorkspaceSession(
            section: .analysis
        )
        session.updateCurrentQuery("现金安全")

        session.drillDownToReminder(id: reminderID)

        #expect(session.section == .reminders)
        #expect(session.attentionMode == .all)
        #expect(session.selectedReminderID == reminderID)
        #expect(
            session.currentScrollAnchor
                == .reminder(reminderID)
        )
        #expect(session.pendingTarget == nil)

        #expect(session.returnToSource())
        #expect(session.section == .analysis)
        #expect(session.currentQuery == "现金安全")
    }

    @Test("Cross-workspace return restores the analysis layer")
    func returnRestoresAnalysisLayer() {
        let session = WorkspaceSession(
            section: .analysis
        )
        session.selectAnalysisMode(.localMetrics)
        session.updateCurrentQuery("配置")

        session.drillDown(
            to: .longTermPlanning
        )
        #expect(session.section == .plans)
        #expect(session.returnToSource())
        #expect(session.section == .analysis)
        #expect(
            session.analysisMode
                == .localMetrics
        )
        #expect(session.currentQuery == "配置")
    }

    @Test("Cash planning deep-link preserves analysis context")
    func cashPlanningDeepLinkPreservesAnalysisContext() {
        let session = WorkspaceSession(
            section: .analysis
        )
        session.selectAnalysisMode(.localMetrics)

        session.drillDownToPlansMode(.cash)

        #expect(session.section == .plans)
        #expect(session.plansMode == .cash)
        #expect(session.pendingTarget == nil)
        #expect(session.returnToSource())
        #expect(session.section == .analysis)
        #expect(
            session.analysisMode
                == .localMetrics
        )
    }

    @Test("Analysis reminder targets land on their owner and preserve return")
    func analysisReminderTargetsReachOwner() {
        let itemID = UUID()
        let targets: [(
            WorkspaceTarget,
            PlansWorkspaceMode?
        )] = [
            (.cashSafety, .cash),
            (.financialGoal(itemID), .goals),
            (.actionPlan(itemID), .actions),
            (
                .analysisInput(.allocation),
                nil
            ),
        ]

        for (target, plansMode) in targets {
            let session = WorkspaceSession(
                section: .analysis
            )
            session.selectAnalysisMode(.summary)
            session.drillDown(to: target)

            if let plansMode {
                #expect(
                    session.section == .plans
                )
                #expect(
                    session.plansMode
                        == plansMode
                )
            } else {
                #expect(
                    session.section
                        == .analysis
                )
            }
            #expect(
                session.pendingTarget
                    == target
            )
            #expect(session.returnToSource())
            #expect(
                session.section == .analysis
            )
            #expect(
                session.analysisMode
                    == .summary
            )
        }
    }

    @Test("Advisor report deep-link opens records and restores analysis")
    func advisorRecordsDeepLinkRestoresAnalysis() {
        let session = WorkspaceSession(
            section: .analysis
        )
        session.updateCurrentQuery("历史解释")

        session.drillDownToRecordsMode(
            .advisorReports
        )

        #expect(session.section == .reports)
        #expect(
            session.recordsMode
                == .advisorReports
        )
        #expect(session.returnToSource())
        #expect(session.section == .analysis)
        #expect(session.currentQuery == "历史解释")
    }

    @Test("Cash flow completion sheet preserves the attention context")
    func cashFlowCompletionPreservesAttentionContext() {
        let reminderID = FinancialReminderID("cashFlow")
        let session = WorkspaceSession(section: .reminders)

        session.updateReminderFilter(.warning)
        session.selectReminder(id: reminderID)
        session.updateCurrentScrollAnchor(.reminder(reminderID))
        session.presentDataCompletion(.cashFlow)

        #expect(session.dataCompletionDestination == .cashFlow)
        #expect(session.section == .reminders)

        session.dismissDataCompletion()

        #expect(session.dataCompletionDestination == nil)
        #expect(session.section == .reminders)
        #expect(session.reminderFilter == .warning)
        #expect(session.selectedReminderID == reminderID)
        #expect(session.currentScrollAnchor == .reminder(reminderID))
    }

    @Test("Data gap routes open the data completion center")
    func dataGapRoutesOpenCompletionCenter() {
        let issueID = DataQualityIssueTargetID(
            rawValue:
                "missingValuation:asset:00000000-0000-0000-0000-000000000025"
        )
        let session = WorkspaceSession()

        session.drillDown(
            to: .dataQualityIssue(issueID)
        )

        #expect(session.section == .reminders)
        #expect(session.attentionMode == .dataCompletion)
        #expect(
            session.selectedDataCompletionID?.rawValue
                == issueID.rawValue
        )
        #expect(
            session.currentScrollAnchor
                == .dataCompletion(
                    DataCompletionItemID(
                        issueID.rawValue
                    )
                )
        )
        #expect(session.returnToSource())
        #expect(session.section == .dashboard)
    }

    @Test("The data completion center typed route preserves its analysis source")
    func dataCompletionCenterPreservesAnalysisSource() {
        let session = WorkspaceSession(
            section: .analysis
        )
        session.selectAnalysisMode(
            .localMetrics
        )
        session.updateCurrentQuery(
            "现金流"
        )

        session
            .drillDownToDataCompletionCenter()

        #expect(session.section == .reminders)
        #expect(
            session.attentionMode
                == .dataCompletion
        )
        #expect(
            session.returnContext?
                .analysisMode
                == .localMetrics
        )
        #expect(session.returnToSource())
        #expect(session.section == .analysis)
        #expect(
            session.analysisMode
                == .localMetrics
        )
        #expect(
            session.currentQuery
                == "现金流"
        )
    }

    @Test("A selected month review route carries its exact period and restores records")
    func financialReviewRouteCarriesPeriod() throws {
        let period = try FinancialReviewPeriod(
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
        let session = WorkspaceSession()
        session.selectRecordsMode(
            .advisorReports
        )
        session.updateCurrentQuery(
            "旧顾问报告"
        )

        session.drillDownToFinancialReview(
            period: period
        )

        #expect(session.section == .reminders)
        #expect(
            session
                .pendingFinancialReviewPeriod
                == period
        )
        #expect(
            session.returnContext?
                .recordsMode
                == .advisorReports
        )
        #expect(
            session
                .consumePendingFinancialReviewPeriod()
                == period
        )
        #expect(
            session
                .consumePendingFinancialReviewPeriod()
                == nil
        )
        #expect(session.returnToSource())
        #expect(session.section == .reports)
        #expect(
            session.recordsMode
                == .advisorReports
        )
        #expect(
            session.currentQuery
                == "旧顾问报告"
        )
    }

    @Test("Historical review evidence routes carry one exact cutoff and are consumed only by the matching subject")
    func financialReviewEvidenceRouteIsTypedAndOneShot()
        throws
    {
        let cutoff = try FinancialDate(
            year: 2026,
            month: 6,
            day: 30
        )
        let subjects = [
            FinancialReviewSubject(
                kind: .account,
                id: UUID()
            ),
            FinancialReviewSubject(
                kind: .asset,
                id: UUID()
            ),
            FinancialReviewSubject(
                kind: .liability,
                id: UUID()
            ),
        ]

        for subject in subjects {
            let expectedTarget:
                WorkspaceTarget =
                switch subject.kind {
                case .account:
                    .account(subject.id)
                case .asset:
                    .assetValuation(
                        subject.id
                    )
                case .liability:
                    .liability(subject.id)
                }
            let session =
                WorkspaceSession(
                    section: .reminders
                )
            session
                .drillDownToFinancialReviewEvidence(
                    subject: subject,
                    cutoff: cutoff,
                    timeZoneIdentifier:
                        "Asia/Shanghai"
                )

            #expect(
                session.pendingTarget
                    == expectedTarget
            )
            #expect(
                session
                    .pendingFinancialReviewEvidenceRoute?
                    .cutoff == cutoff
            )
            #expect(
                session
                    .pendingFinancialReviewEvidenceRoute?
                    .cutoffLabel
                    == "2026-06-30"
            )
            let mismatched =
                FinancialReviewSubject(
                    kind: subject.kind,
                    id: UUID()
                )
            #expect(
                session
                    .consumePendingFinancialReviewEvidenceRoute(
                        for: mismatched
                    ) == nil
            )
            #expect(
                session
                    .consumePendingFinancialReviewEvidenceRoute(
                        for: subject
                    )?.cutoff == cutoff
            )
            #expect(
                session
                    .consumePendingFinancialReviewEvidenceRoute(
                        for: subject
                    ) == nil
            )
        }
    }

    @Test("June review routes processed in August default all three evidence forms to the June cutoff")
    func historicalReviewEvidenceDefaults()
        throws
    {
        let shanghai = try #require(
            TimeZone(
                identifier:
                    "Asia/Shanghai"
            )
        )
        let cutoff = try FinancialDate(
            year: 2026,
            month: 6,
            day: 30
        )
        let accountID = UUID()
        let accountSubject =
            FinancialReviewSubject(
                kind: .account,
                id: accountID
            )
        let route =
            FinancialReviewEvidenceRoute(
                subject: accountSubject,
                cutoff: cutoff,
                timeZoneIdentifier:
                    shanghai.identifier
            )
        let routeDate = try #require(
            route.cutoffDate()
        )

        var cashDraft =
            ManualCashReconciliationDraft(
                asOf: routeDate,
                currency: .cny,
                balanceText: "1000"
            )
        cashDraft.newCashAssetName =
            "复核现金"
        #expect(
            try cashDraft.build(
                accountID: accountID,
                timeZone: shanghai
            ).asOf == cutoff
        )

        let asset = try Asset(
            name: "复核资产",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        var assetDraft =
            AssetEditorDraft(
                asset: asset,
                valuation: nil,
                appendingValuationAt:
                    routeDate
            )
        assetDraft.currentValue = "2000"
        let valuation = try assetDraft
            .build().valuation
        #expect(
            FinancialDate.businessDate(
                from: valuation.asOf,
                timeZone: shanghai
            ) == cutoff
        )

        #expect(
            try LiabilityReconciliationView
                .financialDate(
                    from: routeDate,
                    timeZone: shanghai
                ) == cutoff
        )
    }

    @Test("Unsupported retirement accounts route child evidence and missing FX to executable destinations")
    @MainActor
    func retirementReviewRecoveryActions()
        throws
    {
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
        let reviewAt = try FinancialDate(
            year: 2026,
            month: 8,
            day: 3
        ).utcStartDate
        let account = try Account(
            name: "退休账户",
            type: .retirement,
            baseCurrency: .usd,
            purpose: .retirement,
            accessibility: .restricted
        )
        let asset = try Asset(
            name: "退休账户美元资产",
            category: .cash,
            market: .notApplicable,
            currency: .usd,
            liquidity: .medium,
            accountID: account.id
        )
        let review =
            try FinancialReviewSession(
                period: period,
                initialAccountIDs:
                    [account.id],
                sourceLedgerRevision: 0,
                timeZoneIdentifier: "GMT",
                status: .inProgress,
                startedAt: reviewAt
            )
        let rate = try ExchangeRate(
            base: .usd,
            quote: .cny,
            rate: 7,
            asOf:
                try FinancialDate(
                    year: 2026,
                    month: 5,
                    day: 31
                ).utcStartDate,
            source: "五月汇率"
        )
        let missingValuationLedger =
            try LedgerSnapshot(
                portfolio: Portfolio(
                    assets: [asset]
                ),
                exchangeRateBook:
                    ExchangeRateBook(
                        rates: [rate],
                        snapshotDate:
                            reviewAt
                    ),
                reportingCurrency: .cny,
                accounts: [account],
                revision: 0,
                updatedAt:
                    try FinancialDate(
                        year: 2026,
                        month: 5,
                        day: 31
                    ).utcStartDate
            )
        let resolver =
            FinancialReviewEvidenceActionResolver()
        let valuationAction =
            resolver.resolve(
                subject:
                    FinancialReviewSubject(
                        kind: .account,
                        id: account.id
                    ),
                review: review,
                snapshot:
                    missingValuationLedger,
                availableAt: reviewAt
            )
        #expect(
            valuationAction
                == .target(
                    .assetValuation(
                        asset.id
                    )
                )
        )
        let session = WorkspaceSession(
            section: .reminders
        )
        session
            .drillDownToFinancialReviewEvidence(
                subject:
                    FinancialReviewSubject(
                        kind: .account,
                        id: account.id
                    ),
                cutoff: cutoff,
                timeZoneIdentifier:
                    review.timeZoneIdentifier,
                target:
                    valuationAction.target
            )
        #expect(
            session.pendingTarget
                == .assetValuation(
                    asset.id
                )
        )

        let valuation = try Valuation(
            assetID: asset.id,
            value: Money(
                10_000,
                currency: .usd
            ),
            asOf:
                try FinancialDate(
                    year: 2026,
                    month: 5,
                    day: 31
                ).utcStartDate,
            source: "五月估值",
            method: .manual
        )
        let missingFXLedger =
            try LedgerSnapshot(
                portfolio: Portfolio(
                    assets: [asset],
                    valuations:
                        [valuation]
                ),
                exchangeRateBook:
                    ExchangeRateBook(
                        rates: [],
                        snapshotDate:
                            reviewAt
                    ),
                reportingCurrency: .cny,
                accounts: [account],
                revision: 0,
                updatedAt:
                    valuation.asOf
            )
        let missingFXAction =
            resolver.resolve(
                subject:
                    FinancialReviewSubject(
                        kind: .account,
                        id: account.id
                    ),
                review: review,
                snapshot: missingFXLedger,
                availableAt: reviewAt
            )
        let exchangeRateRequest =
            HistoricalExchangeRateSettingsRequest(
                base: .usd,
                quote: .cny,
                cutoff: cutoff,
                timeZoneIdentifier:
                    review.timeZoneIdentifier
            )
        #expect(
            missingFXAction
                == .marketDataSettings(
                    exchangeRateRequest
                )
        )
        SettingsNavigationRouter.request(
            .marketData,
            historicalExchangeRate:
                exchangeRateRequest
        )
        #expect(
            SettingsNavigationRouter
                .consumePendingRequest()
                == SettingsNavigationRouter
                    .Request(
                        destination:
                            .marketData,
                        historicalExchangeRate:
                            exchangeRateRequest
                    )
        )
        let manualRate = try
            ManualExchangeRateDraft(
                base: .usd,
                quote: .cny,
                rateText: "7.15",
                asOf: try #require(
                    exchangeRateRequest
                        .cutoffDate()
                ),
                source: "六月银行月结单"
            ).build(
                timeZone:
                    exchangeRateRequest
                        .timeZone,
                cutoff:
                    exchangeRateRequest
                        .cutoff
            )
        #expect(manualRate.base == .usd)
        #expect(manualRate.quote == .cny)
        #expect(manualRate.rate == 7.15)
        #expect(
            FinancialDate.businessDate(
                from: manualRate.asOf,
                timeZone: .gmt
            ) == cutoff
        )
        #expect(
            throws:
                ManualExchangeRateDraftError
                    .afterCutoff
        ) {
            try ManualExchangeRateDraft(
                base: .usd,
                quote: .cny,
                rateText: "7.15",
                asOf:
                    try FinancialDate(
                        year: 2026,
                        month: 7,
                        day: 1
                    ).utcStartDate,
                source: "七月汇率"
            ).build(
                timeZone: .gmt,
                cutoff: cutoff
            )
        }

        let valuedWithFXLedger =
            try LedgerSnapshot(
                portfolio:
                    missingFXLedger
                        .portfolio,
                exchangeRateBook:
                    ExchangeRateBook(
                        rates: [rate],
                        snapshotDate:
                            reviewAt
                    ),
                reportingCurrency: .cny,
                accounts: [account],
                revision: 0,
                updatedAt:
                    valuation.asOf
            )
        #expect(
            resolver.resolve(
                subject:
                    FinancialReviewSubject(
                        kind: .account,
                        id: account.id
                    ),
                review: review,
                snapshot:
                    valuedWithFXLedger,
                availableAt: reviewAt
            ) == .target(
                .assetValuation(
                    asset.id
                )
            )
        )

        let freshAsset = try Asset(
            name: "本期已更新资产",
            category: .cash,
            market: .notApplicable,
            currency: .usd,
            liquidity: .medium,
            accountID: account.id
        )
        let freshValuation = try Valuation(
            assetID: freshAsset.id,
            value: Money(
                5_000,
                currency: .usd
            ),
            asOf: cutoff.utcStartDate,
            source: "六月估值",
            method: .manual
        )
        let monthlyCadence =
            try ReviewCadenceSetting(
                subjectID: account.id,
                subjectKind: .account,
                version: 1,
                cadence: .monthly,
                configuredAt:
                    try FinancialDate(
                        year: 2026,
                        month: 5,
                        day: 31
                    ).utcStartDate
            )
        let duePriorityLedger =
            try LedgerSnapshot(
                portfolio: Portfolio(
                    assets: [
                        freshAsset,
                        asset,
                    ],
                    valuations: [
                        freshValuation,
                        valuation,
                    ]
                ),
                exchangeRateBook:
                    ExchangeRateBook(
                        rates: [rate],
                        snapshotDate:
                            reviewAt
                    ),
                reportingCurrency: .cny,
                reviewCadenceHistory:
                    ReviewCadenceHistory(
                        settings: [
                            monthlyCadence,
                        ]
                    ),
                accounts: [account],
                revision: 0,
                updatedAt: reviewAt
            )
        #expect(
            resolver.resolve(
                subject:
                    FinancialReviewSubject(
                        kind: .account,
                        id: account.id
                    ),
                review: review,
                snapshot:
                    duePriorityLedger,
                availableAt: reviewAt
            ) == .target(
                .assetValuation(
                    asset.id
                )
            )
        )
    }

    @Test("Reminder anchors round-trip through a typed identity")
    func reminderAnchorsRoundTrip() {
        let reminderID = FinancialReminderID("insuranceRenewal:asset-26")
        let anchor = WorkspaceScrollAnchor.reminder(reminderID)

        #expect(anchor.reminderID == reminderID)
        #expect(WorkspaceScrollAnchor("report:monthly").reminderID == nil)
        #expect(WorkspaceScrollAnchor("reminder:").reminderID == nil)
    }
}
