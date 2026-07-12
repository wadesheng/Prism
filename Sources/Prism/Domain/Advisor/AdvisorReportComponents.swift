import Foundation

public enum AdvisorReportError: Error, Equatable, Sendable {
    case invalidField(String)
    case invalidCollection(String)
    case unsupportedSchemaVersion(Int)
    case nonCanonicalCollection(String)
    case unknownReference(String)
    case derivedFieldMismatch(String)
}

public enum AdvisorValidationStatus: String, Codable, Sendable {
    case validated
}
public struct AdvisorCitedStatement: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let text: String
    public let metricIDs: [String]
    public let officialNewsItemIDs: [String]

    public init(
        id: String,
        text: String,
        metricIDs: [String],
        officialNewsItemIDs: [String]
    ) throws {
        try self.init(
            id: id, text: text, metricIDs: metricIDs,
            officialNewsItemIDs: officialNewsItemIDs, requireCanonicalOrder: false
        )
    }

    fileprivate init(
        id: String,
        text: String,
        metricIDs: [String],
        officialNewsItemIDs: [String],
        requireCanonicalOrder: Bool
    ) throws {
        let validID = try AdvisorReportValidation.stableID(id, field: "statement.id")
        let validText = try AdvisorReportValidation.displayText(text, field: "statement.text")
        guard metricIDs.count <= 20, officialNewsItemIDs.count <= 20,
              !metricIDs.isEmpty || !officialNewsItemIDs.isEmpty else {
            throw AdvisorReportError.invalidCollection("statement.citations")
        }
        guard metricIDs.allSatisfy(AdvisorReportValidation.isStableID) else {
            throw AdvisorReportError.invalidField("statement.metricIDs")
        }
        guard officialNewsItemIDs.allSatisfy(AdvisorReportValidation.isSHA256) else {
            throw AdvisorReportError.invalidField("statement.officialNewsItemIDs")
        }
        let canonicalMetrics = metricIDs.sorted()
        let canonicalNews = officialNewsItemIDs.sorted()
        guard Set(metricIDs).count == metricIDs.count,
              Set(officialNewsItemIDs).count == officialNewsItemIDs.count else {
            throw AdvisorReportError.invalidCollection("statement.citations")
        }
        if requireCanonicalOrder,
           (metricIDs != canonicalMetrics || officialNewsItemIDs != canonicalNews) {
            throw AdvisorReportError.nonCanonicalCollection("statement.citations")
        }
        if requireCanonicalOrder, (id != validID || text != validText) {
            throw AdvisorReportError.invalidField("statement.canonicalValue")
        }
        self.id = validID
        self.text = validText
        self.metricIDs = canonicalMetrics
        self.officialNewsItemIDs = canonicalNews
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, text, metricIDs, officialNewsItemIDs
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder, keys: CodingKeys.allCases.map(\.rawValue), field: "statement"
        )
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(String.self, forKey: .id),
            text: container.decode(String.self, forKey: .text),
            metricIDs: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .metricIDs, limit: 20, field: "statement.metricIDs"
            ),
            officialNewsItemIDs: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .officialNewsItemIDs, limit: 20,
                field: "statement.officialNewsItemIDs"
            ),
            requireCanonicalOrder: true
        )
    }
}

