import Foundation

public struct GuardedAdvisorCandidate: Sendable {
    let candidate: AdvisorReportCandidate
    let input: AdvisorAnalysisInput
    let catalog: AdvisorEvidenceCatalog
    let rendererVersion: Int
    let rendered: AdvisorRenderedReport

    fileprivate init(candidate: AdvisorReportCandidate, input: AdvisorAnalysisInput,
                     catalog: AdvisorEvidenceCatalog, rendererVersion: Int, rendered: AdvisorRenderedReport) {
        self.candidate = candidate; self.input = input; self.catalog = catalog
        self.rendererVersion = rendererVersion; self.rendered = rendered
    }
}

public struct AdvisorCandidateValidator: Sendable {
    public init() {}
    public func validate(candidate: AdvisorReportCandidate, against input: AdvisorAnalysisInput) throws -> GuardedAdvisorCandidate {
        try validate(candidate: candidate, against: input,
                     rendererVersion: AdvisorTemplateRenderer.currentVersion)
    }

    func validatePersisted(authorization: AdvisorPersistedRendererAuthorization,
                           candidate: AdvisorReportCandidate, against input: AdvisorAnalysisInput,
                           rendererVersion: Int) throws -> GuardedAdvisorCandidate {
        try validate(candidate: candidate, against: input, rendererVersion: rendererVersion)
    }

    private func validate(candidate: AdvisorReportCandidate, against input: AdvisorAnalysisInput,
                          rendererVersion: Int) throws -> GuardedAdvisorCandidate {
        let catalog = try AdvisorEvidenceCatalog(input: input)
        guard candidate.confidence <= catalog.maximumAllowedConfidence else { throw AdvisorReportError.invalidField("confidence") }
        let allowedM = Set(catalog.allowedMetricIDs), allowedA = Set(catalog.allowedAllocationIDs)
        let allowedG = Set(catalog.allowedGoalIDs), allowedP = Set(catalog.proposalTaskIDs)
        let allowedN = Set(input.officialNewsItemIDs)
        func refs(
            _ m: [String], _ a: [String], _ g: [String], _ n: [String],
            field: String
        ) throws {
            guard Set(m).isSubset(of: allowedM), Set(a).isSubset(of: allowedA),
                  Set(g).isSubset(of: allowedG), Set(n).isSubset(of: allowedN)
            else { throw AdvisorReportError.unknownReference(field) }
        }
        func validateNewsSemantics(_ statement: AdvisorStatementCandidate) throws {
            let hasFinancial = !statement.metricIDs.isEmpty
                || !statement.allocationIDs.isEmpty || !statement.goalIDs.isEmpty
            switch statement.templateID {
            case .newsSourceFact, .newsAssetRelationship:
                guard statement.officialNewsItemIDs.count == 1 else {
                    throw AdvisorReportError.invalidCollection("statement.newsCitations")
                }
                if hasFinancial {
                    throw AdvisorReportError.invalidCollection("newsFact.financialCitations")
                }
            case .newsScenarioInference:
                guard statement.officialNewsItemIDs.count == 1, hasFinancial else {
                    throw AdvisorReportError.invalidCollection("scenarioInference.citations")
                }
            default:
                guard statement.officialNewsItemIDs.isEmpty else {
                    throw AdvisorReportError.invalidCollection("statement.newsCitations")
                }
            }
        }
        try refs(
            candidate.conclusion.metricIDs, candidate.conclusion.allocationIDs,
            candidate.conclusion.goalIDs, candidate.conclusion.officialNewsItemIDs,
            field: "conclusion"
        )
        try validateNewsSemantics(candidate.conclusion)
        for values in [candidate.support, candidate.counterevidence, candidate.advantages, candidate.risks, candidate.dataGaps, candidate.triggers, candidate.reviewConditions] {
            for v in values {
                try refs(
                    v.metricIDs, v.allocationIDs, v.goalIDs, v.officialNewsItemIDs,
                    field: "statement"
                )
                try validateNewsSemantics(v)
            }
        }
        for v in candidate.scenarios {
            try refs(v.metricIDs, v.allocationIDs, v.goalIDs, v.officialNewsItemIDs, field: "scenario")
        }
        for v in candidate.plans {
            try refs(v.metricIDs, v.allocationIDs, v.goalIDs, v.officialNewsItemIDs, field: "plan")
            guard allowedP.contains(v.proposalTaskID) else { throw AdvisorReportError.unknownReference("plan.proposalTaskID") }
        }
        let rendered = try AdvisorTemplateRenderer.render(
            candidate: candidate, input: input, version: rendererVersion
        )
        return GuardedAdvisorCandidate(candidate: candidate, input: input, catalog: catalog,
            rendererVersion: rendererVersion, rendered: rendered)
    }
}
