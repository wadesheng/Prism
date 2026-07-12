import Foundation

/// Strictly decoded model output. Structural validity does not authorize any citation.
/// Call `validate(against:audit:)` with the exact trusted input before publication.
public struct AdvisorReportCandidate: Decodable, Sendable {
    public let schemaVersion: Int
    public let id: String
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

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, id, conclusion, support, counterevidence, advantages, risks
        case dataGaps, scenarios, plans, triggers, reviewConditions, confidence
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder, keys: CodingKeys.allCases.map(\.rawValue), field: "reportCandidate"
        )
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            schemaVersion: container.decode(Int.self, forKey: .schemaVersion),
            id: container.decode(String.self, forKey: .id),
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
            requireCanonicalOrder: true
        )
    }

    fileprivate init(
        schemaVersion: Int,
        id: String,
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
        requireCanonicalOrder: Bool
    ) throws {
        guard schemaVersion == AdvisorReport.currentSchemaVersion else {
            throw AdvisorReportError.unsupportedSchemaVersion(schemaVersion)
        }
        self.id = try AdvisorReportValidation.stableID(id, field: "report.id")
        let sections: [(String, [AdvisorCitedStatement])] = [
            ("support", support), ("counterevidence", counterevidence),
            ("advantages", advantages), ("risks", risks), ("dataGaps", dataGaps),
            ("triggers", triggers), ("reviewConditions", reviewConditions)
        ]
        guard sections.allSatisfy({ $0.1.count <= 20 }),
              scenarios.count <= 20, plans.count <= 20 else {
            throw AdvisorReportError.invalidCollection("reportCandidate.sections")
        }
        guard confidence.isFinite, confidence >= 0,
              !(confidence == 0 && confidence.sign == .minus) else {
            throw AdvisorReportError.invalidField("confidence")
        }
        func canonical<T: Identifiable & Equatable>(_ values: [T], field: String) throws -> [T]
        where T.ID == String {
            let sorted = values.sorted { $0.id < $1.id }
            if requireCanonicalOrder, values != sorted {
                throw AdvisorReportError.nonCanonicalCollection(field)
            }
            return sorted
        }
        let canonicalSupport = try canonical(support, field: "support")
        let canonicalCounter = try canonical(counterevidence, field: "counterevidence")
        let canonicalAdvantages = try canonical(advantages, field: "advantages")
        let canonicalRisks = try canonical(risks, field: "risks")
        let canonicalGaps = try canonical(dataGaps, field: "dataGaps")
        let canonicalScenarios = try canonical(scenarios, field: "scenarios")
        let canonicalPlans = try canonical(plans, field: "plans")
        let canonicalTriggers = try canonical(triggers, field: "triggers")
        let canonicalReviews = try canonical(reviewConditions, field: "reviewConditions")
        let allIDs = [conclusion.id] + sections.flatMap { $0.1.map(\.id) }
            + scenarios.map(\.id) + plans.map(\.id)
        guard Set(allIDs).count == allIDs.count,
              Set(scenarios.map(\.scenarioID)).count == scenarios.count,
              Set(plans.map(\.proposalTaskID)).count == plans.count else {
            throw AdvisorReportError.invalidCollection("reportCandidate.itemIDs")
        }
        self.schemaVersion = schemaVersion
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
    }

    public func validate(
        against input: AdvisorAnalysisInput,
        audit: AdvisorAuditMetadata
    ) throws -> AdvisorReport {
        try AdvisorReport(
            id: id, against: input, conclusion: conclusion, support: support,
            counterevidence: counterevidence, advantages: advantages, risks: risks,
            dataGaps: dataGaps, scenarios: scenarios, plans: plans, triggers: triggers,
            reviewConditions: reviewConditions, confidence: confidence, audit: audit
        )
    }
}

public struct AdvisorReport: Encodable, Equatable, Sendable, Identifiable {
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

