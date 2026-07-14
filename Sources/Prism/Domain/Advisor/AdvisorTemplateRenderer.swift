import CryptoKit
import Foundation

struct AdvisorRenderedComponentAuthorization: Sendable {
    fileprivate init() {}
}

public enum AdvisorTemplateRenderer {
    public static let currentVersion = 2
    public static let supportedVersions = [1, 2]

    public static let versionOneLiteralCatalog = RendererRegistry.versionOneOrderedLiterals
    public static let versionTwoLiteralCatalog = RendererRegistry.versionTwoOrderedLiterals

    static func versionOneLiteral(for id: AdvisorStatementTemplateID) -> String {
        RendererRegistry.literal(for: id)
    }

    static func versionOneLiteral(for id: AdvisorScenarioTemplateID) -> String {
        RendererRegistry.literal(for: id)
    }

    static func versionOneLiteral(for id: AdvisorPlanTemplateID) -> String {
        RendererRegistry.literal(for: id)
    }

    static func versionTwoLiteral(for id: AdvisorStatementTemplateID) -> String {
        RendererRegistry.literal(for: id)
    }

    static func versionTwoLiteral(for id: AdvisorScenarioTemplateID) -> String {
        RendererRegistry.literal(for: id)
    }

    static func versionTwoLiteral(for id: AdvisorPlanTemplateID) -> String {
        RendererRegistry.literal(for: id)
    }

    static func render(candidate: AdvisorReportCandidate, input: AdvisorAnalysisInput) throws -> AdvisorRenderedReport {
        try render(candidate: candidate, input: input, version: currentVersion)
    }

    static func render(candidate: AdvisorReportCandidate, input: AdvisorAnalysisInput,
                       version: Int,
                       labelSnapshot: AdvisorReportLabelSnapshot = .notRecorded) throws -> AdvisorRenderedReport {
        switch version {
        case 1:
            guard !candidate.usesAccountTemplates else {
                throw AdvisorReportError.invalidField("rendererVersion.accountTemplate")
            }
            return try RendererRegistry.render(
                candidate: candidate,
                input: input,
                rendererVersion: 1,
                labelSnapshot: .notRecorded
            )
        case 2:
            return try RendererRegistry.render(
                candidate: candidate,
                input: input,
                rendererVersion: 2,
                labelSnapshot: labelSnapshot
            )
        default:
            throw AdvisorReportError.invalidField("rendererVersion")
        }
    }

