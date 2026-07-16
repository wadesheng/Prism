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
        let expectations: [(WorkspaceTarget, AppSection)] = [
            (.asset(id), .assets),
            (.account(id), .assets),
            (.liability(id), .assets),
            (.financialGoal(id), .plans),
            (.actionPlan(id), .plans),
            (.periodicReport(reportID), .reports),
            (.newsEvent(newsID), .intelligence),
            (.dataQualityIssue(issueID), .dataQuality),
        ]
        let session = WorkspaceSession()

        for (target, section) in expectations {
            session.selectSection(.dashboard)
            session.drillDown(to: target)

            #expect(session.section == section)
            #expect(session.pendingTarget == target)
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

    @Test("Reminder anchors round-trip through a typed identity")
    func reminderAnchorsRoundTrip() {
        let reminderID = FinancialReminderID("insuranceRenewal:asset-26")
        let anchor = WorkspaceScrollAnchor.reminder(reminderID)

        #expect(anchor.reminderID == reminderID)
        #expect(WorkspaceScrollAnchor("report:monthly").reminderID == nil)
        #expect(WorkspaceScrollAnchor("reminder:").reminderID == nil)
    }
}
