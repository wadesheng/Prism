import Foundation

struct AdvisorPersistedRendererAuthorization: Sendable {
    fileprivate init() {}
}

/// Strict untrusted model selection. It contains no display prose or model-authored IDs.
public struct AdvisorReportCandidate: Decodable, Equatable, Sendable {
    public let schemaVersion: Int
    public let conclusion: AdvisorStatementCandidate
    public let support, counterevidence, advantages, risks, dataGaps: [AdvisorStatementCandidate]
    public let scenarios: [AdvisorScenarioCandidate]
    public let plans: [AdvisorPlanCandidate]
    public let triggers, reviewConditions: [AdvisorStatementCandidate]
    public let confidence: Double

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, conclusion, support, counterevidence, advantages, risks, dataGaps
        case scenarios, plans, triggers, reviewConditions, confidence
    }
    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(decoder, keys: CodingKeys.allCases.map(\.rawValue), field: "reportCandidate")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        guard schemaVersion == AdvisorReport.currentSchemaVersion else { throw AdvisorReportError.unsupportedSchemaVersion(schemaVersion) }
        conclusion = try c.decode(AdvisorStatementCandidate.self, forKey: .conclusion)
        support = try Self.section(c, .support, kind: .support)
        counterevidence = try Self.section(c, .counterevidence, kind: .counterevidence)
        advantages = try Self.section(c, .advantages, kind: .advantages)
        risks = try Self.section(c, .risks, kind: .risks)
        dataGaps = try Self.section(c, .dataGaps, kind: .dataGaps)
        triggers = try Self.section(c, .triggers, kind: .triggers)
        reviewConditions = try Self.section(c, .reviewConditions, kind: .reviewConditions)
        let decodedScenarios: [AdvisorScenarioCandidate] =
            try AdvisorReportValidation.decodeBoundedArray(
                from: c,
                forKey: .scenarios,
                limit: 1,
                field: "scenarios"
            )
        scenarios = try Self.canonicalized(
            decodedScenarios,
            field: "scenarios",
            tuple: { $0.canonicalTuple }
        )
        let decodedPlans: [AdvisorPlanCandidate] =
            try AdvisorReportValidation.decodeBoundedArray(
                from: c,
                forKey: .plans,
                limit: 20,
                field: "plans"
            )
        plans = try Self.canonicalized(
            decodedPlans,
            field: "plans",
            tuple: { $0.canonicalTuple }
        )
        confidence = try c.decode(Double.self, forKey: .confidence)
        guard conclusion.isCompatible(with: .conclusion), confidence.isFinite, confidence >= 0,
              !(confidence == 0 && confidence.sign == .minus) else { throw AdvisorReportError.invalidField("candidate") }
        guard Set(plans.map(\.proposalTaskID)).count == plans.count else { throw AdvisorReportError.invalidCollection("plans.proposalTaskID") }
    }
    private static func section(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys, kind: AdvisorCandidateSection) throws -> [AdvisorStatementCandidate] {
        let values: [AdvisorStatementCandidate] = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: key, limit: 20, field: kind.rawValue)
        guard values.allSatisfy({ $0.isCompatible(with: kind) }) else { throw AdvisorReportError.invalidField("\(kind.rawValue).templateID") }
        return try canonicalized(
            values,
            field: kind.rawValue,
            tuple: { $0.canonicalTuple }
        )
    }
    private static func canonicalized<T>(
        _ values: [T],
        field: String,
        tuple: (T) -> String
    ) throws -> [T] {
        let tuples = values.map(tuple)
        guard Set(tuples).count == tuples.count else { throw AdvisorReportError.invalidCollection("\(field).semanticDuplicates") }
        return zip(tuples, values)
            .sorted { $0.0 < $1.0 }
            .map { $0.1 }
    }
}