public struct AdvisorScenarioInterpretation: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let scenarioID: String
    public let text: String
    public let metricIDs: [String]
    public let officialNewsItemIDs: [String]

    public init(
        id: String,
        scenarioID: String,
        text: String,
        metricIDs: [String],
        officialNewsItemIDs: [String]
    ) throws {
        try self.init(
            id: id, scenarioID: scenarioID, text: text, metricIDs: metricIDs,
            officialNewsItemIDs: officialNewsItemIDs, requireCanonicalOrder: false
        )
    }

    private init(
        id: String,
        scenarioID: String,
        text: String,
        metricIDs: [String],
        officialNewsItemIDs: [String],
        requireCanonicalOrder: Bool
    ) throws {
        let statement = try AdvisorCitedStatement(
            id: id, text: text, metricIDs: metricIDs,
            officialNewsItemIDs: officialNewsItemIDs,
            requireCanonicalOrder: requireCanonicalOrder
        )
        let validScenarioID = try AdvisorReportValidation.stableID(
            scenarioID, field: "scenario.scenarioID"
        )
        if requireCanonicalOrder, scenarioID != validScenarioID {
            throw AdvisorReportError.invalidField("scenario.scenarioID")
        }
        self.id = statement.id
        self.scenarioID = validScenarioID
        self.text = statement.text
        self.metricIDs = statement.metricIDs
        self.officialNewsItemIDs = statement.officialNewsItemIDs
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, scenarioID, text, metricIDs, officialNewsItemIDs
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder, keys: CodingKeys.allCases.map(\.rawValue), field: "scenario"
        )
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(String.self, forKey: .id),
            scenarioID: container.decode(String.self, forKey: .scenarioID),
            text: container.decode(String.self, forKey: .text),
            metricIDs: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .metricIDs, limit: 20, field: "scenario.metricIDs"
            ),
            officialNewsItemIDs: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .officialNewsItemIDs, limit: 20,
                field: "scenario.officialNewsItemIDs"
            ),
            requireCanonicalOrder: true
        )
    }
}

public struct AdvisorPlanInterpretation: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let text: String
    public let proposalTaskID: String
    public let metricIDs: [String]

    public init(id: String, text: String, proposalTaskID: String, metricIDs: [String]) throws {
        try self.init(
            id: id, text: text, proposalTaskID: proposalTaskID,
            metricIDs: metricIDs, requireCanonicalOrder: false
        )
    }

    private init(
        id: String,
        text: String,
        proposalTaskID: String,
        metricIDs: [String],
        requireCanonicalOrder: Bool
    ) throws {
        let validID = try AdvisorReportValidation.stableID(id, field: "plan.id")
        let validText = try AdvisorReportValidation.displayText(text, field: "plan.text")
        guard AdvisorReportValidation.isProposalTaskID(proposalTaskID) else {
            throw AdvisorReportError.invalidField("plan.proposalTaskID")
        }
        guard metricIDs.count <= 20,
              metricIDs.allSatisfy(AdvisorReportValidation.isStableID),
              Set(metricIDs).count == metricIDs.count else {
            throw AdvisorReportError.invalidCollection("plan.metricIDs")
        }
        let canonicalMetrics = metricIDs.sorted()
        if requireCanonicalOrder,
           (id != validID || text != validText || metricIDs != canonicalMetrics) {
            throw AdvisorReportError.nonCanonicalCollection("plan")
        }
        self.id = validID
        self.text = validText
        self.proposalTaskID = proposalTaskID
        self.metricIDs = canonicalMetrics
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, text, proposalTaskID, metricIDs
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder, keys: CodingKeys.allCases.map(\.rawValue), field: "plan"
        )
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(String.self, forKey: .id),
            text: container.decode(String.self, forKey: .text),
            proposalTaskID: container.decode(String.self, forKey: .proposalTaskID),
            metricIDs: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .metricIDs, limit: 20, field: "plan.metricIDs"
            ),
            requireCanonicalOrder: true
        )
    }
}

public struct AdvisorAuditMetadata: Codable, Equatable, Sendable {
    public let providerID: String
    public let modelID: String
    public let promptVersion: Int
    public let generatedAt: Date
    public let validationStatus: AdvisorValidationStatus
    public let inputDigest: String

