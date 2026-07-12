import Foundation

public enum AdvisorInputBuilderError: Error, Equatable, Sendable {
    case proposalRevisionMismatch(expected: Int, actual: Int)
    case proposalFormulaVersionMismatch(expected: String, actual: String)
    case proposalCurrencyMismatch(expected: Currency, actual: Currency)
    case unexpectedMetricSet(Set<String>)
}

struct AdvisorInputBuildAuthorization: Sendable {
    fileprivate init() {}
}

enum AdvisorInputAllowlist {
    static let metricIDs: Set<String> = [
        "balance.totalAssets", "balance.totalLiabilities", "balance.netWorth",
        "cashFlow.stableMonthlyIncome", "cashFlow.variableMonthlyIncome",
        "cashFlow.totalIncome", "cashFlow.necessaryExpenses",
        "cashFlow.discretionaryExpenses", "cashFlow.monthlyDebtPayments",
        "cashFlow.totalExpenses", "cashFlow.netCashFlow",
        "health.emergencyFundMonths", "health.debtRatio",
        "health.debtServicePressure", "health.savingsRate",
        "return.timeWeighted", "return.moneyWeighted",
        "risk.volatility.annualized", "risk.volatility.sampleCount",
        "risk.volatility.frequency", "risk.volatility.scope",
        "risk.volatility.windowStart", "risk.volatility.windowEnd",
        "risk.drawdown.maximum", "risk.drawdown.observationCount",
        "risk.drawdown.scope", "risk.drawdown.windowStart", "risk.drawdown.windowEnd",
        "risk.contribution.portfolioVolatility", "risk.contribution.sampleCount",
        "concentration.largestShare", "concentration.hhi",
        "concentration.positiveExposureCount",
        "stress.baseline.totalAssets", "stress.baseline.totalLiabilities",
        "stress.baseline.netWorth", "stress.baseline.liquidAssets",
        "stress.baseline.monthlyIncome", "stress.baseline.necessaryExpenses",
        "stress.baseline.lifestyleExpenses", "stress.baseline.monthlyDebtPayments",
        "stress.baseline.debtServicePressure",
        "stress.stressed.totalAssets", "stress.stressed.totalLiabilities",
        "stress.stressed.netWorth", "stress.stressed.liquidAssets",
        "stress.stressed.monthlyIncome", "stress.stressed.necessaryExpenses",
        "stress.stressed.lifestyleExpenses", "stress.stressed.monthlyDebtPayments",
        "stress.stressed.debtServicePressure",
        "stress.impact.netWorthChange", "stress.impact.liquidityChange",
        "stress.impact.immediateLiquidityShortfall", "stress.impact.nominalGoalGap",
        "stress.impact.maximumSustainableDuration", "stress.impact.lifestyleRunway",
        "stress.impact.survivesScenarioDuration",
        "quality.severity.info.count", "quality.severity.warning.count",
        "quality.severity.critical.count",
        "quality.kind.missingCost.count", "quality.kind.missingValuation.count",
        "quality.kind.staleValuation.count", "quality.kind.missingExchangeRate.count",
        "quality.kind.orphanValuation.count"
    ]
}

public struct AdvisorInputBuilder: Sendable {
    private static let locale = Locale(identifier: "en_US_POSIX")

    public init() {}

