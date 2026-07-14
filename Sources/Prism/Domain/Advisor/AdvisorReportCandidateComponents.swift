import Foundation

public enum AdvisorStatementTemplateID: String, Codable, CaseIterable, Sendable {
    case overallBalance, overallResilience, overallAttention, overallDataLimitation
    case liquiditySupport, cashFlowSupport, debtSupport, diversificationSupport, goalSupport, dataQualitySupport
    case accountFact
    case newsSourceFact, newsAssetRelationship, newsScenarioInference
    case liquidityCounterevidence, cashFlowCounterevidence, debtCounterevidence
    case diversificationCounterevidence, goalCounterevidence, dataQualityCounterevidence
    case portfolioAdvantage, portfolioRisk, dataGap, accountDataGap, reviewTrigger, reviewCondition
}

public enum AdvisorScenarioTemplateID: String, Codable, CaseIterable, Sendable {
    case configuredStressInterpretation
}

public enum AdvisorPlanTemplateID: String, Codable, CaseIterable, Sendable {
    case categoryPlanExplanation
}

public enum AdvisorScenarioKind: String, Codable, CaseIterable, Sendable {
    case configuredStress
}

enum AdvisorCandidateSection: String {
    case conclusion, support, counterevidence, advantages, risks, dataGaps
    case scenarios, plans, triggers, reviewConditions
}

public struct AdvisorStatementCandidate: Decodable, Equatable, Sendable {
    public let templateID: AdvisorStatementTemplateID
    public let metricIDs: [String]
    public let allocationIDs: [String]
    public let goalIDs: [String]
    public let officialNewsItemIDs: [String]

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case templateID, metricIDs, allocationIDs, goalIDs, officialNewsItemIDs
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeySets(
            decoder,
            keySets: [
                CodingKeys.allCases.map(\.rawValue),
                CodingKeys.allCases.filter { $0 != .officialNewsItemIDs }.map(\.rawValue),
            ],
            field: "statementCandidate"
        )
        let c = try decoder.container(keyedBy: CodingKeys.self)
        templateID = try c.decode(AdvisorStatementTemplateID.self, forKey: .templateID)
        metricIDs = try Self.citations(c, .metricIDs, limit: 20, validation: AdvisorReportValidation.isStableID)
        allocationIDs = try Self.citations(c, .allocationIDs, limit: 10, validation: AdvisorReportValidation.isAllocationID)
        goalIDs = try Self.citations(c, .goalIDs, limit: 20, validation: AdvisorReportValidation.isStableID)
        officialNewsItemIDs = try c.contains(.officialNewsItemIDs)
            ? Self.citations(
                c,
                .officialNewsItemIDs,
                limit: 20,
                validation: AdvisorReportValidation.isSHA256
            ) : []
        guard !metricIDs.isEmpty || !allocationIDs.isEmpty || !goalIDs.isEmpty
                || !officialNewsItemIDs.isEmpty else {
            throw AdvisorReportError.invalidCollection("statementCandidate.citations")
        }
    }

    var canonicalTuple: String {
        let legacy = [templateID.rawValue] + metricIDs + ["|"] + allocationIDs
            + ["|"] + goalIDs
        return (officialNewsItemIDs.isEmpty ? legacy : legacy + ["|"] + officialNewsItemIDs)
            .joined(separator: "\u{1f}")
    }

    func isCompatible(with section: AdvisorCandidateSection) -> Bool {
        switch section {
        case .conclusion:
            return [.overallBalance, .overallResilience, .overallAttention, .overallDataLimitation].contains(templateID)
        case .support:
            return [.liquiditySupport, .cashFlowSupport, .debtSupport, .diversificationSupport,
                    .goalSupport, .dataQualitySupport, .accountFact,
                    .newsSourceFact, .newsAssetRelationship].contains(templateID)
        case .counterevidence:
            return [.liquidityCounterevidence, .cashFlowCounterevidence, .debtCounterevidence,
                    .diversificationCounterevidence, .goalCounterevidence,
                    .dataQualityCounterevidence, .newsSourceFact,
                    .newsAssetRelationship].contains(templateID)
        case .advantages: return [.portfolioAdvantage, .newsScenarioInference].contains(templateID)
        case .risks: return [.portfolioRisk, .newsScenarioInference].contains(templateID)
        case .dataGaps: return [.dataGap, .accountDataGap].contains(templateID)
        case .triggers: return templateID == .reviewTrigger
        case .reviewConditions: return templateID == .reviewCondition
        default: return false
        }
    }

    fileprivate static func citations<K: CodingKey>(
        _ c: KeyedDecodingContainer<K>, _ key: K, limit: Int,
        validation: (String) -> Bool
    ) throws -> [String] {
        let values: [String] = try AdvisorReportValidation.decodeBoundedArray(
            from: c, forKey: key, limit: limit, field: "candidate.citations"
        )
        guard values.allSatisfy(validation), Set(values).count == values.count else {
            throw AdvisorReportError.invalidCollection("candidate.citations")
        }
        guard values == values.sorted() else {
            throw AdvisorReportError.nonCanonicalCollection("candidate.citations")
        }
        return values
    }
}

