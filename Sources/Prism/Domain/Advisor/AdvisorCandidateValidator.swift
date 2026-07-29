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
        let proposalTasksByID = Dictionary(
            uniqueKeysWithValues:
                (input.proposal?.tasks ?? []).map { ($0.id, $0) }
        )
        let allowedNewsIDs = Set(input.officialNewsItemIDs)
        let newsFactsByID = Dictionary(
            uniqueKeysWithValues:
                input.officialNewsFacts.map {
                    ($0.newsItemID, $0)
                }
        )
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
            case .newsSourceFact:
                guard statement.officialNewsItemIDs.count == 1 else {
                    throw AdvisorReportError.invalidCollection("statement.newsCitations")
                }
                if hasFinancial {
                    throw AdvisorReportError.invalidCollection("newsFact.financialCitations")
                }
            case .newsAssetRelationship:
                guard statement
                        .officialNewsItemIDs.count
                        == 1,
                      !hasFinancial,
                      let newsID =
                        statement
                            .officialNewsItemIDs
                            .first,
                      newsFactsByID[newsID]?
                        .relationships.isEmpty
                        == false else {
                    throw AdvisorReportError
                        .invalidCollection(
                            "newsRelationship.citations"
                        )
                }
            case .newsScenarioInference:
                guard statement
                        .officialNewsItemIDs.count
                        == 1,
                      hasFinancial,
                      let newsID =
                        statement
                            .officialNewsItemIDs
                            .first,
                      newsFactsByID[newsID]?
                        .relationships.isEmpty
                        == false else {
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
            guard allowedProposalIDs.contains(v.proposalTaskID),
                  let task = proposalTasksByID[v.proposalTaskID] else {
                throw AdvisorReportError.unknownReference("plan.proposalTaskID")
            }
            guard v.metricIDs.isEmpty,
                  v.goalIDs.isEmpty,
                  v.officialNewsItemIDs.isEmpty,
                  v.allocationIDs == ["allocation:\(task.category.rawValue)"] else {
                throw AdvisorReportError.invalidCollection("plan.categoryEvidence")
            }
        }
        if rendererVersion >= 6 {
            guard Set(candidate.plans.map(\.proposalTaskID))
                    == allowedProposalIDs else {
                throw AdvisorReportError.invalidCollection(
                    "plans.proposalCoverage"
                )
            }
            let requirements = AdvisorCandidateSectionRequirements(input: input)
            let counterevidenceTemplates = Set(
                candidate.counterevidence.map(\.templateID)
            )
            let riskTemplates = Set(candidate.risks.map(\.templateID))
            let dataGapTemplates = Set(candidate.dataGaps.map(\.templateID))
            guard requirements.counterevidenceTemplates.isSubset(
                    of: counterevidenceTemplates
                  ),
                  requirements.riskTemplates.isSubset(of: riskTemplates),
                  requirements.dataGapTemplates.isSubset(of: dataGapTemplates),
                  candidate.scenarios.count
                    == requirements.configuredStressScenarioCount,
                  !candidate.triggers.isEmpty,
                  !candidate.reviewConditions.isEmpty else {
                throw AdvisorReportError.invalidCollection(
                    "candidate.riskAndLimitations"
                )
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

struct AdvisorCandidateSectionRequirements {
    let counterevidenceTemplates: Set<AdvisorStatementTemplateID>
    let riskTemplates: Set<AdvisorStatementTemplateID>
    let dataGapTemplates: Set<AdvisorStatementTemplateID>
    let configuredStressScenarioCount: Int

    init(input: AdvisorAnalysisInput) {
        func decimal(_ value: String) -> Decimal? {
            Decimal(
                string: value,
                locale: Locale(identifier: "en_US_POSIX")
            )
        }
        let metrics = input.metrics
        let allocations = input.allocations
        let goals = input.goals
        let hasNegativeCashFlow = metrics.contains {
            $0.id == "cashFlow.netCashFlow"
                && (decimal($0.value).map { $0 < 0 } ?? false)
        }
        let hasDebtPressure = metrics.contains {
            guard let value = decimal($0.value) else { return false }
            if $0.id == "health.debtRatio" {
                return value > 0.5
            }
            if $0.id == "health.debtServicePressure" {
                return value > 0.4
            }
            return false
        }
        let hasQualityGap = metrics.contains {
            $0.id.hasPrefix("quality.")
                && (decimal($0.value).map { $0 > 0 } ?? false)
        }
        let hasAccountGap = metrics.contains {
            AdvisorAnalysisInputDisclosure.isAccountGapMetricID($0.id)
                && (decimal($0.value).map { $0 > 0 } ?? false)
        }
        let hasLiquidityCounterevidence = allocations.contains {
            $0.category == .cash && $0.status == "belowMinimum"
        }
        let hasDiversificationCounterevidence = allocations.contains {
            let bounds = [
                $0.minimumWeight,
                $0.targetWeight,
                $0.maximumWeight,
            ].compactMap { $0.flatMap(decimal) }
            let isBounded = bounds.count == 3
                && bounds.contains { $0 > 0 }
                && (decimal($0.currentWeight).map { $0 > 0 } ?? false)
            return isBounded && $0.status != "withinRange"
        }
        let counterGoalStatuses = Set(["offTrack", "stalled", "overdue"])
        let hasGoalCounterevidence = goals.contains {
            counterGoalStatuses.contains($0.planStatus)
                && ($0.fundingGap.flatMap(decimal).map { $0 > 0 } ?? false)
        }
        var counterevidenceTemplates: Set<AdvisorStatementTemplateID> = []
        if hasNegativeCashFlow {
            counterevidenceTemplates.insert(.cashFlowCounterevidence)
        }
        if hasDebtPressure {
            counterevidenceTemplates.insert(.debtCounterevidence)
        }
        if hasLiquidityCounterevidence {
            counterevidenceTemplates.insert(.liquidityCounterevidence)
        }
        if hasDiversificationCounterevidence {
            counterevidenceTemplates.insert(.diversificationCounterevidence)
        }
        if hasGoalCounterevidence {
            counterevidenceTemplates.insert(.goalCounterevidence)
        }
        if hasQualityGap {
            counterevidenceTemplates.insert(.dataQualityCounterevidence)
        }
        self.counterevidenceTemplates = counterevidenceTemplates

        let hasNegativeNetWorth = metrics.contains {
            $0.id == "balance.netWorth"
                && (decimal($0.value).map { $0 < 0 } ?? false)
        }
        let hasRelatedNews = input.officialNewsFacts.contains {
            !$0.relationships.isEmpty
        }
        let hasFinancialEvidence = !metrics.isEmpty
            || !allocations.isEmpty
            || !goals.isEmpty
        let hasConfiguredStress = metrics.contains {
            $0.id.hasPrefix("stress.")
        }
        var riskTemplates: Set<AdvisorStatementTemplateID> = []
        if hasNegativeNetWorth {
            riskTemplates.insert(.portfolioRisk)
        }
        if hasConfiguredStress {
            riskTemplates.insert(.configuredStressRisk)
        }
        if hasRelatedNews && hasFinancialEvidence {
            riskTemplates.insert(.newsScenarioInference)
        }
        self.riskTemplates = riskTemplates

        var dataGapTemplates: Set<AdvisorStatementTemplateID> = []
        if hasQualityGap {
            dataGapTemplates.insert(.dataGap)
        }
        if hasAccountGap {
            dataGapTemplates.insert(.accountDataGap)
        }
        self.dataGapTemplates = dataGapTemplates
        configuredStressScenarioCount = hasConfiguredStress ? 1 : 0
    }
}