    public func build(
        report: DeterministicAnalysisReport,
        proposal: ActionPlanProposal?,
        officialNewsItemIDs: [String],
        generatedAt: Date
    ) throws -> AdvisorAnalysisInput {
        let proposalReference: AdvisorProposalReference? = try proposal.map {
            try makeProposalReference($0, for: report)
        }
        var metrics: [AdvisorMetric] = []
        try appendBalanceMetrics(from: report, to: &metrics)
        try appendCashFlowMetrics(from: report, to: &metrics)
        try appendHealthMetrics(from: report, to: &metrics)
        try appendReturnMetrics(from: report, to: &metrics)
        try appendRiskMetrics(from: report, to: &metrics)
        try appendConcentrationMetrics(from: report, to: &metrics)
        try appendStressMetrics(from: report, to: &metrics)
        try appendQualityMetrics(from: report, to: &metrics)
        let unexpectedMetricIDs = Set(metrics.map(\.id)).subtracting(
            AdvisorInputAllowlist.metricIDs
        )
        guard unexpectedMetricIDs.isEmpty else {
            throw AdvisorInputBuilderError.unexpectedMetricSet(unexpectedMetricIDs)
        }

        return try AdvisorAnalysisInput(
            authorization: AdvisorInputBuildAuthorization(),
            sourceLedgerRevision: report.snapshot.ledgerRevision,
            formulaVersion: report.formulaVersion,
            reportingCurrency: report.snapshot.reportingCurrency,
            generatedAt: generatedAt,
            metrics: metrics,
            allocations: try allocationFacts(from: report),
            goals: try goalFacts(from: report),
            dataGapIDs: report.dataGaps.map(Self.dataGapID),
            proposal: proposalReference,
            officialNewsItemIDs: officialNewsItemIDs,
            maximumAllowedConfidence: Self.confidenceCeiling(for: report)
        )
    }

    private func makeProposalReference(
        _ proposal: ActionPlanProposal,
        for report: DeterministicAnalysisReport
    ) throws -> AdvisorProposalReference {
        guard proposal.sourceLedgerRevision == report.snapshot.ledgerRevision else {
            throw AdvisorInputBuilderError.proposalRevisionMismatch(
                expected: report.snapshot.ledgerRevision,
                actual: proposal.sourceLedgerRevision
            )
        }
        guard proposal.formulaVersion == report.formulaVersion else {
            throw AdvisorInputBuilderError.proposalFormulaVersionMismatch(
                expected: report.formulaVersion,
                actual: proposal.formulaVersion
            )
        }
        guard proposal.reportingCurrency == report.snapshot.reportingCurrency else {
            throw AdvisorInputBuilderError.proposalCurrencyMismatch(
                expected: report.snapshot.reportingCurrency,
                actual: proposal.reportingCurrency
            )
        }
        return try AdvisorProposalReference(
            fingerprint: proposal.fingerprint,
            sourceLedgerRevision: proposal.sourceLedgerRevision,
            formulaVersion: proposal.formulaVersion,
            tasks: proposal.tasks.map {
                Self.requireApproved($0.priority)
                return try AdvisorProposalTaskReference(
                    id: "proposal:\(proposal.fingerprint):\(Self.assetCategoryID($0.categorySnapshot.category))",
                    category: $0.categorySnapshot.category,
                    priority: $0.priority
                )
            }
        )
    }

    private func appendBalanceMetrics(
        from report: DeterministicAnalysisReport,
        to metrics: inout [AdvisorMetric]
    ) throws {
        guard let totals = Self.balanceTotals(for: report) else { return }
        try metrics.append(Self.moneyMetric("balance.totalAssets", totals.assets))
        try metrics.append(Self.moneyMetric("balance.totalLiabilities", totals.liabilities))
        try metrics.append(Self.moneyMetric("balance.netWorth", totals.netWorth))
    }

    private static func balanceTotals(
        for report: DeterministicAnalysisReport
    ) -> (assets: Money, liabilities: Money, netWorth: Money)? {
        let input = report.snapshot.portfolioInput
        do {
            let portfolio = try Portfolio(
                assets: input.portfolio.assets,
                liabilities: input.portfolio.liabilities,
                valuations: input.portfolio.valuations.filter { $0.asOf <= input.asOf }
            )
            let rateBook = try ExchangeRateBook(
                rates: input.exchangeRateBook.rates.filter { $0.asOf <= input.asOf },
                snapshotDate: input.asOf
            )
            let assets = try portfolio.assetsTotal(
                in: input.reportingCurrency,
                using: rateBook
            )
            let liabilities = try portfolio.liabilitiesTotal(
                in: input.reportingCurrency,
                using: rateBook
            )
            return (assets, liabilities, try assets.subtracting(liabilities))
        } catch {
            return nil
        }
    }

