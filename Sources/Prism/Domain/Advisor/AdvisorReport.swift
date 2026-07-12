import CryptoKit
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

public struct AdvisorEvidenceCatalog: Codable, Equatable, Sendable {
    public let sourceLedgerRevision: Int
    public let formulaVersion: String
    public let allowedMetricIDs: [String]
    public let officialNewsItemIDs: [String]
    public let proposalTaskIDs: [String]
    public let inputDigest: String
    public let maximumAllowedConfidence: Double
    public let integrityDigest: String

    public init(input: AdvisorAnalysisInput) throws {
        try self.init(
            sourceLedgerRevision: input.sourceLedgerRevision,
            formulaVersion: input.formulaVersion,
            allowedMetricIDs: input.metrics.map(\.id),
            officialNewsItemIDs: input.officialNewsItemIDs,
            proposalTaskIDs: input.proposal?.tasks.map(\.id) ?? [],
            inputDigest: input.canonicalDigest,
            maximumAllowedConfidence: input.maximumAllowedConfidence,
            suppliedIntegrityDigest: nil,
            requireCanonicalOrder: false
        )
    }

    private init(
        sourceLedgerRevision: Int,
        formulaVersion: String,
        allowedMetricIDs: [String],
        officialNewsItemIDs: [String],
        proposalTaskIDs: [String],
        inputDigest: String,
        maximumAllowedConfidence: Double,
        suppliedIntegrityDigest: String?,
        requireCanonicalOrder: Bool
    ) throws {
        guard sourceLedgerRevision >= 0 else {
            throw AdvisorReportError.invalidField("catalog.sourceLedgerRevision")
        }
        let validFormulaVersion = try AdvisorReportValidation.displayText(
            formulaVersion, maximumBytes: 128, field: "catalog.formulaVersion"
        )
        guard allowedMetricIDs.count <= 200,
              officialNewsItemIDs.count <= 20,
              proposalTaskIDs.count <= 24 else {
            throw AdvisorReportError.invalidCollection("catalog")
        }
        guard allowedMetricIDs.allSatisfy(AdvisorReportValidation.isStableID) else {
            throw AdvisorReportError.invalidField("catalog.allowedMetricIDs")
        }
        guard officialNewsItemIDs.allSatisfy(AdvisorReportValidation.isSHA256) else {
            throw AdvisorReportError.invalidField("catalog.officialNewsItemIDs")
        }
        guard proposalTaskIDs.allSatisfy(AdvisorReportValidation.isProposalTaskID) else {
            throw AdvisorReportError.invalidField("catalog.proposalTaskIDs")
        }
        guard AdvisorReportValidation.isSHA256(inputDigest) else {
            throw AdvisorReportError.invalidField("catalog.inputDigest")
        }
        guard maximumAllowedConfidence.isFinite,
              (0...0.8).contains(maximumAllowedConfidence),
              !(maximumAllowedConfidence == 0 && maximumAllowedConfidence.sign == .minus) else {
            throw AdvisorReportError.invalidField("catalog.maximumAllowedConfidence")
        }

        let canonicalMetrics = allowedMetricIDs.sorted()
        let canonicalNews = officialNewsItemIDs.sorted()
        let canonicalProposals = proposalTaskIDs.sorted()
        guard Set(allowedMetricIDs).count == allowedMetricIDs.count,
              Set(officialNewsItemIDs).count == officialNewsItemIDs.count,
              Set(proposalTaskIDs).count == proposalTaskIDs.count else {
            throw AdvisorReportError.invalidCollection("catalog")
        }
        if requireCanonicalOrder {
            guard allowedMetricIDs == canonicalMetrics else {
                throw AdvisorReportError.nonCanonicalCollection("catalog.allowedMetricIDs")
            }
            guard officialNewsItemIDs == canonicalNews else {
                throw AdvisorReportError.nonCanonicalCollection("catalog.officialNewsItemIDs")
            }
            guard proposalTaskIDs == canonicalProposals else {
                throw AdvisorReportError.nonCanonicalCollection("catalog.proposalTaskIDs")
            }
        }

        let digest = try Self.digest(
            sourceLedgerRevision: sourceLedgerRevision,
            formulaVersion: validFormulaVersion,
            allowedMetricIDs: canonicalMetrics,
            officialNewsItemIDs: canonicalNews,
            proposalTaskIDs: canonicalProposals,
            inputDigest: inputDigest,
            maximumAllowedConfidence: maximumAllowedConfidence
        )
        if let suppliedIntegrityDigest, suppliedIntegrityDigest != digest {
            throw AdvisorReportError.derivedFieldMismatch("catalog.integrityDigest")
        }
        self.sourceLedgerRevision = sourceLedgerRevision
        self.formulaVersion = validFormulaVersion
        self.allowedMetricIDs = canonicalMetrics
        self.officialNewsItemIDs = canonicalNews
        self.proposalTaskIDs = canonicalProposals
        self.inputDigest = inputDigest
        self.maximumAllowedConfidence = maximumAllowedConfidence
        self.integrityDigest = digest
    }