public struct AdvisorReport: Encodable, Equatable, Sendable, Identifiable {
    public static let currentSchemaVersion = 1
    public let schemaVersion: Int, rendererVersion: Int, sourceLedgerRevision: Int
    public let id: String
    public let catalog: AdvisorEvidenceCatalog
    public let conclusion: AdvisorCitedStatement
    public let support, counterevidence, advantages, risks, dataGaps: [AdvisorCitedStatement]
    public let scenarios: [AdvisorScenarioInterpretation]
    public let plans: [AdvisorPlanInterpretation]
    public let triggers, reviewConditions: [AdvisorCitedStatement]
    public let confidence: Double
    public let audit: AdvisorAuditMetadata
    public let labelSnapshot: AdvisorReportLabelSnapshot
    public let newsEvidence: [AdvisorReportNewsEvidenceSnapshot]
    public let newsCoverage: AdvisorNewsCoverage

    public static func finalize(
        guarded: GuardedAdvisorCandidate,
        audit: AdvisorAuditMetadata
    ) throws -> AdvisorReport {
        try finalize(
            guarded: guarded,
            audit: audit,
            labelSnapshot: .notRecorded,
            availableNewsEvidence: [],
            newsCoverage: .noBrief
        )
    }

    static func finalize(
        guarded: GuardedAdvisorCandidate,
        audit: AdvisorAuditMetadata,
        labelSnapshot: AdvisorReportLabelSnapshot,
        availableNewsEvidence: [AdvisorReportNewsEvidenceSnapshot] = [],
        newsCoverage: AdvisorNewsCoverage = .noBrief
    ) throws -> AdvisorReport {
        guard audit.inputDigest == guarded.input.canonicalDigest else { throw AdvisorReportError.derivedFieldMismatch("audit.inputDigest") }
        try labelSnapshot.validate(against: guarded.candidate)
        let rendered = try AdvisorTemplateRenderer.render(
            candidate: guarded.candidate,
            input: guarded.input,
            version: guarded.rendererVersion,
            labelSnapshot: labelSnapshot
        )
        var citedNewsIDs = Set(rendered.conclusion.officialNewsItemIDs)
        for values in [
            rendered.support, rendered.counterevidence, rendered.advantages,
            rendered.risks, rendered.dataGaps, rendered.triggers,
            rendered.reviewConditions,
        ] {
            citedNewsIDs.formUnion(values.flatMap(\.officialNewsItemIDs))
        }
        citedNewsIDs.formUnion(rendered.scenarios.flatMap(\.officialNewsItemIDs))
        citedNewsIDs.formUnion(rendered.plans.flatMap(\.officialNewsItemIDs))
        let evidenceByID = Dictionary(uniqueKeysWithValues: availableNewsEvidence.map {
            ($0.id, $0)
        })
        guard citedNewsIDs.isSubset(of: Set(evidenceByID.keys)) else {
            throw AdvisorReportError.unknownReference("report.newsEvidence")
        }
        let newsEvidence = citedNewsIDs.sorted().compactMap { evidenceByID[$0] }
        let inputFacts = Dictionary(uniqueKeysWithValues: guarded.input.officialNewsFacts.map {
            ($0.newsItemID, $0)
        })
        guard newsEvidence.allSatisfy({ inputFacts[$0.id] == $0.cloudFact }) else {
            throw AdvisorReportError.derivedFieldMismatch("report.newsEvidence.cloudFact")
        }
        return AdvisorReport(
            guarded: guarded,
            rendered: rendered,
            audit: audit,
            labelSnapshot: labelSnapshot,
            newsEvidence: newsEvidence,
            newsCoverage: newsCoverage
        )
    }
    private init(
        guarded: GuardedAdvisorCandidate,
        rendered r: AdvisorRenderedReport,
        audit: AdvisorAuditMetadata,
        labelSnapshot: AdvisorReportLabelSnapshot,
        newsEvidence: [AdvisorReportNewsEvidenceSnapshot],
        newsCoverage: AdvisorNewsCoverage
    ) {
        schemaVersion = Self.currentSchemaVersion; rendererVersion = guarded.rendererVersion
        id = "advisor:\(guarded.input.canonicalDigest)"; sourceLedgerRevision = guarded.input.sourceLedgerRevision
        catalog = guarded.catalog; conclusion = r.conclusion; support = r.support
        counterevidence = r.counterevidence; advantages = r.advantages; risks = r.risks
        dataGaps = r.dataGaps; scenarios = r.scenarios; plans = r.plans; triggers = r.triggers
        reviewConditions = r.reviewConditions; confidence = guarded.candidate.confidence; self.audit = audit
        self.labelSnapshot = labelSnapshot
        self.newsEvidence = newsEvidence
        self.newsCoverage = newsCoverage
    }
    public func validate(against input: AdvisorAnalysisInput) throws {
        guard catalog == (try AdvisorEvidenceCatalog(input: input)), id == "advisor:\(input.canonicalDigest)",
              audit.inputDigest == input.canonicalDigest else { throw AdvisorReportError.derivedFieldMismatch("report.trustedInput") }
    }