    private func appendCashFlowMetrics(
        from report: DeterministicAnalysisReport,
        to metrics: inout [AdvisorMetric]
    ) throws {
        guard let cashFlow = report.snapshot.portfolioInput.analysisInputState.cashFlowProfile,
              cashFlow.currency == report.snapshot.reportingCurrency,
              cashFlow.asOf <= report.snapshot.referenceDate,
              let totalIncome = try? cashFlow.totalIncome,
              let totalExpenses = try? cashFlow.totalExpenses,
              let necessaryExpenses = try? cashFlow.necessaryExpenses,
              let netCashFlow = try? cashFlow.netCashFlow,
              let discretionaryExpenses = try? cashFlow.discretionaryFixedMonthlyExpenses.adding(
                  cashFlow.discretionaryVariableMonthlyExpenses
              ) else { return }

        for (id, money) in [
            ("cashFlow.stableMonthlyIncome", cashFlow.stableMonthlyIncome),
            ("cashFlow.variableMonthlyIncome", cashFlow.variableMonthlyIncome),
            ("cashFlow.totalIncome", totalIncome),
            ("cashFlow.necessaryExpenses", necessaryExpenses),
            ("cashFlow.discretionaryExpenses", discretionaryExpenses),
            ("cashFlow.monthlyDebtPayments", cashFlow.monthlyDebtPayments),
            ("cashFlow.totalExpenses", totalExpenses),
            ("cashFlow.netCashFlow", netCashFlow)
        ] {
            try metrics.append(Self.moneyMetric(id, money))
        }
    }

    private func appendHealthMetrics(
        from report: DeterministicAnalysisReport,
        to metrics: inout [AdvisorMetric]
    ) throws {
        guard case let .available(health) = report.portfolioAnalysis.financialHealth else {
            return
        }
        for result in health.metrics {
            guard case let .available(value) = result.value else { continue }
            let unit: AdvisorMetricUnit = result.unit == .months ? .months : .ratio
            try metrics.append(AdvisorMetric(
                id: Self.healthMetricID(result.id),
                value: Self.decimal(value),
                unit: unit
            ))
        }
    }

    private func appendReturnMetrics(
        from report: DeterministicAnalysisReport,
        to metrics: inout [AdvisorMetric]
    ) throws {
        if case let .available(result) = report.timeWeightedReturn,
           result.currency == report.snapshot.reportingCurrency,
           case let .available(value) = result.combinedReturn {
            try metrics.append(Self.ratioMetric("return.timeWeighted", value))
        }
        if case let .available(result) = report.moneyWeightedReturn,
           result.currency == report.snapshot.reportingCurrency,
           case let .available(value) = result.rate {
            try metrics.append(Self.ratioMetric("return.moneyWeighted", value))
        }
    }

    private func appendRiskMetrics(
        from report: DeterministicAnalysisReport,
        to metrics: inout [AdvisorMetric]
    ) throws {
        if case let .available(result) = report.volatility {
            if case let .available(value) = result.annualizedVolatility {
                try metrics.append(Self.ratioMetric("risk.volatility.annualized", value))
            }
            try metrics.append(Self.countMetric("risk.volatility.sampleCount", result.sampleCount))
            try metrics.append(Self.textMetric(
                "risk.volatility.frequency", Self.riskFrequencyID(result.frequency)
            ))
            try metrics.append(Self.textMetric(
                "risk.volatility.scope", Self.riskScopeID(result.scope)
            ))
            if let window = result.observationWindow {
                try metrics.append(Self.textMetric(
                    "risk.volatility.windowStart", Self.date(window.start)
                ))
                try metrics.append(Self.textMetric(
                    "risk.volatility.windowEnd", Self.date(window.end)
                ))
            }
        }
        if case let .available(result) = report.drawdown {
            if case let .available(value) = result.maximumDrawdown {
                try metrics.append(Self.ratioMetric("risk.drawdown.maximum", value))
            }
            try metrics.append(Self.countMetric(
                "risk.drawdown.observationCount", result.observationCount
            ))
            try metrics.append(Self.textMetric(
                "risk.drawdown.scope", Self.riskScopeID(result.scope)
            ))
            if let window = result.observationWindow {
                try metrics.append(Self.textMetric(
                    "risk.drawdown.windowStart", Self.date(window.start)
                ))
                try metrics.append(Self.textMetric(
                    "risk.drawdown.windowEnd", Self.date(window.end)
                ))
            }
        }
        if case let .available(result) = report.riskContribution,
           case let .available(contribution) = result.outcome {
            try metrics.append(Self.ratioMetric(
                "risk.contribution.portfolioVolatility",
                contribution.annualizedPortfolioVolatility
            ))
            if let count = result.effectiveSampleCount {
                try metrics.append(Self.countMetric("risk.contribution.sampleCount", count))
            }
        }
    }