    private enum RendererRegistry {
        static func render(candidate: AdvisorReportCandidate,
                           input: AdvisorAnalysisInput,
                           rendererVersion: Int,
                           labelSnapshot: AdvisorReportLabelSnapshot) throws -> AdvisorRenderedReport {
            let authorization = AdvisorRenderedComponentAuthorization()
            func statement(_ value: AdvisorStatementCandidate,
                           section: AdvisorCandidateSection) throws -> AdvisorCitedStatement {
                try validate(value, input: input)
                return try AdvisorCitedStatement(
                    authorization: authorization,
                    id: componentID(
                        section: section.rawValue,
                        tuple: value.canonicalTuple,
                        rendererVersion: rendererVersion
                    ),
                    templateID: value.templateID, rendererVersion: rendererVersion,
                    text: renderText(literal: literal(for: value.templateID), metrics: value.metricIDs,
                                     allocations: value.allocationIDs, goals: value.goalIDs, input: input,
                                     labelSnapshot: labelSnapshot),
                    metricIDs: value.metricIDs, allocationIDs: value.allocationIDs, goalIDs: value.goalIDs
                )
            }
            func statements(_ values: [AdvisorStatementCandidate],
                            _ section: AdvisorCandidateSection) throws -> [AdvisorCitedStatement] {
                try values.map { try statement($0, section: section) }
            }
            let scenarios = try candidate.scenarios.map { value in
                guard value.scenarioKind == .configuredStress, !value.metricIDs.isEmpty,
                      value.metricIDs.allSatisfy({ $0.hasPrefix("stress.") }),
                      value.allocationIDs.isEmpty, value.goalIDs.isEmpty else {
                    throw AdvisorReportError.invalidField("scenario.configuredStress")
                }
                return try AdvisorScenarioInterpretation(
                    authorization: authorization,
                    id: componentID(
                        section: "scenarios",
                        tuple: value.canonicalTuple,
                        rendererVersion: rendererVersion
                    ),
                    templateID: value.templateID, rendererVersion: rendererVersion,
                    scenarioID: "stress:configured",
                    text: renderText(literal: literal(for: value.templateID), metrics: value.metricIDs,
                                     allocations: [], goals: [], input: input,
                                     labelSnapshot: labelSnapshot),
                    metricIDs: value.metricIDs, allocationIDs: [], goalIDs: []
                )
            }
            let plans = try candidate.plans.map { value in
                let category = value.proposalTaskID.split(separator: ":").last.map(String.init)
                guard value.metricIDs.isEmpty, value.goalIDs.isEmpty, value.allocationIDs.count == 1,
                      value.allocationIDs.first == category.map({ "allocation:\($0)" }) else {
                    throw AdvisorReportError.invalidCollection("plan.categoryEvidence")
                }
                return try AdvisorPlanInterpretation(
                    authorization: authorization,
                    id: componentID(
                        section: "plans",
                        tuple: value.canonicalTuple,
                        rendererVersion: rendererVersion
                    ),
                    templateID: value.templateID, rendererVersion: rendererVersion,
                    text: renderText(literal: literal(for: value.templateID), metrics: [],
                                     allocations: value.allocationIDs, goals: [], input: input,
                                     labelSnapshot: labelSnapshot),
                    proposalTaskID: value.proposalTaskID, metricIDs: [],
                    allocationIDs: value.allocationIDs, goalIDs: []
                )
            }
            let result = AdvisorRenderedReport(
                conclusion: try statement(candidate.conclusion, section: .conclusion),
                support: try statements(candidate.support, .support),
                counterevidence: try statements(candidate.counterevidence, .counterevidence),
                advantages: try statements(candidate.advantages, .advantages),
                risks: try statements(candidate.risks, .risks),
                dataGaps: try statements(candidate.dataGaps, .dataGaps),
                scenarios: scenarios, plans: plans,
                triggers: try statements(candidate.triggers, .triggers),
                reviewConditions: try statements(candidate.reviewConditions, .reviewConditions)
            )
            let ids = [result.conclusion.id] + result.allComponentIDs
            guard Set(ids).count == ids.count else {
                throw AdvisorReportError.derivedFieldMismatch("component.idCollision")
            }
            return result
        }

