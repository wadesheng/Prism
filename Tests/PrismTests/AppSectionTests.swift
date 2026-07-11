import Testing
@testable import Prism

@Test("The initial navigation section is the dashboard")
func initialSectionIsDashboard() {
    #expect(AppSection.initial == .dashboard)
}

@Test("Every primary section has a stable title and symbol")
func sectionsHavePresentationMetadata() {
    #expect(AppSection.allCases.count == 9)
    #expect(AppSection.allCases.allSatisfy { !$0.title.isEmpty })
    #expect(AppSection.allCases.allSatisfy { !$0.systemImage.isEmpty })
}

@Test("Search is exposed only where the query changes visible content")
func searchScopeIsExplicit() {
    #expect(AppSection.allCases.filter { $0.supportsSearch } == [.assets, .intelligence])
}

@Test("Sidebar exposes only implemented workspaces")
func sidebarExcludesPlaceholderDestinations() {
    #expect(AppSection.sidebarSections == [
        .dashboard, .assets, .analysis, .intelligence, .plans, .reports,
        .reminders, .dataQuality,
    ])
    #expect(!AppSection.sidebarSections.contains(.settings))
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
