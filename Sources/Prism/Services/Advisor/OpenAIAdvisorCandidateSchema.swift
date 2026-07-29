import Foundation

enum OpenAIAdvisorCandidateSchema {
    static func make(for input: AdvisorAnalysisInput) throws -> [String: Any] {
        guard input.officialNewsItemIDs.isEmpty || !input.officialNewsFacts.isEmpty else {
            throw AdvisorProviderError.invalidCandidate
        }
        let metricIDs = input.metrics.map(\.id)
        let allocationIDs = input.allocations.map(\.id)
        let goalIDs = input.goals.map(\.id)
        let proposalIDs = input.proposal?.tasks.map(\.id) ?? []
        let proposalTasks = input.proposal?.tasks ?? []
        let newsIDs = input.officialNewsItemIDs
        let stressMetricIDs = metricIDs.filter { $0.hasPrefix("stress.") }
        let requirements = AdvisorCandidateSectionRequirements(input: input)
        let totalValues = metricIDs.count
            + stressMetricIDs.count
            + allocationIDs.count
            + goalIDs.count
            + proposalIDs.count
            + newsIDs.count
            + AdvisorStatementTemplateID.allCases.count
            + AdvisorScenarioTemplateID.allCases.count
            + AdvisorPlanTemplateID.allCases.count
            + AdvisorScenarioKind.allCases.count
        guard totalValues < 1_000,
              proposalIDs.count <= 20,
              (metricIDs + allocationIDs + goalIDs + proposalIDs).reduce(
                  0,
                  { $0 + $1.utf8.count }
              ) <= 32_768 else {
            throw AdvisorProviderError.invalidCandidate
        }

        let newsFactTemplates: [AdvisorStatementTemplateID] = newsIDs.isEmpty
            ? []
            : [.newsSourceFact, .newsAssetRelationship]
        let newsInferenceTemplates: [AdvisorStatementTemplateID] = newsIDs.isEmpty
            ? []
            : [.newsScenarioInference]
        let conclusion = statementDefinition(
            templates: [
                .overallBalance,
                .overallResilience,
                .overallAttention,
                .overallDataLimitation,
            ],
            input: input
        )
        guard conclusion.isAvailable else {
            throw AdvisorProviderError.invalidCandidate
        }
        let support = statementDefinition(
            templates: [
                .liquiditySupport,
                .cashFlowSupport,
                .debtSupport,
                .diversificationSupport,
                .goalSupport,
                .dataQualitySupport,
                .accountFact,
            ] + newsFactTemplates,
            input: input
        )
        let counterevidence = statementDefinition(
            templates: [
                .liquidityCounterevidence,
                .cashFlowCounterevidence,
                .debtCounterevidence,
                .diversificationCounterevidence,
                .goalCounterevidence,
                .dataQualityCounterevidence,
            ] + newsFactTemplates,
            input: input
        )
        let advantage = statementDefinition(
            templates: [.portfolioAdvantage] + newsInferenceTemplates,
            input: input
        )
        let risk = statementDefinition(
            templates: [
                .portfolioRisk,
                .configuredStressRisk,
            ] + newsInferenceTemplates,
            input: input
        )
        let dataGap = statementDefinition(
            templates: [.dataGap, .accountDataGap],
            input: input
        )
        let trigger = statementDefinition(
            templates: [.reviewTrigger],
            input: input
        )
        let reviewCondition = statementDefinition(
            templates: [.reviewCondition],
            input: input
        )
        let defs: [String: Any] = [
            "metricIDs": idArray(metricIDs, maximum: 20),
            "stressMetricIDs": idArray(stressMetricIDs, maximum: 20),
            "allocationIDs": idArray(allocationIDs, maximum: 10),
            "emptyAllocationIDs": idArray([], maximum: 0),
            "goalIDs": idArray(goalIDs, maximum: 20),
            "emptyGoalIDs": idArray([], maximum: 0),
            "officialNewsItemIDs": idArray(newsIDs, maximum: 1),
            "emptyOfficialNewsItemIDs": idArray([], maximum: 0),
            "conclusion": conclusion.schema,
            "support": support.schema,
            "counterevidence": counterevidence.schema,
            "advantage": advantage.schema,
            "risk": risk.schema,
            "dataGap": dataGap.schema,
            "trigger": trigger.schema,
            "reviewCondition": reviewCondition.schema,
            "scenario": object([
                "templateID": stringEnum(AdvisorScenarioTemplateID.allCases.map(\.rawValue)),
                "scenarioKind": stringEnum(AdvisorScenarioKind.allCases.map(\.rawValue)),
                "metricIDs": ref("stressMetricIDs"),
                "allocationIDs": ref("emptyAllocationIDs"),
                "goalIDs": ref("emptyGoalIDs"),
                "officialNewsItemIDs": ref("emptyOfficialNewsItemIDs"),
            ]),
            "plan": planDefinition(for: proposalTasks),
        ]
        return object([
            "schemaVersion": [
                "type": "integer",
                "enum": [AdvisorReport.currentSchemaVersion],
            ],
            "conclusion": ref("conclusion"),
            "support": array(ref("support"), maximum: support.isAvailable ? 20 : 0),
            "counterevidence": array(
                ref("counterevidence"),
                minimum: requirements.counterevidenceTemplates.count,
                maximum: counterevidence.isAvailable ? 20 : 0
            ),
            "advantages": array(
                ref("advantage"),
                maximum: advantage.isAvailable ? 20 : 0
            ),
            "risks": array(
                ref("risk"),
                minimum: requirements.riskTemplates.count,
                maximum: risk.isAvailable ? 20 : 0
            ),
            "dataGaps": array(
                ref("dataGap"),
                minimum: requirements.dataGapTemplates.count,
                maximum: dataGap.isAvailable ? 20 : 0
            ),
            "scenarios": array(
                ref("scenario"),
                minimum: requirements.configuredStressScenarioCount,
                maximum: requirements.configuredStressScenarioCount
            ),
            "plans": array(
                ref("plan"),
                minimum: proposalIDs.count,
                maximum: proposalIDs.count
            ),
            "triggers": array(
                ref("trigger"),
                minimum: trigger.isAvailable ? 1 : 0,
                maximum: trigger.isAvailable ? 20 : 0
            ),
            "reviewConditions": array(
                ref("reviewCondition"),
                minimum: reviewCondition.isAvailable ? 1 : 0,
                maximum: reviewCondition.isAvailable ? 20 : 0
            ),
            "confidence": [
                "type": "number",
                "exclusiveMinimum": 0,
                "maximum": input.maximumAllowedConfidence,
            ],
        ], extras: ["$defs": defs])
    }