        private static func validate(_ value: AdvisorStatementCandidate,
                                     input: AdvisorAnalysisInput) throws {
            let metrics = Dictionary(uniqueKeysWithValues: input.metrics.map { ($0.id, $0) })
            let allocations = Dictionary(uniqueKeysWithValues: input.allocations.map { ($0.id, $0) })
            let goals = Dictionary(uniqueKeysWithValues: input.goals.map { ($0.id, $0) })
            func onlyMetrics(_ allowed: (String) -> Bool) -> [AdvisorMetric]? {
                guard !value.metricIDs.isEmpty, value.allocationIDs.isEmpty, value.goalIDs.isEmpty,
                      value.metricIDs.allSatisfy(allowed) else { return nil }
                return value.metricIDs.compactMap { metrics[$0] }
            }
            func decimal(_ metric: AdvisorMetric) -> Decimal? {
                Decimal(string: metric.value, locale: Locale(identifier: "en_US_POSIX"))
            }
            let valid: Bool
            switch value.templateID {
            case .cashFlowSupport, .cashFlowCounterevidence:
                let facts = onlyMetrics { $0 == "cashFlow.netCashFlow" }
                let positive = value.templateID == .cashFlowSupport
                valid = facts?.allSatisfy { decimal($0).map { positive ? $0 >= 0 : $0 < 0 } ?? false } == true
            case .debtSupport, .debtCounterevidence:
                let facts = onlyMetrics { $0 == "health.debtRatio" || $0 == "health.debtServicePressure" }
                let positive = value.templateID == .debtSupport
                valid = facts?.allSatisfy { fact in
                    guard let number = decimal(fact) else { return false }
                    let ceiling: Decimal = fact.id == "health.debtRatio" ? 0.5 : 0.4
                    return positive ? number <= ceiling : number > ceiling
                } == true
            case .dataQualitySupport, .dataQualityCounterevidence, .dataGap, .overallDataLimitation:
                let facts = onlyMetrics { $0.hasPrefix("quality.") }
                let requireGap = value.templateID != .dataQualitySupport
                valid = facts.map { values in
                    let cited = values.compactMap(decimal)
                    let allQualityFacts = metrics.values.filter { $0.id.hasPrefix("quality.") }
                    let allQuality = allQualityFacts.compactMap(decimal)
                    guard cited.count == values.count, allQuality.count == allQualityFacts.count else { return false }
                    return requireGap
                        ? allQuality.contains(where: { $0 > 0 }) && cited.contains(where: { $0 > 0 })
                        : allQuality.allSatisfy { $0 == 0 } && cited.allSatisfy { $0 == 0 }
                } ?? false
            case .accountFact:
                valid = onlyMetrics(AdvisorAnalysisInputDisclosure.isAccountMetricID) != nil
                    && value.metricIDs.allSatisfy {
                        !AdvisorAnalysisInputDisclosure.isAccountGapMetricID($0)
                    }
            case .accountDataGap:
                let facts = onlyMetrics(AdvisorAnalysisInputDisclosure.isAccountGapMetricID)
                valid = facts?.contains { decimal($0).map { $0 > 0 } ?? false } == true
            case .goalSupport, .goalCounterevidence:
                guard value.metricIDs.isEmpty, value.allocationIDs.isEmpty, !value.goalIDs.isEmpty else {
                    throw AdvisorReportError.invalidCollection("template.goalEvidence")
                }
                let selected = value.goalIDs.compactMap { goals[$0] }
                let support = Set(["alreadyFunded", "onTrack", "withinAcceptableDelay"])
                let counter = Set(["offTrack", "stalled", "overdue"])
                valid = selected.count == value.goalIDs.count && selected.allSatisfy { goal in
                    value.templateID == .goalSupport ? support.contains(goal.planStatus)
                        : counter.contains(goal.planStatus) && goal.fundingGap.flatMap(decimalString).map { $0 > 0 } == true
                }
            case .liquiditySupport, .liquidityCounterevidence,
                 .diversificationSupport, .diversificationCounterevidence:
                guard value.metricIDs.isEmpty, value.goalIDs.isEmpty, !value.allocationIDs.isEmpty else {
                    throw AdvisorReportError.invalidCollection("template.allocationEvidence")
                }
                let selected = value.allocationIDs.compactMap { allocations[$0] }
                let isLiquidity = value.templateID == .liquiditySupport || value.templateID == .liquidityCounterevidence
                let positive = value.templateID == .liquiditySupport || value.templateID == .diversificationSupport
                valid = selected.count == value.allocationIDs.count && selected.allSatisfy { fact in
                    if isLiquidity {
                        return fact.category == .cash
                            && (positive ? fact.status != "belowMinimum" : fact.status == "belowMinimum")
                    }
                    let comparisons = [fact.minimumWeight, fact.targetWeight, fact.maximumWeight]
                        .compactMap { $0.flatMap(decimalString) }
                    let bounded = comparisons.count == 3 && comparisons.contains(where: { $0 > 0 })
                        && decimalString(fact.currentWeight).map { $0 > 0 } == true
                    return bounded && (positive ? fact.status == "withinRange" : fact.status != "withinRange")
                }
            case .overallAttention, .portfolioRisk:
                let facts = onlyMetrics { $0 == "balance.netWorth" }
                valid = facts?.allSatisfy { decimal($0).map { $0 < 0 } ?? false } == true
            case .overallBalance, .overallResilience, .portfolioAdvantage:
                let facts = onlyMetrics { $0 == "balance.netWorth" }
                valid = facts?.allSatisfy { decimal($0).map { $0 >= 0 } ?? false } == true
            case .reviewTrigger, .reviewCondition:
                valid = !value.metricIDs.isEmpty || !value.allocationIDs.isEmpty || !value.goalIDs.isEmpty
            }
            guard valid else { throw AdvisorReportError.invalidCollection("template.semanticEvidence") }
        }

