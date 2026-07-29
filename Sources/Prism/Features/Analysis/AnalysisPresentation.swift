import Foundation

public enum AnalysisPresentationSeverity: String, Equatable, Sendable {
    case neutral
    case positive
    case warning
    case critical
}

public enum AnalysisMetricDisplay: Equatable, Sendable {
    case available(text: String)
    case unavailable(explanation: String)

    public var isAvailable: Bool {
        guard case .available = self else { return false }
        return true
    }

    public var text: String {
        switch self {
        case let .available(text): text
        case let .unavailable(explanation): explanation
        }
    }
}

public struct AnalysisStatusPresentation: Equatable, Sendable {
    public let title: String
    public let detail: String
    public let severity: AnalysisPresentationSeverity
}

public struct AnalysisGapPresentation: Identifiable, Equatable, Sendable {
    public var id: AnalysisReportSectionID { section }
    public let section: AnalysisReportSectionID
    public let title: String
    public let explanation: String
}

public enum AnalysisDataRequirement: String, Equatable, Sendable {
    case required
    case optional
}

public struct AnalysisCompletenessPresentation: Identifiable, Equatable, Sendable {
    public var id: AnalysisDataRequirement { requirement }
    public let requirement: AnalysisDataRequirement
    public let title: String
    public let detail: String
    public let missingItems: [AnalysisGapPresentation]

    public var isComplete: Bool { missingItems.isEmpty }
}

public struct HealthMetricPresentation: Identifiable, Equatable, Sendable {
    public var id: FinancialHealthMetricID { metricID }
    public let metricID: FinancialHealthMetricID
    public let title: String
    public let display: AnalysisMetricDisplay
    public let formulaExplanation: String
    public let severity: AnalysisPresentationSeverity

    public var statusTitle: String {
        display.isAvailable ? "已计算" : "需补数据"
    }
}

public struct AnalysisChartPointPresentation: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let label: String
    public let value: Decimal
}

public struct AssetAllocationPointPresentation: Identifiable, Equatable, Sendable {
    public var id: AssetCategory { category }
    public let category: AssetCategory
    public let label: String
    public let value: Decimal
}

public struct AnalysisMetricCardPresentation: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let display: AnalysisMetricDisplay
    public let detail: String
    public let severity: AnalysisPresentationSeverity
}

public struct ReturnsAndRiskPresentation: Equatable, Sendable {
    public let metrics: [AnalysisMetricCardPresentation]
    public let riskContributions: [AnalysisChartPointPresentation]
}

public struct ProfitLossAnalysisPresentation: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let assetName: String
    public let realized: AnalysisMetricDisplay
    public let unrealized: AnalysisMetricDisplay
    public let total: AnalysisMetricDisplay
}

public struct StressAnalysisPresentation: Equatable, Sendable {
    public let display: AnalysisMetricDisplay
    public let detail: String
    public let severity: AnalysisPresentationSeverity
    public let dataGapCount: Int
    public let metrics: [AnalysisMetricCardPresentation]
    public let assumptions: [String]
}

public struct RebalancingCategoryPresentation: Identifiable, Equatable, Sendable {
    public var id: AssetCategory { category }
    public let category: AssetCategory
    public let title: String
    public let currentWeight: Decimal
    public let targetWeight: Decimal
    public let adjustmentToTarget: Money
    public let severity: AnalysisPresentationSeverity
}

public struct GoalAnalysisPresentation: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let targetDate: FinancialDate
    public let fundingGap: Money?
    public let suggestedMonthlyContribution: Money?
    public let statusTitle: String
    public let explanation: String
    public let severity: AnalysisPresentationSeverity
}

public struct AnalysisPresentation: Equatable, Sendable {
    public let status: AnalysisStatusPresentation
    public let gaps: [AnalysisGapPresentation]
    public let completeness: [AnalysisCompletenessPresentation]
    public let healthMetrics: [HealthMetricPresentation]
    public let concentration: [AssetAllocationPointPresentation]
    public let rebalancing: [RebalancingCategoryPresentation]
    public let goals: [GoalAnalysisPresentation]
    public let returnsAndRisk: ReturnsAndRiskPresentation
    public let profitLoss: [ProfitLossAnalysisPresentation]
    public let stress: StressAnalysisPresentation

