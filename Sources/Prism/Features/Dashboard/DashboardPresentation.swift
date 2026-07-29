import Foundation

public enum DashboardCoveredValue: Equatable, Sendable {
    case complete(Money)
    case partial(Money)
    case unavailable
}

struct DashboardCoverageSummary: Equatable, Sendable {
    let includedCount: Int
    let totalCount: Int
    let excludedCount: Int
    let missingValuationCount: Int
    let missingExchangeRateCount: Int
    let calculationFailureCount: Int
}

public struct DashboardAssetCoverage: Equatable, Sendable {
    public let activeAssetCount: Int
    public let includedAssetIDs: Set<UUID>
    public let missingValuationAssetIDs: Set<UUID>
    public let missingExchangeRateAssetIDs: Set<UUID>
    public let calculationFailedAssetIDs: Set<UUID>
    public let coveredValue: Money

    public var excludedAssetCount: Int {
        activeAssetCount - includedAssetIDs.count
    }

    public var isComplete: Bool {
        includedAssetIDs.count == activeAssetCount
            && missingValuationAssetIDs.isEmpty
            && missingExchangeRateAssetIDs.isEmpty
            && calculationFailedAssetIDs.isEmpty
    }

    public var value: DashboardCoveredValue {
        if isComplete { return .complete(coveredValue) }
        if !includedAssetIDs.isEmpty { return .partial(coveredValue) }
        return .unavailable
    }

    var summary: DashboardCoverageSummary {
        DashboardCoverageSummary(
            includedCount: includedAssetIDs.count,
            totalCount: activeAssetCount,
            excludedCount: excludedAssetCount,
            missingValuationCount: missingValuationAssetIDs.count,
            missingExchangeRateCount: missingExchangeRateAssetIDs.count,
            calculationFailureCount: calculationFailedAssetIDs.count
        )
    }
}

public struct DashboardLiabilityCoverage: Equatable, Sendable {
    public let activeLiabilityCount: Int
    public let includedLiabilityIDs: Set<UUID>
    public let missingExchangeRateLiabilityIDs: Set<UUID>
    public let calculationFailedLiabilityIDs: Set<UUID>
    public let coveredValue: Money

    public var excludedLiabilityCount: Int {
        activeLiabilityCount - includedLiabilityIDs.count
    }

    public var isComplete: Bool {
        includedLiabilityIDs.count == activeLiabilityCount
            && missingExchangeRateLiabilityIDs.isEmpty
            && calculationFailedLiabilityIDs.isEmpty
    }

    public var value: DashboardCoveredValue {
        if isComplete { return .complete(coveredValue) }
        if !includedLiabilityIDs.isEmpty { return .partial(coveredValue) }
        return .unavailable
    }

    var summary: DashboardCoverageSummary {
        DashboardCoverageSummary(
            includedCount: includedLiabilityIDs.count,
            totalCount: activeLiabilityCount,
            excludedCount: excludedLiabilityCount,
            missingValuationCount: 0,
            missingExchangeRateCount: missingExchangeRateLiabilityIDs.count,
            calculationFailureCount: calculationFailedLiabilityIDs.count
        )
    }
}

public enum DashboardNetWorthUnavailableReason: Equatable, Sendable {
    case assetCoverageIncomplete
    case liabilityCoverageIncomplete
    case multipleCoverageGaps
    case calculationFailed
}

public enum DashboardNetWorthPresentation: Equatable, Sendable {
    case available(Money)
    case unavailable(DashboardNetWorthUnavailableReason)
}

public struct DashboardComparableNetWorthChange: Equatable, Sendable {
    public let value: Money
    public let baselineReportID: String
    public let baselineDate: Date
    public let periodStart: Date
    public let periodEnd: Date
}

public enum DashboardComparableChangeUnavailableReason: Equatable, Sendable {
    case noCompatibleBaseline
    case currentNetWorthUnavailable
    case calculationFailed
}

public enum DashboardComparableChangePresentation: Equatable, Sendable {
    case available(DashboardComparableNetWorthChange)
    case unavailable(DashboardComparableChangeUnavailableReason)
}

public enum DashboardAllocationPresentation: Equatable, Sendable {
    case available([DashboardAllocation])
    case unavailableDueToCoverage

    var availableValue: [DashboardAllocation]? {
        guard case .available(let value) = self else { return nil }
        return value
    }
}

public enum DashboardQualityPresentation: Equatable, Sendable {
    case available(criticalCount: Int, warningCount: Int)
    case unavailable
}

public struct DashboardReviewDueSummary: Equatable, Sendable {
    public let count: Int
    public let earliest: ReviewDueFact?
}

public struct DashboardCashSafetySummary:
    Equatable,
    Sendable
{
    public let forecastID: UUID
    public let minimumLowerBalance: Money
    public let minimumUpperBalance: Money
    public let earliestShortfallDate: FinancialDate?
    public let affectedAccountCount: Int
}