        private static func renderText(literal: String, metrics: [String], allocations: [String],
                                       goals: [String], input: AdvisorAnalysisInput,
                                       labelSnapshot: AdvisorReportLabelSnapshot) throws -> String {
            let metricMap = Dictionary(uniqueKeysWithValues: input.metrics.map { ($0.id, $0) })
            let allocationMap = Dictionary(uniqueKeysWithValues: input.allocations.map { ($0.id, $0) })
            let goalMap = Dictionary(uniqueKeysWithValues: input.goals.map { ($0.id, $0) })
            let facts = try metrics.map { id -> String in
                guard let fact = metricMap[id] else { throw AdvisorReportError.unknownReference("metricIDs") }
                return try metricText(
                    fact,
                    currency: input.reportingCurrency,
                    label: labelSnapshot.entry(for: id)
                )
            } + allocations.map { id -> String in
                guard let fact = allocationMap[id] else { throw AdvisorReportError.unknownReference("allocationIDs") }
                return try allocationText(fact)
            } + goals.map { id -> String in
                guard let fact = goalMap[id] else { throw AdvisorReportError.unknownReference("goalIDs") }
                return try goalText(fact, currency: input.reportingCurrency)
            }
            return try AdvisorReportValidation.displayText(
                "\(literal) 依据：\(facts.joined(separator: "；"))。", field: "rendered.text"
            )
        }

        private static func metricText(
            _ fact: AdvisorMetric,
            currency: Currency,
            label localLabel: AdvisorReportLabelSnapshotEntry?
        ) throws -> String {
            let label: String
            if let localLabel {
                label = try localLabelText(localLabel)
            } else {
                label = switch fact.id {
            case "balance.netWorth": "净资产"
            case "cashFlow.netCashFlow": "月度净现金流"
            case "health.debtRatio": "负债率"
            case "health.debtServicePressure": "偿债压力"
            case _ where fact.id.hasPrefix("quality."): "数据问题数量"
            case _ where fact.id.hasPrefix("account.maximum.evidence:"): "最大单一账户占比（匿名证据）"
            case _ where fact.id.hasPrefix("institution.maximum.evidence:"): "最大单一机构占比（匿名证据）"
            case _ where fact.id.hasPrefix("account.") || fact.id.hasPrefix("institution."):
                "匿名账户事实"
            case _ where fact.id.hasPrefix("stress."): "压力情景指标"
            default: "财务指标"
            }
            }
            let value: String
            switch fact.unit {
            case .money: value = try currencyAmount(fact.value, currency: currency)
            case .ratio: value = "\(try percent(fact.value))%"
            case .months: value = "\(try fixed(fact.value, digits: 1)) 个月"
            case .count: value = "\(try fixed(fact.value, digits: 0)) 项"
            case .days: value = "\(try fixed(fact.value, digits: 0)) 天"
            case .text: value = fact.value == "true" ? "是" : fact.value == "false" ? "否" : fact.value
            }
            return "\(label)：\(value)"
        }

        private static func localLabelText(
            _ label: AdvisorReportLabelSnapshotEntry
        ) throws -> String {
            switch label.kind {
            case .account:
                guard let accountName = label.accountName else {
                    throw AdvisorReportError.invalidField("labelSnapshot.accountName")
                }
                if let institutionName = label.institutionName {
                    return "账户「\(accountName)」（机构「\(institutionName)」）的最大单一账户占比（按已覆盖资产）"
                }
                return "账户「\(accountName)」的最大单一账户占比（按已覆盖资产）"
            case .institution:
                guard let institutionName = label.institutionName else {
                    throw AdvisorReportError.invalidField("labelSnapshot.institutionName")
                }
                return "机构「\(institutionName)」的最大单一机构占比（按已覆盖资产）"
            }
        }