    public var financialHealthGuidance: String {
        guard !healthMetrics.isEmpty else {
            return "财务健康缺少账本或现金流输入。先补充现金流；如已填写，请检查资产估值和汇率。保存后会自动更新。"
        }
        let unavailableCount = healthMetrics.count(where: { !$0.display.isAvailable })
        guard unavailableCount > 0 else {
            return "\(healthMetrics.count) 项指标已按当前账本与现金流计算，无需再次评估；修改并保存数据后会自动更新。"
        }
        return "\(unavailableCount) 项指标缺少可计算输入。查看指标原因，补齐并保存后会自动更新，无需重新生成云端报告。"
    }

    public var financialHealthActionTitle: String {
        healthMetrics.allSatisfy(\.display.isAvailable) && !healthMetrics.isEmpty
            ? "修改现金流" : "补充现金流"
    }
}

public struct AnalysisPresenter: Sendable {
    private let locale: Locale

    public init(locale: Locale = Locale(identifier: "zh_CN")) {
        self.locale = locale
    }

    public func present(_ report: DeterministicAnalysisReport) -> AnalysisPresentation {
        let gaps = report.dataGaps.map(present)
        return AnalysisPresentation(
            status: status(for: report),
            gaps: gaps,
            completeness: completeness(from: gaps),
            healthMetrics: healthMetrics(from: report.portfolioAnalysis.financialHealth),
            concentration: concentration(from: report),
            rebalancing: rebalancing(from: report.portfolioAnalysis.rebalancing),
            goals: goals(from: report.portfolioAnalysis.goals),
            returnsAndRisk: returnsAndRisk(from: report),
            profitLoss: profitLoss(from: report),
            stress: stress(from: report.stressTest)
        )
    }

    private func completeness(
        from gaps: [AnalysisGapPresentation]
    ) -> [AnalysisCompletenessPresentation] {
        let requiredSections: Set<AnalysisReportSectionID> = [
            .financialHealth, .concentration,
        ]
        let required = gaps.filter { requiredSections.contains($0.section) }
        let optional = gaps.filter { !requiredSections.contains($0.section) }
        return [
            AnalysisCompletenessPresentation(
                requirement: .required,
                title: "必填",
                detail: "缺失会阻止对应的基础指标安全计算。",
                missingItems: required
            ),
            AnalysisCompletenessPresentation(
                requirement: .optional,
                title: "选填（增强分析）",
                detail: "缺失不阻止基础分析，但会限制专项分析深度。",
                missingItems: optional
            ),
        ]
    }

    private func status(for report: DeterministicAnalysisReport)
        -> AnalysisStatusPresentation {
        switch report.status {
        case .complete:
            AnalysisStatusPresentation(
                title: "分析已完成",
                detail: "全部核心指标均可复现，当前没有分析数据缺口。",
                severity: .positive
            )
        case .partial:
            AnalysisStatusPresentation(
                title: "分析数据待补充",
                detail: "已展示可可靠计算的结果；缺失部分不会被推测或补造。",
                severity: .warning
            )
        case .degraded:
            AnalysisStatusPresentation(
                title: "关键数据需要处理",
                detail: "报告保留独立可用结果，但关键缺失可能影响整体判断。",
                severity: .critical
            )
        }
    }

    private func present(_ gap: AnalysisReportDataGap) -> AnalysisGapPresentation {
        let explanation = switch gap.reason {
        case .notProvided: "尚未提供该分析所需的历史证据。"
        case .calculationUnavailable: "当前输入无法安全计算该部分，请检查对应数据。"
        case .containsDataGaps: "该部分已计算，但仍包含明确标记的数据缺口。"
        }
        return AnalysisGapPresentation(
            section: gap.section,
            title: gap.section.presentationTitle,
            explanation: explanation
        )
    }

    private func healthMetrics(
        from section: PortfolioAnalysisSection<FinancialHealthReport>
    ) -> [HealthMetricPresentation] {
        guard case let .available(report) = section else { return [] }
        let metrics = Dictionary(uniqueKeysWithValues: report.metrics.map { ($0.id, $0) })
        return FinancialHealthMetricID.allCases.compactMap { id in
            metrics[id].map(present)
        }
    }

