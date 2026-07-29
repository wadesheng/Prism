import Foundation

public struct PeriodicReportGenerator: Sendable {
    private let timeZone: TimeZone

    public init(timeZone: TimeZone = .current) {
        self.timeZone = timeZone
    }

    public func generate(
        kind: PeriodicReportKind,
        ledger: LedgerSnapshot,
        generatedAt: Date,
        baseline: PeriodicReport?,
        monthEndBaseline:
            MonthEndFinancialBaseline? = nil
    ) throws -> PeriodicReport {
        guard BusinessDateValidator.isSupportedUTCInstant(generatedAt),
              generatedAt >= ledger.updatedAt else {
            throw PeriodicReportError.invalidGeneratedAt
        }
        if let baseline, baseline.kind != kind {
            throw PeriodicReportError.baselineKindMismatch
        }
        if let baseline, baseline.reportingCurrency != ledger.reportingCurrency {
            throw PeriodicReportError.baselineCurrencyMismatch
        }
        if let baseline, baseline.generatedAt >= generatedAt {
            throw PeriodicReportError.baselineNotEarlier
        }
        if let monthEndBaseline {
            guard kind == .monthly,
                  monthEndBaseline.reportingCurrency
                    == ledger.reportingCurrency,
                  monthEndBaseline.createdAt <= generatedAt else {
                throw PeriodicReportError
                    .baselineCurrencyMismatch
            }
        }
        let period = try monthEndBaseline.map {
            try PeriodicReportPeriod(
                start: FinancialDate(
                    year: $0.cutoff.year,
                    month: $0.cutoff.month,
                    day: 1
                ),
                end: $0.cutoff
            )
        } ?? period(
            kind: kind,
            generatedAt: generatedAt
        )
        if let baseline,
           !financialReviewDatePrecedes(
               baseline.period.end,
               period.start
           ) {
            throw PeriodicReportError
                .baselineNotEarlier
        }
        let analysis = try AnalysisPipeline().run(
            ledger: ledger,
            referenceDate: generatedAt,
            staleAfterDays: 30,
            evidence: .empty
        )
        let totals = monthEndBaseline.map {
            (
                assets: Optional(
                    $0.coverage.convertedAssetValue
                ),
                liabilities: Optional(
                    $0.coverage.convertedLiabilityValue
                ),
                netWorth: Optional($0.coverage.netWorth)
            )
        } ?? totals(
            ledger: ledger,
            generatedAt: generatedAt
        )
        let health = healthFacts(analysis.portfolioAnalysis.financialHealth)
        let goals = try ledger.analysisInputState.goals.filter { !$0.isArchived }.map {
            try PeriodicGoalFact(
                goalID: $0.id,
                name: boundedText($0.name),
                kind: $0.kind,
                preparedAmount: $0.preparedAmount,
                targetAmount: $0.targetAmount,
                targetDate: $0.targetDate,
                priority: $0.priority
            )
        }.sorted { $0.goalID.uuidString < $1.goalID.uuidString }
        let allocations = try allocationFacts(analysis.portfolioAnalysis.rebalancing)
        let quality = PeriodicDataQualitySummary(issues: analysis.snapshot.qualityIssues)
        let generatedFinancialDate =
            try financialDate(generatedAt)
        let cashSafetyAvailability =
            CashSafetyForecastSelector()
                .availability(
                    in: ledger,
                    analysisDate:
                        generatedFinancialDate
                )
        let cashSafetyForecast:
            CashSafetyForecast?
        let cashSafetyIsIncomplete:
            Bool
        if case let .current(forecast) =
            cashSafetyAvailability,
           forecast.createdAt <= generatedAt {
            cashSafetyForecast = forecast
            cashSafetyIsIncomplete = false
        } else {
            cashSafetyForecast = nil
            if case .incomplete =
                cashSafetyAvailability {
                cashSafetyIsIncomplete = true
            } else {
                cashSafetyIsIncomplete = false
            }
        }
        let cashSafetyFact = cashSafetyForecast.map(
            PeriodicCashSafetyFact.init
        )
        let candidateLongTermProjection = ledger
            .longTermWealthHistory
            .primaryScenarioVersionID.flatMap {
                primaryID in
                ledger.longTermWealthHistory
                    .projections.reversed().first {
                        $0.scenarioVersionID == primaryID
                            && $0.generatedAt
                                <= generatedAt
                    }
            }
        let longTermProjectionIsIncomplete =
            candidateLongTermProjection?
                .hasBlockingEvidenceGaps
                == true
        let longTermProjection =
            longTermProjectionIsIncomplete
                ? nil
                : candidateLongTermProjection
        let longTermComparisonMode:
            LongTermComparisonMode?
        if let previous = baseline?.longTermFact,
           let current = longTermProjection {
            if previous.baselineID == current.baselineID,
               previous.scenarioVersionID
                    != current.scenarioVersionID {
                longTermComparisonMode =
                    .assumptionChange
            } else if previous.scenarioVersionID
                        == current.scenarioVersionID,
                      previous.baselineID
                        != current.baselineID {
                longTermComparisonMode =
                    .financialFactChange
            } else {
                longTermComparisonMode = nil
            }
        } else {
            longTermComparisonMode = nil
        }
        let longTermFact = longTermProjection.map {
            PeriodicLongTermFact(
                $0,
                comparisonMode:
                    longTermComparisonMode
            )
        }
        let snapshot = PeriodicReportSnapshot(
            totalAssets: totals.assets,
            totalLiabilities: totals.liabilities,
            netWorth: totals.netWorth,
            netCashFlow: health.netCashFlow,
            emergencyFundMonths: health.emergencyFundMonths,
            goals: goals,
            allocations: allocations,
            dataQuality: quality,
            riskProfile: try ledger.analysisInputState.riskProfileVersion.map(
                PeriodicRiskProfileFact.init
            )
        )
        let comparison = baseline.map {
            PeriodicReportComparison.derive(current: snapshot, baseline: $0)
        }
        var gaps: Set<PeriodicReportDataGap> = []
        if baseline == nil { gaps.insert(.baselineMissing) }
        else { gaps.insert(.changeAttributionUnavailable) }
        if kind == .monthly, monthEndBaseline == nil {
            gaps.insert(.monthEndBaselineMissing)
        }
        if monthEndBaseline?.status == .incomplete {
            gaps.insert(.monthEndBaselineIncomplete)
        }
        if totals.netWorth == nil { gaps.insert(.netWorthUnavailable) }
        if health.netCashFlow == nil { gaps.insert(.cashFlowMissing) }
        if health.emergencyFundMonths == nil { gaps.insert(.emergencyFundUnavailable) }
        if allocations.isEmpty { gaps.insert(.allocationUnavailable) }
        if kind == .annual, snapshot.riskProfile == nil { gaps.insert(.riskProfileMissing) }
        if kind != .monthly { gaps.insert(.planExecutionEvidenceMissing) }
        if quality.criticalCount > 0 { gaps.insert(.criticalDataQuality) }
        if analysis.snapshot.qualityIssues.contains(where: { $0.kind == .staleValuation }) {
            gaps.insert(.staleData)
        }
        if cashSafetyIsIncomplete {
            gaps.insert(
                .cashSafetyForecastIncomplete
            )
        } else if (
            !ledger.expectedCashEventHistory
                .latest.isEmpty
                || !ledger.cashSafetyForecastHistory
                    .forecasts.isEmpty
        ),
           cashSafetyForecast == nil {
            gaps.insert(.cashSafetyForecastMissing)
        }
        if cashSafetyForecast?.gaps.isEmpty == false {
            gaps.insert(
                .cashSafetyForecastIncomplete
            )
        }
        if ledger.longTermWealthHistory
            .primaryScenarioVersionID != nil,
           candidateLongTermProjection == nil {
            gaps.insert(.longTermProjectionMissing)
        }
        if longTermProjectionIsIncomplete {
            gaps.insert(.longTermProjectionIncomplete)
        }
        let orderedGaps = gaps.sorted { $0.rawValue < $1.rawValue }
        let status: PeriodicReportStatus
        if totals.netWorth == nil || quality.criticalCount > 0 {
            status = .supplementRequired
        } else if orderedGaps.isEmpty {
            status = .complete
        } else {
            status = .partial
        }
        let key = periodKey(kind: kind, period: period)
        let milliseconds = Int64((generatedAt.timeIntervalSince1970 * 1_000).rounded(.towardZero))
        return try PeriodicReport(
            id: "\(kind.rawValue):\(key):r\(ledger.revision):t\(milliseconds)",
            kind: kind,
            period: period,
            generatedAt: generatedAt,
            sourceLedgerRevision: ledger.revision,
            reportingCurrency: ledger.reportingCurrency,
            monthEndBaselineID: monthEndBaseline?.id,
            cashSafetyFact: cashSafetyFact,
            longTermFact: longTermFact,
            snapshot: snapshot,
            comparison: comparison,
            dataGaps: orderedGaps,
            status: status
        )
    }