public struct AdvisorScenarioCandidate: Decodable, Equatable, Sendable {
    public let templateID: AdvisorScenarioTemplateID
    public let scenarioKind: AdvisorScenarioKind
    public let metricIDs: [String]
    public let allocationIDs: [String]
    public let goalIDs: [String]
    public let officialNewsItemIDs: [String]

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case templateID, scenarioKind, metricIDs, allocationIDs, goalIDs, officialNewsItemIDs
    }
    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeySets(
            decoder,
            keySets: [
                CodingKeys.allCases.map(\.rawValue),
                CodingKeys.allCases.filter { $0 != .officialNewsItemIDs }.map(\.rawValue),
            ],
            field: "scenarioCandidate"
        )
        let c = try decoder.container(keyedBy: CodingKeys.self)
        templateID = try c.decode(AdvisorScenarioTemplateID.self, forKey: .templateID)
        scenarioKind = try c.decode(AdvisorScenarioKind.self, forKey: .scenarioKind)
        metricIDs = try AdvisorStatementCandidate.citations(c, .metricIDs, limit: 20, validation: AdvisorReportValidation.isStableID)
        allocationIDs = try AdvisorStatementCandidate.citations(c, .allocationIDs, limit: 10, validation: AdvisorReportValidation.isAllocationID)
        goalIDs = try AdvisorStatementCandidate.citations(c, .goalIDs, limit: 20, validation: AdvisorReportValidation.isStableID)
        officialNewsItemIDs = try c.contains(.officialNewsItemIDs)
            ? AdvisorStatementCandidate.citations(
                c, .officialNewsItemIDs, limit: 0,
                validation: AdvisorReportValidation.isSHA256
            ) : []
        guard !metricIDs.isEmpty || !allocationIDs.isEmpty || !goalIDs.isEmpty else { throw AdvisorReportError.invalidCollection("scenarioCandidate.citations") }
    }
    var canonicalTuple: String { ([templateID.rawValue, scenarioKind.rawValue] + metricIDs + ["|"] + allocationIDs + ["|"] + goalIDs).joined(separator: "\u{1f}") }
}

public struct AdvisorPlanCandidate: Decodable, Equatable, Sendable {
    public let templateID: AdvisorPlanTemplateID
    public let proposalTaskID: String
    public let metricIDs: [String]
    public let allocationIDs: [String]
    public let goalIDs: [String]
    public let officialNewsItemIDs: [String]

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case templateID, proposalTaskID, metricIDs, allocationIDs, goalIDs, officialNewsItemIDs
    }
    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeySets(
            decoder,
            keySets: [
                CodingKeys.allCases.map(\.rawValue),
                CodingKeys.allCases.filter { $0 != .officialNewsItemIDs }.map(\.rawValue),
            ],
            field: "planCandidate"
        )
        let c = try decoder.container(keyedBy: CodingKeys.self)
        templateID = try c.decode(AdvisorPlanTemplateID.self, forKey: .templateID)
        proposalTaskID = try c.decode(String.self, forKey: .proposalTaskID)
        guard AdvisorReportValidation.isProposalTaskID(proposalTaskID) else { throw AdvisorReportError.invalidField("planCandidate.proposalTaskID") }
        metricIDs = try AdvisorStatementCandidate.citations(c, .metricIDs, limit: 20, validation: AdvisorReportValidation.isStableID)
        allocationIDs = try AdvisorStatementCandidate.citations(c, .allocationIDs, limit: 10, validation: AdvisorReportValidation.isAllocationID)
        goalIDs = try AdvisorStatementCandidate.citations(c, .goalIDs, limit: 20, validation: AdvisorReportValidation.isStableID)
        officialNewsItemIDs = try c.contains(.officialNewsItemIDs)
            ? AdvisorStatementCandidate.citations(
                c, .officialNewsItemIDs, limit: 0,
                validation: AdvisorReportValidation.isSHA256
            ) : []
        guard !metricIDs.isEmpty || !allocationIDs.isEmpty || !goalIDs.isEmpty else { throw AdvisorReportError.invalidCollection("planCandidate.citations") }
    }
    var canonicalTuple: String { ([templateID.rawValue, proposalTaskID] + metricIDs + ["|"] + allocationIDs + ["|"] + goalIDs).joined(separator: "\u{1f}") }
}