    private func present(_ metric: FinancialMetricResult) -> HealthMetricPresentation {
        let display: AnalysisMetricDisplay
        let severity: AnalysisPresentationSeverity
        switch metric.value {
        case let .available(value):
            display = .available(text: format(value, unit: metric.unit))
            severity = .neutral
        case let .unavailable(reason):
            display = .unavailable(explanation: metricExplanation(reason))
            severity = .warning
        }
        return HealthMetricPresentation(
            metricID: metric.id,
            title: metric.id.presentationTitle,
            display: display,
            formulaExplanation: metric.id.formulaExplanation,
            severity: severity
        )
    }

    private func concentration(
        from report: DeterministicAnalysisReport
    ) -> [AssetAllocationPointPresentation] {
        guard case let .available(result) = report.portfolioAnalysis.concentration else {
            return []
        }
        let categories = Dictionary(
            uniqueKeysWithValues: report.snapshot.portfolioInput.portfolio.assets.map {
                ($0.id, $0.category)
            }
        )
        var totals: [AssetCategory: Decimal] = [:]
        for weight in result.weights {
            guard let category = categories[weight.exposureID] else { continue }
            totals[category, default: .zero] += weight.share
        }
        return totals.map {
            AssetAllocationPointPresentation(
                category: $0.key,
                label: $0.key.displayName,
                value: $0.value
            )
        }.sorted {
            if $0.value != $1.value { return $0.value > $1.value }
            return $0.category.rawValue < $1.category.rawValue
        }
    }

    private func rebalancing(
        from section: PortfolioAnalysisSection<RebalancingResult>
    ) -> [RebalancingCategoryPresentation] {
        guard case let .available(result) = section,
              case let .available(metrics) = result.outcome else {
            return []
        }
        let byCategory = Dictionary(
            uniqueKeysWithValues: metrics.categories.map { ($0.category, $0) }
        )
        return AssetCategory.allCases.compactMap { category in
            byCategory[category].map { metric in
                let severity: AnalysisPresentationSeverity = switch metric.status {
                case .withinRange: .neutral
                case .belowMinimum, .aboveMaximum: .warning
                }
                return RebalancingCategoryPresentation(
                    category: category,
                    title: category.displayName,
                    currentWeight: metric.currentWeight,
                    targetWeight: metric.targetWeight,
                    adjustmentToTarget: metric.adjustmentToTarget,
                    severity: severity
                )
            }
        }
    }