    private func financialDate(
        _ date: Date
    ) throws -> FinancialDate {
        guard let financialDate =
                FinancialDate.businessDate(
                    from: date,
                    timeZone: timeZone
                ) else {
            throw PeriodicReportError
                .invalidGeneratedAt
        }
        return financialDate
    }

    func period(
        kind: PeriodicReportKind,
        generatedAt: Date
    ) throws -> PeriodicReportPeriod {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let components = BusinessDateValidator.supportedComponents(
            for: generatedAt,
            calendar: calendar
        ) else { throw PeriodicReportError.invalidGeneratedAt }
        let startMonth: Int
        switch kind {
        case .monthly: startMonth = components.month
        case .quarterly: startMonth = ((components.month - 1) / 3) * 3 + 1
        case .annual: startMonth = 1
        }
        return try PeriodicReportPeriod(
            start: FinancialDate(year: components.year, month: startMonth, day: 1),
            end: FinancialDate(
                year: components.year,
                month: components.month,
                day: components.day
            )
        )
    }

    private func periodKey(
        kind: PeriodicReportKind,
        period: PeriodicReportPeriod
    ) -> String {
        switch kind {
        case .monthly:
            String(format: "%04d-%02d", period.start.year, period.start.month)
        case .quarterly:
            "\(period.start.year)-Q\(((period.start.month - 1) / 3) + 1)"
        case .annual:
            "\(period.start.year)"
        }
    }