    public static func decode(from data: Data, against input: AdvisorAnalysisInput, audit: AdvisorAuditMetadata) throws -> AdvisorReport {
        let envelope = try JSONDecoder().decode(PersistedEnvelope.self, from: data)
        let candidate = try envelope.makeCandidate()
        let guarded = try AdvisorCandidateValidator().validatePersisted(
            authorization: AdvisorPersistedRendererAuthorization(), candidate: candidate,
            against: input, rendererVersion: envelope.rendererVersion
        )
        let report = try finalize(
            guarded: guarded,
            audit: audit,
            labelSnapshot: envelope.labelSnapshot,
            availableNewsEvidence: envelope.newsEvidence,
            newsCoverage: envelope.newsCoverage
        )
        guard envelope.matches(report), envelope.audit == audit else { throw AdvisorReportError.derivedFieldMismatch("persistedReport.renderedContent") }
        return report
    }

    static func decodeSnapshotBacked(
        from data: Data,
        against financialInput: AdvisorAnalysisInput,
        audit: AdvisorAuditMetadata
    ) throws -> AdvisorReport {
        let envelope = try JSONDecoder().decode(PersistedEnvelope.self, from: data)
        let validationInput = try envelope.newsEvidence.isEmpty
            ? financialInput
            : financialInput.replacingOfficialNewsFacts(envelope.newsEvidence.map(\.cloudFact))
        let candidate = try envelope.makeCandidate()
        let guarded = try AdvisorCandidateValidator().validatePersisted(
            authorization: AdvisorPersistedRendererAuthorization(),
            candidate: candidate,
            against: validationInput,
            rendererVersion: envelope.rendererVersion
        )
        try envelope.labelSnapshot.validate(against: candidate)
        let rendered = try AdvisorTemplateRenderer.render(
            candidate: candidate,
            input: validationInput,
            version: envelope.rendererVersion,
            labelSnapshot: envelope.labelSnapshot
        )
        let citedIDs = citedNewsIDs(in: rendered)
        guard citedIDs == Set(envelope.newsEvidence.map(\.id)),
              citedIDs.isSubset(of: Set(envelope.catalog.officialNewsItemIDs)),
              envelope.catalog.sourceLedgerRevision == financialInput.sourceLedgerRevision,
              envelope.catalog.formulaVersion == financialInput.formulaVersion,
              envelope.catalog.allowedMetricIDs == financialInput.metrics.map(\.id).sorted(),
              envelope.catalog.allowedAllocationIDs == financialInput.allocations.map(\.id).sorted(),
              envelope.catalog.allowedGoalIDs == financialInput.goals.map(\.id).sorted(),
              envelope.catalog.proposalTaskIDs
                == (financialInput.proposal?.tasks.map(\.id) ?? []).sorted(),
              envelope.catalog.maximumAllowedConfidence
                == financialInput.maximumAllowedConfidence,
              envelope.audit == audit,
              envelope.id == "advisor:\(audit.inputDigest)"
        else {
            throw AdvisorReportError.derivedFieldMismatch("persistedReport.snapshotBinding")
        }
        let report = AdvisorReport(envelope: envelope, rendered: rendered)
        guard envelope.matches(report) else {
            throw AdvisorReportError.derivedFieldMismatch("persistedReport.renderedContent")
        }
        _ = guarded
        return report
    }

