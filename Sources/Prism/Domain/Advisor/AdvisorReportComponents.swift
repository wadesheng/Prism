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

public struct AdvisorCitedStatement: Encodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let templateID: AdvisorStatementTemplateID
    public let rendererVersion: Int
    public let text: String
    public let metricIDs: [String]
    public let allocationIDs: [String]
    public let goalIDs: [String]
    public let officialNewsItemIDs: [String]

    init(
        authorization: AdvisorRenderedComponentAuthorization,
        id: String,
        templateID: AdvisorStatementTemplateID,
        rendererVersion: Int,
        text: String,
        metricIDs: [String],
        allocationIDs: [String],
        goalIDs: [String],
        officialNewsItemIDs: [String] = []
    ) throws {
        self.id = try AdvisorReportValidation.stableID(id, field: "statement.id")
        self.templateID = templateID
        guard AdvisorTemplateRenderer.supportedVersions.contains(rendererVersion) else {
            throw AdvisorReportError.invalidField("statement.rendererVersion")
        }
        self.rendererVersion = rendererVersion
        self.text = try AdvisorReportValidation.displayText(text, field: "statement.text")
        try AdvisorReportValidation.validateCitations(
            metricIDs, allocationIDs, goalIDs, officialNewsItemIDs,
            field: "statement"
        )
        self.metricIDs = metricIDs
        self.allocationIDs = allocationIDs
        self.goalIDs = goalIDs
        self.officialNewsItemIDs = officialNewsItemIDs
    }
}

public struct AdvisorScenarioInterpretation: Encodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let templateID: AdvisorScenarioTemplateID
    public let rendererVersion: Int
    public let scenarioID: String
    public let text: String
    public let metricIDs: [String]
    public let allocationIDs: [String]
    public let goalIDs: [String]
    public let officialNewsItemIDs: [String]

    init(
        authorization: AdvisorRenderedComponentAuthorization,
        id: String,
        templateID: AdvisorScenarioTemplateID,
        rendererVersion: Int,
        scenarioID: String,
        text: String,
        metricIDs: [String],
        allocationIDs: [String],
        goalIDs: [String]
    ) throws {
        self.id = try AdvisorReportValidation.stableID(id, field: "scenario.id")
        self.templateID = templateID
        guard AdvisorTemplateRenderer.supportedVersions.contains(rendererVersion) else {
            throw AdvisorReportError.invalidField("scenario.rendererVersion")
        }
        self.rendererVersion = rendererVersion
        self.scenarioID = try AdvisorReportValidation.stableID(
            scenarioID,
            field: "scenario.scenarioID"
        )
        self.text = try AdvisorReportValidation.displayText(text, field: "scenario.text")
        try AdvisorReportValidation.validateCitations(
            metricIDs,
            allocationIDs,
            goalIDs,
            field: "scenario"
        )
        self.metricIDs = metricIDs
        self.allocationIDs = allocationIDs
        self.goalIDs = goalIDs
        officialNewsItemIDs = []
    }
}

public struct AdvisorPlanInterpretation: Encodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let templateID: AdvisorPlanTemplateID
    public let rendererVersion: Int
    public let text: String
    public let proposalTaskID: String
    public let metricIDs: [String]
    public let allocationIDs: [String]
    public let goalIDs: [String]
    public let officialNewsItemIDs: [String]

    init(
        authorization: AdvisorRenderedComponentAuthorization,
        id: String,
        templateID: AdvisorPlanTemplateID,
        rendererVersion: Int,
        text: String,
        proposalTaskID: String,
        metricIDs: [String],
        allocationIDs: [String],
        goalIDs: [String]
    ) throws {
        self.id = try AdvisorReportValidation.stableID(id, field: "plan.id")
        self.templateID = templateID
        guard AdvisorTemplateRenderer.supportedVersions.contains(rendererVersion) else {
            throw AdvisorReportError.invalidField("plan.rendererVersion")
        }
        self.rendererVersion = rendererVersion
        self.text = try AdvisorReportValidation.displayText(text, field: "plan.text")
        guard AdvisorReportValidation.isProposalTaskID(proposalTaskID) else {
            throw AdvisorReportError.invalidField("plan.proposalTaskID")
        }
        self.proposalTaskID = proposalTaskID
        try AdvisorReportValidation.validateCitations(
            metricIDs,
            allocationIDs,
            goalIDs,
            field: "plan"
        )
        self.metricIDs = metricIDs
        self.allocationIDs = allocationIDs
        self.goalIDs = goalIDs
        officialNewsItemIDs = []
    }
}

public struct AdvisorAuditMetadata: Codable, Equatable, Sendable {
    public let providerID: String
    public let requestModelID: String
    public let responseModelID: String
    public let promptVersion: Int
    public let generatedAt: Date
    public let validationStatus: AdvisorValidationStatus
    public let inputDigest: String
    public let generationSource: AdvisorGenerationSource