        try AdvisorReferenceValidator.validate(
            catalog: catalog, conclusion: conclusion, sections: statementSections,
            scenarios: scenarios, plans: plans
        )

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
        let sections: [(String, [AdvisorCitedStatement])] = [
            ("support", support), ("counterevidence", counterevidence),
            ("advantages", advantages), ("risks", risks), ("dataGaps", dataGaps),
            ("triggers", triggers), ("reviewConditions", reviewConditions)
        ]
        try AdvisorReferenceValidator.validate(
            catalog: trustedCatalog, conclusion: conclusion, sections: sections,
            scenarios: scenarios, plans: plans
        )
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, id, sourceLedgerRevision, catalog, conclusion, support
        case counterevidence, advantages, risks, dataGaps, scenarios, plans, triggers
        case reviewConditions, confidence, audit
    }

    public static func decode(
        from data: Data,
        against input: AdvisorAnalysisInput,
        audit: AdvisorAuditMetadata
    ) throws -> AdvisorReport {
        let envelope = try JSONDecoder().decode(PersistedEnvelope.self, from: data)
        let report = try envelope.candidate.validate(against: input, audit: audit)
        guard envelope.sourceLedgerRevision == report.sourceLedgerRevision,
              envelope.catalog == report.catalog,
              envelope.audit == report.audit else {
            throw AdvisorReportError.derivedFieldMismatch("persistedReport.trustedInput")
        }
        return report
    }

    private struct PersistedEnvelope: Decodable {
        let sourceLedgerRevision: Int
        let catalog: AdvisorEvidenceCatalog
        let audit: AdvisorAuditMetadata
        let candidate: AdvisorReportCandidate

        init(from decoder: Decoder) throws {
            try AdvisorReportValidation.requireKnownKeys(
                decoder, keys: CodingKeys.allCases.map(\.rawValue), field: "persistedReport"
            )
            let container = try decoder.container(keyedBy: CodingKeys.self)
            sourceLedgerRevision = try container.decode(Int.self, forKey: .sourceLedgerRevision)
            catalog = try container.decode(AdvisorEvidenceCatalog.self, forKey: .catalog)
            audit = try container.decode(AdvisorAuditMetadata.self, forKey: .audit)
            candidate = try AdvisorReportCandidate(
                schemaVersion: container.decode(Int.self, forKey: .schemaVersion),
                id: container.decode(String.self, forKey: .id),
                conclusion: container.decode(AdvisorCitedStatement.self, forKey: .conclusion),
                support: AdvisorReportValidation.decodeBoundedArray(
                    from: container, forKey: .support, limit: 20, field: "support"
                ),
                counterevidence: AdvisorReportValidation.decodeBoundedArray(
                    from: container, forKey: .counterevidence, limit: 20, field: "counterevidence"
                ),
                advantages: AdvisorReportValidation.decodeBoundedArray(
                    from: container, forKey: .advantages, limit: 20, field: "advantages"
                ),
                risks: AdvisorReportValidation.decodeBoundedArray(
                    from: container, forKey: .risks, limit: 20, field: "risks"
                ),
                dataGaps: AdvisorReportValidation.decodeBoundedArray(
                    from: container, forKey: .dataGaps, limit: 20, field: "dataGaps"
                ),
                scenarios: AdvisorReportValidation.decodeBoundedArray(
                    from: container, forKey: .scenarios, limit: 20, field: "scenarios"
                ),
                plans: AdvisorReportValidation.decodeBoundedArray(
                    from: container, forKey: .plans, limit: 20, field: "plans"
                ),
                triggers: AdvisorReportValidation.decodeBoundedArray(
                    from: container, forKey: .triggers, limit: 20, field: "triggers"
                ),
                reviewConditions: AdvisorReportValidation.decodeBoundedArray(
                    from: container, forKey: .reviewConditions, limit: 20, field: "reviewConditions"
                ),
                confidence: container.decode(Double.self, forKey: .confidence),
                requireCanonicalOrder: true
            )
        }
    }
}

private enum AdvisorReferenceValidator {
    static func validate(
        catalog: AdvisorEvidenceCatalog,
        conclusion: AdvisorCitedStatement,
        sections: [(String, [AdvisorCitedStatement])],
        scenarios: [AdvisorScenarioInterpretation],
        plans: [AdvisorPlanInterpretation]
    ) throws {
        let allowedMetrics = Set(catalog.allowedMetricIDs)
        let allowedNews = Set(catalog.officialNewsItemIDs)
        let allowedProposals = Set(catalog.proposalTaskIDs)

        func validateCitations(_ metricIDs: [String], _ newsIDs: [String], field: String) throws {
            guard Set(metricIDs).isSubset(of: allowedMetrics) else {
                throw AdvisorReportError.unknownReference("\(field).metricIDs")
            }
            guard Set(newsIDs).isSubset(of: allowedNews) else {
                throw AdvisorReportError.unknownReference("\(field).officialNewsItemIDs")
            }
        }

        try validateCitations(
            conclusion.metricIDs, conclusion.officialNewsItemIDs, field: "conclusion"
        )
        for (field, statements) in sections {
            for statement in statements {
                try validateCitations(
                    statement.metricIDs, statement.officialNewsItemIDs, field: field
                )
            }
        }
        for scenario in scenarios {
            try validateCitations(
                scenario.metricIDs, scenario.officialNewsItemIDs, field: "scenarios"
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
    }
}