    static func hasPersistedNewsInput(_ data: Data) throws -> Bool {
        try !JSONDecoder().decode(PersistedEnvelope.self, from: data)
            .catalog.officialNewsItemIDs.isEmpty
    }

    static func persistedNewsCoverage(_ data: Data) throws -> AdvisorNewsCoverage? {
        let envelope = try JSONDecoder().decode(PersistedEnvelope.self, from: data)
        return envelope.hasPersistedNewsCoverageConstraints ? envelope.newsCoverage : nil
    }

    private static func citedNewsIDs(in rendered: AdvisorRenderedReport) -> Set<String> {
        var result = Set(rendered.conclusion.officialNewsItemIDs)
        for values in [
            rendered.support, rendered.counterevidence, rendered.advantages,
            rendered.risks, rendered.dataGaps, rendered.triggers,
            rendered.reviewConditions,
        ] {
            result.formUnion(values.flatMap(\.officialNewsItemIDs))
        }
        result.formUnion(rendered.scenarios.flatMap(\.officialNewsItemIDs))
        result.formUnion(rendered.plans.flatMap(\.officialNewsItemIDs))
        return result
    }

    private init(envelope: PersistedEnvelope, rendered r: AdvisorRenderedReport) {
        schemaVersion = envelope.schemaVersion
        rendererVersion = envelope.rendererVersion
        sourceLedgerRevision = envelope.sourceLedgerRevision
        id = envelope.id
        catalog = envelope.catalog
        conclusion = r.conclusion
        support = r.support
        counterevidence = r.counterevidence
        advantages = r.advantages
        risks = r.risks
        dataGaps = r.dataGaps
        scenarios = r.scenarios
        plans = r.plans
        triggers = r.triggers
        reviewConditions = r.reviewConditions
        confidence = envelope.confidence
        audit = envelope.audit
        labelSnapshot = envelope.labelSnapshot
        newsEvidence = envelope.newsEvidence
        newsCoverage = envelope.newsCoverage
    }

    static func validatePersistenceIntegrity(
        from data: Data,
        sourceLedgerRevision: Int,
        formulaVersion: String,
        generatedAt: Date,
        inputDigest: String,
        rendererVersion: Int,
        audit: AdvisorAuditMetadata
    ) throws {
        let envelope = try JSONDecoder().decode(PersistedEnvelope.self, from: data)
        _ = try envelope.makeCandidate()
        guard envelope.schemaVersion == Self.currentSchemaVersion,
              envelope.rendererVersion == rendererVersion,
              envelope.sourceLedgerRevision == sourceLedgerRevision,
              envelope.id == "advisor:\(inputDigest)",
              envelope.catalog.sourceLedgerRevision == sourceLedgerRevision,
              envelope.catalog.formulaVersion == formulaVersion,
              envelope.catalog.inputDigest == inputDigest,
              envelope.audit == audit,
              audit.generatedAt == generatedAt,
              audit.inputDigest == inputDigest,
              envelope.allRendererVersionsMatch(rendererVersion) else {
            throw AdvisorReportError.derivedFieldMismatch("persistedReport.integrity")
        }
    }

    static func decodeArchived(from data: Data, audit: AdvisorAuditMetadata) throws -> AdvisorReport {
        let envelope = try JSONDecoder().decode(PersistedEnvelope.self, from: data)
        let rendered = try AdvisorRenderedReport(
            conclusion: envelope.conclusion.archived(),
            support: envelope.support.map { try $0.archived() },
            counterevidence: envelope.counterevidence.map { try $0.archived() },
            advantages: envelope.advantages.map { try $0.archived() },
            risks: envelope.risks.map { try $0.archived() },
            dataGaps: envelope.dataGaps.map { try $0.archived() },
            scenarios: envelope.scenarios.map { try $0.archived() },
            plans: envelope.plans.map { try $0.archived() },
            triggers: envelope.triggers.map { try $0.archived() },
            reviewConditions: envelope.reviewConditions.map { try $0.archived() }
        )
        let report = AdvisorReport(envelope: envelope, rendered: rendered)
        guard envelope.audit == audit,
              envelope.matches(report),
              envelope.id == "advisor:\(audit.inputDigest)" else {
            throw AdvisorReportError.derivedFieldMismatch("persistedReport.archive")
        }
        return report
    }