    private struct DigestPayload: Encodable {
        let sourceLedgerRevision: Int
        let formulaVersion: String
        let allowedMetricIDs: [String]
        let officialNewsItemIDs: [String]
        let proposalTaskIDs: [String]
        let inputDigest: String
        let maximumAllowedConfidence: Double
    }

    private static func digest(
        sourceLedgerRevision: Int,
        formulaVersion: String,
        allowedMetricIDs: [String],
        officialNewsItemIDs: [String],
        proposalTaskIDs: [String],
        inputDigest: String,
        maximumAllowedConfidence: Double
    ) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(DigestPayload(
            sourceLedgerRevision: sourceLedgerRevision,
            formulaVersion: formulaVersion,
            allowedMetricIDs: allowedMetricIDs,
            officialNewsItemIDs: officialNewsItemIDs,
            proposalTaskIDs: proposalTaskIDs,
            inputDigest: inputDigest,
            maximumAllowedConfidence: maximumAllowedConfidence
        ))
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case sourceLedgerRevision
        case formulaVersion
        case allowedMetricIDs
        case officialNewsItemIDs
        case proposalTaskIDs
        case inputDigest
        case maximumAllowedConfidence
        case integrityDigest
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder, keys: CodingKeys.allCases.map(\.rawValue), field: "catalog"
        )
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawFormulaVersion = try container.decode(String.self, forKey: .formulaVersion)
        try self.init(
            sourceLedgerRevision: container.decode(Int.self, forKey: .sourceLedgerRevision),
            formulaVersion: rawFormulaVersion,
            allowedMetricIDs: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .allowedMetricIDs, limit: 200, field: "catalog.allowedMetricIDs"
            ),
            officialNewsItemIDs: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .officialNewsItemIDs, limit: 20, field: "catalog.officialNewsItemIDs"
            ),
            proposalTaskIDs: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .proposalTaskIDs, limit: 24, field: "catalog.proposalTaskIDs"
            ),
            inputDigest: container.decode(String.self, forKey: .inputDigest),
            maximumAllowedConfidence: container.decode(Double.self, forKey: .maximumAllowedConfidence),
            suppliedIntegrityDigest: container.decode(String.self, forKey: .integrityDigest),
            requireCanonicalOrder: true
        )
        guard rawFormulaVersion == formulaVersion else {
            throw AdvisorReportError.invalidField("catalog.formulaVersion")
        }
    }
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

public struct AdvisorReport: Codable, Equatable, Sendable, Identifiable {
    public static let currentSchemaVersion = 1
    public let schemaVersion: Int
    public let id: String
    public let sourceLedgerRevision: Int
    public let catalog: AdvisorEvidenceCatalog
    public let conclusion: AdvisorCitedStatement
    public let support: [AdvisorCitedStatement]
    public let counterevidence: [AdvisorCitedStatement]
    public let advantages: [AdvisorCitedStatement]
    public let risks: [AdvisorCitedStatement]
    public let dataGaps: [AdvisorCitedStatement]
    public let scenarios: [AdvisorScenarioInterpretation]
    public let plans: [AdvisorPlanInterpretation]
    public let triggers: [AdvisorCitedStatement]
    public let reviewConditions: [AdvisorCitedStatement]
    public let confidence: Double
    public let audit: AdvisorAuditMetadata

