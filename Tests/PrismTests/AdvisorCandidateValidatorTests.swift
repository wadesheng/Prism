import Foundation
import Testing
@testable import Prism

@Suite("Advisor candidate validator")
struct AdvisorCandidateValidatorTests {
    @Test("only guarded candidate finalizes and binds exact input")
    func guardedFinalization() throws {
        let input = try AdvisorTestSupport.input(includeProposal: false)
        let candidate = try candidate(metricID: "balance.netWorth")
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        let audit = try AdvisorAuditMetadata(
            providerID: "openai.responses", requestModelID: "gpt-5.6-sol",
            responseModelID: "gpt-5.6-sol-2026-06-01", promptVersion: 1,
            generatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            validationStatus: .validated, inputDigest: input.canonicalDigest
        )
        let report = try AdvisorReport.finalize(guarded: guarded, audit: audit)
        #expect(report.id == "advisor:\(input.canonicalDigest)")
        #expect(report.rendererVersion == AdvisorTemplateRenderer.currentVersion)
        #expect(report.conclusion.officialNewsItemIDs.isEmpty)

        let other = try AdvisorTestSupport.input(
            includeProposal: false,
            degraded: true
        )
        #expect(throws: AdvisorReportError.self) {
            try AdvisorReport.finalize(
                guarded: guarded,
                audit: AdvisorAuditMetadata(
                    providerID: "openai.responses", requestModelID: "gpt-5.6-sol",
                    responseModelID: "gpt-5.6-sol-2026-06-01", promptVersion: 1,
                    generatedAt: Date(timeIntervalSince1970: 1_700_000_100),
                    validationStatus: .validated, inputDigest: other.canonicalDigest
                )
            )
        }
    }

    @Test("validator rejects unknown old-input and confidence references")
    func validationFailures() throws {
        let input = try AdvisorTestSupport.input()
        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(
                candidate: candidate(metricID: "metric:forged"), against: input
            )
        }
        let extra: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": ["templateID": "overallBalance", "metricIDs": ["balance.netWorth"], "allocationIDs": [], "goalIDs": []],
            "support": [["templateID": "liquiditySupport", "metricIDs": ["balance.netWorth"], "allocationIDs": ["allocation:cash"], "goalIDs": []]],
            "counterevidence": [], "advantages": [], "risks": [], "dataGaps": [], "scenarios": [], "plans": [],
            "triggers": [], "reviewConditions": [], "confidence": 0.4
        ]
        let extraCandidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self, from: JSONSerialization.data(withJSONObject: extra)
        )
        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(candidate: extraCandidate, against: input)
        }
        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(
                candidate: candidate(metricID: "balance.netWorth", confidence: 0.8), against: input
            )
        }
    }

    @Test("validator requires every proposal task exactly once")
    func proposalPlanCoverage() throws {
        let input = try AdvisorTestSupport.completeInput()
        let tasks = try #require(input.proposal?.tasks)
        #expect(tasks.count > 1)
        var object = try candidateObject()
        object["counterevidence"] = [
            component(
                "diversificationCounterevidence",
                nil,
                allocationIDs: ["allocation:cash"]
            ),
        ]
        object["risks"] = [
            component(
                "configuredStressRisk",
                "stress.impact.netWorthChange"
            ),
        ]
        object["scenarios"] = [
            configuredStressScenario(
                metricIDs: ["stress.impact.netWorthChange"]
            ),
        ]
        object["plans"] = tasks.map { task in
            planComponent(task)
        }
        let complete = try decode(object)
        _ = try AdvisorCandidateValidator().validate(
            candidate: complete,
            against: input
        )

        object["plans"] = Array(tasks.dropLast()).map { task in
            planComponent(task)
        }
        let incomplete = try decode(object)
        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(
                candidate: incomplete,
                against: input
            )
        }
    }

    @Test("validator requires every applicable local and News limitation template")
    func requiredRiskAndLimitationTemplates() throws {
        let news = try AdvisorTestSupport.newsFact()
        let input = try AdvisorTestSupport.completeInput(
            adverse: true,
            officialNewsFacts: [news]
        )
        let requirements = AdvisorCandidateSectionRequirements(input: input)
        let object = try fallbackObject(for: input)
        let valid = try decode(object)
        _ = try AdvisorCandidateValidator().validate(
            candidate: valid,
            against: input
        )

        let requiredByField: [(String, Set<AdvisorStatementTemplateID>)] = [
            ("counterevidence", requirements.counterevidenceTemplates),
            ("risks", requirements.riskTemplates),
            ("dataGaps", requirements.dataGapTemplates),
        ]
        for (field, templates) in requiredByField {
            #expect(!templates.isEmpty)
            for template in templates {
                var missing = object
                let values = try #require(
                    object[field] as? [[String: Any]]
                )
                missing[field] = values.filter {
                    $0["templateID"] as? String != template.rawValue
                }
                let candidate = try decode(missing)
                #expect(throws: AdvisorReportError.self) {
                    try AdvisorCandidateValidator().validate(
                        candidate: candidate,
                        against: input
                    )
                }
            }
        }

        #expect(requirements.riskTemplates.contains(.portfolioRisk))
        #expect(requirements.riskTemplates.contains(.configuredStressRisk))
        #expect(requirements.riskTemplates.contains(.newsScenarioInference))
    }

    @Test("validator requires exactly one configured stress scenario for v6")
    func configuredStressScenarioCoverage() throws {
        let input = try AdvisorTestSupport.completeInput()
        let object = try fallbackObject(for: input)
        let scenarios = try #require(
            object["scenarios"] as? [[String: Any]]
        )
        #expect(scenarios.count == 1)
        _ = try AdvisorCandidateValidator().validate(
            candidate: decode(object),
            against: input
        )

        var missing = object
        missing["scenarios"] = []
        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(
                candidate: decode(missing),
                against: input
            )
        }
    }

    @Test("news templates bind only input News IDs and snapshot only cited local evidence")
    func newsCitationAndSnapshotBinding() throws {
        let newsA = try AdvisorTestSupport.newsFact(id: AdvisorTestSupport.newsA)
        let newsB = try AdvisorTestSupport.newsFact(
            id: AdvisorTestSupport.newsB,
            title: "Uncited official update"
        )
        let input = try AdvisorTestSupport.input(
            includeProposal: false,
            officialNewsItemIDs: [],
            officialNewsFacts: [newsA, newsB]
        )
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": component("overallBalance", "balance.netWorth", newsIDs: []),
            "support": [component("newsSourceFact", nil, newsIDs: [newsA.newsItemID])],
            "counterevidence": [component(
                "diversificationCounterevidence",
                nil,
                allocationIDs: ["allocation:cash"]
            )], "advantages": [], "risks": [component(
                "newsScenarioInference",
                "balance.netWorth",
                newsIDs: [newsA.newsItemID]
            )], "dataGaps": [],
            "scenarios": [], "plans": [],
            "triggers": [component("reviewTrigger", "balance.netWorth")],
            "reviewConditions": [
                component("reviewCondition", "balance.netWorth"),
            ],
            "confidence": 0.4,
        ]
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        let audit = try AdvisorAuditMetadata(
            providerID: "openai.responses",
            requestModelID: OpenAIAdvisorConfiguration.requestModelID,
            responseModelID: OpenAIAdvisorConfiguration.requestModelID,
            promptVersion: OpenAIAdvisorRequestFactory.promptVersion,
            generatedAt: input.generatedAt,
            validationStatus: .validated,
            inputDigest: input.canonicalDigest
        )
        let evidenceA = try evidence(newsA)
        let evidenceB = try evidence(newsB)
        let coverage = AdvisorNewsCoverage(
            status: .included,
            briefItemCount: 2,
            selectedCount: 2,
            permissionExcludedCount: 0,
            byteBudgetExcludedCount: 0,
            failedSourceCount: 0
        )
        let report = try AdvisorReport.finalize(
            guarded: guarded,
            audit: audit,
            labelSnapshot: .notRecorded,
            availableNewsEvidence: [evidenceB, evidenceA],
            newsCoverage: coverage
        )

        #expect(report.support[0].officialNewsItemIDs == [newsA.newsItemID])
        #expect(report.support[0].text.contains(newsA.title))
        #expect(!report.support[0].text.contains("资产关系"))
        #expect(report.newsEvidence == [evidenceA])
        #expect(report.newsCoverage == coverage)
        let restored = try AdvisorReport.decode(
            from: JSONEncoder().encode(report),
            against: input,
            audit: audit
        )
        #expect(restored == report)

        var unknown = object
        unknown["support"] = [component(
            "newsSourceFact",
            nil,
            newsIDs: [String(repeating: "c", count: 64)]
        )]
        let unknownCandidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: unknown, options: [.sortedKeys])
        )
        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(candidate: unknownCandidate, against: input)
        }

        var mixedRelationship = object
        mixedRelationship["support"] = [component(
            "newsAssetRelationship",
            "balance.netWorth",
            newsIDs: [newsA.newsItemID]
        )]
        let mixedRelationshipCandidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: mixedRelationship, options: [.sortedKeys])
        )
        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(
                candidate: mixedRelationshipCandidate,
                against: input
            )
        }

        #expect(throws: AdvisorReportError.self) {
            try AdvisorReport.finalize(
                guarded: guarded,
                audit: audit,
                labelSnapshot: .notRecorded,
                availableNewsEvidence: [],
                newsCoverage: coverage
            )
        }
    }

    @Test("maximum bounded news still renders every semantic layer within one statement")
    func maximumNewsRenderingIsBounded() throws {
        let relationships = try (0..<50).map { index in
            try AdvisorNewsRelationshipFact(
                kind: .assetCategory,
                strength: .moderate,
                anonymousExposureID: "category:fund:\(index)"
            )
        }
        let fact = try AdvisorOfficialNewsFact(
            newsItemID: AdvisorTestSupport.newsA,
            title: String(repeating: "T", count: 512),
            excerpt: String(repeating: "E", count: 1_024),
            sourceID: "official.example.releases",
            publishedAt: Date(timeIntervalSince1970: 1_783_737_600),
            relationships: relationships
        )
        let input = try AdvisorTestSupport.input(
            includeProposal: false,
            officialNewsItemIDs: [],
            officialNewsFacts: [fact]
        )
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": component("overallBalance", "balance.netWorth"),
            "support": [
                component("newsAssetRelationship", nil, newsIDs: [fact.newsItemID]),
                component("newsSourceFact", nil, newsIDs: [fact.newsItemID]),
            ],
            "counterevidence": [component(
                "diversificationCounterevidence",
                nil,
                allocationIDs: ["allocation:cash"]
            )],
            "advantages": [],
            "risks": [component(
                "newsScenarioInference",
                "balance.netWorth",
                newsIDs: [fact.newsItemID]
            )],
            "dataGaps": [], "scenarios": [], "plans": [],
            "triggers": [component("reviewTrigger", "balance.netWorth")],
            "reviewConditions": [
                component("reviewCondition", "balance.netWorth"),
            ], "confidence": 0.4,
        ]
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        let texts = guarded.rendered.support.map(\.text) + guarded.rendered.risks.map(\.text)
        #expect(texts.count == 3)
        #expect(texts.allSatisfy { $0.utf8.count <= 4_096 })
        #expect(texts[0].contains("资产类别 50 项"))
        #expect(!texts[1].contains("资产关系"))
        #expect(texts[2].contains("可能情景"))
    }

    @Test("Scenario inference binds an eligible fact, local relation, and financial evidence")
    func scenarioInferenceRequiresRelation() throws {
        let related =
            try AdvisorTestSupport.newsFact()
        let input = try AdvisorTestSupport.input(
            includeProposal: false,
            officialNewsItemIDs: [],
            officialNewsFacts: [related]
        )
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": component(
                "overallBalance",
                "balance.netWorth"
            ),
            "support": [
                component(
                    "newsSourceFact",
                    nil,
                    newsIDs: [
                        related.newsItemID,
                    ]
                ),
            ],
            "counterevidence": [component(
                "diversificationCounterevidence",
                nil,
                allocationIDs: ["allocation:cash"]
            )],
            "advantages": [],
            "risks": [
                component(
                    "newsScenarioInference",
                    "balance.netWorth",
                    newsIDs: [
                        related.newsItemID,
                    ]
                ),
            ],
            "dataGaps": [],
            "scenarios": [],
            "plans": [],
            "triggers": [component("reviewTrigger", "balance.netWorth")],
            "reviewConditions": [
                component("reviewCondition", "balance.netWorth"),
            ],
            "confidence": 0.4,
        ]
        let candidate = try JSONDecoder()
            .decode(
                AdvisorReportCandidate.self,
                from: JSONSerialization.data(
                    withJSONObject: object,
                    options: [.sortedKeys]
                )
            )

        let guarded =
            try AdvisorCandidateValidator()
                .validate(
                    candidate: candidate,
                    against: input
                )
        #expect(
            guarded.rendered.risks.first?
                .text.contains("可能情景")
                == true
        )
        #expect(
            !related.relationships.isEmpty
        )
    }

    @Test("Candidate wire format rejects invented numbers, probabilities, and risk states")
    func rejectsInventedSemanticFields() throws {
        var rootProbability: [String: Any] =
            try candidateObject()
        rootProbability["probability"] = 0.91
        #expect(throws: Error.self) {
            _ = try decode(rootProbability)
        }

        var claimedAmount: [String: Any] =
            try candidateObject()
        var conclusion = claimedAmount[
            "conclusion"
        ] as! [String: Any]
        conclusion["claimedAmount"] = 9_999_999
        claimedAmount["conclusion"] = conclusion
        #expect(throws: Error.self) {
            _ = try decode(claimedAmount)
        }

        var inventedRisk: [String: Any] =
            try candidateObject()
        inventedRisk["risks"] = [
            component(
                "criticalWealthRisk",
                "balance.netWorth"
            ),
        ]
        #expect(throws: Error.self) {
            _ = try decode(inventedRisk)
        }
    }

    private func candidate(metricID: String, confidence: Double = 0.4) throws -> AdvisorReportCandidate {
        let object = try candidateObject(
            metricID: metricID,
            confidence: confidence
        )
        return try decode(object)
    }

    private func candidateObject(
        metricID: String = "balance.netWorth",
        confidence: Double = 0.4
    ) throws -> [String: Any] {
        [
            "schemaVersion": 1,
            "conclusion": component("overallBalance", metricID),
            "support": [], "counterevidence": [component(
                "diversificationCounterevidence",
                nil,
                allocationIDs: ["allocation:cash"]
            )],
            "advantages": [component("portfolioAdvantage", metricID)], "risks": [],
            "dataGaps": [], "scenarios": [], "plans": [],
            "triggers": [component("reviewTrigger", metricID)],
            "reviewConditions": [component("reviewCondition", metricID)],
            "confidence": confidence
        ]
    }

    private func decode(
        _ object: [String: Any]
    ) throws -> AdvisorReportCandidate {
        return try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
    }

    private func fallbackObject(
        for input: AdvisorAnalysisInput
    ) throws -> [String: Any] {
        let request = try DeepSeekAdvisorRequestFactory().make(
            input: input,
            apiKey: "test-key"
        )
        let body = try #require(request.httpBody)
        let root = try #require(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        let messages = try #require(root["messages"] as? [[String: Any]])
        let user = try #require(messages.last?["content"] as? String)
        let payload = try #require(
            JSONSerialization.jsonObject(with: Data(user.utf8))
                as? [String: Any]
        )
        return try #require(
            payload["example_output"] as? [String: Any]
        )
    }

    private func component(
        _ template: String,
        _ metric: String?,
        allocationIDs: [String] = [],
        newsIDs: [String] = []
    ) -> [String: Any] {
        [
            "templateID": template,
            "metricIDs": metric.map { [$0] } ?? [],
            "allocationIDs": allocationIDs,
            "goalIDs": [],
            "officialNewsItemIDs": newsIDs,
        ]
    }

    private func planComponent(
        _ task: AdvisorProposalTaskReference
    ) -> [String: Any] {
        [
            "templateID": AdvisorPlanTemplateID.categoryPlanExplanation.rawValue,
            "proposalTaskID": task.id,
            "metricIDs": [],
            "allocationIDs": ["allocation:\(task.category.rawValue)"],
            "goalIDs": [],
            "officialNewsItemIDs": [],
        ]
    }

    private func configuredStressScenario(
        metricIDs: [String]
    ) -> [String: Any] {
        [
            "templateID":
                AdvisorScenarioTemplateID.configuredStressInterpretation
                    .rawValue,
            "scenarioKind": AdvisorScenarioKind.configuredStress.rawValue,
            "metricIDs": metricIDs,
            "allocationIDs": [],
            "goalIDs": [],
            "officialNewsItemIDs": [],
        ]
    }

    private func evidence(
        _ fact: AdvisorOfficialNewsFact
    ) throws -> AdvisorReportNewsEvidenceSnapshot {
        try AdvisorReportNewsEvidenceSnapshot(
            cloudFact: fact,
            sourceName: "Example Authority",
            originalURL: URL(string: "https://example.gov/releases/\(fact.newsItemID)")!,
            attributionText: "Source: Example Authority",
            licenseID: "EXAMPLE-OFFICIAL"
        )
    }
}
