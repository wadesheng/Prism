import Foundation
import Testing
@testable import Prism

@Suite("Plans workspace navigation")
struct PlansWorkspaceNavigationTests {
    @Test("A visible goal target preserves the current query and stable ID")
    func visibleGoalTargetPreservesQuery() throws {
        let educationID = try id("00000000-0000-0000-0000-000000000101")
        let housingID = try id("00000000-0000-0000-0000-000000000102")
        let goals = [
            item(educationID, title: "大学储备", fields: ["大学储备", "教育"]),
            item(housingID, title: "首套房首付", fields: ["首套房首付", "住房"]),
        ]

        let resolution = PlansWorkspaceNavigator.resolve(
            target: .financialGoal(housingID),
            currentQuery: "住房",
            goalItems: goals,
            actionPlanItems: []
        )

        #expect(resolution == PlansWorkspaceNavigationResolution(
            mode: .goals,
            selectedID: housingID,
            query: "住房"
        ))
    }

    @Test("A hidden goal target repairs the query to the goal name")
    func hiddenGoalTargetRepairsQuery() throws {
        let educationID = try id("00000000-0000-0000-0000-000000000111")
        let housingID = try id("00000000-0000-0000-0000-000000000112")
        let goals = [
            item(educationID, title: "大学储备", fields: ["大学储备", "教育"]),
            item(housingID, title: "首套房首付", fields: ["首套房首付", "住房"]),
        ]

        let resolution = PlansWorkspaceNavigator.resolve(
            target: .financialGoal(housingID),
            currentQuery: "教育",
            goalItems: goals,
            actionPlanItems: []
        )

        #expect(resolution == PlansWorkspaceNavigationResolution(
            mode: .goals,
            selectedID: housingID,
            query: "首套房首付"
        ))
    }

    @Test("A hidden action-plan target switches mode and repairs the query to its title")
    func hiddenActionPlanTargetRepairsQuery() throws {
        let cashID = try id("00000000-0000-0000-0000-000000000121")
        let equityID = try id("00000000-0000-0000-0000-000000000122")
        let plans = [
            item(cashID, title: "提高现金缓冲", fields: ["提高现金缓冲", "现金"]),
            item(equityID, title: "降低权益集中度", fields: ["降低权益集中度", "股票"]),
        ]

        let resolution = PlansWorkspaceNavigator.resolve(
            target: .actionPlan(equityID),
            currentQuery: "现金",
            goalItems: [],
            actionPlanItems: plans
        )

        #expect(resolution == PlansWorkspaceNavigationResolution(
            mode: .actions,
            selectedID: equityID,
            query: "降低权益集中度"
        ))
    }

    @Test("A missing target falls back to the first item under the current filter")
    func missingTargetUsesFilteredFallback() throws {
        let educationID = try id("00000000-0000-0000-0000-000000000131")
        let housingID = try id("00000000-0000-0000-0000-000000000132")
        let missingID = try id("00000000-0000-0000-0000-000000000139")
        let goals = [
            item(housingID, title: "首套房首付", fields: ["首套房首付", "住房"]),
            item(educationID, title: "大学储备", fields: ["大学储备", "教育"]),
        ]

        let resolution = PlansWorkspaceNavigator.resolve(
            target: .financialGoal(missingID),
            currentQuery: "教育",
            goalItems: goals,
            actionPlanItems: []
        )

        #expect(resolution == PlansWorkspaceNavigationResolution(
            mode: .goals,
            selectedID: educationID,
            query: "教育"
        ))
    }

    @Test("A missing target clears an unmatched filter before selecting a fallback")
    func missingTargetClearsUnmatchedFilter() throws {
        let firstID = try id("00000000-0000-0000-0000-000000000141")
        let secondID = try id("00000000-0000-0000-0000-000000000142")
        let missingID = try id("00000000-0000-0000-0000-000000000149")
        let plans = [
            item(firstID, title: "现金复核", fields: ["现金复核", "现金"]),
            item(secondID, title: "权益复核", fields: ["权益复核", "股票"]),
        ]

        let resolution = PlansWorkspaceNavigator.resolve(
            target: .actionPlan(missingID),
            currentQuery: "不存在的筛选",
            goalItems: [],
            actionPlanItems: plans
        )

        #expect(resolution == PlansWorkspaceNavigationResolution(
            mode: .actions,
            selectedID: firstID,
            query: ""
        ))
    }

    @Test("Selection reconciliation preserves a visible ID and otherwise uses the first visible item")
    func selectionReconciliation() throws {
        let firstID = try id("00000000-0000-0000-0000-000000000151")
        let secondID = try id("00000000-0000-0000-0000-000000000152")

        #expect(PlansWorkspaceNavigator.reconcileSelection(
            firstID,
            visibleIDs: [firstID, secondID]
        ) == firstID)
        #expect(PlansWorkspaceNavigator.reconcileSelection(
            firstID,
            visibleIDs: [secondID]
        ) == secondID)
        #expect(PlansWorkspaceNavigator.reconcileSelection(
            firstID,
            visibleIDs: []
        ) == nil)
    }

    @Test("A filter change repairs selection against the newly visible IDs")
    func filterChangeRepairsSelection() throws {
        let cashID = try id("00000000-0000-0000-0000-000000000156")
        let equityID = try id("00000000-0000-0000-0000-000000000157")
        let items = [
            item(cashID, title: "现金复核", fields: ["现金复核", "现金"]),
            item(equityID, title: "权益复核", fields: ["权益复核", "股票"]),
        ]

        let visibleIDs = PlansWorkspaceNavigator.visibleIDs(
            in: items,
            query: "股票"
        )

        #expect(visibleIDs == [equityID])
        #expect(PlansWorkspaceNavigator.reconcileSelection(
            cashID,
            visibleIDs: visibleIDs
        ) == equityID)
    }

    @Test("Non-plan targets are ignored")
    func ignoresOtherTargets() throws {
        let assetID = try id("00000000-0000-0000-0000-000000000161")

        #expect(PlansWorkspaceNavigator.resolve(
            target: .asset(assetID),
            currentQuery: "",
            goalItems: [],
            actionPlanItems: []
        ) == nil)
    }

    private func item(
        _ id: UUID,
        title: String,
        fields: [String]
    ) -> PlansWorkspaceNavigationItem {
        PlansWorkspaceNavigationItem(
            id: id,
            preferredQuery: title,
            searchFields: fields
        )
    }

    private func id(_ string: String) throws -> UUID {
        try #require(UUID(uuidString: string))
    }
}
