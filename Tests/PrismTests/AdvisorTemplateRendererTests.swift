import Foundation
import CryptoKit
import Testing
@testable import Prism

@Suite("Advisor template renderer")
struct AdvisorTemplateRendererTests {
    @Test("version one formats trusted facts for people without exposing internal wire identifiers")
    func unitAwareFactFormatting() throws {
        let input = try AdvisorTestSupport.completeInput()

        let money = try renderedStatement(.overallBalance, input: input)
        #expect(money.text.contains(input.reportingCurrency.symbol))
        #expect(!money.text.contains("balance.netWorth"))
        #expect(!money.text.contains(" money"))
        let negativeMoney = try renderedStatement(
            .overallAttention, input: AdvisorTestSupport.completeInput(adverse: true)
        )
        #expect(negativeMoney.text.contains("-\(input.reportingCurrency.symbol)"))
        #expect(!negativeMoney.text.contains("\(input.reportingCurrency.symbol)-"))

        let ratio = try renderedStatement(.debtSupport, input: input)
        #expect(ratio.text.contains("%"))
        #expect(!ratio.text.contains("health.debtRatio"))
        #expect(!ratio.text.contains(" ratio"))

        let allocation = try renderedStatement(.liquiditySupport, input: input)
        #expect(allocation.text.contains("当前占比"))
        #expect(allocation.text.contains("目标占比"))
        #expect(!allocation.text.contains("allocation:cash"))

        let goal = try renderedStatement(.goalSupport, input: input)
        #expect(goal.text.contains("目标状态"))
        #expect(goal.text.contains("资金缺口"))
        #expect(goal.text.contains(input.reportingCurrency.symbol))
        #expect(!goal.text.contains(input.goals[0].id))

        let account = try renderedStatement(
            .accountFact,
            input: accountTemplateInput(gapCount: 0)
        )
        #expect(account.text.contains("活跃账户数"))
        #expect(!account.text.contains("匿名账户事实"))
    }

    @Test("version one support and counterevidence reject opposite-polarity facts")
    func semanticPolarity() throws {
        let input = try AdvisorTestSupport.completeInput()
        let adverse = try AdvisorTestSupport.completeInput(adverse: true)
        let missingGoalPlan = try AdvisorTestSupport.completeInput(omitGoalPlan: true)
        _ = try renderedStatement(.cashFlowSupport, input: input)
        _ = try renderedStatement(.cashFlowCounterevidence, input: adverse)
        #expect(throws: AdvisorReportError.self) { try renderedStatement(.cashFlowCounterevidence, input: input) }
        #expect(throws: AdvisorReportError.self) { try renderedStatement(.cashFlowSupport, input: adverse) }
        _ = try renderedStatement(.debtSupport, input: input)
        _ = try renderedStatement(.debtCounterevidence, input: adverse)
        #expect(throws: AdvisorReportError.self) { try renderedStatement(.debtCounterevidence, input: input) }
        #expect(throws: AdvisorReportError.self) { try renderedStatement(.debtSupport, input: adverse) }
        _ = try renderedStatement(.dataQualitySupport, input: input)
        _ = try renderedStatement(.dataQualityCounterevidence, input: adverse)
        #expect(throws: AdvisorReportError.self) { try renderedStatement(.dataQualityCounterevidence, input: input) }
        #expect(throws: AdvisorReportError.self) { try renderedStatement(.dataQualitySupport, input: adverse) }
        _ = try renderedStatement(.goalSupport, input: input)
        _ = try renderedStatement(.goalCounterevidence, input: adverse)
        #expect(throws: AdvisorReportError.self) { try renderedStatement(.goalCounterevidence, input: input) }
        #expect(throws: AdvisorReportError.self) { try renderedStatement(.goalSupport, input: adverse) }
        #expect(throws: AdvisorReportError.self) { try renderedStatement(.goalSupport, input: missingGoalPlan) }
        #expect(throws: AdvisorReportError.self) { try renderedStatement(.goalCounterevidence, input: missingGoalPlan) }
    }

