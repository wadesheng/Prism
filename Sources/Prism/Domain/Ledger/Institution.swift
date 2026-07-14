import Foundation

public enum InstitutionError: Error, Equatable, Sendable {
    case emptyName
}

public struct Institution: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let isArchived: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        isArchived: Bool = false
    ) throws {
        let name = normalizedLedgerName(name)
        guard !name.isEmpty else { throw InstitutionError.emptyName }
        self.id = id
        self.name = name
        self.isArchived = isArchived
    }
}
