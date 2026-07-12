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
        func refs(_ m: [String], _ a: [String], _ g: [String], field: String) throws {
            guard Set(m).isSubset(of: allowedM), Set(a).isSubset(of: allowedA), Set(g).isSubset(of: allowedG) else { throw AdvisorReportError.unknownReference(field) }
        }
        try refs(candidate.conclusion.metricIDs, candidate.conclusion.allocationIDs, candidate.conclusion.goalIDs, field: "conclusion")
        for values in [candidate.support, candidate.counterevidence, candidate.advantages, candidate.risks, candidate.dataGaps, candidate.triggers, candidate.reviewConditions] {
            for v in values { try refs(v.metricIDs, v.allocationIDs, v.goalIDs, field: "statement") }
        }
        for v in candidate.scenarios { try refs(v.metricIDs, v.allocationIDs, v.goalIDs, field: "scenario") }
        for v in candidate.plans {
            try refs(v.metricIDs, v.allocationIDs, v.goalIDs, field: "plan")
            guard allowedP.contains(v.proposalTaskID) else { throw AdvisorReportError.unknownReference("plan.proposalTaskID") }
        }
        let rendered = try AdvisorTemplateRenderer.render(
            candidate: candidate, input: input, version: rendererVersion
        )
        return GuardedAdvisorCandidate(candidate: candidate, input: input, catalog: catalog,
            rendererVersion: rendererVersion, rendered: rendered)
    }
}