    private struct PersistedEnvelope: Decodable {
        let schemaVersion, rendererVersion, sourceLedgerRevision: Int
        let id: String; let catalog: AdvisorEvidenceCatalog; let conclusion: PersistedStatement
        let support, counterevidence, advantages, risks, dataGaps: [PersistedStatement]
        let scenarios: [PersistedScenario]; let plans: [PersistedPlan]
        let triggers, reviewConditions: [PersistedStatement]; let confidence: Double; let audit: AdvisorAuditMetadata
        let labelSnapshot: AdvisorReportLabelSnapshot
        let newsEvidence: [AdvisorReportNewsEvidenceSnapshot]
        let newsCoverage: AdvisorNewsCoverage
        let hasPersistedNewsCoverageConstraints: Bool
        private enum CodingKeys: String, CodingKey, CaseIterable {
            case schemaVersion, rendererVersion, sourceLedgerRevision, id, catalog, conclusion, support
            case counterevidence, advantages, risks, dataGaps, scenarios, plans, triggers, reviewConditions, confidence, audit
            case labelSnapshot, newsEvidence, newsCoverage
        }
        init(from decoder: Decoder) throws {
            let rawKeys = try decoder.container(keyedBy: AdvisorReportDynamicCodingKey.self)
            let actualKeys = Set(rawKeys.allKeys.map(\.stringValue))
            let currentKeys = Set(CodingKeys.allCases.map(\.rawValue))
            let preNewsKeys = currentKeys.subtracting([
                CodingKeys.newsEvidence.rawValue,
                CodingKeys.newsCoverage.rawValue,
            ])
            let preLabelKeys = currentKeys.subtracting([CodingKeys.labelSnapshot.rawValue])
            let legacyKeys = preNewsKeys.subtracting([CodingKeys.labelSnapshot.rawValue])
            guard actualKeys == currentKeys || actualKeys == preNewsKeys
                    || actualKeys == preLabelKeys || actualKeys == legacyKeys else {
                throw AdvisorReportError.invalidField("persistedReport.codingKeys")
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try c.decode(Int.self, forKey: .schemaVersion); rendererVersion = try c.decode(Int.self, forKey: .rendererVersion)
            sourceLedgerRevision = try c.decode(Int.self, forKey: .sourceLedgerRevision); id = try c.decode(String.self, forKey: .id)
            catalog = try c.decode(AdvisorEvidenceCatalog.self, forKey: .catalog); conclusion = try c.decode(PersistedStatement.self, forKey: .conclusion)
            support = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .support, limit: 20, field: "support")
            counterevidence = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .counterevidence, limit: 20, field: "counterevidence")
            advantages = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .advantages, limit: 20, field: "advantages")
            risks = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .risks, limit: 20, field: "risks")
            dataGaps = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .dataGaps, limit: 20, field: "dataGaps")
            scenarios = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .scenarios, limit: 1, field: "scenarios")
            plans = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .plans, limit: 20, field: "plans")
            triggers = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .triggers, limit: 20, field: "triggers")
            reviewConditions = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .reviewConditions, limit: 20, field: "reviewConditions")
            confidence = try c.decode(Double.self, forKey: .confidence); audit = try c.decode(AdvisorAuditMetadata.self, forKey: .audit)
            labelSnapshot = try c.decodeIfPresent(
                AdvisorReportLabelSnapshot.self,
                forKey: .labelSnapshot
            ) ?? .notRecorded
            newsEvidence = try c.contains(.newsEvidence)
                ? AdvisorReportValidation.decodeBoundedArray(
                    from: c,
                    forKey: .newsEvidence,
                    limit: 20,
                    field: "report.newsEvidence"
                ) : []
            if c.contains(.newsCoverage) {
                let coverageDecoder = try c.superDecoder(forKey: .newsCoverage)
                let coverageKeys = try coverageDecoder.container(
                    keyedBy: AdvisorReportDynamicCodingKey.self
                )
                hasPersistedNewsCoverageConstraints = coverageKeys.allKeys.contains {
                    $0.stringValue == "relationshipGapCount"
                }
                newsCoverage = try AdvisorNewsCoverage(from: coverageDecoder)
            } else {
                hasPersistedNewsCoverageConstraints = false
                newsCoverage = .noBrief
            }
        }
        func makeCandidate() throws -> AdvisorReportCandidate {
            let object: [String: Any] = ["schemaVersion": schemaVersion, "conclusion": conclusion.candidateObject,
                "support": support.map(\.candidateObject), "counterevidence": counterevidence.map(\.candidateObject),
                "advantages": advantages.map(\.candidateObject), "risks": risks.map(\.candidateObject),
                "dataGaps": dataGaps.map(\.candidateObject), "scenarios": scenarios.map(\.candidateObject),
                "plans": plans.map(\.candidateObject), "triggers": triggers.map(\.candidateObject),
                "reviewConditions": reviewConditions.map(\.candidateObject), "confidence": confidence]
            return try JSONDecoder().decode(AdvisorReportCandidate.self, from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
        }
        func matches(_ r: AdvisorReport) -> Bool {
            schemaVersion == r.schemaVersion && rendererVersion == r.rendererVersion && sourceLedgerRevision == r.sourceLedgerRevision
                && id == r.id && catalog == r.catalog && conclusion.matches(r.conclusion)
                && Self.matches(support, r.support) && Self.matches(counterevidence, r.counterevidence)
                && Self.matches(advantages, r.advantages) && Self.matches(risks, r.risks)
                && Self.matches(dataGaps, r.dataGaps) && Self.matches(scenarios, r.scenarios)
                && Self.matches(plans, r.plans) && Self.matches(triggers, r.triggers)
                && Self.matches(reviewConditions, r.reviewConditions) && confidence == r.confidence
                && labelSnapshot == r.labelSnapshot
                && newsEvidence == r.newsEvidence && newsCoverage == r.newsCoverage
        }
        private static func matches(_ stored: [PersistedStatement], _ rendered: [AdvisorCitedStatement]) -> Bool {
            stored.count == rendered.count && zip(stored, rendered).allSatisfy { $0.matches($1) }
        }
        private static func matches(_ stored: [PersistedScenario], _ rendered: [AdvisorScenarioInterpretation]) -> Bool {
            stored.count == rendered.count && zip(stored, rendered).allSatisfy { $0.matches($1) }
        }
        private static func matches(_ stored: [PersistedPlan], _ rendered: [AdvisorPlanInterpretation]) -> Bool {
            stored.count == rendered.count && zip(stored, rendered).allSatisfy { $0.matches($1) }
        }
        func allRendererVersionsMatch(_ version: Int) -> Bool {
            conclusion.rendererVersion == version
                && support.allSatisfy { $0.rendererVersion == version }
                && counterevidence.allSatisfy { $0.rendererVersion == version }
                && advantages.allSatisfy { $0.rendererVersion == version }
                && risks.allSatisfy { $0.rendererVersion == version }
                && dataGaps.allSatisfy { $0.rendererVersion == version }
                && scenarios.allSatisfy { $0.rendererVersion == version }
                && plans.allSatisfy { $0.rendererVersion == version }
                && triggers.allSatisfy { $0.rendererVersion == version }
                && reviewConditions.allSatisfy { $0.rendererVersion == version }
        }
    }

    private struct PersistedStatement: Decodable {
        let id: String; let templateID: AdvisorStatementTemplateID; let rendererVersion: Int; let text: String
        let metricIDs, allocationIDs, goalIDs, officialNewsItemIDs: [String]
        private enum CodingKeys: String, CodingKey, CaseIterable {
            case id, templateID, rendererVersion, text, metricIDs, allocationIDs, goalIDs, officialNewsItemIDs
        }
        init(from decoder: Decoder) throws {
            try AdvisorReportValidation.requireKnownKeys(decoder, keys: CodingKeys.allCases.map(\.rawValue), field: "persistedStatement")
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id); templateID = try c.decode(AdvisorStatementTemplateID.self, forKey: .templateID)
            rendererVersion = try c.decode(Int.self, forKey: .rendererVersion); text = try c.decode(String.self, forKey: .text)
            metricIDs = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .metricIDs, limit: 20, field: "persistedStatement.metricIDs")
            allocationIDs = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .allocationIDs, limit: 10, field: "persistedStatement.allocationIDs")
            goalIDs = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .goalIDs, limit: 20, field: "persistedStatement.goalIDs")
            officialNewsItemIDs = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .officialNewsItemIDs, limit: 20, field: "persistedStatement.officialNewsItemIDs")
            guard id == (try AdvisorReportValidation.stableID(id, field: "persistedStatement.id")),
                  AdvisorTemplateRenderer.supportedVersions.contains(rendererVersion),
                  text == (try AdvisorReportValidation.displayText(text, field: "persistedStatement.text")) else {
                throw AdvisorReportError.invalidField("persistedStatement")
            }
            try AdvisorReportValidation.validateCitations(metricIDs, allocationIDs, goalIDs, officialNewsItemIDs, field: "persistedStatement")
        }
        var candidateObject: [String: Any] { ["templateID": templateID.rawValue, "metricIDs": metricIDs, "allocationIDs": allocationIDs, "goalIDs": goalIDs, "officialNewsItemIDs": officialNewsItemIDs] }
        func matches(_ value: AdvisorCitedStatement) -> Bool {
            id == value.id && templateID == value.templateID && rendererVersion == value.rendererVersion
                && text == value.text && metricIDs == value.metricIDs && allocationIDs == value.allocationIDs
                && goalIDs == value.goalIDs && officialNewsItemIDs == value.officialNewsItemIDs
        }
        func archived() throws -> AdvisorCitedStatement {
            try AdvisorCitedStatement(
                authorization: .archivedRestore,
                id: id,
                templateID: templateID,
                rendererVersion: rendererVersion,
                text: text,
                metricIDs: metricIDs,
                allocationIDs: allocationIDs,
                goalIDs: goalIDs,
                officialNewsItemIDs: officialNewsItemIDs
            )
        }
    }

    private struct PersistedScenario: Decodable {
        let id: String; let templateID: AdvisorScenarioTemplateID; let rendererVersion: Int
        let scenarioID, text: String; let metricIDs, allocationIDs, goalIDs: [String]
        private enum CodingKeys: String, CodingKey, CaseIterable {
            case id, templateID, rendererVersion, scenarioID, text, metricIDs, allocationIDs, goalIDs, officialNewsItemIDs
        }
        init(from decoder: Decoder) throws {
            try AdvisorReportValidation.requireKnownKeys(decoder, keys: CodingKeys.allCases.map(\.rawValue), field: "persistedScenario")
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id); templateID = try c.decode(AdvisorScenarioTemplateID.self, forKey: .templateID)
            rendererVersion = try c.decode(Int.self, forKey: .rendererVersion); scenarioID = try c.decode(String.self, forKey: .scenarioID)
            text = try c.decode(String.self, forKey: .text)
            metricIDs = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .metricIDs, limit: 20, field: "persistedScenario.metricIDs")
            allocationIDs = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .allocationIDs, limit: 10, field: "persistedScenario.allocationIDs")
            goalIDs = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .goalIDs, limit: 20, field: "persistedScenario.goalIDs")
            let news: [String] = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .officialNewsItemIDs, limit: 0, field: "persistedScenario.officialNewsItemIDs")
            guard news.isEmpty, id == (try AdvisorReportValidation.stableID(id, field: "persistedScenario.id")),
                  scenarioID == (try AdvisorReportValidation.stableID(scenarioID, field: "persistedScenario.scenarioID")),
                  AdvisorTemplateRenderer.supportedVersions.contains(rendererVersion),
                  text == (try AdvisorReportValidation.displayText(text, field: "persistedScenario.text")) else {
                throw AdvisorReportError.invalidField("persistedScenario")
            }
            try AdvisorReportValidation.validateCitations(metricIDs, allocationIDs, goalIDs, field: "persistedScenario")
        }
        var candidateObject: [String: Any] { ["templateID": templateID.rawValue, "scenarioKind": AdvisorScenarioKind.configuredStress.rawValue, "metricIDs": metricIDs, "allocationIDs": allocationIDs, "goalIDs": goalIDs] }
        func matches(_ value: AdvisorScenarioInterpretation) -> Bool {
            id == value.id && templateID == value.templateID && rendererVersion == value.rendererVersion
                && scenarioID == value.scenarioID && text == value.text && metricIDs == value.metricIDs
                && allocationIDs == value.allocationIDs && goalIDs == value.goalIDs && value.officialNewsItemIDs.isEmpty
        }
        func archived() throws -> AdvisorScenarioInterpretation {
            try AdvisorScenarioInterpretation(
                authorization: .archivedRestore,
                id: id,
                templateID: templateID,
                rendererVersion: rendererVersion,
                scenarioID: scenarioID,
                text: text,
                metricIDs: metricIDs,
                allocationIDs: allocationIDs,
                goalIDs: goalIDs
            )
        }
    }

    private struct PersistedPlan: Decodable {
        let id: String; let templateID: AdvisorPlanTemplateID; let rendererVersion: Int
        let text, proposalTaskID: String; let metricIDs, allocationIDs, goalIDs: [String]
        private enum CodingKeys: String, CodingKey, CaseIterable {
            case id, templateID, rendererVersion, text, proposalTaskID, metricIDs, allocationIDs, goalIDs, officialNewsItemIDs
        }
        init(from decoder: Decoder) throws {
            try AdvisorReportValidation.requireKnownKeys(decoder, keys: CodingKeys.allCases.map(\.rawValue), field: "persistedPlan")
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id); templateID = try c.decode(AdvisorPlanTemplateID.self, forKey: .templateID)
            rendererVersion = try c.decode(Int.self, forKey: .rendererVersion); text = try c.decode(String.self, forKey: .text)
            proposalTaskID = try c.decode(String.self, forKey: .proposalTaskID)
            metricIDs = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .metricIDs, limit: 20, field: "persistedPlan.metricIDs")
            allocationIDs = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .allocationIDs, limit: 10, field: "persistedPlan.allocationIDs")
            goalIDs = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .goalIDs, limit: 20, field: "persistedPlan.goalIDs")
            let news: [String] = try AdvisorReportValidation.decodeBoundedArray(from: c, forKey: .officialNewsItemIDs, limit: 0, field: "persistedPlan.officialNewsItemIDs")
            guard news.isEmpty, id == (try AdvisorReportValidation.stableID(id, field: "persistedPlan.id")),
                  AdvisorReportValidation.isProposalTaskID(proposalTaskID),
                  AdvisorTemplateRenderer.supportedVersions.contains(rendererVersion),
                  text == (try AdvisorReportValidation.displayText(text, field: "persistedPlan.text")) else {
                throw AdvisorReportError.invalidField("persistedPlan")
            }
            try AdvisorReportValidation.validateCitations(metricIDs, allocationIDs, goalIDs, field: "persistedPlan")
        }
        var candidateObject: [String: Any] { ["templateID": templateID.rawValue, "proposalTaskID": proposalTaskID, "metricIDs": metricIDs, "allocationIDs": allocationIDs, "goalIDs": goalIDs] }
        func matches(_ value: AdvisorPlanInterpretation) -> Bool {
            id == value.id && templateID == value.templateID && rendererVersion == value.rendererVersion
                && text == value.text && proposalTaskID == value.proposalTaskID && metricIDs == value.metricIDs
                && allocationIDs == value.allocationIDs && goalIDs == value.goalIDs && value.officialNewsItemIDs.isEmpty
        }
        func archived() throws -> AdvisorPlanInterpretation {
            try AdvisorPlanInterpretation(
                authorization: .archivedRestore,
                id: id,
                templateID: templateID,
                rendererVersion: rendererVersion,
                text: text,
                proposalTaskID: proposalTaskID,
                metricIDs: metricIDs,
                allocationIDs: allocationIDs,
                goalIDs: goalIDs
            )
        }
    }
}