        private static func allocationText(_ fact: AdvisorAllocationFact) throws -> String {
            var parts = ["\(categoryName(fact.category))当前占比：\(try percent(fact.currentWeight))%"]
            if let minimum = fact.minimumWeight { parts.append("下限：\(try percent(minimum))%") }
            if let target = fact.targetWeight { parts.append("目标占比：\(try percent(target))%") }
            if let maximum = fact.maximumWeight { parts.append("上限：\(try percent(maximum))%") }
            return parts.joined(separator: "，")
        }

        private static func goalText(_ fact: AdvisorGoalFact, currency: Currency) throws -> String {
            var parts = ["\(goalName(fact.kind))目标状态：\(goalStatus(fact.planStatus))"]
            if let gap = fact.fundingGap { parts.append("资金缺口：\(try currencyAmount(gap, currency: currency))") }
            if let contribution = fact.suggestedMonthlyContribution {
                parts.append("建议月度准备额：\(try currencyAmount(contribution, currency: currency))")
            }
            return parts.joined(separator: "，")
        }

        private static func percent(_ value: String) throws -> String {
            guard let decimal = decimalString(value) else { throw AdvisorReportError.invalidField("rendered.number") }
            return format(decimal * 100, digits: 2)
        }
        private static func fixed(_ value: String, digits: Int) throws -> String {
            guard let decimal = decimalString(value) else { throw AdvisorReportError.invalidField("rendered.number") }
            return format(decimal, digits: digits, keepZeros: true)
        }
        private static func currencyAmount(_ value: String, currency: Currency) throws -> String {
            guard let decimal = decimalString(value) else { throw AdvisorReportError.invalidField("rendered.number") }
            let sign = decimal < 0 ? "-" : ""
            return "\(sign)\(currency.symbol)\(format(decimal < 0 ? -decimal : decimal, digits: currency.fractionDigits, keepZeros: true))"
        }
        private static func decimalString(_ value: String) -> Decimal? {
            Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
        }
        private static func format(_ value: Decimal, digits: Int, keepZeros: Bool = false) -> String {
            var source = value; var rounded = Decimal()
            NSDecimalRound(&rounded, &source, digits, .bankers)
            var text = NSDecimalNumber(decimal: rounded).stringValue
            guard keepZeros, digits > 0 else { return text }
            if !text.contains(".") { text += "." }
            let present = text.split(separator: ".", omittingEmptySubsequences: false).last?.count ?? 0
            if present < digits { text += String(repeating: "0", count: digits - present) }
            return text
        }
        private static func categoryName(_ value: AssetCategory) -> String {
            switch value {
            case .cash: "现金"; case .deposit: "存款"; case .stock: "股票"; case .fund: "基金"
            case .bond: "债券"; case .wealthManagement: "理财"; case .realEstate: "房地产"
            case .insuranceCashValue: "保险现金价值"; case .pension: "养老金"; case .other: "其他资产"
            }
        }
        private static func goalName(_ value: GoalKind) -> String {
            switch value {
            case .emergencyFund: "应急储备"; case .housing: "住房"; case .education: "教育"
            case .retirement: "退休"; case .majorPurchase: "重大购买"; case .custom: "自定义"
            }
        }
        private static func goalStatus(_ value: String) -> String {
            switch value {
            case "alreadyFunded": "已备足"; case "onTrack": "按计划"; case "withinAcceptableDelay": "可接受延迟"
            case "offTrack": "偏离计划"; case "stalled": "停滞"; case "overdue": "已逾期"
            case "missingFundingPlan": "缺少资金计划"; default: "暂不可评估"
            }
        }
        private static func componentID(
            section: String,
            tuple: String,
            rendererVersion: Int
        ) -> String {
            let digest = SHA256.hash(data: Data(
                "advisor-renderer-v\(rendererVersion)|\(section)|\(tuple)".utf8
            ))
                .map { String(format: "%02x", $0) }.joined()
            return "advisor-item:\(digest)"
        }

