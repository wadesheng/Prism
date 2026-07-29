import Foundation

struct PlansWorkspaceNavigationItem: Identifiable, Equatable, Sendable {
    let id: UUID
    let preferredQuery: String
    let searchFields: [String]
}

struct PlansWorkspaceNavigationResolution: Equatable, Sendable {
    let mode: PlansWorkspaceMode
    let selectedID: UUID?
    let query: String
}

enum PlansWorkspaceNavigator {
    static func goalItems(
        from presentation: PlansWorkspacePresentation
    ) -> [PlansWorkspaceNavigationItem] {
        presentation.goals.map { goal in
            PlansWorkspaceNavigationItem(
                id: goal.id,
                preferredQuery: goal.name,
                searchFields: goalSearchFields(for: goal)
            )
        }
    }

    static func goalSearchFields(for goal: PlanGoalPresentation) -> [String] {
        [
            goal.name,
            goal.kind.displayName,
            "\(goal.priority.plansTitle)优先级",
            goal.assessment.title,
            goal.assessment.explanation,
            goal.targetTiming.displayText,
        ]
    }

    static func actionPlanItems(
        rows: [ActionPlanListRowPresentation],
        plans: [ActionPlan]
    ) -> [PlansWorkspaceNavigationItem] {
        let plansByID = Dictionary(uniqueKeysWithValues: plans.map { ($0.id, $0) })
        return rows.map { row in
            return PlansWorkspaceNavigationItem(
                id: row.id,
                preferredQuery: row.title,
                searchFields: actionPlanSearchFields(
                    row: row,
                    plan: plansByID[row.id]
                )
            )
        }
    }

    static func actionPlanSearchFields(
        row: ActionPlanListRowPresentation,
        plan: ActionPlan?
    ) -> [String] {
        [
            row.title,
            row.status.title,
            row.progressText,
            row.reviewLabel,
            row.targetDateText,
        ].filter { !$0.isEmpty } + (plan?.tasks.map {
            $0.categorySnapshot.category.actionPlanDisplayName
        } ?? [])
    }

    static func resolve(
        target: WorkspaceTarget,
        currentQuery: String,
        goalItems: [PlansWorkspaceNavigationItem],
        actionPlanItems: [PlansWorkspaceNavigationItem]
    ) -> PlansWorkspaceNavigationResolution? {
        switch target {
        case let .financialGoal(id):
            resolution(
                mode: .goals,
                targetID: id,
                currentQuery: currentQuery,
                items: goalItems
            )
        case let .actionPlan(id):
            resolution(
                mode: .actions,
                targetID: id,
                currentQuery: currentQuery,
                items: actionPlanItems
            )
        case .cashSafety,
             .longTermPlanning, .longTermScenario,
             .longTermProjection:
            nil
        case .asset, .assetValuation, .assetDetails,
             .account, .liability,
             .cashOccurrence,
             .stressScenarioInput,
             .analysisInput,
             .periodicReport, .newsEvent,
             .dataQualityIssue:
            nil
        }
    }

    static func visibleIDs(
        in items: [PlansWorkspaceNavigationItem],
        query: String
    ) -> [UUID] {
        items.compactMap { item in
            WorkspaceSearch.matches(query: query, fields: item.searchFields)
                ? item.id
                : nil
        }
    }

    static func reconcileSelection(
        _ selection: UUID?,
        visibleIDs: [UUID]
    ) -> UUID? {
        guard let selection, visibleIDs.contains(selection) else {
            return visibleIDs.first
        }
        return selection
    }

    private static func resolution(
        mode: PlansWorkspaceMode,
        targetID: UUID,
        currentQuery: String,
        items: [PlansWorkspaceNavigationItem]
    ) -> PlansWorkspaceNavigationResolution {
        if let target = items.first(where: { $0.id == targetID }) {
            let targetIsVisible = WorkspaceSearch.matches(
                query: currentQuery,
                fields: target.searchFields
            )
            return PlansWorkspaceNavigationResolution(
                mode: mode,
                selectedID: target.id,
                query: targetIsVisible ? currentQuery : target.preferredQuery
            )
        }

        let visibleIDs = visibleIDs(in: items, query: currentQuery)
        if let fallbackID = visibleIDs.first {
            return PlansWorkspaceNavigationResolution(
                mode: mode,
                selectedID: fallbackID,
                query: currentQuery
            )
        }
        return PlansWorkspaceNavigationResolution(
            mode: mode,
            selectedID: items.first?.id,
            query: items.isEmpty ? currentQuery : ""
        )
    }

}