    private func appendConcentrationMetrics(
        from report: DeterministicAnalysisReport,
        to metrics: inout [AdvisorMetric]
    ) throws {
        guard case let .available(result) = report.portfolioAnalysis.concentration else {
            return
        }
        if case let .available(value) = result.largestItemShare {
            try metrics.append(Self.ratioMetric("concentration.largestShare", value))
        }
        if case let .available(value) = result.hhi {
            try metrics.append(Self.ratioMetric("concentration.hhi", value))
        }
        try metrics.append(Self.countMetric(
            "concentration.positiveExposureCount", result.positiveExposureCount
        ))
    }

    private func appendStressMetrics(
        from report: DeterministicAnalysisReport,
        to metrics: inout [AdvisorMetric]
    ) throws {
        guard case let .available(result) = report.stressTest else { return }
        try appendStressHousehold(result.baseline, prefix: "stress.baseline", to: &metrics)
        try appendStressHousehold(result.stressed, prefix: "stress.stressed", to: &metrics)
        try appendStressMoney(result.impact.netWorthChange, id: "stress.impact.netWorthChange", to: &metrics)
        try appendStressMoney(result.impact.liquidityChange, id: "stress.impact.liquidityChange", to: &metrics)
        try appendStressMoney(
            result.impact.immediateLiquidityShortfall,
            id: "stress.impact.immediateLiquidityShortfall",
            to: &metrics
        )
        try appendStressMoney(result.impact.nominalGoalGap, id: "stress.impact.nominalGoalGap", to: &metrics)
        try appendStressDuration(
            result.impact.maximumSustainableDuration,
            id: "stress.impact.maximumSustainableDuration",
            to: &metrics
        )
        try appendStressDuration(
            result.impact.lifestyleRunway,
            id: "stress.impact.lifestyleRunway",
            to: &metrics
        )
        if case let .available(value) = result.impact.survivesScenarioDuration {
            try metrics.append(Self.textMetric(
                "stress.impact.survivesScenarioDuration", value ? "true" : "false"
            ))
        }
    }

    private func appendStressHousehold(
        _ household: StressHouseholdMetrics,
        prefix: String,
        to metrics: inout [AdvisorMetric]
    ) throws {
        try appendStressMoney(household.totalAssets, id: "\(prefix).totalAssets", to: &metrics)
        try appendStressMoney(household.totalLiabilities, id: "\(prefix).totalLiabilities", to: &metrics)
        try appendStressMoney(household.netWorth, id: "\(prefix).netWorth", to: &metrics)
        try appendStressMoney(household.liquidAssets, id: "\(prefix).liquidAssets", to: &metrics)
        try appendStressMoney(household.monthlyIncome, id: "\(prefix).monthlyIncome", to: &metrics)
        try appendStressMoney(household.necessaryExpenses, id: "\(prefix).necessaryExpenses", to: &metrics)
        try appendStressMoney(household.lifestyleExpenses, id: "\(prefix).lifestyleExpenses", to: &metrics)
        try appendStressMoney(household.monthlyDebtPayments, id: "\(prefix).monthlyDebtPayments", to: &metrics)
        if case let .available(value) = household.debtServicePressure {
            try metrics.append(Self.ratioMetric("\(prefix).debtServicePressure", value))
        }
    }

    private func appendStressMoney(
        _ value: StressMoneyValue,
        id: String,
        to metrics: inout [AdvisorMetric]
    ) throws {
        guard case let .available(money) = value else { return }
        try metrics.append(Self.moneyMetric(id, money))
    }