    /// Creates a report whose citations are authorized by the supplied trusted analysis input.
    /// A catalog decoded from persistence is only an integrity envelope and is never an
    /// authorization root by itself.
    public init(
        id: String,
        against input: AdvisorAnalysisInput,
        conclusion: AdvisorCitedStatement,
        support: [AdvisorCitedStatement],
        counterevidence: [AdvisorCitedStatement],
        advantages: [AdvisorCitedStatement],
        risks: [AdvisorCitedStatement],
        dataGaps: [AdvisorCitedStatement],
        scenarios: [AdvisorScenarioInterpretation],
        plans: [AdvisorPlanInterpretation],
        triggers: [AdvisorCitedStatement],
        reviewConditions: [AdvisorCitedStatement],
        confidence: Double,
        audit: AdvisorAuditMetadata
    ) throws {
        let catalog = try AdvisorEvidenceCatalog(input: input)
        try self.init(
            schemaVersion: Self.currentSchemaVersion, id: id,
            sourceLedgerRevision: input.sourceLedgerRevision, catalog: catalog,
            conclusion: conclusion, support: support, counterevidence: counterevidence,
            advantages: advantages, risks: risks, dataGaps: dataGaps,
            scenarios: scenarios, plans: plans, triggers: triggers,
            reviewConditions: reviewConditions, confidence: confidence, audit: audit,
            requireCanonicalOrder: false
        )
        try validate(against: input)
    }

    // Structural construction is internal for decoding tests. It does not establish that a
    // self-consistent catalog came from the current trusted input.
    init(
        id: String,
        sourceLedgerRevision: Int,
        catalog: AdvisorEvidenceCatalog,
        conclusion: AdvisorCitedStatement,
        support: [AdvisorCitedStatement],
        counterevidence: [AdvisorCitedStatement],
        advantages: [AdvisorCitedStatement],
        risks: [AdvisorCitedStatement],
        dataGaps: [AdvisorCitedStatement],
        scenarios: [AdvisorScenarioInterpretation],
        plans: [AdvisorPlanInterpretation],
        triggers: [AdvisorCitedStatement],
        reviewConditions: [AdvisorCitedStatement],
        confidence: Double,
        audit: AdvisorAuditMetadata
    ) throws {
        try self.init(
            schemaVersion: Self.currentSchemaVersion, id: id,
            sourceLedgerRevision: sourceLedgerRevision, catalog: catalog,
            conclusion: conclusion, support: support, counterevidence: counterevidence,
            advantages: advantages, risks: risks, dataGaps: dataGaps,
            scenarios: scenarios, plans: plans, triggers: triggers,
            reviewConditions: reviewConditions, confidence: confidence, audit: audit,
            requireCanonicalOrder: false
        )
    }

    private init(
        schemaVersion: Int,
        id: String,
        sourceLedgerRevision: Int,
        catalog: AdvisorEvidenceCatalog,
        conclusion: AdvisorCitedStatement,
        support: [AdvisorCitedStatement],
        counterevidence: [AdvisorCitedStatement],
        advantages: [AdvisorCitedStatement],
        risks: [AdvisorCitedStatement],
        dataGaps: [AdvisorCitedStatement],
        scenarios: [AdvisorScenarioInterpretation],
        plans: [AdvisorPlanInterpretation],
        triggers: [AdvisorCitedStatement],
        reviewConditions: [AdvisorCitedStatement],
        confidence: Double,
        audit: AdvisorAuditMetadata,
        requireCanonicalOrder: Bool
    ) throws {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw AdvisorReportError.unsupportedSchemaVersion(schemaVersion)
        }
        let validID = try AdvisorReportValidation.stableID(id, field: "report.id")
        guard sourceLedgerRevision >= 0 else {
            throw AdvisorReportError.invalidField("sourceLedgerRevision")
        }
        guard sourceLedgerRevision == catalog.sourceLedgerRevision else {
            throw AdvisorReportError.derivedFieldMismatch("sourceLedgerRevision")
        }
        guard confidence.isFinite, (0...catalog.maximumAllowedConfidence).contains(confidence) else {
            throw AdvisorReportError.invalidField("confidence")
        }
        guard audit.inputDigest == catalog.inputDigest else {
            throw AdvisorReportError.derivedFieldMismatch("audit.inputDigest")
        }
        let statementSections: [(String, [AdvisorCitedStatement])] = [
            ("support", support), ("counterevidence", counterevidence),
            ("advantages", advantages), ("risks", risks), ("dataGaps", dataGaps),
            ("triggers", triggers), ("reviewConditions", reviewConditions)
        ]
        for (field, values) in statementSections {
            guard values.count <= 20 else { throw AdvisorReportError.invalidCollection(field) }
        }
        guard scenarios.count <= 20, plans.count <= 20 else {
            throw AdvisorReportError.invalidCollection("report.sections")
        }
        guard !catalog.proposalTaskIDs.isEmpty || plans.isEmpty else {
            throw AdvisorReportError.invalidCollection("plans")
        }