    private struct StatementDefinition {
        let schema: [String: Any]
        let isAvailable: Bool
    }

    private struct StatementEvidence {
        let metricIDs: [String]
        let allocationIDs: [String]
        let goalIDs: [String]
        let newsIDs: [String]

        var isAvailable: Bool {
            !metricIDs.isEmpty || !allocationIDs.isEmpty
                || !goalIDs.isEmpty || !newsIDs.isEmpty
        }
    }

    private static func statementDefinition(
        templates: [AdvisorStatementTemplateID],
        input: AdvisorAnalysisInput
    ) -> StatementDefinition {
        let variants = templates.compactMap { template -> [String: Any]? in
            let evidence = statementEvidence(for: template, input: input)
            guard evidence.isAvailable else { return nil }
            return object([
                "templateID": stringEnum([template.rawValue]),
                "metricIDs": evidenceArray(evidence.metricIDs, maximum: 20),
                "allocationIDs": evidenceArray(
                    evidence.allocationIDs,
                    maximum: 10
                ),
                "goalIDs": evidenceArray(evidence.goalIDs, maximum: 20),
                "officialNewsItemIDs": evidenceArray(
                    evidence.newsIDs,
                    maximum: 1
                ),
            ])
        }
        if !variants.isEmpty {
            return StatementDefinition(
                schema: variants.count == 1
                    ? variants[0]
                    : ["anyOf": variants],
                isAvailable: true
            )
        }
        let fallback = templates.first ?? .reviewTrigger
        return StatementDefinition(
            schema: object([
                "templateID": stringEnum([fallback.rawValue]),
                "metricIDs": idArray([], maximum: 0),
                "allocationIDs": idArray([], maximum: 0),
                "goalIDs": idArray([], maximum: 0),
                "officialNewsItemIDs": idArray([], maximum: 0),
            ]),
            isAvailable: false
        )
    }

