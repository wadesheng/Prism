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

    private enum CodingKeys: String, CodingKey {
        case id, name, isArchived
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            name: container.decode(String.self, forKey: .name),
            isArchived: container.decode(Bool.self, forKey: .isArchived)
        )
    }

    func archiving() throws -> Institution {
        try Institution(id: id, name: name, isArchived: true)
    }
}
