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
        let newsIDs = input.officialNewsItemIDs
        let totalValues = metricIDs.count
            + allocationIDs.count
            + goalIDs.count
            + proposalIDs.count
            + newsIDs.count
            + AdvisorStatementTemplateID.allCases.count
            + AdvisorScenarioTemplateID.allCases.count
            + AdvisorPlanTemplateID.allCases.count
            + AdvisorScenarioKind.allCases.count
        guard totalValues < 1_000,
              (metricIDs + allocationIDs + goalIDs + proposalIDs).reduce(
                  0,
                  { $0 + $1.utf8.count }
              ) <= 32_768 else {
            throw AdvisorProviderError.invalidCandidate
        }

        let newsReference = newsIDs.isEmpty
            ? "emptyOfficialNewsItemIDs"
            : "officialNewsItemIDs"
        let newsFactTemplates: [AdvisorStatementTemplateID] = newsIDs.isEmpty
            ? []
            : [.newsSourceFact, .newsAssetRelationship]
        let newsInferenceTemplates: [AdvisorStatementTemplateID] = newsIDs.isEmpty
            ? []
            : [.newsScenarioInference]
        let defs: [String: Any] = [
            "metricIDs": idArray(metricIDs, maximum: 20),
            "allocationIDs": idArray(allocationIDs, maximum: 10),
            "goalIDs": idArray(goalIDs, maximum: 20),
            "officialNewsItemIDs": idArray(newsIDs, maximum: 1),
            "emptyOfficialNewsItemIDs": idArray([], maximum: 0),
            "proposalTaskID": proposalIDs.isEmpty
                ? ["type": "string", "maxLength": 0]
                : stringEnum(proposalIDs),
            "conclusion": statement(templates: [
                .overallBalance,
                .overallResilience,
                .overallAttention,
                .overallDataLimitation,
            ]),
            "support": statement(
                templates: [
                    .liquiditySupport,
                    .cashFlowSupport,
                    .debtSupport,
                    .diversificationSupport,
                    .goalSupport,
                    .dataQualitySupport,
                    .accountFact,
                ] + newsFactTemplates,
                newsReference: newsReference
            ),
            "counterevidence": statement(
                templates: [
                    .liquidityCounterevidence,
                    .cashFlowCounterevidence,
                    .debtCounterevidence,
                    .diversificationCounterevidence,
                    .goalCounterevidence,
                    .dataQualityCounterevidence,
                ] + newsFactTemplates,
                newsReference: newsReference
            ),
            "advantage": statement(
                templates: [.portfolioAdvantage] + newsInferenceTemplates,
                newsReference: newsReference
            ),
            "risk": statement(
                templates: [.portfolioRisk] + newsInferenceTemplates,
                newsReference: newsReference
            ),
            "dataGap": statement(templates: [.dataGap, .accountDataGap]),
            "trigger": statement(templates: [.reviewTrigger]),
            "reviewCondition": statement(templates: [.reviewCondition]),
            "scenario": object([
                "templateID": stringEnum(AdvisorScenarioTemplateID.allCases.map(\.rawValue)),
                "scenarioKind": stringEnum(AdvisorScenarioKind.allCases.map(\.rawValue)),
                "metricIDs": ref("metricIDs"),
                "allocationIDs": ref("allocationIDs"),
                "goalIDs": ref("goalIDs"),
                "officialNewsItemIDs": ref("emptyOfficialNewsItemIDs"),
            ]),
            "plan": object([
                "templateID": stringEnum(AdvisorPlanTemplateID.allCases.map(\.rawValue)),
                "proposalTaskID": ref("proposalTaskID"),
                "metricIDs": ref("metricIDs"),
                "allocationIDs": ref("allocationIDs"),
                "goalIDs": ref("goalIDs"),
                "officialNewsItemIDs": ref("emptyOfficialNewsItemIDs"),
            ]),
        ]
        return object([
            "schemaVersion": [
                "type": "integer",
                "enum": [AdvisorReport.currentSchemaVersion],
            ],
            "conclusion": ref("conclusion"),
            "support": array(ref("support"), maximum: 20),
            "counterevidence": array(ref("counterevidence"), maximum: 20),
            "advantages": array(ref("advantage"), maximum: 20),
            "risks": array(ref("risk"), maximum: 20),
            "dataGaps": array(ref("dataGap"), maximum: 20),
            "scenarios": array(ref("scenario"), maximum: 1),
            "plans": array(
                ref("plan"),
                maximum: proposalIDs.isEmpty ? 0 : min(20, proposalIDs.count)
            ),
            "triggers": array(ref("trigger"), minimum: 1, maximum: 20),
            "reviewConditions": array(
                ref("reviewCondition"), minimum: 1, maximum: 20
            ),
            "confidence": [
                "type": "number",
                "exclusiveMinimum": 0,
                "maximum": input.maximumAllowedConfidence,
            ],
        ], extras: ["$defs": defs])
    }

    private static func statement(
        templates: [AdvisorStatementTemplateID],
        newsReference: String = "emptyOfficialNewsItemIDs"
    ) -> [String: Any] {
        object([
            "templateID": stringEnum(templates.map(\.rawValue)),
            "metricIDs": ref("metricIDs"),
            "allocationIDs": ref("allocationIDs"),
            "goalIDs": ref("goalIDs"),
            "officialNewsItemIDs": ref(newsReference),
        ])
    }

    private static func idArray(_ values: [String], maximum: Int) -> [String: Any] {
        guard !values.isEmpty else {
            return array(["type": "string", "maxLength": 0], maximum: 0)
        }
        return array(stringEnum(values), maximum: min(maximum, values.count))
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