        let canonicalSupport = support.sorted { $0.id < $1.id }
        let canonicalCounter = counterevidence.sorted { $0.id < $1.id }
        let canonicalAdvantages = advantages.sorted { $0.id < $1.id }
        let canonicalRisks = risks.sorted { $0.id < $1.id }
        let canonicalGaps = dataGaps.sorted { $0.id < $1.id }
        let canonicalScenarios = scenarios.sorted { $0.id < $1.id }
        let canonicalPlans = plans.sorted { $0.id < $1.id }
        let canonicalTriggers = triggers.sorted { $0.id < $1.id }
        let canonicalReviews = reviewConditions.sorted { $0.id < $1.id }
        if requireCanonicalOrder {
            let checks: [(String, Bool)] = [
                ("support", support == canonicalSupport),
                ("counterevidence", counterevidence == canonicalCounter),
                ("advantages", advantages == canonicalAdvantages),
                ("risks", risks == canonicalRisks), ("dataGaps", dataGaps == canonicalGaps),
                ("scenarios", scenarios == canonicalScenarios), ("plans", plans == canonicalPlans),
                ("triggers", triggers == canonicalTriggers),
                ("reviewConditions", reviewConditions == canonicalReviews)
            ]
            if let failed = checks.first(where: { !$0.1 }) {
                throw AdvisorReportError.nonCanonicalCollection(failed.0)
            }
            guard id == validID else { throw AdvisorReportError.invalidField("report.id") }
        }

        let allIDs = [conclusion.id]
            + statementSections.flatMap { $0.1.map(\.id) }
            + scenarios.map(\.id) + plans.map(\.id)
        guard Set(allIDs).count == allIDs.count else {
            throw AdvisorReportError.invalidCollection("report.itemIDs")
        }
        guard Set(scenarios.map(\.scenarioID)).count == scenarios.count else {
            throw AdvisorReportError.invalidCollection("scenarios.scenarioID")
        }
        guard Set(plans.map(\.proposalTaskID)).count == plans.count else {
            throw AdvisorReportError.invalidCollection("plans.proposalTaskID")
        }

        let allowedMetrics = Set(catalog.allowedMetricIDs)
        let allowedNews = Set(catalog.officialNewsItemIDs)
        let allowedProposals = Set(catalog.proposalTaskIDs)
        func validate(metricIDs: [String], newsIDs: [String], field: String) throws {
            guard Set(metricIDs).isSubset(of: allowedMetrics) else {
                throw AdvisorReportError.unknownReference("\(field).metricIDs")
            }
            guard Set(newsIDs).isSubset(of: allowedNews) else {
                throw AdvisorReportError.unknownReference("\(field).officialNewsItemIDs")
            }
        }
        try validate(
            metricIDs: conclusion.metricIDs,
            newsIDs: conclusion.officialNewsItemIDs,
            field: "conclusion"
        )
        for (field, values) in statementSections {
            for value in values {
                try validate(
                    metricIDs: value.metricIDs,
                    newsIDs: value.officialNewsItemIDs,
                    field: field
                )
            }
        }
        for scenario in scenarios {
            try validate(
                metricIDs: scenario.metricIDs,
                newsIDs: scenario.officialNewsItemIDs,
                field: "scenarios"
            )
        }
        for plan in plans {
            guard allowedProposals.contains(plan.proposalTaskID) else {
                throw AdvisorReportError.unknownReference("plans.proposalTaskID")
            }
            guard Set(plan.metricIDs).isSubset(of: allowedMetrics) else {
                throw AdvisorReportError.unknownReference("plans.metricIDs")
            }
        }

