import Testing
@testable import Prism

@Test("The initial navigation section is the dashboard")
func initialSectionIsDashboard() {
    #expect(AppSection.initial == .dashboard)
}

@Test("Every internal route has stable presentation metadata")
func internalRoutesHavePresentationMetadata() {
    #expect(AppSection.allCases.count == 9)
    #expect(AppSection.allCases.allSatisfy { !$0.title.isEmpty })
    #expect(AppSection.allCases.allSatisfy { !$0.systemImage.isEmpty })
}

@Test("Sidebar exposes five decision-oriented workspaces")
func primaryWorkspacesAreCanonical() {
    #expect(PrimaryWorkspace.allCases == [
        .decisionBrief, .wealth, .analysis, .planning, .records,
    ])
    #expect(PrimaryWorkspace.allCases.map(\.title) == [
        "决策简报", "财富", "分析", "计划", "记录",
    ])
    #expect(PrimaryWorkspace.allCases.map(\.defaultSection) == [
        .dashboard, .assets, .analysis, .plans, .reports,
    ])
}

@Test("Search is exposed only where the query changes visible content")
func searchScopeIsExplicit() {
    let searchableSections: [AppSection] = [
        .assets, .analysis, .intelligence, .plans, .reports,
    ]

    #expect(AppSection.allCases.filter(\.supportsSearch) == searchableSections)
    #expect(
        AppSection.allCases
            .filter { !searchableSections.contains($0) }
            .allSatisfy { !$0.supportsSearch }
    )
}

@Test("Internal routes map back to one stable sidebar workspace")
func internalRoutesMapToPrimaryWorkspaces() {
    #expect(AppSection.dashboard.primaryWorkspace == .decisionBrief)
    #expect(AppSection.assets.primaryWorkspace == .wealth)
    #expect(AppSection.analysis.primaryWorkspace == .analysis)
    #expect(AppSection.plans.primaryWorkspace == .planning)
    #expect(AppSection.reports.primaryWorkspace == .records)
    #expect(AppSection.intelligence.primaryWorkspace == .records)
    #expect(AppSection.reminders.primaryWorkspace == .records)
    #expect(AppSection.dataQuality.primaryWorkspace == .records)
}

@Test("Workspace names and search prompts use canonical language")
func workspacePresentationUsesCanonicalLanguage() {
    #expect(AppSection.reports.title == "周期报告")
    #expect(AppSection.reminders.title == "财务提醒")
    #expect(AppSection.reports.searchPrompt == "搜索周期报告类型、期间或状态")
    #expect(AppSection.analysis.searchPrompt == "搜索顾问报告正文")
    #expect(AppSection.dashboard.searchPrompt == nil)
}

@Test("Global toolbar does not duplicate workspace actions")
func globalToolbarScopeIsExplicit() {
    #expect(!AppSection.intelligence.showsGlobalRefresh)
    #expect(!AppSection.reminders.showsGlobalRefresh)
    #expect(!AppSection.reports.showsGlobalRefresh)
    #expect(AppSection.dashboard.showsGlobalRefresh)
    #expect(!AppSection.assets.showsGlobalAddAsset)
    #expect(!AppSection.intelligence.showsGlobalAddAsset)
    #expect(!AppSection.reminders.showsGlobalAddAsset)
    #expect(!AppSection.reports.showsGlobalAddAsset)
    #expect(AppSection.dashboard.showsGlobalAddAsset)
}

@Test("Plans workspace keeps goals, action plans, and long-term wealth as explicit modes")
func plansWorkspaceModesAreStable() {
    #expect(
        PlansWorkspaceMode.allCases
            == [.goals, .actions, .wealth]
    )
    #expect(PlansWorkspaceMode.goals.rawValue == "财务目标")
    #expect(PlansWorkspaceMode.actions.rawValue == "行动计划")
    #expect(PlansWorkspaceMode.wealth.rawValue == "长期财富")
}