    private func appendStressDuration(
        _ value: StressDurationValue,
        id: String,
        to metrics: inout [AdvisorMetric]
    ) throws {
        switch value {
        case let .finite(months):
            try metrics.append(AdvisorMetric(id: id, value: Self.decimal(months), unit: .months))
        case .notDepleting:
            try metrics.append(Self.textMetric(id, "notDepleting"))
        case .unavailable:
            break
        }
    }

    private func appendQualityMetrics(
        from report: DeterministicAnalysisReport,
        to metrics: inout [AdvisorMetric]
    ) throws {
        for issue in report.snapshot.qualityIssues {
            Self.requireApproved(issue.severity)
            Self.requireApproved(issue.kind)
        }
        for (id, count) in [
            ("quality.severity.info.count", report.snapshot.qualityIssues.count {
                $0.severity == .info
            }),
            ("quality.severity.warning.count", report.snapshot.qualityIssues.count {
                $0.severity == .warning
            }),
            ("quality.severity.critical.count", report.snapshot.qualityIssues.count {
                $0.severity == .critical
            }),
            ("quality.kind.missingCost.count", report.snapshot.qualityIssues.count {
                $0.kind == .missingCost
            }),
            ("quality.kind.missingValuation.count", report.snapshot.qualityIssues.count {
                $0.kind == .missingValuation
            }),
            ("quality.kind.staleValuation.count", report.snapshot.qualityIssues.count {
                $0.kind == .staleValuation
            }),
            ("quality.kind.missingExchangeRate.count", report.snapshot.qualityIssues.count {
                $0.kind == .missingExchangeRate
            }),
            ("quality.kind.orphanValuation.count", report.snapshot.qualityIssues.count {
                $0.kind == .orphanValuation
            })
        ] {
            try metrics.append(Self.countMetric(id, count))
        }
    }

    private func allocationFacts(
        from report: DeterministicAnalysisReport
    ) throws -> [AdvisorAllocationFact] {
        guard case let .available(result) = report.portfolioAnalysis.rebalancing,
              case let .available(values) = result.outcome else { return [] }
        return try values.categories.map { metric in
            Self.requireApproved(metric.category)
            return try AdvisorAllocationFact(
                category: metric.category,
                currentWeight: Self.decimal(metric.currentWeight),
                minimumWeight: Self.decimal(metric.minimumWeight),
                targetWeight: Self.decimal(metric.targetWeight),
                maximumWeight: Self.decimal(metric.maximumWeight),
                status: Self.allocationStatusID(metric.status),
                adjustmentToBoundary: Self.decimal(metric.adjustmentToNearestBoundary.amount),
                adjustmentToTarget: Self.decimal(metric.adjustmentToTarget.amount)
            )
        }
    }

    private func goalFacts(
        from report: DeterministicAnalysisReport
    ) throws -> [AdvisorGoalFact] {
        guard case let .available(results) = report.portfolioAnalysis.goals else { return [] }
        let ordered = results.sorted(by: Self.goalPrecedes)
        var ordinalByKind: [GoalKind: Int] = [:]
        return try ordered.map { result in
            let goal = result.input.goal
            let kindID = Self.goalKindID(goal.kind)
            Self.requireApproved(goal.priority)
            let ordinal = (ordinalByKind[goal.kind] ?? 0) + 1
            ordinalByKind[goal.kind] = ordinal
            let values: (String?, String?, String)
            switch result.outcome {
            case let .available(projection):
                let fundingGap = Self.moneyValue(
                    projection.fundingGap,
                    reportingCurrency: report.snapshot.reportingCurrency
                )
                let contribution: String?
                switch projection.suggestedMonthlyContribution {
                case let .available(money):
                    contribution = Self.moneyValue(
                        money,
                        reportingCurrency: report.snapshot.reportingCurrency
                    )
                case .unavailable:
                    contribution = nil
                }
                let planStatus: String
                switch projection.currentPlan {
                case let .available(plan): planStatus = Self.goalStatusID(plan.status)
                case let .unavailable(reason): planStatus = Self.goalPlanGapID(reason)
                }
                values = (fundingGap, contribution, planStatus)
            case .unavailable:
                values = (nil, nil, "projectionUnavailable")
            }
            return try AdvisorGoalFact(
                id: "goal:\(kindID):\(ordinal)",
                kind: goal.kind,
                priority: goal.priority,
                targetDate: goal.targetDate,
                fundingGap: values.0,
                suggestedMonthlyContribution: values.1,
                planStatus: values.2
            )
        }
    }