        self.schemaVersion = schemaVersion
        self.id = validID
        self.sourceLedgerRevision = sourceLedgerRevision
        self.catalog = catalog
        self.conclusion = conclusion
        self.support = canonicalSupport
        self.counterevidence = canonicalCounter
        self.advantages = canonicalAdvantages
        self.risks = canonicalRisks
        self.dataGaps = canonicalGaps
        self.scenarios = canonicalScenarios
        self.plans = canonicalPlans
        self.triggers = canonicalTriggers
        self.reviewConditions = canonicalReviews
        self.confidence = confidence
        self.audit = audit
    }

    /// Reauthorizes a structurally valid persisted or provider-produced report against the
    /// exact trusted input. The catalog integrity digest detects accidental/torn changes only;
    /// it is not a security authorization mechanism.
    public func validate(against input: AdvisorAnalysisInput) throws {
        let expectedCatalog = try AdvisorEvidenceCatalog(input: input)
        guard catalog == expectedCatalog else {
            throw AdvisorReportError.derivedFieldMismatch("catalog.trustedInput")
        }
        guard sourceLedgerRevision == input.sourceLedgerRevision,
              catalog.formulaVersion == input.formulaVersion,
              audit.inputDigest == input.canonicalDigest else {
            throw AdvisorReportError.derivedFieldMismatch("report.trustedInput")
        }
        try validateReferences(against: expectedCatalog)
    }

    private func validateReferences(against trustedCatalog: AdvisorEvidenceCatalog) throws {
        let allowedMetrics = Set(trustedCatalog.allowedMetricIDs)
        let allowedNews = Set(trustedCatalog.officialNewsItemIDs)
        let allowedProposals = Set(trustedCatalog.proposalTaskIDs)

        func validate(_ metricIDs: [String], _ newsIDs: [String], field: String) throws {
            guard Set(metricIDs).isSubset(of: allowedMetrics) else {
                throw AdvisorReportError.unknownReference("\(field).metricIDs")
            }
            guard Set(newsIDs).isSubset(of: allowedNews) else {
                throw AdvisorReportError.unknownReference("\(field).officialNewsItemIDs")
            }
        }

        try validate(conclusion.metricIDs, conclusion.officialNewsItemIDs, field: "conclusion")
        let sections: [(String, [AdvisorCitedStatement])] = [
            ("support", support), ("counterevidence", counterevidence),
            ("advantages", advantages), ("risks", risks), ("dataGaps", dataGaps),
            ("triggers", triggers), ("reviewConditions", reviewConditions)
        ]
        for (field, statements) in sections {
            for statement in statements {
                try validate(statement.metricIDs, statement.officialNewsItemIDs, field: field)
            }
        }
        for scenario in scenarios {
            try validate(scenario.metricIDs, scenario.officialNewsItemIDs, field: "scenarios")
        }
        for plan in plans {
            guard allowedProposals.contains(plan.proposalTaskID) else {
                throw AdvisorReportError.unknownReference("plans.proposalTaskID")
            }
            guard Set(plan.metricIDs).isSubset(of: allowedMetrics) else {
                throw AdvisorReportError.unknownReference("plans.metricIDs")
            }
        }
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, id, sourceLedgerRevision, catalog, conclusion, support
        case counterevidence, advantages, risks, dataGaps, scenarios, plans, triggers
        case reviewConditions, confidence, audit
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder, keys: CodingKeys.allCases.map(\.rawValue), field: "report"
        )
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            schemaVersion: container.decode(Int.self, forKey: .schemaVersion),
            id: container.decode(String.self, forKey: .id),
            sourceLedgerRevision: container.decode(Int.self, forKey: .sourceLedgerRevision),
            catalog: container.decode(AdvisorEvidenceCatalog.self, forKey: .catalog),
            conclusion: container.decode(AdvisorCitedStatement.self, forKey: .conclusion),
            support: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .support, limit: 20, field: "support"
            ),
            counterevidence: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .counterevidence, limit: 20, field: "counterevidence"
            ),
            advantages: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .advantages, limit: 20, field: "advantages"
            ),
            risks: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .risks, limit: 20, field: "risks"
            ),
            dataGaps: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .dataGaps, limit: 20, field: "dataGaps"
            ),
            scenarios: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .scenarios, limit: 20, field: "scenarios"
            ),
            plans: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .plans, limit: 20, field: "plans"
            ),
            triggers: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .triggers, limit: 20, field: "triggers"
            ),
            reviewConditions: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .reviewConditions, limit: 20, field: "reviewConditions"
            ),
            confidence: container.decode(Double.self, forKey: .confidence),
            audit: container.decode(AdvisorAuditMetadata.self, forKey: .audit),
            requireCanonicalOrder: true
        )
    }
}

private enum AdvisorReportValidation {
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

private struct AdvisorReportDynamicCodingKey: CodingKey {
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
