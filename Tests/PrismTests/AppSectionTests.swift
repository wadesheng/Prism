import Testing
@testable import Prism

@Test("The initial navigation section is the dashboard")
func initialSectionIsDashboard() {
    #expect(AppSection.initial == .dashboard)
}

@Test("Every primary section has a stable title and symbol")
func sectionsHavePresentationMetadata() {
    #expect(AppSection.allCases.count == 8)
    #expect(AppSection.allCases.allSatisfy { !$0.title.isEmpty })
    #expect(AppSection.allCases.allSatisfy { !$0.systemImage.isEmpty })
}