    @Test("diversification distinguishes above below within and unbounded zero allocations")
    func diversificationRangeSemantics() throws {
        let above = try AdvisorTestSupport.completeInput()
        let below = try AdvisorTestSupport.completeInput(adverse: true)
        let within = try AdvisorTestSupport.completeInput(allocationWithinRange: true)

        _ = try renderedStatementWithEvidence(.diversificationCounterevidence, input: above,
                                  allocationIDs: ["allocation:cash"])
        #expect(throws: AdvisorReportError.self) {
            try renderedStatementWithEvidence(.diversificationSupport, input: above, allocationIDs: ["allocation:cash"])
        }
        _ = try renderedStatementWithEvidence(.diversificationCounterevidence, input: below,
                                  allocationIDs: ["allocation:cash"])
        #expect(throws: AdvisorReportError.self) {
            try renderedStatementWithEvidence(.diversificationSupport, input: below, allocationIDs: ["allocation:cash"])
        }
        _ = try renderedStatementWithEvidence(.diversificationSupport, input: within,
                                  allocationIDs: ["allocation:cash"])
        #expect(throws: AdvisorReportError.self) {
            try renderedStatementWithEvidence(.diversificationCounterevidence, input: within,
                                  allocationIDs: ["allocation:cash"])
        }
        #expect(throws: AdvisorReportError.self) {
            try renderedStatementWithEvidence(.diversificationSupport, input: above,
                                  allocationIDs: ["allocation:other"])
        }
    }

    @Test("data quality templates cannot cherry pick a zero count around known issues")
    func dataQualityCherryPicking() throws {
        let clean = try AdvisorTestSupport.completeInput()
        let stale = try AdvisorTestSupport.completeInput(adverse: true)
        _ = try renderedStatementWithEvidence(.dataQualitySupport, input: clean,
                                  metricIDs: ["quality.severity.critical.count"])
        #expect(throws: AdvisorReportError.self) {
            try renderedStatementWithEvidence(.dataQualitySupport, input: stale,
                                  metricIDs: ["quality.severity.critical.count"])
        }
        _ = try renderedStatementWithEvidence(.dataQualityCounterevidence, input: stale,
                                  metricIDs: ["quality.kind.staleValuation.count"])
        #expect(throws: AdvisorReportError.self) {
            try renderedStatementWithEvidence(.dataQualityCounterevidence, input: stale,
                                  metricIDs: ["quality.severity.critical.count"])
        }
        #expect(throws: AdvisorReportError.self) {
            try renderedStatementWithEvidence(.dataGap, input: stale,
                                  metricIDs: ["quality.severity.critical.count"])
        }
    }

    @Test("version one rejects zero unbounded allocation as diversification support")
    func optionalAllocationValues() throws {
        let input = try AdvisorTestSupport.completeInput()
        var object = baseCandidate()
        object["support"] = [["templateID": "diversificationSupport", "metricIDs": [],
                              "allocationIDs": ["allocation:other"], "goalIDs": []]]
        #expect(throws: AdvisorReportError.self) { try finalizedReport(object, input: input) }
    }

    @Test("version one literal catalog has an exact ordered golden snapshot")
    func versionOneCatalogGolden() {
        let catalog = AdvisorTemplateRenderer.versionOneLiteralCatalog
        let data = Data(catalog.joined(separator: "\u{1e}").utf8)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(catalog.count == 23)
        #expect(digest == "934d48b5f5b904300eaaa12e603db7b9d172a46cc2a15e96f6cb020143eff4f6")
    }

    @Test("version two literal catalog adds only reviewed Account templates")
    func versionTwoCatalogGolden() {
        let catalog = AdvisorTemplateRenderer.versionTwoLiteralCatalog
        let data = Data(catalog.joined(separator: "\u{1e}").utf8)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(catalog.count == 25)
        #expect(digest == "bb61e28bb6a13dbe094041ef6af8604439963410c8f432fb3abe6e7e5760cf11")
    }

    @Test("version one complete rendered components and identifiers have an exact golden snapshot")
    func versionOneCompleteOutputGolden() throws {
        let normal = try AdvisorTestSupport.completeInput()
        let adverse = try AdvisorTestSupport.completeInput(adverse: true)
        let within = try AdvisorTestSupport.completeInput(allocationWithinRange: true)
        var encoded: [String] = []
        let versionOneTemplates = AdvisorStatementTemplateID.allCases.filter {
            $0 != .accountFact && $0 != .accountDataGap
                && $0 != .configuredStressRisk
                && ![.newsSourceFact, .newsAssetRelationship, .newsScenarioInference].contains($0)
        }
        for templateID in versionOneTemplates {
            let input = inputForTemplate(
                templateID,
                normal: normal,
                adverse: adverse,
                within: within
            )
            let rendered = try renderedReportForStatement(
                templateID,
                input: input,
                rendererVersion: 1
            )
            encoded.append(try canonicalJSON(#require(allStatements(in: rendered).first {
                $0.templateID == templateID
            })))
        }
        var scenarioObject = baseCandidate()
        scenarioObject["scenarios"] = [["templateID": "configuredStressInterpretation",
            "scenarioKind": "configuredStress", "metricIDs": ["stress.baseline.netWorth"],
            "allocationIDs": [], "goalIDs": []]]
        let scenarioReport = try renderedReport(
            scenarioObject,
            input: normal,
            rendererVersion: 1
        )
        encoded.append(try canonicalJSON(scenarioReport.scenarios[0]))
        let task = try #require(normal.proposal?.tasks.first)
        var planObject = baseCandidate()
        planObject["plans"] = [["templateID": "categoryPlanExplanation", "proposalTaskID": task.id,
            "metricIDs": [], "allocationIDs": ["allocation:\(task.category.rawValue)"], "goalIDs": []]]
        let planReport = try renderedReport(planObject, input: normal, rendererVersion: 1)
        encoded.append(try canonicalJSON(planReport.plans[0]))
        let digest = SHA256.hash(data: Data(encoded.joined(separator: "\u{1e}").utf8))
            .map { String(format: "%02x", $0) }.joined()
        #expect(encoded.count == 23)
        #expect(digest == "4ee1d47ff7e92453d22ef42d8081e578ba05b4a7fd3d98ac7c0eb3ec4cc53793")
    }

    @Test("rendered display components are encodable-only sealed values")
    func renderedComponentsAreSealed() {
        #expect(!(AdvisorCitedStatement.self is any Decodable.Type))
        #expect(!(AdvisorScenarioInterpretation.self is any Decodable.Type))
        #expect(!(AdvisorPlanInterpretation.self is any Decodable.Type))
    }

    @Test("closed renderer registry selects persisted versions and rejects unknown versions")
    func closedVersionRegistry() throws {
        #expect(
            AdvisorTemplateRenderer.supportedVersions
                == [1, 2, 3, 4, 5, 6]
        )
        let input = try AdvisorTestSupport.completeInput()
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: baseCandidate(), options: [.sortedKeys])
        )
        let rendered = try AdvisorTemplateRenderer.render(candidate: candidate, input: input, version: 1)
        #expect(rendered.conclusion.rendererVersion == 1)
        let current = try AdvisorTemplateRenderer.render(
            candidate: candidate,
            input: input,
            version: 6
        )
        #expect(current.conclusion.rendererVersion == 6)
        for version in [0, 7, Int.max] {
            #expect(throws: AdvisorReportError.self) {
                try AdvisorTemplateRenderer.render(candidate: candidate, input: input, version: version)
            }
        }

        let accountInput = try accountTemplateInput(gapCount: 0)
        var accountObject = baseCandidate()
        accountObject["support"] = [statementObject(.accountFact, input: accountInput)]
        let accountCandidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: accountObject, options: [.sortedKeys])
        )
        #expect(throws: AdvisorReportError.self) {
            try AdvisorTemplateRenderer.render(
                candidate: accountCandidate,
                input: accountInput,
                version: 1
            )
        }

        let currentReport = try finalizedReport(baseCandidate(), input: input)
        var legacyObject = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(currentReport))
                as? [String: Any]
        )
        legacyObject["rendererVersion"] = 1
        legacyObject["conclusion"] = try jsonObject(rendered.conclusion)
        legacyObject["support"] = try jsonArray(rendered.support)
        legacyObject["counterevidence"] = try jsonArray(
            rendered.counterevidence
        )
        legacyObject["advantages"] = try jsonArray(rendered.advantages)
        legacyObject["risks"] = try jsonArray(rendered.risks)
        legacyObject["dataGaps"] = try jsonArray(rendered.dataGaps)
        legacyObject["scenarios"] = try jsonArray(rendered.scenarios)
        legacyObject["plans"] = try jsonArray(rendered.plans)
        legacyObject["triggers"] = try jsonArray(rendered.triggers)
        legacyObject["reviewConditions"] = try jsonArray(
            rendered.reviewConditions
        )
        let legacyData = try JSONSerialization.data(
            withJSONObject: legacyObject,
            options: [.sortedKeys]
        )
        let legacyReport = try AdvisorReport.decode(
            from: legacyData,
            against: input,
            audit: currentReport.audit
        )
        #expect(legacyReport.rendererVersion == 1)
    }

    @Test("every template case renders from its minimum legal trusted facts")
    func everyTemplateRenders() throws {
        let input = try AdvisorTestSupport.completeInput()
        let adverse = try AdvisorTestSupport.completeInput(adverse: true)
        let within = try AdvisorTestSupport.completeInput(allocationWithinRange: true)
        let account = try accountTemplateInput(gapCount: 0)
        let accountGap = try accountTemplateInput(gapCount: 1)

        for templateID in AdvisorStatementTemplateID.allCases where ![
            .newsSourceFact, .newsAssetRelationship, .newsScenarioInference,
        ].contains(templateID) {
            let selectedInput = inputForTemplate(
                templateID,
                normal: input,
                adverse: adverse,
                within: within,
                account: account,
                accountGap: accountGap
            )
            let section = legalSection(for: templateID)
            let component = statementObject(templateID, input: selectedInput)
            var object = baseCandidate(for: selectedInput)
            if section == "conclusion" {
                object["conclusion"] = component
            } else {
                object[section] = [component]
            }
            let report = try finalizedReport(object, input: selectedInput)
            let rendered = try #require(allStatements(in: report).first { $0.templateID == templateID })
            #expect(rendered.text.hasPrefix(AdvisorTemplateRenderer.versionFiveLiteral(for: templateID)))
            for factID in rendered.metricIDs + rendered.allocationIDs + rendered.goalIDs {
                #expect(!rendered.text.contains(factID))
            }
        }

        for templateID in AdvisorScenarioTemplateID.allCases {
            var object = baseCandidate()
            object["scenarios"] = [[
                "templateID": templateID.rawValue, "scenarioKind": "configuredStress",
                "metricIDs": ["stress.baseline.netWorth"], "allocationIDs": [], "goalIDs": []
            ]]
            let report = try finalizedReport(object, input: input)
            #expect(report.scenarios.map(\.templateID) == [templateID])
            #expect(report.scenarios[0].text.hasPrefix(AdvisorTemplateRenderer.versionFiveLiteral(for: templateID)))
            #expect(report.scenarios[0].text.contains(input.reportingCurrency.symbol))
            #expect(!report.scenarios[0].text.contains("stress.baseline.netWorth"))
        }

        for templateID in AdvisorPlanTemplateID.allCases {
            let tasks = try #require(input.proposal?.tasks)
            var object = baseCandidate()
            object["plans"] = tasks.map { task in
                [
                    "templateID": templateID.rawValue,
                    "proposalTaskID": task.id,
                    "metricIDs": [],
                    "allocationIDs": [
                        "allocation:\(task.category.rawValue)",
                    ],
                    "goalIDs": [],
                ] as [String: Any]
            }
            let report = try finalizedReport(object, input: input)
            #expect(
                report.plans.count == tasks.count
                    && report.plans.allSatisfy {
                        $0.templateID == templateID
                    }
            )
            #expect(report.plans[0].text.hasPrefix(AdvisorTemplateRenderer.versionFiveLiteral(for: templateID)))
            #expect(report.plans[0].text.contains("当前占比"))
            #expect(
                report.plans.allSatisfy {
                    !$0.text.contains($0.allocationIDs[0])
                }
            )
        }
    }

    @Test("template catalog is finite useful Chinese and safe")
    func catalogAudit() {
        #expect(AdvisorTemplateRenderer.currentVersion == 6)
        #expect(!AdvisorStatementTemplateID.allCases.isEmpty)
        let literals = AdvisorTemplateRenderer.versionSixLiteralCatalog
        #expect(literals.count == AdvisorStatementTemplateID.allCases.count
            + AdvisorScenarioTemplateID.allCases.count + AdvisorPlanTemplateID.allCases.count)
        #expect(
            AdvisorTemplateRenderer.versionFiveLiteral(for: .overallResilience)
                == "当前净资产为非负，资产至少覆盖已录入负债；"
                + "这只体现账面缓冲，不代表现金流、偿债或配置具备承受力。"
        )
        #expect(
            AdvisorTemplateRenderer.versionFiveLiteral(for: .overallBalance)
                == "当前净资产为非负，即资产不低于负债；"
                + "这不代表现金安全、配置和目标进度都合理。"
        )
        #expect(
            AdvisorTemplateRenderer.versionFiveLiteral(for: .portfolioAdvantage)
                == "资产目前不低于负债，这是财务结构的基础，"
                + "但不能单独证明风险可控。"
        )
        for literal in literals {
            #expect(!literal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(literal.utf8.count <= 4_096)
            #expect(!literal.contains("\n"))
        }
        let forbidden = [
            "买入", "卖出", "加仓", "减仓", "目标价", "止盈", "止损", "保证收益", "自动交易", "凭证", "转账",
            "buy", "sell", "add-position", "reduce-position", "position-size", "target-price",
            "take-profit", "stop-loss", "guaranteed-return", "automatic-trade", "credential", "transfer", "direct-execution"
        ]
        for word in forbidden { #expect(!literals.joined().contains(word)) }
    }

    @Test("persistence rerenders and rejects text or renderer tampering")
    func persistenceRerender() throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": ["templateID": "overallBalance", "metricIDs": ["balance.netWorth"], "allocationIDs": [], "goalIDs": []],
            "support": [], "counterevidence": [], "advantages": [], "risks": [], "dataGaps": [],
            "scenarios": [], "plans": [],
            "triggers": [["templateID": "reviewTrigger", "metricIDs": ["balance.netWorth"],
                           "allocationIDs": [], "goalIDs": []]],
            "reviewConditions": [], "confidence": 0.4
        ]
        let completed = try contractCompleteCandidate(object, input: input)
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: completed)
        )
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        let audit = try AdvisorAuditMetadata(
            providerID: "openai.responses", requestModelID: "gpt-5.6-sol",
            responseModelID: "gpt-5.6-sol-2026-06-01", promptVersion: 1,
            generatedAt: Date(timeIntervalSince1970: 1_700_000_100), validationStatus: .validated,
            inputDigest: input.canonicalDigest
        )
        let report = try AdvisorReport.finalize(guarded: guarded, audit: audit)
        var root = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any])
        var conclusion = root["conclusion"] as! [String: Any]
        conclusion["text"] = "任意模型文本"
        root["conclusion"] = conclusion
        #expect(throws: AdvisorReportError.self) {
            try AdvisorReport.decode(from: JSONSerialization.data(withJSONObject: root), against: input, audit: audit)
        }
        root = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any])
        root["rendererVersion"] = 3
        #expect(throws: AdvisorReportError.self) {
            try AdvisorReport.decode(from: JSONSerialization.data(withJSONObject: root), against: input, audit: audit)
        }
    }

    private func legalSection(for templateID: AdvisorStatementTemplateID) -> String {
        switch templateID {
        case .overallBalance, .overallResilience, .overallAttention, .overallDataLimitation: "conclusion"
        case .liquiditySupport, .cashFlowSupport, .debtSupport, .diversificationSupport,
             .goalSupport, .dataQualitySupport, .accountFact,
             .newsSourceFact, .newsAssetRelationship: "support"
        case .liquidityCounterevidence, .cashFlowCounterevidence, .debtCounterevidence,
             .diversificationCounterevidence, .goalCounterevidence, .dataQualityCounterevidence: "counterevidence"
        case .portfolioAdvantage: "advantages"
        case .portfolioRisk, .configuredStressRisk, .newsScenarioInference:
            "risks"
        case .dataGap, .accountDataGap: "dataGaps"
        case .reviewTrigger: "triggers"
        case .reviewCondition: "reviewConditions"
        }
    }

    private func isCounterTemplate(_ id: AdvisorStatementTemplateID) -> Bool {
        switch id {
        case .liquidityCounterevidence, .cashFlowCounterevidence, .debtCounterevidence,
             .diversificationCounterevidence, .goalCounterevidence, .dataQualityCounterevidence,
             .overallAttention, .overallDataLimitation, .portfolioRisk, .dataGap,
             .accountDataGap: true
        default: false
        }
    }

    private func inputForTemplate(_ id: AdvisorStatementTemplateID, normal: AdvisorAnalysisInput,
                                  adverse: AdvisorAnalysisInput, within: AdvisorAnalysisInput,
                                  account: AdvisorAnalysisInput? = nil,
                                  accountGap: AdvisorAnalysisInput? = nil) -> AdvisorAnalysisInput {
        if id == .accountFact, let account { return account }
        if id == .accountDataGap, let accountGap { return accountGap }
        return id == .diversificationSupport ? within : isCounterTemplate(id) ? adverse : normal
    }

    private func statementObject(_ templateID: AdvisorStatementTemplateID, input: AdvisorAnalysisInput) -> [String: Any] {
        let facts: (metrics: [String], allocations: [String], goals: [String]) = switch templateID {
        case .liquiditySupport, .liquidityCounterevidence, .diversificationSupport, .diversificationCounterevidence:
            ([], ["allocation:cash"], [])
        case .goalSupport, .goalCounterevidence:
            ([], [], [input.goals[0].id])
        case .cashFlowSupport, .cashFlowCounterevidence:
            (["cashFlow.netCashFlow"], [], [])
        case .debtSupport, .debtCounterevidence:
            (["health.debtRatio"], [], [])
        case .dataQualitySupport:
            (["quality.severity.warning.count"], [], [])
        case .dataQualityCounterevidence, .dataGap, .overallDataLimitation:
            (["quality.kind.staleValuation.count"], [], [])
        case .configuredStressRisk:
            (["stress.impact.netWorthChange"], [], [])
        case .accountFact:
            (["account.active.count"], [], [])
        case .accountDataGap:
            (["account.gap.missingValuation.count"], [], [])
        case .newsSourceFact, .newsAssetRelationship:
            ([], [], [])
        case .newsScenarioInference:
            (["balance.netWorth"], [], [])
        default:
            (["balance.netWorth"], [], [])
        }
        let newsIDs = switch templateID {
        case .newsSourceFact, .newsAssetRelationship, .newsScenarioInference:
            input.officialNewsItemIDs
        default: []
        }
        return ["templateID": templateID.rawValue, "metricIDs": facts.metrics,
                "allocationIDs": facts.allocations, "goalIDs": facts.goals,
                "officialNewsItemIDs": newsIDs]
    }

    private func accountTemplateInput(gapCount: Int) throws -> AdvisorAnalysisInput {
        try AdvisorTestSupport.completeInput(accountMetrics: [
            AdvisorMetric(id: "account.active.count", value: "1", unit: .count),
            AdvisorMetric(
                id: "account.gap.missingValuation.count",
                value: String(gapCount),
                unit: .count
            ),
        ])
    }

    private func baseCandidate() -> [String: Any] {
        ["schemaVersion": 1,
         "conclusion": ["templateID": "overallBalance", "metricIDs": ["balance.netWorth"], "allocationIDs": [], "goalIDs": []],
         "support": [], "counterevidence": [], "advantages": [], "risks": [], "dataGaps": [],
         "scenarios": [], "plans": [],
         "triggers": [["templateID": "reviewTrigger", "metricIDs": ["balance.netWorth"],
                       "allocationIDs": [], "goalIDs": []]],
         "reviewConditions": [], "confidence": 0.4]
    }

    private func baseCandidate(for input: AdvisorAnalysisInput) -> [String: Any] {
        var object = baseCandidate()
        if let value = input.metrics.first(where: { $0.id == "balance.netWorth" })?.value,
           let decimal = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")), decimal < 0 {
            object["conclusion"] = ["templateID": "overallAttention", "metricIDs": ["balance.netWorth"],
                                    "allocationIDs": [], "goalIDs": []]
        }
        return object
    }

    private func finalizedReport(_ object: [String: Any], input: AdvisorAnalysisInput) throws -> AdvisorReport {
        let object = try contractCompleteCandidate(object, input: input)
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self, from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        return try AdvisorReport.finalize(guarded: guarded, audit: audit(input))
    }

    private func contractCompleteCandidate(
        _ source: [String: Any],
        input: AdvisorAnalysisInput
    ) throws -> [String: Any] {
        var object = try fallbackObject(for: input)
        object["schemaVersion"] = source["schemaVersion"]
        object["conclusion"] = source["conclusion"]
        object["confidence"] = source["confidence"]

        for field in [
            "support",
            "counterevidence",
            "advantages",
            "risks",
            "dataGaps",
            "triggers",
            "reviewConditions",
        ] {
            guard let replacements = source[field] as? [[String: Any]],
                  !replacements.isEmpty else {
                continue
            }
            let replacementTemplates = Set(
                replacements.compactMap { $0["templateID"] as? String }
            )
            let existing = object[field] as? [[String: Any]] ?? []
            object[field] = existing.filter {
                guard let template = $0["templateID"] as? String else {
                    return true
                }
                return !replacementTemplates.contains(template)
            } + replacements
        }
        for field in ["scenarios", "plans"] {
            if let replacements = source[field] as? [[String: Any]],
               !replacements.isEmpty {
                object[field] = replacements
            }
        }
        return object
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

    private func audit(_ input: AdvisorAnalysisInput) throws -> AdvisorAuditMetadata {
        try AdvisorAuditMetadata(
            providerID: "openai.responses", requestModelID: "gpt-5.6-sol",
            responseModelID: "gpt-5.6-sol", promptVersion: 1,
            generatedAt: Date(timeIntervalSince1970: 1_700_000_100), validationStatus: .validated,
            inputDigest: input.canonicalDigest
        )
    }

    private func restored(_ report: AdvisorReport, input: AdvisorAnalysisInput) throws -> AdvisorReport {
        try AdvisorReport.decode(from: JSONEncoder().encode(report), against: input, audit: audit(input))
    }

    private func renderedStatement(_ templateID: AdvisorStatementTemplateID,
                                   input: AdvisorAnalysisInput) throws -> AdvisorCitedStatement {
        let report = try finalizedReportForStatement(templateID, input: input)
        return try #require(allStatements(in: report).first { $0.templateID == templateID })
    }

    private func finalizedReportForStatement(_ templateID: AdvisorStatementTemplateID,
                                             input: AdvisorAnalysisInput) throws -> AdvisorReport {
        let section = legalSection(for: templateID)
        var object = baseCandidate(for: input)
        let component = statementObject(templateID, input: input)
        if section == "conclusion" { object["conclusion"] = component } else { object[section] = [component] }
        return try finalizedReport(object, input: input)
    }

    private func renderedReport(
        _ object: [String: Any],
        input: AdvisorAnalysisInput,
        rendererVersion: Int
    ) throws -> AdvisorRenderedReport {
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
        return try AdvisorTemplateRenderer.render(
            candidate: candidate,
            input: input,
            version: rendererVersion
        )
    }

    private func renderedReportForStatement(
        _ templateID: AdvisorStatementTemplateID,
        input: AdvisorAnalysisInput,
        rendererVersion: Int
    ) throws -> AdvisorRenderedReport {
        let section = legalSection(for: templateID)
        var object = baseCandidate(for: input)
        let component = statementObject(templateID, input: input)
        if section == "conclusion" { object["conclusion"] = component } else { object[section] = [component] }
        return try renderedReport(object, input: input, rendererVersion: rendererVersion)
    }

    private func renderedStatementWithEvidence(_ templateID: AdvisorStatementTemplateID,
                                   input: AdvisorAnalysisInput,
                                   metricIDs: [String] = [], allocationIDs: [String] = [],
                                   goalIDs: [String] = []) throws -> AdvisorCitedStatement {
        let section = legalSection(for: templateID); var object = baseCandidate(for: input)
        let component: [String: Any] = ["templateID": templateID.rawValue, "metricIDs": metricIDs,
                                        "allocationIDs": allocationIDs, "goalIDs": goalIDs]
        if section == "conclusion" { object["conclusion"] = component } else { object[section] = [component] }
        let report = try finalizedReport(object, input: input)
        return try #require(allStatements(in: report).first { $0.templateID == templateID })
    }

    private func allStatements(in report: AdvisorReport) -> [AdvisorCitedStatement] {
        [report.conclusion] + report.support + report.counterevidence + report.advantages
            + report.risks + report.dataGaps + report.triggers + report.reviewConditions
    }

    private func allStatements(in report: AdvisorRenderedReport) -> [AdvisorCitedStatement] {
        [report.conclusion] + report.support + report.counterevidence + report.advantages
            + report.risks + report.dataGaps + report.triggers + report.reviewConditions
    }

    private func jsonObject<T: Encodable>(_ value: T) throws -> [String: Any] {
        try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any]
        )
    }

    private func jsonArray<T: Encodable>(
        _ value: [T]
    ) throws -> [[String: Any]] {
        try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
                as? [[String: Any]]
        )
    }

    private func canonicalJSON<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try #require(String(data: encoder.encode(value), encoding: .utf8))
    }
}