public enum DashboardLongTermCoverageStatus:
    Equatable,
    Sendable
{
    case covered
    case shortfall(Int)
    case contributionGap(Money)
    case incomplete
    case notGenerated
}

public struct DashboardLongTermSummary:
    Equatable,
    Sendable
{
    public let scenarioVersionID: UUID
    public let scenarioName: String
    public let baselineCutoff: FinancialDate
    public let status:
        DashboardLongTermCoverageStatus
}

public struct DashboardPresentation: Equatable, Sendable {
    public let assets: DashboardAssetCoverage
    public let liabilities: DashboardLiabilityCoverage
    public let netWorth: DashboardNetWorthPresentation
    public let comparableChange: DashboardComparableChangePresentation
    public let quality: DashboardQualityPresentation
    public let reviewDue: DashboardReviewDueSummary
    public let cashSafety:
        DashboardCashSafetySummary?
    public let cashSafetyAttention:
        DashboardCashSafetyAttention?
    public var cashSafetyNeedsRecalculation:
        Bool {
        cashSafetyAttention != nil
    }
    public let longTerm: DashboardLongTermSummary?
    public let allocation: DashboardAllocationPresentation
    public let activeAccountCount: Int
    public let unassignedAssetCount: Int
    public let updatedAt: Date
    public let isEmpty: Bool
}

public enum DashboardCashSafetyAttention:
    Equatable,
    Sendable
{
    case stale
    case incomplete(gapCount: Int)
}

public struct DashboardAllocation: Identifiable, Equatable, Sendable {
    public var id: AssetCategory { category }
    public let category: AssetCategory
    public let value: Money
}

public struct DashboardPresenter: Sendable {
    public init() {}

    public func present(_ snapshot: LedgerSnapshot, referenceDate: Date) -> DashboardPresentation {
        let latestValuations = snapshot.portfolio.valuations
            .filter { $0.asOf <= snapshot.updatedAt }
            .reduce(into: [UUID: Valuation]()) { latest, valuation in
                if let existing = latest[valuation.assetID], existing.asOf >= valuation.asOf {
                    return
                }
                latest[valuation.assetID] = valuation
            }
        let exchangeRateBook = try? ExchangeRateBook(
            rates: snapshot.exchangeRateBook.rates,
            snapshotDate: snapshot.updatedAt
        )
        let assetResult = assetCoverage(
            snapshot: snapshot,
            latestValuations: latestValuations,
            exchangeRateBook: exchangeRateBook
        )
        let liabilities = liabilityCoverage(
            snapshot: snapshot,
            exchangeRateBook: exchangeRateBook
        )
        let netWorth = netWorth(assets: assetResult.coverage, liabilities: liabilities)
        let quality = quality(
            snapshot: snapshot,
            referenceDate: referenceDate,
            exchangeRateBook: exchangeRateBook
        )
        let dueReviews = ReviewCadenceEvaluator().dueReviews(
            ledger: snapshot,
            referenceDate: referenceDate,
            timeZone: .current
        )
        let allocation: DashboardAllocationPresentation = if assetResult.coverage.isComplete {
            .available(assetResult.categoryTotals.map(DashboardAllocation.init(category:value:)).sorted {
                if $0.value.amount != $1.value.amount { return $0.value.amount > $1.value.amount }
                return $0.category.rawValue < $1.category.rawValue
            })
        } else {
            .unavailableDueToCoverage
        }
        let cashSafetyAvailability =
            CashSafetyForecastSelector()
                .availability(
                    in: snapshot,
                    referenceDate: referenceDate
                )

        return DashboardPresentation(
            assets: assetResult.coverage,
            liabilities: liabilities,
            netWorth: netWorth,
            comparableChange: comparableChange(snapshot: snapshot, netWorth: netWorth),
            quality: quality,
            reviewDue: DashboardReviewDueSummary(
                count: dueReviews.count,
                earliest: dueReviews.first
            ),
            cashSafety: cashSafety(
                cashSafetyAvailability
            ),
            cashSafetyAttention:
                cashSafetyAttention(
                    cashSafetyAvailability
                ),
            longTerm: longTerm(snapshot),
            allocation: allocation,
            activeAccountCount: snapshot.accounts.count { !$0.isArchived },
            unassignedAssetCount: snapshot.portfolio.activeAssets.count { $0.accountID == nil },
            updatedAt: snapshot.updatedAt,
            isEmpty: snapshot.portfolio.activeAssets.isEmpty
                && snapshot.portfolio.activeLiabilities.isEmpty
        )
    }