    public init(
        providerID: String,
        requestModelID: String,
        responseModelID: String,
        promptVersion: Int,
        generatedAt: Date,
        validationStatus: AdvisorValidationStatus,
        inputDigest: String,
        generationSource: AdvisorGenerationSource = .providerResponse
    ) throws {
        guard CloudAdvisorProviderID(rawValue: providerID) != nil else {
            throw AdvisorReportError.invalidField("audit.providerID")
        }
        let validRequestModelID = try AdvisorReportValidation.displayText(
            requestModelID, maximumBytes: 256, field: "audit.requestModelID"
        )
        let validResponseModelID = try AdvisorReportValidation.displayText(
            responseModelID, maximumBytes: 256, field: "audit.responseModelID"
        )
        guard requestModelID == validRequestModelID,
              responseModelID == validResponseModelID else {
            throw AdvisorReportError.invalidField("audit.modelIdentity")
        }
        self.requestModelID = validRequestModelID
        self.responseModelID = validResponseModelID
        guard promptVersion > 0, BusinessDateValidator.isSupportedUTCInstant(generatedAt),
              validationStatus == .validated, AdvisorReportValidation.isSHA256(inputDigest) else {
            throw AdvisorReportError.invalidField("audit")
        }
        self.providerID = providerID
        self.promptVersion = promptVersion
        self.generatedAt = generatedAt
        self.validationStatus = .validated
        self.inputDigest = inputDigest
        self.generationSource = generationSource
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case providerID, requestModelID, responseModelID, promptVersion, generatedAt,
             validationStatus, inputDigest, generationSource
    }
    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeySets(
            decoder,
            keySets: [
                CodingKeys.allCases.map(\.rawValue),
                CodingKeys.allCases.filter { $0 != .generationSource }.map(\.rawValue),
            ],
            field: "audit"
        )
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            providerID: c.decode(String.self, forKey: .providerID),
            requestModelID: c.decode(String.self, forKey: .requestModelID),
            responseModelID: c.decode(String.self, forKey: .responseModelID),
            promptVersion: c.decode(Int.self, forKey: .promptVersion),
            generatedAt: c.decode(Date.self, forKey: .generatedAt),
            validationStatus: c.decode(AdvisorValidationStatus.self, forKey: .validationStatus),
            inputDigest: c.decode(String.self, forKey: .inputDigest),
            generationSource: c.decodeIfPresent(
                AdvisorGenerationSource.self,
                forKey: .generationSource
            ) ?? .providerResponse
        )
    }
}

enum AdvisorReportValidation {
    static func requireKnownKeys(_ decoder: Decoder, keys: [String], field: String) throws {
        let c = try decoder.container(keyedBy: AdvisorReportDynamicCodingKey.self)
        guard Set(c.allKeys.map(\.stringValue)) == Set(keys) else {
            throw AdvisorReportError.invalidField("\(field).codingKeys")
        }
    }
    static func requireKnownKeySets(
        _ decoder: Decoder,
        keySets: [[String]],
        field: String
    ) throws {
        let c = try decoder.container(keyedBy: AdvisorReportDynamicCodingKey.self)
        let actual = Set(c.allKeys.map(\.stringValue))
        guard keySets.contains(where: { Set($0) == actual }) else {
            throw AdvisorReportError.invalidField("\(field).codingKeys")
        }
    }
    static func decodeBoundedArray<E: Decodable, K: CodingKey>(
        from container: KeyedDecodingContainer<K>,
        forKey key: K,
        limit: Int,
        field: String
    ) throws -> [E] {
        var unkeyed = try container.nestedUnkeyedContainer(forKey: key)
        var result: [E] = []
        while !unkeyed.isAtEnd {
            guard result.count < limit else {
                throw AdvisorReportError.invalidCollection(field)
            }
            result.append(try unkeyed.decode(E.self))
        }
        return result
    }

    static func stableID(_ value: String, field: String) throws -> String {
        guard isStableID(value) else {
            throw AdvisorReportError.invalidField(field)
        }
        return value
    }

    static func isStableID(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        return (1...128).contains(bytes.count) && bytes.allSatisfy {
            (65...90).contains($0)
                || (97...122).contains($0)
                || (48...57).contains($0)
                || [46, 95, 58, 45].contains($0)
        }
    }

    static func displayText(
        _ value: String,
        maximumBytes: Int = 4_096,
        field: String
    ) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...maximumBytes).contains(normalized.utf8.count),
              normalized.rangeOfCharacter(from: .controlCharacters) == nil,
              normalized.rangeOfCharacter(from: .newlines) == nil,
              !normalized.unicodeScalars.contains(where: {
                  $0.value == 0x2028 || $0.value == 0x2029
              }) else {
            throw AdvisorReportError.invalidField(field)
        }
        return normalized
    }

    static func isSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }

    static func isProposalTaskID(_ value: String) -> Bool {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        return isStableID(value)
            && parts.count == 3
            && parts[0] == "proposal"
            && isSHA256(String(parts[1]))
            && AssetCategory(rawValue: String(parts[2])) != nil
    }

    static func isAllocationID(_ value: String) -> Bool {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        return parts.count == 2
            && parts[0] == "allocation"
            && AssetCategory(rawValue: String(parts[1])) != nil
    }
    static func validateCitations(
        _ m: [String], _ a: [String], _ g: [String], _ n: [String] = [],
        field: String
    ) throws {
        guard !m.isEmpty || !a.isEmpty || !g.isEmpty || !n.isEmpty,
              m.count <= 20, a.count <= 10, g.count <= 20, n.count <= 20,
              m == m.sorted(), a == a.sorted(), g == g.sorted(), Set(m).count == m.count,
              n == n.sorted(), Set(a).count == a.count, Set(g).count == g.count,
              Set(n).count == n.count, n.allSatisfy(isSHA256)
        else { throw AdvisorReportError.invalidCollection("\(field).citations") }
    }
}

struct AdvisorReportDynamicCodingKey: CodingKey {
    let stringValue: String; let intValue: Int?
    init?(stringValue: String) { self.stringValue = stringValue; intValue = nil }
    init?(intValue: Int) { stringValue = String(intValue); self.intValue = intValue }
}
