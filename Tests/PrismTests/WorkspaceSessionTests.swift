import Foundation
import Testing
@testable import Prism

@Suite("Workspace session")
@MainActor
struct WorkspaceSessionTests {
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
