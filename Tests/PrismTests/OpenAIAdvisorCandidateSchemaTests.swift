import Foundation
import Testing
@testable import Prism

@Suite("OpenAI advisor candidate schema")
struct OpenAIAdvisorCandidateSchemaTests {
    @Test("schema closes every object and binds exact trusted IDs")
    func exactDynamicEnums() throws {
        let input = try AdvisorTestSupport.completeInput()
        let schema = try OpenAIAdvisorCandidateSchema.make(for: input)
        let data = try JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys])
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("\"$defs\""))
        #expect(text.contains("\"$ref\""))
        #expect(text.contains("officialNewsItemIDs"))
        #expect(!text.contains("text"))
        for id in input.metrics.map(\.id) + input.allocations.map(\.id) + input.goals.map(\.id) {
            #expect(text.contains("\"​\(id)\"".replacingOccurrences(of: "​", with: "")))
        }
        let definitions = try #require(schema["$defs"] as? [String: Any])
        try expectEnum(definitions, name: "scenario", property: "templateID", values: AdvisorScenarioTemplateID.allCases.map(\.rawValue))
        try expectEnum(definitions, name: "scenario", property: "scenarioKind", values: AdvisorScenarioKind.allCases.map(\.rawValue))
        try expectEnum(definitions, name: "plan", property: "templateID", values: AdvisorPlanTemplateID.allCases.map(\.rawValue))
        let proposalTasks = try #require(input.proposal?.tasks)
        let planDefinition = try #require(definitions["plan"] as? [String: Any])
        let planVariants = definitionObjects(planDefinition)
        #expect(planVariants.count == proposalTasks.count)
        for task in proposalTasks {
            let variant = try #require(planVariants.first { object in
                guard let properties = object["properties"] as? [String: Any],
                      let taskField = properties["proposalTaskID"] as? [String: Any] else {
                    return false
                }
                return taskField["enum"] as? [String] == [task.id]
            })
            let properties = try #require(variant["properties"] as? [String: Any])
            let allocationIDs = try #require(
                properties["allocationIDs"] as? [String: Any]
            )
            let allocationItems = try #require(
                allocationIDs["items"] as? [String: Any]
            )
            #expect(
                allocationItems["enum"] as? [String]
                    == ["allocation:\(task.category.rawValue)"]
            )
            #expect(allocationIDs["minItems"] as? Int == 1)
            #expect(allocationIDs["maxItems"] as? Int == 1)
            #expect(
                (properties["metricIDs"] as? [String: Any])?["maxItems"] as? Int
                    == 0
            )
            #expect(
                (properties["goalIDs"] as? [String: Any])?["maxItems"] as? Int
                    == 0
            )
            #expect(
                (properties["officialNewsItemIDs"] as? [String: Any])?["maxItems"]
                    as? Int == 0
            )
        }
        let scenario = try #require(definitions["scenario"] as? [String: Any])
        let scenarioProperties = try #require(
            scenario["properties"] as? [String: Any]
        )
        #expect(
            (scenarioProperties["metricIDs"] as? [String: Any])?["$ref"] as? String
                == "#/$defs/stressMetricIDs"
        )
        #expect(
            (scenarioProperties["allocationIDs"] as? [String: Any])?["$ref"] as? String
                == "#/$defs/emptyAllocationIDs"
        )
        #expect(
            (scenarioProperties["goalIDs"] as? [String: Any])?["$ref"] as? String
                == "#/$defs/emptyGoalIDs"
        )
        let stressMetricIDs = try #require(
            definitions["stressMetricIDs"] as? [String: Any]
        )
        let stressItems = try #require(
            stressMetricIDs["items"] as? [String: Any]
        )
        #expect(
            stressItems["enum"] as? [String]
                == input.metrics.map(\.id).filter { $0.hasPrefix("stress.") }
        )
        #expect(
            (definitions["emptyAllocationIDs"] as? [String: Any])?["maxItems"]
                as? Int == 0
        )
        #expect(
            (definitions["emptyGoalIDs"] as? [String: Any])?["maxItems"]
                as? Int == 0
        )
        let statementDefinitionNames = ["conclusion", "support", "counterevidence", "advantage", "risk", "dataGap", "trigger", "reviewCondition"]
        let statementValues = try statementDefinitionNames.flatMap { name -> [String] in
            let definition = try #require(definitions[name] as? [String: Any])
            return try definitionObjects(definition).flatMap { object in
                let properties = try #require(
                    object["properties"] as? [String: Any]
                )
                let field = try #require(
                    properties["templateID"] as? [String: Any]
                )
                return try #require(field["enum"] as? [String])
            }
        }
        let financeOnlyTemplates = AdvisorStatementTemplateID.allCases.filter {
            ![.newsSourceFact, .newsAssetRelationship, .newsScenarioInference].contains($0)
        }
        #expect(
            Set(statementValues).isSubset(
                of: Set(financeOnlyTemplates.map(\.rawValue))
            )
        )
        #expect(statementValues.contains("overallBalance"))
        #expect(!statementValues.contains("overallAttention"))
        let properties = try #require(schema["properties"] as? [String: Any])
        let triggers = try #require(properties["triggers"] as? [String: Any])
        let reviewConditions = try #require(
            properties["reviewConditions"] as? [String: Any]
        )
        let plans = try #require(properties["plans"] as? [String: Any])
        let counterevidence = try #require(
            properties["counterevidence"] as? [String: Any]
        )
        let risks = try #require(properties["risks"] as? [String: Any])
        let confidence = try #require(properties["confidence"] as? [String: Any])
        #expect(triggers["minItems"] as? Int == 1)
        #expect(reviewConditions["minItems"] as? Int == 1)
        #expect(plans["minItems"] as? Int == proposalTasks.count)
        #expect(plans["maxItems"] as? Int == proposalTasks.count)
        #expect(counterevidence["minItems"] as? Int == 1)
        #expect(risks["minItems"] as? Int == 1)
        #expect(confidence["exclusiveMinimum"] as? Int == 0)
        try assertClosedObjects(schema)
    }

    @Test("available risk and data-gap sections cannot be omitted")
    func requiredRiskAndDataGapSections() throws {
        let input = try AdvisorTestSupport.completeInput(adverse: true)
        let requirements = AdvisorCandidateSectionRequirements(input: input)
        let schema = try OpenAIAdvisorCandidateSchema.make(
            for: input
        )
        let properties = try #require(schema["properties"] as? [String: Any])
        let counterevidence = try #require(
            properties["counterevidence"] as? [String: Any]
        )
        let risks = try #require(properties["risks"] as? [String: Any])
        let dataGaps = try #require(properties["dataGaps"] as? [String: Any])
        #expect(
            counterevidence["minItems"] as? Int
                == requirements.counterevidenceTemplates.count
        )
        #expect(
            risks["minItems"] as? Int
                == requirements.riskTemplates.count
        )
        #expect(
            dataGaps["minItems"] as? Int
                == requirements.dataGapTemplates.count
        )
    }

    private func expectEnum(_ definitions: [String: Any], name: String, property: String = "templateID", values: [String]) throws {
        let definition = try #require(definitions[name] as? [String: Any])
        let actual = try definitionObjects(definition).flatMap { object in
            let properties = try #require(
                object["properties"] as? [String: Any]
            )
            let field = try #require(properties[property] as? [String: Any])
            return try #require(field["enum"] as? [String])
        }
        #expect(Set(actual) == Set(values))
    }

    private func definitionObjects(
        _ definition: [String: Any]
    ) -> [[String: Any]] {
        definition["anyOf"] as? [[String: Any]] ?? [definition]
    }

    @Test("empty dynamic sets use maxItems zero and never empty enum")
    func emptySets() throws {
        let input = try AdvisorTestSupport.input(includeProposal: false, officialNewsItemIDs: [])
        let schema = try OpenAIAdvisorCandidateSchema.make(for: input)
        let data = try JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys])
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(!text.contains("\"enum\":[]"))
        #expect(text.contains("\"maxItems\":0"))
    }

    @Test("news citations are a closed enum of only the input News IDs")
    func closedNewsCitations() throws {
        let input = try AdvisorTestSupport.input(
            officialNewsItemIDs: [],
            officialNewsFacts: [try AdvisorTestSupport.newsFact()]
        )
        let schema = try OpenAIAdvisorCandidateSchema.make(for: input)
        let definitions = try #require(schema["$defs"] as? [String: Any])
        let newsIDs = try #require(definitions["officialNewsItemIDs"] as? [String: Any])
        let items = try #require(newsIDs["items"] as? [String: Any])
        #expect(items["enum"] as? [String] == [AdvisorTestSupport.newsA])
        #expect(newsIDs["maxItems"] as? Int == 1)
        try assertClosedObjects(schema)
    }

    private func assertClosedObjects(_ value: Any) throws {
        if let object = value as? [String: Any] {
            if (object["type"] as? String) == "object" {
                #expect((object["additionalProperties"] as? Bool) == false)
                let properties = try #require(object["properties"] as? [String: Any])
                #expect(Set(object["required"] as? [String] ?? []) == Set(properties.keys))
            }
            for child in object.values { try assertClosedObjects(child) }
        } else if let array = value as? [Any] {
            for child in array { try assertClosedObjects(child) }
        }
    }
}
