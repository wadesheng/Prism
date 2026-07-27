import Foundation
import Testing
@testable import Prism

@Suite("OpenAI advisor candidate schema")
struct OpenAIAdvisorCandidateSchemaTests {
    @Test("schema closes every object and binds exact trusted IDs")
    func exactDynamicEnums() throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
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
        try expectEnum(definitions, name: "conclusion", values: ["overallBalance", "overallResilience", "overallAttention", "overallDataLimitation"])
        try expectEnum(definitions, name: "scenario", property: "templateID", values: AdvisorScenarioTemplateID.allCases.map(\.rawValue))
        try expectEnum(definitions, name: "scenario", property: "scenarioKind", values: AdvisorScenarioKind.allCases.map(\.rawValue))
        try expectEnum(definitions, name: "plan", property: "templateID", values: AdvisorPlanTemplateID.allCases.map(\.rawValue))
        let statementDefinitionNames = ["conclusion", "support", "counterevidence", "advantage", "risk", "dataGap", "trigger", "reviewCondition"]
        let statementValues = try statementDefinitionNames.flatMap { name -> [String] in
            let definition = try #require(definitions[name] as? [String: Any])
            let properties = try #require(definition["properties"] as? [String: Any])
            let field = try #require(properties["templateID"] as? [String: Any])
            return try #require(field["enum"] as? [String])
        }
        let financeOnlyTemplates = AdvisorStatementTemplateID.allCases.filter {
            ![.newsSourceFact, .newsAssetRelationship, .newsScenarioInference].contains($0)
        }
        #expect(Set(statementValues) == Set(financeOnlyTemplates.map(\.rawValue)))
        #expect(statementValues.count == financeOnlyTemplates.count)
        let properties = try #require(schema["properties"] as? [String: Any])
        let triggers = try #require(properties["triggers"] as? [String: Any])
        let reviewConditions = try #require(
            properties["reviewConditions"] as? [String: Any]
        )
        let confidence = try #require(properties["confidence"] as? [String: Any])
        #expect(triggers["minItems"] as? Int == 1)
        #expect(reviewConditions["minItems"] as? Int == 1)
        #expect(confidence["exclusiveMinimum"] as? Int == 0)
        try assertClosedObjects(schema)
    }

    private func expectEnum(_ definitions: [String: Any], name: String, property: String = "templateID", values: [String]) throws {
        let definition = try #require(definitions[name] as? [String: Any])
        let properties = try #require(definition["properties"] as? [String: Any])
        let field = try #require(properties[property] as? [String: Any])
        #expect(Set(field["enum"] as? [String] ?? []) == Set(values))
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