    private static func goalPrecedes(
        _ lhs: GoalProjectionResult,
        _ rhs: GoalProjectionResult
    ) -> Bool {
        let left = lhs.input.goal
        let right = rhs.input.goal
        let leftKind = goalKindID(left.kind)
        let rightKind = goalKindID(right.kind)
        if leftKind != rightKind {
            return leftKind < rightKind
        }
        let leftPriority = goalPriorityRank(left.priority)
        let rightPriority = goalPriorityRank(right.priority)
        if leftPriority != rightPriority {
            return leftPriority < rightPriority
        }
        if left.targetDate != right.targetDate {
            return (left.targetDate.year, left.targetDate.month, left.targetDate.day)
                < (right.targetDate.year, right.targetDate.month, right.targetDate.day)
        }
        return left.id.uuidString.lowercased() < right.id.uuidString.lowercased()
    }

    private static func moneyValue(
        _ money: Money,
        reportingCurrency: Currency
    ) -> String? {
        guard money.currency == reportingCurrency else { return nil }
        return decimal(money.amount)
    }

    private static func confidenceCeiling(
        for report: DeterministicAnalysisReport
    ) -> Double {
        let completeness: Double = switch report.status {
        case .complete: 0.8
        case .partial: 0.6
        case .degraded: 0.35
        }
        let hasCriticalMissingValuationOrFX = report.snapshot.qualityIssues.contains {
            $0.severity == .critical
                && ($0.kind == .missingValuation || $0.kind == .missingExchangeRate)
        }
        let freshness: Double
        if hasCriticalMissingValuationOrFX {
            freshness = 0.35
        } else if report.snapshot.qualityIssues.contains(where: { $0.kind == .staleValuation }) {
            freshness = 0.5
        } else {
            freshness = 0.8
        }
        let consistency: Double
        if report.dataGaps.isEmpty {
            consistency = 0.8
        } else if report.dataGaps.contains(where: {
            $0.reason == .calculationUnavailable || $0.section == .stressTest
        }) {
            consistency = 0.5
        } else {
            consistency = 0.6
        }
        return min(completeness, freshness, consistency)
    }

    private static func dataGapID(_ gap: AnalysisReportDataGap) -> String {
        "report.\(reportSectionID(gap.section)).\(reportGapReasonID(gap.reason))"
    }

    private static func healthMetricID(_ id: FinancialHealthMetricID) -> String {
        switch id {
        case .emergencyFundMonths: "health.emergencyFundMonths"
        case .debtRatio: "health.debtRatio"
        case .debtServicePressure: "health.debtServicePressure"
        case .savingsRate: "health.savingsRate"
        }
    }

    private static func requireApproved(_ severity: DataQualitySeverity) {
        switch severity {
        case .info, .warning, .critical: ()
        }
    }

    private static func requireApproved(_ kind: DataQualityIssueKind) {
        switch kind {
        case .missingCost, .missingValuation, .staleValuation,
             .missingExchangeRate, .orphanValuation: ()
        }
    }

    private static func assetCategoryID(_ category: AssetCategory) -> String {
        switch category {
        case .cash: "cash"
        case .deposit: "deposit"
        case .stock: "stock"
        case .fund: "fund"
        case .wealthManagement: "wealthManagement"
        case .bond: "bond"
        case .realEstate: "realEstate"
        case .insuranceCashValue: "insuranceCashValue"
        case .pension: "pension"
        case .other: "other"
        }
    }

    private static func requireApproved(_ category: AssetCategory) {
        _ = assetCategoryID(category)
    }