    private func goals(
        from section: PortfolioAnalysisSection<[GoalProjectionResult]>
    ) -> [GoalAnalysisPresentation] {
        guard case let .available(results) = section else { return [] }
        return results.map(present).sorted {
            if $0.targetDate != $1.targetDate {
                return ($0.targetDate.year, $0.targetDate.month, $0.targetDate.day)
                    < ($1.targetDate.year, $1.targetDate.month, $1.targetDate.day)
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private func present(_ result: GoalProjectionResult) -> GoalAnalysisPresentation {
        let goal = result.input.goal
        guard case let .available(metrics) = result.outcome else {
            return GoalAnalysisPresentation(
                id: goal.id,
                name: goal.name,
                targetDate: goal.targetDate,
                fundingGap: nil,
                suggestedMonthlyContribution: nil,
                statusTitle: "暂不可计算",
                explanation: "目标输入存在冲突或超出支持范围。",
                severity: .warning
            )
        }
        let suggested: Money? = if case let .available(amount) =
            metrics.suggestedMonthlyContribution { amount } else { nil }
        let planStatus: GoalAttainmentStatus? = if case let .available(projection) =
            metrics.currentPlan { projection.status } else { nil }
        let presentation = goalStatus(planStatus)
        return GoalAnalysisPresentation(
            id: goal.id,
            name: goal.name,
            targetDate: goal.targetDate,
            fundingGap: metrics.fundingGap,
            suggestedMonthlyContribution: suggested,
            statusTitle: presentation.title,
            explanation: presentation.explanation,
            severity: presentation.severity
        )
    }

    private func goalStatus(_ status: GoalAttainmentStatus?) -> (
        title: String,
        explanation: String,
        severity: AnalysisPresentationSeverity
    ) {
        switch status {
        case .alreadyFunded:
            ("已经达成", "当前已准备金额达到目标。", .positive)
        case .onTrack:
            ("按计划推进", "按当前投入计划可在目标日期前达成。", .positive)
        case .withinAcceptableDelay:
            ("可能延期", "预计在允许延期范围内达成。", .warning)
        case .offTrack:
            ("计划不足", "按当前投入计划无法在允许期限内达成。", .critical)
        case .stalled:
            ("计划停滞", "当前计划没有形成有效资金进展。", .critical)
        case .overdue:
            ("目标逾期", "目标已超过允许期限。", .critical)
        case nil:
            ("尚未设置计划", "目标缺口可见，但尚未设置月度投入计划。", .warning)
        }
    }

    private func returnsAndRisk(
        from report: DeterministicAnalysisReport
    ) -> ReturnsAndRiskPresentation {
        let timeWeighted = switch report.timeWeightedReturn {
        case let .available(result):
            AnalysisMetricCardPresentation(
                id: "timeWeightedReturn",
                title: "时间加权收益",
                display: returnDisplay(result.combinedReturn),
                detail: observationDetail(
                    start: result.orderedPeriods.first?.start,
                    end: result.orderedPeriods.last?.end
                ),
                severity: returnSeverity(result.combinedReturn)
            )
        case .unavailable:
            unavailableMetric(
                id: "timeWeightedReturn",
                title: "时间加权收益",
                explanation: "尚未提供连续估值区间与外部现金流证据。"
            )
        }
        let moneyWeighted = switch report.moneyWeightedReturn {
        case let .available(result):
            AnalysisMetricCardPresentation(
                id: "moneyWeightedReturn",
                title: "资金加权收益",
                display: returnDisplay(result.rate),
                detail: observationDetail(
                    start: result.orderedCashFlows.first?.date,
                    end: result.orderedCashFlows.last?.date
                ),
                severity: returnSeverity(result.rate)
            )
        case .unavailable:
            unavailableMetric(
                id: "moneyWeightedReturn",
                title: "资金加权收益",
                explanation: "尚未提供带日期的完整资金流证据。"
            )
        }
        let volatility = switch report.volatility {
        case let .available(result):
            AnalysisMetricCardPresentation(
                id: "volatility",
                title: "年化波动率",
                display: riskDisplay(result.annualizedVolatility),
                detail: riskWindowDetail(result.observationWindow),
                severity: riskSeverity(result.annualizedVolatility)
            )
        case .unavailable:
            unavailableMetric(
                id: "volatility",
                title: "年化波动率",
                explanation: "尚未提供频率一致的历史收益序列。"
            )
        }
        let drawdown = switch report.drawdown {
        case let .available(result):
            AnalysisMetricCardPresentation(
                id: "drawdown",
                title: "最大回撤",
                display: riskDisplay(result.maximumDrawdown),
                detail: riskWindowDetail(result.observationWindow),
                severity: riskSeverity(result.maximumDrawdown)
            )
        case .unavailable:
            unavailableMetric(
                id: "drawdown",
                title: "最大回撤",
                explanation: "尚未提供同步的组合净值历史。"
            )
        }

        let contributionMetric: AnalysisMetricCardPresentation
        var contributions: [AnalysisChartPointPresentation] = []
        switch report.riskContribution {
        case let .available(result):
            switch result.outcome {
            case let .available(metrics):
                contributionMetric = AnalysisMetricCardPresentation(
                    id: "riskContribution",
                    title: "风险贡献",
                    display: .available(
                        text: formatPercent(metrics.annualizedPortfolioVolatility)
                    ),
                    detail: riskWindowDetail(result.observationWindow),
                    severity: .neutral
                )
                let names = Dictionary(
                    uniqueKeysWithValues: report.snapshot.portfolioInput.portfolio.assets.map {
                        ($0.id, $0.name)
                    }
                )
                contributions = metrics.contributions.map {
                    AnalysisChartPointPresentation(
                        id: $0.assetID,
                        label: names[$0.assetID] ?? "未命名资产",
                        value: $0.shareOfPortfolioVolatility
                    )
                }.sorted {
                    if $0.value != $1.value { return $0.value > $1.value }
                    return $0.id.uuidString < $1.id.uuidString
                }
            case .unavailable:
                contributionMetric = unavailableMetric(
                    id: "riskContribution",
                    title: "风险贡献",
                    explanation: "历史序列不足、未对齐或权重证据无效。"
                )
            }
        case .unavailable:
            contributionMetric = unavailableMetric(
                id: "riskContribution",
                title: "风险贡献",
                explanation: "尚未提供逐资产收益序列与分析日权重。"
            )
        }
        return ReturnsAndRiskPresentation(
            metrics: [timeWeighted, moneyWeighted, volatility, drawdown, contributionMetric],
            riskContributions: contributions
        )
    }

    private func profitLoss(
        from report: DeterministicAnalysisReport
    ) -> [ProfitLossAnalysisPresentation] {
        guard case let .available(results) = report.portfolioAnalysis.profitLoss else {
            return []
        }
        let names = Dictionary(
            uniqueKeysWithValues: report.snapshot.portfolioInput.portfolio.assets.map {
                ($0.id, $0.name)
            }
        )
        return results.map { result in
            ProfitLossAnalysisPresentation(
                id: result.assetID,
                assetName: names[result.assetID] ?? "未命名资产",
                realized: profitLossDisplay(result.realizedProfitLoss),
                unrealized: profitLossDisplay(result.unrealizedProfitLoss),
                total: profitLossDisplay(result.totalProfitLoss)
            )
        }.sorted {
            if $0.assetName != $1.assetName { return $0.assetName < $1.assetName }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private func stress(
        from section: AnalysisEvidenceSection<StressTestResult>
    ) -> StressAnalysisPresentation {
        guard case let .available(result) = section else {
            return StressAnalysisPresentation(
                display: .unavailable(explanation: "尚未配置并运行压力情景。"),
                detail: "可组合市场、外汇、收入、支出、浮动利率和房产冲击。",
                severity: .warning,
                dataGapCount: 0,
                metrics: [],
                assumptions: []
            )
        }
        let display: AnalysisMetricDisplay = switch result.impact.netWorthChange {
        case let .available(money): .available(text: MoneyFormatter(locale: locale).string(from: money))
        case .unavailable: .unavailable(explanation: "净资产变化因输入缺口暂不可用。")
        }
        let survivalDetail: String
        let severity: AnalysisPresentationSeverity
        if !result.dataGaps.isEmpty {
            survivalDetail = "部分输入缺失，结果需要谨慎解读"
            severity = .warning
        } else {
            switch result.impact.survivesScenarioDuration {
            case .available(false):
                survivalDetail = "当前流动性无法覆盖完整情景期限"
                severity = .critical
            case .available(true):
                survivalDetail = "当前流动性可覆盖完整情景期限"
                if case let .available(change) = result.impact.netWorthChange,
                   change.amount < .zero {
                    severity = .warning
                } else {
                    severity = .positive
                }
            case .unavailable:
                survivalDetail = "流动性生存期暂不可用"
                severity = .warning
            }
        }
        return StressAnalysisPresentation(
            display: display,
            detail: "情景期限 \(result.canonicalInput.scenario.durationMonths) 个月 · \(survivalDetail)",
            severity: severity,
            dataGapCount: result.dataGaps.count,
            metrics: [
                stressMetric(
                    id: "liquidityChange",
                    title: "流动性变化",
                    value: result.impact.liquidityChange
                ),
                stressMetric(
                    id: "immediateLiquidityShortfall",
                    title: "即时流动性缺口",
                    value: result.impact.immediateLiquidityShortfall,
                    positiveIsRisk: true
                ),
                stressMetric(
                    id: "nominalGoalGap",
                    title: "目标资金缺口",
                    value: result.impact.nominalGoalGap,
                    positiveIsRisk: true
                ),
                stressDurationMetric(
                    id: "maximumSustainableDuration",
                    title: "最长可持续期",
                    value: result.impact.maximumSustainableDuration
                ),
                stressDurationMetric(
                    id: "lifestyleRunway",
                    title: "生活方式缓冲期",
                    value: result.impact.lifestyleRunway
                ),
                stressRatioMetric(
                    id: "debtServicePressure",
                    title: "压力后偿债率",
                    value: result.stressed.debtServicePressure
                )
            ],
            assumptions: stressAssumptions(result.canonicalInput.scenario)
        )
    }

    private func stressAssumptions(_ scenario: StressScenario) -> [String] {
        var values = ["持续时间：\(scenario.durationMonths) 个月"]
        if let market = scenario.marketShock {
            let categories = market.scope.categories.map(\.displayName).joined(separator: "、")
            values.append("\(categories)价格下降 \(formatPercent(market.declineRate))")
        }
        for shock in scenario.fxShocks {
            values.append(
                "\(shock.currency.isoCode) 折算价值变化 "
                    + formatSignedPercent(shock.reportingValueChangeRate)
            )
        }
        if let income = scenario.incomeShock {
            values.append("稳定收入下降 \(formatPercent(income.stableIncomeReductionRate))")
            values.append("浮动收入下降 \(formatPercent(income.variableIncomeReductionRate))")
        }
        if let expenses = scenario.expenseShock {
            let maximum = [
                expenses.necessaryFixedIncreaseRate,
                expenses.discretionaryFixedIncreaseRate,
                expenses.necessaryVariableIncreaseRate,
                expenses.discretionaryVariableIncreaseRate,
            ].max() ?? .zero
            values.append("月度支出最高增加 \(formatPercent(maximum))")
        }
        if let interest = scenario.interestRateShock {
            values.append("浮动利率变化 \(interest.annualRateDeltaBasisPoints) 个基点")
        }
        if let realEstate = scenario.realEstateShock {
            values.append("不动产估值下降 \(formatPercent(realEstate.declineRate))")
        }
        if !scenario.immediateExpenses.isEmpty {
            let formatter = MoneyFormatter(locale: locale)
            values.append(
                "一次性支出："
                    + scenario.immediateExpenses.map { formatter.string(from: $0) }
                        .joined(separator: "、")
            )
        }
        return values
    }

    private func formatSignedPercent(_ value: Decimal) -> String {
        let sign = value > .zero ? "+" : ""
        return sign + formatPercent(value)
    }

    private func stressMetric(
        id: String,
        title: String,
        value: StressMoneyValue,
        positiveIsRisk: Bool = false
    ) -> AnalysisMetricCardPresentation {
        switch value {
        case let .available(money):
            let isRisk = positiveIsRisk && money.amount > .zero
            return AnalysisMetricCardPresentation(
                id: id,
                title: title,
                display: .available(text: MoneyFormatter(locale: locale).string(from: money)),
                detail: isRisk ? "需要额外缓冲" : "基于当前情景输入",
                severity: isRisk ? .critical : .neutral
            )
        case .unavailable:
            return unavailableMetric(id: id, title: title, explanation: "当前输入不足。")
        }
    }

    private func stressDurationMetric(
        id: String,
        title: String,
        value: StressDurationValue
    ) -> AnalysisMetricCardPresentation {
        let display: AnalysisMetricDisplay = switch value {
        case let .finite(months): .available(text: "\(formatDecimal(months)) 个月")
        case .notDepleting: .available(text: "当前情景下不耗尽")
        case .unavailable: .unavailable(explanation: "当前输入不足。")
        }
        return AnalysisMetricCardPresentation(
            id: id,
            title: title,
            display: display,
            detail: "压力情景下的流动性缓冲",
            severity: display.isAvailable ? .neutral : .warning
        )
    }

    private func stressRatioMetric(
        id: String,
        title: String,
        value: StressRatioValue
    ) -> AnalysisMetricCardPresentation {
        switch value {
        case let .available(ratio):
            let severity: AnalysisPresentationSeverity = if ratio >= Decimal(string: "0.4")! {
                .critical
            } else if ratio >= Decimal(string: "0.2")! {
                .warning
            } else {
                .neutral
            }
            return AnalysisMetricCardPresentation(
                id: id,
                title: title,
                display: .available(text: formatPercent(ratio)),
                detail: "月度偿债额 ÷ 压力后月收入",
                severity: severity
            )
        case .unavailable:
            return unavailableMetric(id: id, title: title, explanation: "缺少现金流或债务输入。")
        }
    }

    private func unavailableMetric(
        id: String,
        title: String,
        explanation: String
    ) -> AnalysisMetricCardPresentation {
        AnalysisMetricCardPresentation(
            id: id,
            title: title,
            display: .unavailable(explanation: explanation),
            detail: "不使用估算值",
            severity: .warning
        )
    }

    private func returnDisplay(_ value: ReturnValue) -> AnalysisMetricDisplay {
        switch value {
        case let .available(value): .available(text: formatPercent(value))
        case .unavailable: .unavailable(explanation: "现有收益证据无法形成唯一可靠结果。")
        }
    }

    private func returnSeverity(_ value: ReturnValue) -> AnalysisPresentationSeverity {
        value.isPresentationAvailable ? .neutral : .warning
    }

    private func riskDisplay(_ value: RiskValue) -> AnalysisMetricDisplay {
        switch value {
        case let .available(value): .available(text: formatPercent(value))
        case .unavailable: .unavailable(explanation: "历史观察不足或序列不满足计算要求。")
        }
    }

    private func riskSeverity(_ value: RiskValue) -> AnalysisPresentationSeverity {
        value.isPresentationAvailable ? .neutral : .warning
    }

    private func profitLossDisplay(_ value: ProfitLossMoneyValue) -> AnalysisMetricDisplay {
        switch value {
        case let .available(money):
            .available(text: MoneyFormatter(locale: locale).string(from: money))
        case .unavailable:
            .unavailable(explanation: "交易历史、成本或当前估值不足。")
        }
    }

    private func formatPercent(_ value: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .percent
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 2
        return formatter.string(from: value as NSDecimalNumber)
            ?? NSDecimalNumber(decimal: value).stringValue
    }

    private func formatDecimal(_ value: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        return formatter.string(from: value as NSDecimalNumber)
            ?? NSDecimalNumber(decimal: value).stringValue
    }

    private func observationDetail(start: Date?, end: Date?) -> String {
        guard let start, let end else { return "观察区间不可用" }
        return "\(shortDate(start)) – \(shortDate(end))"
    }

    private func riskWindowDetail(_ window: RiskObservationWindow?) -> String {
        guard let window else { return "观察区间不可用" }
        return observationDetail(start: window.start, end: window.end)
    }

    private func shortDate(_ date: Date) -> String {
        date.formatted(
            .dateTime.year().month(.twoDigits).day(.twoDigits).locale(locale)
        )
    }

    private func format(_ value: Decimal, unit: FinancialMetricUnit) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = unit == .ratio ? .percent : .decimal
        formatter.minimumFractionDigits = unit == .ratio ? 1 : 1
        formatter.maximumFractionDigits = 2
        let number = formatter.string(from: value as NSDecimalNumber)
            ?? NSDecimalNumber(decimal: value).stringValue
        return unit == .months ? "\(number) 个月" : number
    }

    private func metricExplanation(_ reason: MetricUnavailableReason) -> String {
        switch reason {
        case .zeroNecessaryExpenses: "没有必要支出，无法计算覆盖月数。"
        case .zeroTotalAssets: "总资产为零，无法计算负债率。"
        case .zeroIncome: "没有可用月收入，无法计算该比例。"
        case .calculation: "金额计算超出安全范围，暂不展示该指标。"
        }
    }
}

private extension AnalysisReportSectionID {
    var presentationTitle: String {
        switch self {
        case .financialHealth: "财务健康"
        case .profitLoss: "收益与盈亏"
        case .concentration: "集中度"
        case .goals: "财务目标"
        case .rebalancing: "配置偏差"
        case .timeWeightedReturn: "时间加权收益"
        case .moneyWeightedReturn: "资金加权收益"
        case .volatility: "年化波动率"
        case .drawdown: "最大回撤"
        case .riskContribution: "风险贡献"
        case .stressTest: "压力测试"
        }
    }
}

private extension FinancialHealthMetricID {
    var presentationTitle: String {
        switch self {
        case .emergencyFundMonths: "应急资金覆盖"
        case .debtRatio: "负债率"
        case .debtServicePressure: "偿债压力"
        case .savingsRate: "储蓄率"
        }
    }

    var formulaExplanation: String {
        switch self {
        case .emergencyFundMonths: "高流动性资产 ÷ 每月必要支出"
        case .debtRatio: "总负债 ÷ 总资产"
        case .debtServicePressure: "每月偿债额 ÷ 稳定月收入"
        case .savingsRate: "月净现金流 ÷ 月总收入"
        }
    }
}

private extension ReturnValue {
    var isPresentationAvailable: Bool {
        guard case .available = self else { return false }
        return true
    }
}

private extension RiskValue {
    var isPresentationAvailable: Bool {
        guard case .available = self else { return false }
        return true
    }
}