    private func cashSafety(
        _ availability:
            CashSafetyForecastAvailability
    ) -> DashboardCashSafetySummary? {
        guard case let .current(forecast) =
                availability else {
            return nil
        }
        return DashboardCashSafetySummary(
            forecastID: forecast.id,
            minimumLowerBalance:
                forecast.minimumLowerBalance,
            minimumUpperBalance:
                forecast.minimumUpperBalance,
            earliestShortfallDate:
                forecast.earliestShortfallDate,
            affectedAccountCount:
                forecast.accountForecasts.count {
                    $0.earliestShortfallDate != nil
                }
        )
    }

    private func cashSafetyAttention(
        _ availability:
            CashSafetyForecastAvailability
    ) -> DashboardCashSafetyAttention? {
        switch availability {
        case .stale:
            return .stale
        case .incomplete(let forecast):
            return .incomplete(
                gapCount: forecast.gaps.count
            )
        case .current, .missing:
            return nil
        }
    }

    private func longTerm(
        _ snapshot: LedgerSnapshot
    ) -> DashboardLongTermSummary? {
        guard let primaryID = snapshot
                .longTermWealthHistory
                .primaryScenarioVersionID,
              let scenario = snapshot
                .longTermWealthHistory.scenarios.first(
                    where: { $0.id == primaryID }
              ) else {
            return nil
        }
        guard let projection = snapshot
            .longTermWealthHistory.projections.reversed()
            .first(where: {
                $0.scenarioVersionID == primaryID
            }) else {
            return DashboardLongTermSummary(
                scenarioVersionID: primaryID,
                scenarioName: scenario.name,
                baselineCutoff:
                    scenario.baselineCutoff,
                status: .notGenerated
            )
        }
        let status: DashboardLongTermCoverageStatus
        if projection.hasBlockingEvidenceGaps {
            status = .incomplete
        } else if let coverage = snapshot
            .longTermWealthHistory.fundingCoverage.last(
                where: {
                    $0.projectionID == projection.id
                }
            ),
            coverage.status == .solved,
            let additional =
                coverage.additionalMonthlyUpperBound,
            additional.amount > .zero {
            status = .contributionGap(additional)
        } else if let year =
            projection.earliestShortfallYear {
            status = .shortfall(year)
        } else {
            status = .covered
        }
        return DashboardLongTermSummary(
            scenarioVersionID: primaryID,
            scenarioName: scenario.name,
            baselineCutoff:
                projection.baselineCutoff,
            status: status
        )
    }

    private func assetCoverage(
        snapshot: LedgerSnapshot,
        latestValuations: [UUID: Valuation],
        exchangeRateBook: ExchangeRateBook?
    ) -> (coverage: DashboardAssetCoverage, categoryTotals: [AssetCategory: Money]) {
        var total = Money.zero(currency: snapshot.reportingCurrency)
        var included: Set<UUID> = []
        var missingValuation: Set<UUID> = []
        var missingExchangeRate: Set<UUID> = []
        var calculationFailed: Set<UUID> = []
        var categoryTotals: [AssetCategory: Money] = [:]

        for asset in snapshot.portfolio.activeAssets {
            guard let valuation = latestValuations[asset.id] else {
                missingValuation.insert(asset.id)
                continue
            }
            do {
                let converted = try convert(
                    valuation.value,
                    to: snapshot.reportingCurrency,
                    using: exchangeRateBook
                )
                let nextTotal = try total.adding(converted)
                let nextCategoryTotal = try categoryTotals[
                    asset.category,
                    default: .zero(currency: snapshot.reportingCurrency)
                ].adding(converted)
                total = nextTotal
                categoryTotals[asset.category] = nextCategoryTotal
                included.insert(asset.id)
            } catch ExchangeRateBookError.missingRate {
                missingExchangeRate.insert(asset.id)
            } catch {
                calculationFailed.insert(asset.id)
            }
        }

        return (
            DashboardAssetCoverage(
                activeAssetCount: snapshot.portfolio.activeAssets.count,
                includedAssetIDs: included,
                missingValuationAssetIDs: missingValuation,
                missingExchangeRateAssetIDs: missingExchangeRate,
                calculationFailedAssetIDs: calculationFailed,
                coveredValue: total
            ),
            categoryTotals
        )
    }

    private func liabilityCoverage(
        snapshot: LedgerSnapshot,
        exchangeRateBook: ExchangeRateBook?
    ) -> DashboardLiabilityCoverage {
        var total = Money.zero(currency: snapshot.reportingCurrency)
        var included: Set<UUID> = []
        var missingExchangeRate: Set<UUID> = []
        var calculationFailed: Set<UUID> = []

        for liability in snapshot.portfolio.activeLiabilities {
            do {
                let converted = try convert(
                    liability.balance,
                    to: snapshot.reportingCurrency,
                    using: exchangeRateBook
                )
                total = try total.adding(converted)
                included.insert(liability.id)
            } catch ExchangeRateBookError.missingRate {
                missingExchangeRate.insert(liability.id)
            } catch {
                calculationFailed.insert(liability.id)
            }
        }

        return DashboardLiabilityCoverage(
            activeLiabilityCount: snapshot.portfolio.activeLiabilities.count,
            includedLiabilityIDs: included,
            missingExchangeRateLiabilityIDs: missingExchangeRate,
            calculationFailedLiabilityIDs: calculationFailed,
            coveredValue: total
        )
    }

