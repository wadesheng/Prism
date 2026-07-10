import Foundation

public enum DashboardUnavailableReason: Equatable, Sendable {
    case missingValuation
    case missingExchangeRate
    case invalidLedger
}

public enum DashboardPresentation: Equatable, Sendable {
    case available(DashboardAvailablePresentation)
    case unavailable(DashboardUnavailableReason)

    public var availableValue: DashboardAvailablePresentation? {
        guard case .available(let value) = self else { return nil }
        return value
    }
}

public struct DashboardAllocation: Identifiable, Equatable, Sendable {
    public var id: AssetCategory { category }
    public let category: AssetCategory
    public let value: Money
}

public struct DashboardAvailablePresentation: Equatable, Sendable {
    public let totalAssets: Money
    public let totalLiabilities: Money
    public let netWorth: Money
    public let activeAssetCount: Int
    public let activeLiabilityCount: Int
    public let qualityCriticalCount: Int
    public let qualityWarningCount: Int
    public let allocation: [DashboardAllocation]
    public let updatedAt: Date
    public let emptyMessage: String?
}

public struct DashboardPresenter: Sendable {
    public init() {}

    public func present(_ snapshot: LedgerSnapshot, referenceDate: Date) -> DashboardPresentation {
        do {
            let portfolio = snapshot.portfolio
            let latestValuations = portfolio.latestValuationsByAssetID
            let totalAssets = try assetsTotal(snapshot: snapshot, latestValuations: latestValuations)
            let totalLiabilities = try portfolio.liabilitiesTotal(in: snapshot.reportingCurrency, using: snapshot.exchangeRateBook)
            let netWorth = try totalAssets.subtracting(totalLiabilities)
            let evaluator = try DataQualityEvaluator(referenceDate: referenceDate, staleAfterDays: 30)
            let issues = try evaluator.evaluate(
                portfolio: portfolio,
                reportingCurrency: snapshot.reportingCurrency,
                exchangeRateBook: snapshot.exchangeRateBook
            )
            let allocation = try allocation(for: snapshot, latestValuations: latestValuations)
            let isEmpty = portfolio.activeAssets.isEmpty && portfolio.activeLiabilities.isEmpty
            return .available(DashboardAvailablePresentation(
                totalAssets: totalAssets,
                totalLiabilities: totalLiabilities,
                netWorth: netWorth,
                activeAssetCount: portfolio.activeAssets.count,
                activeLiabilityCount: portfolio.activeLiabilities.count,
                qualityCriticalCount: issues.filter { $0.severity == .critical }.count,
                qualityWarningCount: issues.filter { $0.severity == .warning }.count,
                allocation: allocation,
                updatedAt: snapshot.updatedAt,
                emptyMessage: isEmpty ? "还没有资产或负债记录" : nil
            ))
        } catch PortfolioError.missingValuation {
            return .unavailable(.missingValuation)
        } catch ExchangeRateBookError.missingRate {
            return .unavailable(.missingExchangeRate)
        } catch {
            return .unavailable(.invalidLedger)
        }
    }

    private func assetsTotal(snapshot: LedgerSnapshot, latestValuations: [UUID: Valuation]) throws -> Money {
        var total = Money.zero(currency: snapshot.reportingCurrency)
        for asset in snapshot.portfolio.activeAssets {
            guard let valuation = latestValuations[asset.id] else {
                throw PortfolioError.missingValuation(asset.id)
            }
            let converted = try snapshot.exchangeRateBook.convert(valuation.value, to: snapshot.reportingCurrency)
            total = try total.adding(converted)
        }
        return total
    }

    private func allocation(
        for snapshot: LedgerSnapshot,
        latestValuations: [UUID: Valuation]
    ) throws -> [DashboardAllocation] {
        var totals: [AssetCategory: Money] = [:]
        for asset in snapshot.portfolio.activeAssets {
            guard let valuation = latestValuations[asset.id] else {
                throw PortfolioError.missingValuation(asset.id)
            }
            let converted = try snapshot.exchangeRateBook.convert(valuation.value, to: snapshot.reportingCurrency)
            totals[asset.category] = try totals[asset.category, default: .zero(currency: snapshot.reportingCurrency)].adding(converted)
        }
        return totals.map(DashboardAllocation.init(category:value:)).sorted {
            if $0.value.amount != $1.value.amount { return $0.value.amount > $1.value.amount }
            return $0.category.rawValue < $1.category.rawValue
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
