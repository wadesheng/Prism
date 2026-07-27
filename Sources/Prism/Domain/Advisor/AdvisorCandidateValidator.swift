import Foundation

public struct GuardedAdvisorCandidate: Sendable {
    let candidate: AdvisorReportCandidate
    let input: AdvisorAnalysisInput
    let catalog: AdvisorEvidenceCatalog
    let rendererVersion: Int
    let rendered: AdvisorRenderedReport

    fileprivate init(
        candidate: AdvisorReportCandidate,
        input: AdvisorAnalysisInput,
        catalog: AdvisorEvidenceCatalog,
        rendererVersion: Int,
        rendered: AdvisorRenderedReport
    ) {
        self.candidate = candidate
        self.input = input
        self.catalog = catalog
        self.rendererVersion = rendererVersion
        self.rendered = rendered
    }
}

public struct AdvisorCandidateValidator: Sendable {
    public init() {}
    public func validate(
        candidate: AdvisorReportCandidate,
        against input: AdvisorAnalysisInput
    ) throws -> GuardedAdvisorCandidate {
        try validate(
            candidate: candidate,
            against: input,
            rendererVersion: AdvisorTemplateRenderer.currentVersion
        )
    }

    func validatePersisted(
        authorization: AdvisorPersistedRendererAuthorization,
        candidate: AdvisorReportCandidate,
        against input: AdvisorAnalysisInput,
        rendererVersion: Int
    ) throws -> GuardedAdvisorCandidate {
        try validate(
            candidate: candidate,
            against: input,
            rendererVersion: rendererVersion
        )
    }

    private func validate(
        candidate: AdvisorReportCandidate,
        against input: AdvisorAnalysisInput,
        rendererVersion: Int
    ) throws -> GuardedAdvisorCandidate {
        let catalog = try AdvisorEvidenceCatalog(input: input)
        guard candidate.confidence <= catalog.maximumAllowedConfidence else {
            throw AdvisorReportError.invalidField("confidence")
        }
        let substantiveItemCount = candidate.support.count
            + candidate.counterevidence.count
            + candidate.advantages.count
            + candidate.risks.count
            + candidate.dataGaps.count
            + candidate.scenarios.count
            + candidate.plans.count
            + candidate.triggers.count
            + candidate.reviewConditions.count
        guard candidate.confidence > 0, substantiveItemCount > 0 else {
            throw AdvisorReportError.invalidCollection("candidate.usability")
        }
        let allowedMetricIDs = Set(catalog.allowedMetricIDs)
        let allowedAllocationIDs = Set(catalog.allowedAllocationIDs)
        let allowedGoalIDs = Set(catalog.allowedGoalIDs)
        let allowedProposalIDs = Set(catalog.proposalTaskIDs)
        let allowedNewsIDs = Set(input.officialNewsItemIDs)
        func refs(
            _ metricIDs: [String],
            _ allocationIDs: [String],
            _ goalIDs: [String],
            _ newsIDs: [String],
            field: String
        ) throws {
            guard Set(metricIDs).isSubset(of: allowedMetricIDs),
                  Set(allocationIDs).isSubset(of: allowedAllocationIDs),
                  Set(goalIDs).isSubset(of: allowedGoalIDs),
                  Set(newsIDs).isSubset(of: allowedNewsIDs) else {
                throw AdvisorReportError.unknownReference(field)
            }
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
        let statementGroups = [
            candidate.support,
            candidate.counterevidence,
            candidate.advantages,
            candidate.risks,
            candidate.dataGaps,
            candidate.triggers,
            candidate.reviewConditions,
        ]
        for values in statementGroups {
            for v in values {
                try refs(
                    v.metricIDs, v.allocationIDs, v.goalIDs, v.officialNewsItemIDs,
                    field: "statement"
                )
                try validateNewsSemantics(v)
            }
        }
        for v in candidate.scenarios {
            try refs(
                v.metricIDs,
                v.allocationIDs,
                v.goalIDs,
                v.officialNewsItemIDs,
                field: "scenario"
            )
        }
        for v in candidate.plans {
            try refs(
                v.metricIDs,
                v.allocationIDs,
                v.goalIDs,
                v.officialNewsItemIDs,
                field: "plan"
            )
            guard allowedProposalIDs.contains(v.proposalTaskID) else {
                throw AdvisorReportError.unknownReference("plan.proposalTaskID")
            }
        }
        let rendered = try AdvisorTemplateRenderer.render(
            candidate: candidate, input: input, version: rendererVersion
        )
        return GuardedAdvisorCandidate(
            candidate: candidate,
            input: input,
            catalog: catalog,
            rendererVersion: rendererVersion,
            rendered: rendered
        )
    }
}