    private static func statementEvidence(
        for template: AdvisorStatementTemplateID,
        input: AdvisorAnalysisInput
    ) -> StatementEvidence {
        let metrics = input.metrics
        let allocations = input.allocations
        let goals = input.goals
        let relatedNewsIDs =
            input.officialNewsFacts.filter {
                !$0.relationships.isEmpty
            }.map(\.newsItemID).sorted()
        func decimal(_ value: String) -> Decimal? {
            Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
        }
        func metricIDs(_ predicate: (AdvisorMetric) -> Bool) -> [String] {
            metrics.filter(predicate).map(\.id).sorted()
        }
        func evidence(
            metrics: [String] = [],
            allocations: [String] = [],
            goals: [String] = [],
            news: [String] = []
        ) -> StatementEvidence {
            StatementEvidence(
                metricIDs: metrics,
                allocationIDs: allocations,
                goalIDs: goals,
                newsIDs: news
            )
        }
        switch template {
        case .cashFlowSupport, .cashFlowCounterevidence:
            let support = template == .cashFlowSupport
            return evidence(metrics: metricIDs {
                $0.id == "cashFlow.netCashFlow"
                    && (decimal($0.value).map { support ? $0 >= 0 : $0 < 0 } ?? false)
            })
        case .debtSupport, .debtCounterevidence:
            let support = template == .debtSupport
            return evidence(metrics: metricIDs {
                guard $0.id == "health.debtRatio"
                        || $0.id == "health.debtServicePressure",
                      let value = decimal($0.value) else {
                    return false
                }
                let ceiling: Decimal = $0.id == "health.debtRatio" ? 0.5 : 0.4
                return support ? value <= ceiling : value > ceiling
            })
        case .dataQualitySupport:
            let quality = metrics.filter { $0.id.hasPrefix("quality.") }
            guard !quality.isEmpty,
                  quality.allSatisfy({ decimal($0.value) == 0 }) else {
                return evidence()
            }
            return evidence(metrics: quality.map(\.id).sorted())
        case .dataQualityCounterevidence, .dataGap, .overallDataLimitation:
            return evidence(metrics: metricIDs {
                $0.id.hasPrefix("quality.")
                    && (decimal($0.value).map { $0 > 0 } ?? false)
            })
        case .accountFact:
            return evidence(metrics: metricIDs {
                AdvisorAnalysisInputDisclosure.isAccountMetricID($0.id)
                    && !AdvisorAnalysisInputDisclosure.isAccountGapMetricID($0.id)
            })
        case .accountDataGap:
            return evidence(metrics: metricIDs {
                AdvisorAnalysisInputDisclosure.isAccountGapMetricID($0.id)
                    && (decimal($0.value).map { $0 > 0 } ?? false)
            })
        case .goalSupport, .goalCounterevidence:
            let support = template == .goalSupport
            let supportStatuses = Set([
                "alreadyFunded", "onTrack", "withinAcceptableDelay",
            ])
            let counterStatuses = Set(["offTrack", "stalled", "overdue"])
            return evidence(goals: goals.filter {
                if support {
                    return supportStatuses.contains($0.planStatus)
                }
                return counterStatuses.contains($0.planStatus)
                    && ($0.fundingGap.flatMap(decimal).map { $0 > 0 } ?? false)
            }.map(\.id).sorted())
        case .liquiditySupport, .liquidityCounterevidence:
            let support = template == .liquiditySupport
            return evidence(allocations: allocations.filter {
                $0.category == .cash
                    && (support
                        ? $0.status != "belowMinimum"
                        : $0.status == "belowMinimum")
            }.map(\.id).sorted())
        case .diversificationSupport, .diversificationCounterevidence:
            let support = template == .diversificationSupport
            return evidence(allocations: allocations.filter {
                let comparisons = [
                    $0.minimumWeight,
                    $0.targetWeight,
                    $0.maximumWeight,
                ].compactMap { $0.flatMap(decimal) }
                let bounded = comparisons.count == 3
                    && comparisons.contains { $0 > 0 }
                    && (decimal($0.currentWeight).map { $0 > 0 } ?? false)
                return bounded
                    && (support
                        ? $0.status == "withinRange"
                        : $0.status != "withinRange")
            }.map(\.id).sorted())
        case .overallAttention, .portfolioRisk:
            return evidence(metrics: metricIDs {
                $0.id == "balance.netWorth"
                    && (decimal($0.value).map { $0 < 0 } ?? false)
            })
        case .configuredStressRisk:
            return evidence(metrics: metricIDs {
                $0.id.hasPrefix("stress.")
            })
        case .overallBalance, .overallResilience, .portfolioAdvantage:
            return evidence(metrics: metricIDs {
                $0.id == "balance.netWorth"
                    && (decimal($0.value).map { $0 >= 0 } ?? false)
            })
        case .reviewTrigger, .reviewCondition:
            return evidence(
                metrics: metrics.map(\.id).sorted(),
                allocations: allocations.map(\.id).sorted(),
                goals: goals.map(\.id).sorted()
            )
        case .newsSourceFact:
            return evidence(news: input.officialNewsItemIDs.sorted())
        case .newsAssetRelationship:
            return evidence(news: relatedNewsIDs)
        case .newsScenarioInference:
            return evidence(
                metrics: metrics.map(\.id).sorted(),
                allocations: allocations.map(\.id).sorted(),
                goals: goals.map(\.id).sorted(),
                news: relatedNewsIDs
            )
        }
    }

