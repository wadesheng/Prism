import Testing
@testable import Prism

@Suite("Workspace search")
struct WorkspaceSearchTests {
    @Test("Empty and whitespace-only queries match every workspace item")
    func blankQueryMatches() {
        #expect(WorkspaceSearch.matches(query: "", fields: []))
        #expect(WorkspaceSearch.matches(query: " \n\t ", fields: []))
    }

    @Test("Query whitespace is trimmed before matching")
    func queryWhitespaceIsTrimmed() {
        #expect(WorkspaceSearch.matches(query: "  现金  ", fields: ["备用现金账户"]))
    }

    @Test("Chinese substrings match within one field")
    func chineseSubstringMatches() {
        #expect(WorkspaceSearch.matches(query: "季度", fields: ["2026 年季度报告"]))
    }

    @Test("Latin text matching ignores case")
    func latinMatchingIsCaseInsensitive() {
        #expect(WorkspaceSearch.matches(query: "growth", fields: ["Growth Plan"]))
    }

    @Test("A query cannot match by joining separate fields")
    func fieldsAreNotJoinedForMatching() {
        #expect(!WorkspaceSearch.matches(query: "Growth Plan", fields: ["Growth", "Plan"]))
    }
}