    private func totals(
        ledger: LedgerSnapshot,
        generatedAt: Date
    ) -> (assets: Money?, liabilities: Money?, netWorth: Money?) {
        do {
            let portfolio = try Portfolio(
                assets: ledger.portfolio.assets,
                liabilities: ledger.portfolio.liabilities,
                valuations: ledger.portfolio.valuations.filter { $0.asOf <= generatedAt }
            )
            let book = try ExchangeRateBook(
                rates: ledger.exchangeRateBook.rates.filter { $0.asOf <= generatedAt },
                snapshotDate: generatedAt
            )
            let assets = try portfolio.assetsTotal(
                in: ledger.reportingCurrency,
                using: book
            )
            let liabilities = try portfolio.liabilitiesTotal(
                in: ledger.reportingCurrency,
                using: book
            )
            return (assets, liabilities, try assets.subtracting(liabilities))
        } catch {
            return (nil, nil, nil)
        }
    }

    private func healthFacts(
        _ section: PortfolioAnalysisSection<FinancialHealthReport>
    ) -> (netCashFlow: Money?, emergencyFundMonths: Decimal?) {
        guard case let .available(report) = section else { return (nil, nil) }
        let emergency = report.metrics.first(where: { $0.id == .emergencyFundMonths })
        let cashFlow = report.metrics.first(where: { $0.id == .savingsRate }).flatMap {
            if case let .available(money) = $0.numerator { return money }
            return nil
        }
        let months: Decimal? = emergency.flatMap {
            if case let .available(value) = $0.value { return value }
            return nil
        }
        return (cashFlow, months)
    }

    private func allocationFacts(
        _ section: PortfolioAnalysisSection<RebalancingResult>
    ) throws -> [PeriodicAllocationFact] {
        guard case let .available(result) = section,
              case let .available(metrics) = result.outcome else { return [] }
        return try metrics.categories.map {
            try PeriodicAllocationFact(
                category: $0.category,
                currentValue: $0.currentValue,
                currentWeight: $0.currentWeight,
                minimumWeight: $0.minimumWeight,
                targetWeight: $0.targetWeight,
                maximumWeight: $0.maximumWeight,
                minimumValue: $0.minimumValue,
                targetValue: $0.targetValue,
                maximumValue: $0.maximumValue,
                status: $0.status,
                adjustmentToNearestBoundary: $0.adjustmentToNearestBoundary,
                adjustmentToTarget: $0.adjustmentToTarget
            )
        }
    }

    private func boundedText(_ value: String, maximumUTF8Bytes: Int = 512) -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.utf8.count > maximumUTF8Bytes else { return normalized }
        var result = ""
        for character in normalized {
            let candidate = result + String(character)
            guard candidate.utf8.count <= maximumUTF8Bytes else { break }
            result = candidate
        }
        return result
    }
}
