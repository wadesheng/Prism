import Foundation

public enum DataQualitySeverity: String, CaseIterable, Codable, Hashable, Sendable {
    case info
    case warning
    case critical

    fileprivate var sortPriority: Int {
        switch self {
        case .critical: 0
        case .warning: 1
        case .info: 2
        }
    }
}

public enum DataQualityIssueKind: String, CaseIterable, Codable, Hashable, Sendable {
    case missingCost
    case missingValuation
    case staleValuation
    case missingExchangeRate
    case orphanValuation
}

public enum DataQualityEntityType: String, CaseIterable, Codable, Hashable, Sendable {
    case asset
    case liability
    case valuation
    case portfolio
}

public struct DataQualityIssue: Codable, Hashable, Sendable {
    public let id: String
    public let severity: DataQualitySeverity
    public let kind: DataQualityIssueKind
    public let title: String
    public let detail: String
    public let entityType: DataQualityEntityType
    public let entityID: UUID

    public init(
        severity: DataQualitySeverity,
        kind: DataQualityIssueKind,
        title: String,
        detail: String,
        entityType: DataQualityEntityType,
        entityID: UUID
    ) {
        self.id = "\(kind.rawValue):\(entityType.rawValue):\(entityID.uuidString.lowercased())"
        self.severity = severity
        self.kind = kind
        self.title = title
        self.detail = detail
        self.entityType = entityType
        self.entityID = entityID
    }

    private enum CodingKeys: String, CodingKey {
        case id, severity, kind, title, detail, entityType, entityID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            severity: try container.decode(DataQualitySeverity.self, forKey: .severity),
            kind: try container.decode(DataQualityIssueKind.self, forKey: .kind),
            title: try container.decode(String.self, forKey: .title),
            detail: try container.decode(String.self, forKey: .detail),
            entityType: try container.decode(DataQualityEntityType.self, forKey: .entityType),
            entityID: try container.decode(UUID.self, forKey: .entityID)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(severity, forKey: .severity)
        try container.encode(kind, forKey: .kind)
        try container.encode(title, forKey: .title)
        try container.encode(detail, forKey: .detail)
        try container.encode(entityType, forKey: .entityType)
        try container.encode(entityID, forKey: .entityID)
    }

    static func areInDeterministicOrder(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.severity.sortPriority != rhs.severity.sortPriority {
            return lhs.severity.sortPriority < rhs.severity.sortPriority
        }
        if lhs.kind.rawValue != rhs.kind.rawValue {
            return lhs.kind.rawValue < rhs.kind.rawValue
        }
        if lhs.entityType.rawValue != rhs.entityType.rawValue {
            return lhs.entityType.rawValue < rhs.entityType.rawValue
        }
        return lhs.entityID.uuidString.lowercased() < rhs.entityID.uuidString.lowercased()
    }
}