    private func netWorth(
        assets: DashboardAssetCoverage,
        liabilities: DashboardLiabilityCoverage
    ) -> DashboardNetWorthPresentation {
        switch (assets.isComplete, liabilities.isComplete) {
        case (false, false): return .unavailable(.multipleCoverageGaps)
        case (false, true): return .unavailable(.assetCoverageIncomplete)
        case (true, false): return .unavailable(.liabilityCoverageIncomplete)
        case (true, true):
            do {
                return .available(try assets.coveredValue.subtracting(liabilities.coveredValue))
            } catch {
                return .unavailable(.calculationFailed)
            }
        }
    }

    private func comparableChange(
        snapshot: LedgerSnapshot,
        netWorth: DashboardNetWorthPresentation
    ) -> DashboardComparableChangePresentation {
        guard let baseline = snapshot.reportHistory.reports.reversed().first(where: {
            $0.reportingCurrency == snapshot.reportingCurrency
                && $0.formulaVersion == PeriodicReport.formulaVersion
                && $0.generatedAt < snapshot.updatedAt
                && $0.snapshot.netWorth != nil
        }), let baselineNetWorth = baseline.snapshot.netWorth else {
            return .unavailable(.noCompatibleBaseline)
        }
        guard case .available(let currentNetWorth) = netWorth else {
            return .unavailable(.currentNetWorthUnavailable)
        }
        do {
            return .available(DashboardComparableNetWorthChange(
                value: try currentNetWorth.subtracting(baselineNetWorth),
                baselineReportID: baseline.id,
                baselineDate: baseline.generatedAt,
                periodStart: baseline.generatedAt,
                periodEnd: snapshot.updatedAt
            ))
        } catch {
            return .unavailable(.calculationFailed)
        }
    }

    private func quality(
        snapshot: LedgerSnapshot,
        referenceDate: Date,
        exchangeRateBook: ExchangeRateBook?
    ) -> DashboardQualityPresentation {
        guard let exchangeRateBook else { return .unavailable }
        do {
            let evaluator = try DataQualityEvaluator(
                referenceDate: referenceDate,
                staleAfterDays: 30
            )
            let issues = try evaluator.evaluate(
                portfolio: snapshot.portfolio,
                reportingCurrency: snapshot.reportingCurrency,
                exchangeRateBook: exchangeRateBook
            )
            return .available(
                criticalCount: issues.count { $0.severity == .critical },
                warningCount: issues.count { $0.severity == .warning }
            )
        } catch {
            return .unavailable
        }
    }

    private func convert(
        _ money: Money,
        to currency: Currency,
        using exchangeRateBook: ExchangeRateBook?
    ) throws -> Money {
        guard money.currency != currency else { return money }
        guard let exchangeRateBook else {
            throw ExchangeRateBookError.invalidSnapshotDate
        }
        return try exchangeRateBook.convert(money, to: currency)
    }
}

enum DashboardReviewNavigation {
    static func target(for fact: ReviewDueFact) -> WorkspaceTarget {
        switch fact.subjectKind {
        case .account:
            .account(fact.subjectID)
        case .liability:
            .liability(fact.subjectID)
        case .unassignedAsset:
            .asset(fact.subjectID)
        }
    }
}

public struct MoneyFormatter: Sendable {
    public let locale: Locale

    public init(locale: Locale = Locale(identifier: "zh_CN")) {
        self.locale = locale
    }

    public func string(from money: Money) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        formatter.currencyCode = money.currency.isoCode
        formatter.minimumFractionDigits = money.currency.fractionDigits
        formatter.maximumFractionDigits = money.currency.fractionDigits
        return formatter.string(from: money.amount as NSDecimalNumber) ?? unavailableText(for: money.currency)
    }

    public func accessibilityString(from money: Money) -> String {
        let currencyName = Locale(identifier: "zh_CN").localizedString(forCurrencyCode: money.currency.isoCode) ?? money.currency.isoCode
        let value = money.amount.formatted(.number.precision(.fractionLength(money.currency.fractionDigits)).locale(locale))
        return "\(currencyName) \(value)"
    }

    private func unavailableText(for currency: Currency) -> String {
        let name = locale.localizedString(forCurrencyCode: currency.isoCode) ?? currency.isoCode
        return "\(name)金额不可用"
    }
}