    private static func requireApproved(_ priority: ActionPlanPriority) {
        switch priority {
        case .low, .medium, .high, .critical: ()
        }
    }

    private static func riskFrequencyID(_ frequency: RiskSamplingFrequency) -> String {
        switch frequency {
        case .tradingDaily: "tradingDaily"
        case .weekly: "weekly"
        case .monthly: "monthly"
        }
    }

    private static func riskScopeID(_ scope: RiskSeriesScope) -> String {
        switch scope {
        case .marketPricedAssets: "marketPricedAssets"
        case .wholePortfolioSynchronizedValuations: "wholePortfolioSynchronizedValuations"
        }
    }

    private static func allocationStatusID(_ status: AllocationRangeStatus) -> String {
        switch status {
        case .belowMinimum: "belowMinimum"
        case .withinRange: "withinRange"
        case .aboveMaximum: "aboveMaximum"
        }
    }

    private static func goalKindID(_ kind: GoalKind) -> String {
        switch kind {
        case .emergencyFund: "emergencyFund"
        case .housing: "housing"
        case .education: "education"
        case .retirement: "retirement"
        case .majorPurchase: "majorPurchase"
        case .custom: "custom"
        }
    }

    private static func requireApproved(_ priority: GoalPriority) {
        _ = goalPriorityRank(priority)
    }

    private static func goalPriorityRank(_ priority: GoalPriority) -> Int {
        switch priority {
        case .low: 0
        case .medium: 1
        case .high: 2
        case .critical: 3
        }
    }

    private static func goalStatusID(_ status: GoalAttainmentStatus) -> String {
        switch status {
        case .alreadyFunded: "alreadyFunded"
        case .onTrack: "onTrack"
        case .withinAcceptableDelay: "withinAcceptableDelay"
        case .offTrack: "offTrack"
        case .stalled: "stalled"
        case .overdue: "overdue"
        }
    }

    private static func goalPlanGapID(_ reason: GoalPlanUnavailableReason) -> String {
        switch reason {
        case .missingFundingPlan: "missingFundingPlan"
        }
    }

    private static func reportSectionID(_ section: AnalysisReportSectionID) -> String {
        switch section {
        case .financialHealth: "financialHealth"
        case .profitLoss: "profitLoss"
        case .concentration: "concentration"
        case .goals: "goals"
        case .rebalancing: "rebalancing"
        case .timeWeightedReturn: "timeWeightedReturn"
        case .moneyWeightedReturn: "moneyWeightedReturn"
        case .volatility: "volatility"
        case .drawdown: "drawdown"
        case .riskContribution: "riskContribution"
        case .stressTest: "stressTest"
        }
    }

    private static func reportGapReasonID(_ reason: AnalysisReportDataGapReason) -> String {
        switch reason {
        case .notProvided: "notProvided"
        case .calculationUnavailable: "calculationUnavailable"
        case .containsDataGaps: "containsDataGaps"
        }
    }

    private static func moneyMetric(_ id: String, _ money: Money) throws -> AdvisorMetric {
        try AdvisorMetric(id: id, value: decimal(money.amount), unit: .money)
    }

    private static func ratioMetric(_ id: String, _ value: Decimal) throws -> AdvisorMetric {
        try AdvisorMetric(id: id, value: decimal(value), unit: .ratio)
    }

    private static func countMetric(_ id: String, _ value: Int) throws -> AdvisorMetric {
        try AdvisorMetric(id: id, value: String(value), unit: .count)
    }

    private static func textMetric(_ id: String, _ value: String) throws -> AdvisorMetric {
        try AdvisorMetric(id: id, value: value, unit: .text)
    }

    private static func decimal(_ value: Decimal) -> String {
        guard value != .zero else { return "0" }
        var value = value
        return NSDecimalString(&value, locale)
    }

    private static func date(_ value: Date) -> String {
        let components = BusinessDateValidator.supportedComponents(
            for: value,
            calendar: BusinessDateValidator.utcGregorianCalendar()
        )!
        return String(format: "%04d-%02d-%02d", components.year, components.month, components.day)
    }
}
