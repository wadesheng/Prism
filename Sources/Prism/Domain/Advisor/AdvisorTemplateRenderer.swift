import CryptoKit
import Foundation

struct AdvisorRenderedComponentAuthorization: Sendable {
    fileprivate init() {}
    static let archivedRestore = AdvisorRenderedComponentAuthorization()
}

public enum AdvisorTemplateRenderer {
    public static let currentVersion = 6
    public static let supportedVersions = [1, 2, 3, 4, 5, 6]

    public static let versionOneLiteralCatalog = RendererRegistry.versionOneOrderedLiterals
    public static let versionTwoLiteralCatalog = RendererRegistry.versionTwoOrderedLiterals
    public static let versionThreeLiteralCatalog = RendererRegistry.versionThreeOrderedLiterals
    public static let versionFourLiteralCatalog = RendererRegistry.versionThreeOrderedLiterals
    public static let versionFiveLiteralCatalog = RendererRegistry.versionFiveOrderedLiterals
    public static let versionSixLiteralCatalog = RendererRegistry.versionSixOrderedLiterals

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

    static func versionThreeLiteral(for id: AdvisorStatementTemplateID) -> String {
        RendererRegistry.literal(for: id)
    }

    static func versionFiveLiteral(for id: AdvisorStatementTemplateID) -> String {
        RendererRegistry.currentLiteral(for: id)
    }

    static func versionFiveLiteral(for id: AdvisorScenarioTemplateID) -> String {
        RendererRegistry.currentLiteral(for: id)
    }

    static func versionFiveLiteral(for id: AdvisorPlanTemplateID) -> String {
        RendererRegistry.currentLiteral(for: id)
    }

    static func render(candidate: AdvisorReportCandidate, input: AdvisorAnalysisInput) throws -> AdvisorRenderedReport {
        try render(candidate: candidate, input: input, version: currentVersion)
    }

