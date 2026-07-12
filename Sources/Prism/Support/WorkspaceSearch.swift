import Foundation

enum WorkspaceSearch {
    static func matches(query: String, fields: [String]) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }

        return fields.contains { $0.localizedCaseInsensitiveContains(query) }
    }
}