    public init(
        providerID: String,
        modelID: String,
        promptVersion: Int,
        generatedAt: Date,
        validationStatus: AdvisorValidationStatus,
        inputDigest: String
    ) throws {
        guard providerID == "ollama.local" else {
            throw AdvisorReportError.invalidField("audit.providerID")
        }
        let validModelID = try AdvisorReportValidation.displayText(
            modelID, maximumBytes: 256, field: "audit.modelID"
        )
        guard promptVersion > 0 else {
            throw AdvisorReportError.invalidField("audit.promptVersion")
        }
        guard BusinessDateValidator.isSupportedUTCInstant(generatedAt) else {
            throw AdvisorReportError.invalidField("audit.generatedAt")
        }
        guard validationStatus == .validated else {
            throw AdvisorReportError.invalidField("audit.validationStatus")
        }
        guard AdvisorReportValidation.isSHA256(inputDigest) else {
            throw AdvisorReportError.invalidField("audit.inputDigest")
        }
        self.providerID = providerID
        self.modelID = validModelID
        self.promptVersion = promptVersion
        self.generatedAt = generatedAt
        self.validationStatus = .validated
        self.inputDigest = inputDigest
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case providerID, modelID, promptVersion, generatedAt, validationStatus, inputDigest
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder, keys: CodingKeys.allCases.map(\.rawValue), field: "audit"
        )
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawModelID = try container.decode(String.self, forKey: .modelID)
        try self.init(
            providerID: container.decode(String.self, forKey: .providerID),
            modelID: rawModelID,
            promptVersion: container.decode(Int.self, forKey: .promptVersion),
            generatedAt: container.decode(Date.self, forKey: .generatedAt),
            validationStatus: container.decode(AdvisorValidationStatus.self, forKey: .validationStatus),
            inputDigest: container.decode(String.self, forKey: .inputDigest)
        )
        guard rawModelID == modelID else {
            throw AdvisorReportError.invalidField("audit.modelID")
        }
    }
}

enum AdvisorReportValidation {
    static func requireKnownKeys(_ decoder: Decoder, keys: [String], field: String) throws {
        let container = try decoder.container(keyedBy: AdvisorReportDynamicCodingKey.self)
        guard Set(container.allKeys.map(\.stringValue)) == Set(keys) else {
            throw AdvisorReportError.invalidField("\(field).codingKeys")
        }
    }

    static func decodeBoundedArray<Element: Decodable, Key: CodingKey>(
        from container: KeyedDecodingContainer<Key>,
        forKey key: Key,
        limit: Int,
        field: String
    ) throws -> [Element] {
        var unkeyed = try container.nestedUnkeyedContainer(forKey: key)
        var result: [Element] = []
        result.reserveCapacity(min(unkeyed.count ?? 0, limit))
        while !unkeyed.isAtEnd {
            guard result.count < limit else {
                throw AdvisorReportError.invalidCollection(field)
            }
            result.append(try unkeyed.decode(Element.self))
        }
        return result
    }

    static func stableID(_ value: String, field: String) throws -> String {
        guard isStableID(value) else { throw AdvisorReportError.invalidField(field) }
        return value
    }

    static func isStableID(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard (1...128).contains(bytes.count) else { return false }
        return bytes.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                || $0 == 46 || $0 == 95 || $0 == 58 || $0 == 45
        }
    }

    static func displayText(
        _ value: String,
        maximumBytes: Int = 4_096,
        field: String
    ) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...maximumBytes).contains(trimmed.utf8.count),
              trimmed.rangeOfCharacter(from: .controlCharacters) == nil,
              trimmed.rangeOfCharacter(from: .newlines) == nil,
              !trimmed.unicodeScalars.contains(where: { $0.value == 0x2028 || $0.value == 0x2029 }) else {
            throw AdvisorReportError.invalidField(field)
        }
        return trimmed
    }

    static func isSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }

    static func isProposalTaskID(_ value: String) -> Bool {
        guard isStableID(value) else { return false }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        return parts.count == 3 && parts[0] == "proposal" && isSHA256(String(parts[1]))
            && AssetCategory(rawValue: String(parts[2])) != nil
    }
}

struct AdvisorReportDynamicCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
        intValue = nil
    }

    init?(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }
}