    static func render(candidate: AdvisorReportCandidate, input: AdvisorAnalysisInput,
                       version: Int,
                       labelSnapshot: AdvisorReportLabelSnapshot = .notRecorded) throws -> AdvisorRenderedReport {
        if version < 6, candidate.risks.contains(where: {
            $0.templateID == .configuredStressRisk
        }) {
            throw AdvisorReportError.invalidField(
                "rendererVersion.configuredStressRisk"
            )
        }
        switch version {
        case 1:
            guard !candidate.usesAccountTemplates, !candidate.usesNewsTemplates else {
                throw AdvisorReportError.invalidField("rendererVersion.accountTemplate")
            }
            return try RendererRegistry.render(
                candidate: candidate,
                input: input,
                rendererVersion: 1,
                labelSnapshot: .notRecorded
            )
        case 2:
            guard !candidate.usesNewsTemplates else {
                throw AdvisorReportError.invalidField("rendererVersion.newsTemplate")
            }
            return try RendererRegistry.render(
                candidate: candidate,
                input: input,
                rendererVersion: 2,
                labelSnapshot: labelSnapshot
            )
        case 3, 4, 5:
            return try RendererRegistry.render(
                candidate: candidate,
                input: input,
                rendererVersion: version,
                labelSnapshot: labelSnapshot
            )
        case 6:
            return try RendererRegistry.render(
                candidate: candidate,
                input: input,
                rendererVersion: version,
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
                    text: renderText(templateID: value.templateID,
                                     literal: literal(
                                        for: value.templateID,
                                        rendererVersion: rendererVersion
                                     ), metrics: value.metricIDs,
                                     allocations: value.allocationIDs, goals: value.goalIDs,
                                     news: value.officialNewsItemIDs, input: input,
                                     labelSnapshot: labelSnapshot,
                                     rendererVersion: rendererVersion),
                    metricIDs: value.metricIDs, allocationIDs: value.allocationIDs,
                    goalIDs: value.goalIDs, officialNewsItemIDs: value.officialNewsItemIDs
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
                    text: renderText(literal: literal(
                                        for: value.templateID,
                                        rendererVersion: rendererVersion
                                     ), metrics: value.metricIDs,
                                     allocations: [], goals: [], news: [], input: input,
                                     labelSnapshot: labelSnapshot,
                                     rendererVersion: rendererVersion),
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
                    text: renderText(literal: literal(
                                        for: value.templateID,
                                        rendererVersion: rendererVersion
                                     ), metrics: [],
                                     allocations: value.allocationIDs, goals: [], news: [], input: input,
                                     labelSnapshot: labelSnapshot,
                                     rendererVersion: rendererVersion),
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
                        : counter.contains(goal.planStatus)
                            && goal.fundingGap.flatMap(decimalString).map {
                                $0 > 0
                            } == true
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
            case .configuredStressRisk:
                valid = onlyMetrics { $0.hasPrefix("stress.") } != nil
            case .overallBalance, .overallResilience, .portfolioAdvantage:
                let facts = onlyMetrics { $0 == "balance.netWorth" }
                valid = facts?.allSatisfy { decimal($0).map { $0 >= 0 } ?? false } == true
            case .reviewTrigger, .reviewCondition:
                valid = !value.metricIDs.isEmpty || !value.allocationIDs.isEmpty || !value.goalIDs.isEmpty
            case .newsSourceFact:
                valid = value.metricIDs.isEmpty && value.allocationIDs.isEmpty
                    && value.goalIDs.isEmpty && value.officialNewsItemIDs.count == 1
            case .newsAssetRelationship:
                let facts = Dictionary(uniqueKeysWithValues: input.officialNewsFacts.map {
                    ($0.newsItemID, $0)
                })
                valid = value.metricIDs.isEmpty && value.allocationIDs.isEmpty
                    && value.goalIDs.isEmpty && value.officialNewsItemIDs.count == 1
                    && value.officialNewsItemIDs.allSatisfy {
                        facts[$0]?.relationships.isEmpty == false
                    }
            case .newsScenarioInference:
                valid = value.officialNewsItemIDs.count == 1
                    && (!value.metricIDs.isEmpty || !value.allocationIDs.isEmpty
                        || !value.goalIDs.isEmpty)
            }
            guard valid else { throw AdvisorReportError.invalidCollection("template.semanticEvidence") }
        }

        private static func renderText(templateID: AdvisorStatementTemplateID? = nil,
                                       literal: String, metrics: [String], allocations: [String],
                                       goals: [String], news: [String], input: AdvisorAnalysisInput,
                                       labelSnapshot: AdvisorReportLabelSnapshot,
                                       rendererVersion: Int) throws -> String {
            let metricMap = Dictionary(uniqueKeysWithValues: input.metrics.map { ($0.id, $0) })
            let allocationMap = Dictionary(uniqueKeysWithValues: input.allocations.map { ($0.id, $0) })
            let goalMap = Dictionary(uniqueKeysWithValues: input.goals.map { ($0.id, $0) })
            let newsMap = Dictionary(uniqueKeysWithValues: input.officialNewsFacts.map {
                ($0.newsItemID, $0)
            })
            if templateID == .newsScenarioInference {
                let newsFacts = try news.map { id -> String in
                    guard let fact = newsMap[id] else {
                        throw AdvisorReportError.unknownReference("officialNewsItemIDs")
                    }
                    return newsText(fact, templateID: templateID)
                }
                let financialSummary = "财务证据包含指标 \(metrics.count) 项、配置 \(allocations.count) 项、目标 \(goals.count) 项"
                return try AdvisorReportValidation.displayText(
                    "\(literal) 依据：\((newsFacts + [financialSummary]).joined(separator: "；"))。",
                    field: "rendered.text"
                )
            }
            let facts = try metrics.map { id -> String in
                guard let fact = metricMap[id] else { throw AdvisorReportError.unknownReference("metricIDs") }
                return try metricText(
                    fact,
                    currency: input.reportingCurrency,
                    label: labelSnapshot.entry(for: id),
                    rendererVersion: rendererVersion
                )
            } + allocations.map { id -> String in
                guard let fact = allocationMap[id] else { throw AdvisorReportError.unknownReference("allocationIDs") }
                return try allocationText(fact)
            } + goals.map { id -> String in
                guard let fact = goalMap[id] else { throw AdvisorReportError.unknownReference("goalIDs") }
                return try goalText(fact, currency: input.reportingCurrency)
            } + news.map { id -> String in
                guard let fact = newsMap[id] else {
                    throw AdvisorReportError.unknownReference("officialNewsItemIDs")
                }
                return newsText(fact, templateID: templateID)
            }
            return try AdvisorReportValidation.displayText(
                "\(literal) 依据：\(facts.joined(separator: "；"))。", field: "rendered.text"
            )
        }

        private static func newsText(
            _ fact: AdvisorOfficialNewsFact,
            templateID: AdvisorStatementTemplateID?
        ) -> String {
            let title = newsDisplayText(fact.title)
            let sourceFact = fact.excerpt.map {
                "来源事实「\(title)」：\(newsDisplayText($0))"
            } ?? "来源事实「\(title)」"
            let relationshipGroups = Dictionary(grouping: fact.relationships, by: \.kind)
            let relationship = NewsRelationshipKind.allCases.compactMap { kind in
                relationshipGroups[kind].map { "\(relationshipName(kind)) \($0.count) 项" }
            }.joined(separator: "、")
            switch templateID {
            case .newsSourceFact:
                return sourceFact
            case .newsAssetRelationship:
                return "资讯「\(title)」的资产关系：\(relationship)"
            case .newsScenarioInference:
                return "来源事实「\(title)」；相关资产关系：\(relationship)"
            default:
                return sourceFact
            }
        }

        private static func newsDisplayText(_ value: String) -> String {
            value.unicodeScalars.map { scalar -> String in
                CharacterSet.whitespacesAndNewlines.contains(scalar)
                    || CharacterSet.controlCharacters.contains(scalar) ? " " : String(scalar)
            }.joined().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }

        private static func relationshipName(_ value: NewsRelationshipKind) -> String {
            switch value {
            case .directHolding: "直接持仓"
            case .assetCategory: "资产类别"
            case .currency: "币种"
            case .macroTopic: "宏观主题"
            }
        }

        private static func strengthName(_ value: NewsRelationshipStrength) -> String {
            switch value {
            case .contextual: "背景关联"
            case .moderate: "中等关联"
            case .strong: "强关联"
            }
        }

        private static func metricText(
            _ fact: AdvisorMetric,
            currency: Currency,
            label localLabel: AdvisorReportLabelSnapshotEntry?,
            rendererVersion: Int
        ) throws -> String {
            let label: String
            if let localLabel {
                label = try localLabelText(localLabel)
            } else if rendererVersion < 4 {
                label = legacyMetricLabel(fact.id)
            } else {
                label = metricLabel(fact.id)
            }
            let value: String
            switch fact.unit {
            case .money: value = try currencyAmount(fact.value, currency: currency)
            case .ratio: value = "\(try percent(fact.value))%"
            case .months: value = "\(try fixed(fact.value, digits: 1)) 个月"
            case .count: value = "\(try fixed(fact.value, digits: 0)) 项"
            case .days: value = "\(try fixed(fact.value, digits: 0)) 天"
            case .text:
                value = rendererVersion < 4
                    ? legacyTextMetricValue(fact.value)
                    : textMetricValue(fact.value)
            }
            return "\(label)：\(value)"
        }

        private static func legacyMetricLabel(_ id: String) -> String {
            switch id {
            case "balance.netWorth": "净资产"
            case "cashFlow.netCashFlow": "月度净现金流"
            case "health.debtRatio": "负债率"
            case "health.debtServicePressure": "偿债压力"
            case _ where id.hasPrefix("quality."): "数据问题数量"
            case _ where id.hasPrefix("account.maximum.evidence:"):
                "最大单一账户占比（匿名证据）"
            case _ where id.hasPrefix("institution.maximum.evidence:"):
                "最大单一机构占比（匿名证据）"
            case _ where id.hasPrefix("account.") || id.hasPrefix("institution."):
                "匿名账户事实"
            case _ where id.hasPrefix("stress."): "压力情景指标"
            default: "财务指标"
            }
        }

        private static func legacyTextMetricValue(_ value: String) -> String {
            value == "true" ? "是" : value == "false" ? "否" : value
        }

        private static func metricLabel(_ id: String) -> String {
            let labels = [
                "balance.totalAssets": "总资产",
                "balance.totalLiabilities": "总负债",
                "balance.netWorth": "净资产",
                "cashFlow.stableMonthlyIncome": "稳定月收入",
                "cashFlow.variableMonthlyIncome": "浮动月收入",
                "cashFlow.totalIncome": "月总收入",
                "cashFlow.necessaryExpenses": "月必要支出",
                "cashFlow.discretionaryExpenses": "月可选支出",
                "cashFlow.monthlyDebtPayments": "月偿债支出",
                "cashFlow.totalExpenses": "月总支出",
                "cashFlow.netCashFlow": "月度净现金流",
                "health.emergencyFundMonths": "应急资金可覆盖月数",
                "health.debtRatio": "负债率",
                "health.debtServicePressure": "偿债压力",
                "health.savingsRate": "储蓄率",
                "return.timeWeighted": "时间加权收益率",
                "return.moneyWeighted": "资金加权收益率",
                "risk.volatility.annualized": "年化波动率",
                "risk.volatility.sampleCount": "波动率样本数",
                "risk.volatility.frequency": "波动率采样频率",
                "risk.volatility.scope": "波动率覆盖范围",
                "risk.volatility.windowStart": "波动率观察起始日",
                "risk.volatility.windowEnd": "波动率观察结束日",
                "risk.drawdown.maximum": "最大回撤",
                "risk.drawdown.observationCount": "回撤观察数",
                "risk.drawdown.scope": "回撤覆盖范围",
                "risk.drawdown.windowStart": "回撤观察起始日",
                "risk.drawdown.windowEnd": "回撤观察结束日",
                "risk.contribution.portfolioVolatility": "组合年化波动率",
                "risk.contribution.sampleCount": "风险贡献样本数",
                "concentration.largestShare": "最大单项资产占比",
                "concentration.hhi": "资产集中度指数",
                "concentration.positiveExposureCount": "有效资产敞口数",
                "quality.severity.info.count": "一般数据提示",
                "quality.severity.warning.count": "数据警告",
                "quality.severity.critical.count": "严重数据问题",
                "quality.kind.missingCost.count": "缺少成本数据",
                "quality.kind.missingValuation.count": "缺少估值数据",
                "quality.kind.staleValuation.count": "估值过期数据",
                "quality.kind.missingExchangeRate.count": "缺少汇率数据",
                "quality.kind.orphanValuation.count": "无对应资产的估值数据",
                "account.active.count": "活跃账户数",
                "institution.active.count": "活跃机构数",
                "account.empty.count": "空账户数",
                "account.unassignedAsset.share": "未归属资产占比",
                "account.cashAboveTarget.count": "现金超过目标的账户数",
                "account.cashAboveTarget.amount": "超过目标的现金总额",
                "account.possibleDuplicatePair.count": "疑似重复账户组合数",
                "account.coverage.valuation.share": "账户估值覆盖率",
                "account.coverage.exchangeRate.share": "账户汇率覆盖率",
                "account.gap.missingValuation.count": "缺少估值的账户数据",
                "account.gap.missingExchangeRate.count": "缺少汇率的账户数据",
                "account.gap.cashAboveTargetEvaluation.count": "无法评估现金目标的账户数",
                "account.gap.cashAboveTargetExchangeRate.count": "现金目标缺少汇率的账户数",
            ]
            if let label = labels[id] { return label }
            if id.hasPrefix("account.maximum.evidence:") {
                return "最大单一账户占比（匿名证据）"
            }
            if id.hasPrefix("institution.maximum.evidence:") {
                return "最大单一机构占比（匿名证据）"
            }
            if let rawType = valueBetween(
                prefix: "account.type.",
                suffix: ".share",
                in: id
            ),
               let type = AccountType(rawValue: rawType) {
                return "\(accountTypeName(type))账户资产占比"
            }
            if let rawPurpose = valueBetween(
                prefix: "account.purpose.",
                suffix: ".share",
                in: id
            ),
               let purpose = AccountPurpose(rawValue: rawPurpose) {
                return "\(accountPurposeName(purpose))用途账户资产占比"
            }
            if let stress = stressMetricLabel(id) { return stress }
            return "其他已验证财务指标"
        }

        private static func valueBetween(
            prefix: String,
            suffix: String,
            in value: String
        ) -> String? {
            guard value.hasPrefix(prefix), value.hasSuffix(suffix) else { return nil }
            return String(value.dropFirst(prefix.count).dropLast(suffix.count))
        }

        private static func stressMetricLabel(_ id: String) -> String? {
            let prefix: String
            let suffix: String
            if id.hasPrefix("stress.baseline.") {
                prefix = "压力前"
                suffix = String(id.dropFirst("stress.baseline.".count))
            } else if id.hasPrefix("stress.stressed.") {
                prefix = "压力后"
                suffix = String(id.dropFirst("stress.stressed.".count))
            } else if id.hasPrefix("stress.impact.") {
                prefix = "压力影响"
                suffix = String(id.dropFirst("stress.impact.".count))
            } else {
                return nil
            }
            let names = [
                "totalAssets": "总资产", "totalLiabilities": "总负债",
                "netWorth": "净资产", "liquidAssets": "流动资产",
                "monthlyIncome": "月收入", "necessaryExpenses": "月必要支出",
                "lifestyleExpenses": "月生活方式支出",
                "monthlyDebtPayments": "月偿债支出", "debtServicePressure": "偿债压力",
                "netWorthChange": "净资产变化", "liquidityChange": "流动性变化",
                "immediateLiquidityShortfall": "即时流动性缺口",
                "nominalGoalGap": "名义目标缺口",
                "maximumSustainableDuration": "最长可持续时间",
                "lifestyleRunway": "生活方式资金可持续时间",
                "survivesScenarioDuration": "是否可覆盖整个压力期",
            ]
            return names[suffix].map { "\(prefix)\($0)" }
        }

        private static func textMetricValue(_ value: String) -> String {
            switch value {
            case "true": "是"
            case "false": "否"
            case "notDepleting": "按当前假设不会耗尽"
            case "tradingDaily": "每个交易日"
            case "weekly": "每周"
            case "monthly": "每月"
            case "marketPricedAssets": "有市场价格的资产"
            case "wholePortfolioSynchronizedValuations": "全组合的同步估值"
            default: value
            }
        }

        private static func accountTypeName(_ value: AccountType) -> String {
            switch value {
            case .bank: "银行"
            case .securities: "证券"
            case .cash: "现金"
            case .electronicWallet: "电子钱包"
            case .retirement: "退休金"
            case .other: "其他"
            }
        }

        private static func accountPurposeName(_ value: AccountPurpose) -> String {
            switch value {
            case .dailySpending: "日常收支"
            case .emergencyReserve: "应急储备"
            case .savingsGoal: "储蓄目标"
            case .investment: "投资"
            case .retirement: "退休养老"
            case .other: "其他"
            }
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
            guard let decimal = decimalString(value) else {
                throw AdvisorReportError.invalidField("rendered.number")
            }
            let sign = decimal < 0 ? "-" : ""
            let amount = format(
                decimal < 0 ? -decimal : decimal,
                digits: currency.fractionDigits,
                keepZeros: true
            )
            return "\(sign)\(currency.symbol)\(amount)"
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
                    && $0 != .configuredStressRisk
                    && ![.newsSourceFact, .newsAssetRelationship, .newsScenarioInference].contains($0)
            }.map(literal)
            + AdvisorScenarioTemplateID.allCases.map(literal)
            + AdvisorPlanTemplateID.allCases.map(literal)

        static let versionTwoOrderedLiterals =
            AdvisorStatementTemplateID.allCases.filter {
                $0 != .configuredStressRisk
                    && ![.newsSourceFact, .newsAssetRelationship, .newsScenarioInference].contains($0)
            }.map(literal)
            + AdvisorScenarioTemplateID.allCases.map(literal)
            + AdvisorPlanTemplateID.allCases.map(literal)

        static let versionThreeOrderedLiterals =
            AdvisorStatementTemplateID.allCases.filter {
                $0 != .configuredStressRisk
            }.map(literal)
            + AdvisorScenarioTemplateID.allCases.map(literal)
            + AdvisorPlanTemplateID.allCases.map(literal)

        static let versionFiveOrderedLiterals =
            AdvisorStatementTemplateID.allCases.filter {
                $0 != .configuredStressRisk
            }.map(currentLiteral)
            + AdvisorScenarioTemplateID.allCases.map(currentLiteral)
            + AdvisorPlanTemplateID.allCases.map(currentLiteral)

        static let versionSixOrderedLiterals =
            AdvisorStatementTemplateID.allCases.map(currentLiteral)
            + AdvisorScenarioTemplateID.allCases.map(currentLiteral)
            + AdvisorPlanTemplateID.allCases.map(currentLiteral)

        static func literal(
            for id: AdvisorStatementTemplateID,
            rendererVersion: Int
        ) -> String {
            rendererVersion >= 5 ? currentLiteral(for: id) : literal(for: id)
        }

        static func literal(
            for id: AdvisorScenarioTemplateID,
            rendererVersion: Int
        ) -> String {
            rendererVersion >= 5 ? currentLiteral(for: id) : literal(for: id)
        }

        static func literal(
            for id: AdvisorPlanTemplateID,
            rendererVersion: Int
        ) -> String {
            rendererVersion >= 5 ? currentLiteral(for: id) : literal(for: id)
        }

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
            case .newsSourceFact: "来源事实由本次输入内的官方资讯标题或摘要直接支持。"
            case .newsAssetRelationship: "资产关系由 Prism 本地规则与匿名敞口确定。"
            case .newsScenarioInference: "情景推断只表示一种可能性，不表示该影响已经发生。"
            case .liquidityCounterevidence: "流动性证据削弱了整体判断。"
            case .cashFlowCounterevidence: "现金流证据构成反向约束。"
            case .debtCounterevidence: "负债指标构成反向约束。"
            case .diversificationCounterevidence: "类别集中度构成反向约束。"
            case .goalCounterevidence: "目标资金缺口构成反向约束。"
            case .dataQualityCounterevidence: "数据缺口降低了判断可靠度。"
            case .portfolioAdvantage: "该证据体现当前财务结构的一项优势。"
            case .portfolioRisk: "该证据体现当前财务结构的一项风险。"
            case .configuredStressRisk:
                "配置压力情景揭示了需要关注的承受边界。"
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

        static func currentLiteral(for id: AdvisorStatementTemplateID) -> String {
            switch id {
            case .overallBalance:
                "当前净资产为非负，即资产不低于负债；这不代表现金安全、配置和目标进度都合理。"
            case .overallResilience:
                "当前净资产为非负，资产至少覆盖已录入负债；这只体现账面缓冲，不代表现金流、偿债或配置具备承受力。"
            case .overallAttention:
                "当前净资产为负，资产不足以覆盖负债；应优先处理现金安全和偿债安排。"
            case .overallDataLimitation:
                "关键数据缺失，当前只能确认已有事实，不能可靠判断对应风险。"
            case .liquiditySupport:
                "现金配置没有低于你设定的最低比例；仍需结合未来 90 天必要支出判断是否够用。"
            case .cashFlowSupport:
                "当前月度净现金流为非负，收入能够覆盖已录入的月度支出。"
            case .debtSupport:
                "已引用的负债指标没有超过报告采用的复核阈值。"
            case .diversificationSupport:
                "该资产类别位于你设定的目标范围内，目前不需要仅因配置比例调整。"
            case .goalSupport:
                "该目标按现有金额、期限和月度投入测算仍在计划内。"
            case .dataQualitySupport:
                "本项判断所需的数据问题计数为零。"
            case .accountFact:
                "账户聚合数据可用于检查资金分布；账户名称只在本地显示。"
            case .newsSourceFact:
                "下列内容是本次输入中可核对的资讯事实，不代表已经影响你的资产。"
            case .newsAssetRelationship:
                "下列资讯与持仓或资产类别存在规则匹配关系，但关系本身不证明价格影响。"
            case .newsScenarioInference:
                "这是一种需要观察的可能情景，不表示影响已经发生，也不是交易建议。"
            case .liquidityCounterevidence:
                "现金配置低于你设定的最低比例；先核对未来 90 天必要支出和可立即使用的现金。"
            case .cashFlowCounterevidence:
                "当前月度净现金流为负；如果持续，应先减少非必要支出或确认可持续收入来源。"
            case .debtCounterevidence:
                "已引用的负债指标超过报告采用的复核阈值；优先检查月偿债是否挤压必要支出和应急储备。"
            case .diversificationCounterevidence:
                "该资产类别偏离你设定的目标范围；先确认目标仍适用，再决定是否调整。"
            case .goalCounterevidence:
                "该目标按当前资金安排存在缺口；需要复核目标金额、期限或每月投入。"
            case .dataQualityCounterevidence:
                "下列数据问题会削弱相关结论；受影响部分暂时不能可靠判断。"
            case .portfolioAdvantage:
                "资产目前不低于负债，这是财务结构的基础，但不能单独证明风险可控。"
            case .portfolioRisk:
                "资产目前不足以覆盖负债；应优先核对负债余额、月偿债额和可访问现金。"
            case .configuredStressRisk:
                "已配置的压力情景显示不利变化下的财务承受结果；先核对冲击假设，再判断是否需要调整计划。"
            case .dataGap:
                "缺少或过期的数据会阻止相关风险判断；补齐这些数据后再生成报告。"
            case .accountDataGap:
                "部分账户缺少估值或汇率，账户集中度和可用资金分布暂时不能完整判断。"
            case .reviewTrigger:
                "仅当这项数据发生变化、出现新事实或达到计划复核时间时，再生成报告；相同数据无需重复评估。"
            case .reviewCondition:
                "下一次复核先确认这项数据仍准确；如果没有变化，不需要重新生成报告。"
            }
        }

        static func currentLiteral(for id: AdvisorScenarioTemplateID) -> String {
            switch id {
            case .configuredStressInterpretation:
                "在你已设置的压力情景下，结果如下；请检查净资产、现金或偿债能力是否跌破可承受范围。"
            }
        }

        static func currentLiteral(for id: AdvisorPlanTemplateID) -> String {
            switch id {
            case .categoryPlanExplanation:
                "该类别偏离你设定的配置范围；打开本地调整计划核对目标金额，确认后再决定是否执行，Prism 不会代替你调整资产。"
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
    var allComponentIDs: [String] {
        support.map(\.id)
            + counterevidence.map(\.id)
            + advantages.map(\.id)
            + risks.map(\.id)
            + dataGaps.map(\.id)
            + scenarios.map(\.id)
            + plans.map(\.id)
            + triggers.map(\.id)
            + reviewConditions.map(\.id)
    }
}

private extension AdvisorReportCandidate {
    var usesAccountTemplates: Bool {
        support.contains { $0.templateID == .accountFact }
            || dataGaps.contains { $0.templateID == .accountDataGap }
    }

    var usesNewsTemplates: Bool {
        var statements: [AdvisorStatementCandidate] = [conclusion]
        statements.append(contentsOf: support)
        statements.append(contentsOf: counterevidence)
        statements.append(contentsOf: advantages)
        statements.append(contentsOf: risks)
        statements.append(contentsOf: dataGaps)
        statements.append(contentsOf: triggers)
        statements.append(contentsOf: reviewConditions)
        let newsTemplateIDs: Set<AdvisorStatementTemplateID> = [
            .newsSourceFact,
            .newsAssetRelationship,
            .newsScenarioInference,
        ]
        return statements.contains {
            newsTemplateIDs.contains($0.templateID)
        }
    }
}
