import CryptoKit
import Foundation

public enum NewsRelationshipKind: String, CaseIterable, Codable, Hashable, Sendable {
    case directHolding
    case assetCategory
    case currency
    case macroTopic
}

public enum NewsRelationshipStrength: Int, CaseIterable, Codable, Hashable, Comparable, Sendable {
    case contextual = 0
    case moderate = 1
    case strong = 2

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

public enum NewsRelationshipValidationError: Error, Equatable, Sendable {
    case invalidNewsItemID
    case missingEntityID
    case invalidEntityID
    case invalidEvidence
    case invalidRuleID
    case invalidRuleVersion
    case identityMismatch
}

public struct NewsRelationship: Codable, Hashable, Sendable {
    public let id: String
    public let newsItemID: String
    public let kind: NewsRelationshipKind
    public let entityID: String?
    public let strength: NewsRelationshipStrength
    public let evidence: String
    public let ruleID: String
    public let ruleVersion: Int

    public init(
        newsItemID: String,
        kind: NewsRelationshipKind,
        entityID: String?,
        strength: NewsRelationshipStrength,
        evidence: String,
        ruleID: String,
        ruleVersion: Int
    ) throws {
        guard IntelligenceValidation.isSHA256(newsItemID) else {
            throw NewsRelationshipValidationError.invalidNewsItemID
        }
        guard let entityID else { throw NewsRelationshipValidationError.missingEntityID }
        guard let entityID = IntelligenceValidation.boundedText(entityID, maximumBytes: 256) else {
            throw NewsRelationshipValidationError.invalidEntityID
        }
        guard let evidence = IntelligenceValidation.boundedText(evidence, maximumBytes: 512) else {
            throw NewsRelationshipValidationError.invalidEvidence
        }
        guard let ruleID = IntelligenceValidation.boundedText(ruleID, maximumBytes: 128) else {
            throw NewsRelationshipValidationError.invalidRuleID
        }
        guard ruleVersion > 0 else { throw NewsRelationshipValidationError.invalidRuleVersion }

        self.newsItemID = newsItemID
        self.kind = kind
        self.entityID = entityID
        self.strength = strength
        self.evidence = evidence
        self.ruleID = ruleID
        self.ruleVersion = ruleVersion
        id = Self.digest([newsItemID, kind.rawValue, entityID, evidence, ruleID, String(ruleVersion)])
    }

    private enum CodingKeys: String, CodingKey {
        case id, newsItemID, kind, entityID, strength, evidence, ruleID, ruleVersion
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let encodedID = try values.decode(String.self, forKey: .id)
        try self.init(
            newsItemID: values.decode(String.self, forKey: .newsItemID),
            kind: values.decode(NewsRelationshipKind.self, forKey: .kind),
            entityID: values.decodeIfPresent(String.self, forKey: .entityID),
            strength: values.decode(NewsRelationshipStrength.self, forKey: .strength),
            evidence: values.decode(String.self, forKey: .evidence),
            ruleID: values.decode(String.self, forKey: .ruleID),
            ruleVersion: values.decode(Int.self, forKey: .ruleVersion)
        )
        guard encodedID == id else { throw NewsRelationshipValidationError.identityMismatch }
    }

    private static func digest(_ fields: [String]) -> String {
        var data = Data()
        for field in fields {
            let bytes = Data(field.utf8)
            var length = UInt64(bytes.count).bigEndian
            withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
            data.append(bytes)
        }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

extension IntelligenceValidation {
    static func isSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.unicodeScalars.allSatisfy {
            ("0"..."9").contains(Character($0)) || ("a"..."f").contains(Character($0))
        }
    }
}