    private static func planDefinition(
        for tasks: [AdvisorProposalTaskReference]
    ) -> [String: Any] {
        let variants = tasks.map { task in
            object([
                "templateID": stringEnum(
                    AdvisorPlanTemplateID.allCases.map(\.rawValue)
                ),
                "proposalTaskID": stringEnum([task.id]),
                "metricIDs": idArray([], maximum: 0),
                "allocationIDs": idArray(
                    ["allocation:\(task.category.rawValue)"],
                    minimum: 1,
                    maximum: 1
                ),
                "goalIDs": idArray([], maximum: 0),
                "officialNewsItemIDs": idArray([], maximum: 0),
            ])
        }
        if variants.count == 1 {
            return variants[0]
        }
        if !variants.isEmpty {
            return ["anyOf": variants]
        }
        return object([
            "templateID": stringEnum(
                AdvisorPlanTemplateID.allCases.map(\.rawValue)
            ),
            "proposalTaskID": ["type": "string", "maxLength": 0],
            "metricIDs": idArray([], maximum: 0),
            "allocationIDs": idArray([], maximum: 0),
            "goalIDs": idArray([], maximum: 0),
            "officialNewsItemIDs": idArray([], maximum: 0),
        ])
    }

    private static func evidenceArray(
        _ values: [String],
        maximum: Int
    ) -> [String: Any] {
        idArray(
            values,
            minimum: values.isEmpty ? 0 : 1,
            maximum: maximum
        )
    }

    private static func idArray(
        _ values: [String],
        minimum: Int = 0,
        maximum: Int
    ) -> [String: Any] {
        guard !values.isEmpty else {
            return array(["type": "string", "maxLength": 0], maximum: 0)
        }
        return array(
            stringEnum(values),
            minimum: minimum,
            maximum: min(maximum, values.count)
        )
    }

    private static func stringEnum(_ values: [String]) -> [String: Any] {
        ["type": "string", "enum": values]
    }

    private static func ref(_ name: String) -> [String: Any] {
        ["$ref": "#/$defs/\(name)"]
    }

    private static func array(
        _ items: [String: Any],
        minimum: Int = 0,
        maximum: Int
    ) -> [String: Any] {
        [
            "type": "array",
            "items": items,
            "minItems": minimum,
            "maxItems": maximum,
        ]
    }

    private static func object(
        _ properties: [String: Any],
        extras: [String: Any] = [:]
    ) -> [String: Any] {
        var value: [String: Any] = [
            "type": "object",
            "properties": properties,
            "required": properties.keys.sorted(),
            "additionalProperties": false,
        ]
        extras.forEach { value[$0.key] = $0.value }
        return value
    }
}