        static let versionOneOrderedLiterals =
            AdvisorStatementTemplateID.allCases.filter {
                $0 != .accountFact && $0 != .accountDataGap
            }.map(literal)
            + AdvisorScenarioTemplateID.allCases.map(literal)
            + AdvisorPlanTemplateID.allCases.map(literal)

        static let versionTwoOrderedLiterals =
            AdvisorStatementTemplateID.allCases.map(literal)
            + AdvisorScenarioTemplateID.allCases.map(literal)
            + AdvisorPlanTemplateID.allCases.map(literal)

        static func literal(for id: AdvisorStatementTemplateID) -> String {
            switch id {
            case .overallBalance: "整体财务结构处于可评估状态。"
            case .overallResilience: "现有结构显示一定的财务韧性。"
            case .overallAttention: "现有结构存在需要优先复核的事项。"
            case .overallDataLimitation: "当前数据完整度限制了结论强度。"
            case .liquiditySupport: "流动性证据为短期支出提供支持。"
            case .cashFlowSupport: "现金流证据对计划持续性形成支持。"
            case .debtSupport: "负债指标处于可持续复核范围。"
            case .diversificationSupport: "类别分布对分散风险形成支持。"
            case .goalSupport: "目标进度与当前资金安排保持一致。"
            case .dataQualitySupport: "数据质量足以支持本项判断。"
            case .accountFact: "匿名账户聚合证据提供了可复核的结构事实。"
            case .liquidityCounterevidence: "流动性证据削弱了整体判断。"
            case .cashFlowCounterevidence: "现金流证据构成反向约束。"
            case .debtCounterevidence: "负债指标构成反向约束。"
            case .diversificationCounterevidence: "类别集中度构成反向约束。"
            case .goalCounterevidence: "目标资金缺口构成反向约束。"
            case .dataQualityCounterevidence: "数据缺口降低了判断可靠度。"
            case .portfolioAdvantage: "该证据体现当前财务结构的一项优势。"
            case .portfolioRisk: "该证据体现当前财务结构的一项风险。"
            case .dataGap: "该证据提示需要补充或更新数据。"
            case .accountDataGap: "账户洞察存在估值或汇率覆盖缺口。"
            case .reviewTrigger: "当该证据发生变化时应重新分析。"
            case .reviewCondition: "应按该证据设定后续复核条件。"
            }
        }

        static func literal(for id: AdvisorScenarioTemplateID) -> String {
            switch id {
            case .configuredStressInterpretation: "配置压力情景显示组合在既定冲击下的承受情况。"
            }
        }

        static func literal(for id: AdvisorPlanTemplateID) -> String {
            switch id {
            case .categoryPlanExplanation: "此类别计划用于复核已生成的确定性调整提案，执行前仍需确认。"
            }
        }
    }
}

struct AdvisorRenderedReport: Equatable, Sendable {
    let conclusion: AdvisorCitedStatement
    let support, counterevidence, advantages, risks, dataGaps: [AdvisorCitedStatement]
    let scenarios: [AdvisorScenarioInterpretation]
    let plans: [AdvisorPlanInterpretation]
    let triggers, reviewConditions: [AdvisorCitedStatement]
    var allComponentIDs: [String] { support.map(\.id) + counterevidence.map(\.id) + advantages.map(\.id) + risks.map(\.id) + dataGaps.map(\.id) + scenarios.map(\.id) + plans.map(\.id) + triggers.map(\.id) + reviewConditions.map(\.id) }
}

private extension AdvisorReportCandidate {
    var usesAccountTemplates: Bool {
        support.contains { $0.templateID == .accountFact }
            || dataGaps.contains { $0.templateID == .accountDataGap }
    }
}
