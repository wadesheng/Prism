import Foundation
import Testing
@testable import Prism

private let rebalancingAsOf = Date(timeIntervalSince1970: 1_782_777_600)
private let rebalancingPast = Date(timeIntervalSince1970: 1_782_691_200)
private let rebalancingOlder = Date(timeIntervalSince1970: 1_782_604_800)
private let rebalancingFuture = Date(timeIntervalSince1970: 1_782_864_000)

private let rebalanceCashID = UUID(uuidString: "20000000-0000-0000-0000-000000000001")!
private let rebalanceStockID = UUID(uuidString: "20000000-0000-0000-0000-000000000002")!
private let rebalanceBondID = UUID(uuidString: "20000000-0000-0000-0000-000000000003")!
private let rebalanceFundID = UUID(uuidString: "20000000-0000-0000-0000-000000000004")!

private func rebalanceDecimal(_ value: String) throws -> Decimal {
    try #require(Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")))
}

private func rebalanceMoney(
    _ value: String,
    currency: Currency = .cny
) throws -> Money {
    try Money(rebalanceDecimal(value), currency: currency)
}

private func rebalanceAsset(
    id: UUID,
    category: AssetCategory,
    currency: Currency = .cny,
    archived: Bool = false
) throws -> Asset {
    try Asset(
        id: id,
        name: "资产-\(id.uuidString.suffix(4))",
        category: category,
        market: currency == .cny ? .mainlandChina : .unitedStates,
        currency: currency,
        liquidity: .medium,
        isArchived: archived
    )
}

private func rebalanceValuation(
    id: UUID = UUID(),
    assetID: UUID,
    value: String,
    currency: Currency = .cny,
    asOf: Date = rebalancingPast
) throws -> Valuation {
    try Valuation(
        id: id,
        assetID: assetID,
        value: rebalanceMoney(value, currency: currency),
        asOf: asOf,
        source: "manual-test",
        method: .manual
    )
}

private func rebalanceRange(
    _ category: AssetCategory,
    minimum: String,
    target: String,
    maximum: String
) throws -> CategoryAllocationRange {
    try CategoryAllocationRange(
        category: category,
        minimumWeight: rebalanceDecimal(minimum),
        targetWeight: rebalanceDecimal(target),
        maximumWeight: rebalanceDecimal(maximum)
    )
}

private func rebalancePolicy(
    ranges: [CategoryAllocationRange],
    effectiveAt: Date = rebalancingPast
) throws -> AllocationPolicy {
    try AllocationPolicy(
        id: UUID(uuidString: "20000000-0000-0000-0000-000000000100")!,
        effectiveAt: effectiveAt,
        ranges: ranges
    )
}

private func rebalanceBook(
    rates: [ExchangeRate] = [],
    snapshotDate: Date = rebalancingPast
) throws -> ExchangeRateBook {
    try ExchangeRateBook(rates: rates, snapshotDate: snapshotDate)
}

private func rebalanceInput(
    portfolio: Portfolio,
    policy: AllocationPolicy,
    reportingCurrency: Currency = .cny,
    book: ExchangeRateBook? = nil,
    asOf: Date = rebalancingAsOf
) throws -> RebalancingInput {
    try RebalancingInput(
        portfolio: portfolio,
        policy: policy,
        reportingCurrency: reportingCurrency,
        exchangeRateBook: book ?? rebalanceBook(),
        asOf: asOf
    )
}

private func requireRebalancingMetrics(
    _ result: RebalancingResult
) throws -> RebalancingMetrics {
    guard case let .available(metrics) = result.outcome else {
        Issue.record("Expected available category rebalancing metrics")
        throw RebalancingTestFailure.expectedAvailable
    }
    return metrics
}

private func requireRebalancingUnavailable(
    _ result: RebalancingResult
) throws -> RebalancingUnavailableReason {
    guard case let .unavailable(reason) = result.outcome else {
        Issue.record("Expected an unavailable category rebalancing result")
        throw RebalancingTestFailure.expectedUnavailable
    }
    return reason
}

private enum RebalancingTestFailure: Error {
    case expectedAvailable
    case expectedUnavailable
}

@Suite("Category rebalancing engine")
struct RebalancingTests {
    @Test("CNY golden fixture derives category ranges and target adjustments that sum to zero")
    func cnyGolden() throws {
        let cash = try rebalanceAsset(id: rebalanceCashID, category: .cash)
        let stock = try rebalanceAsset(id: rebalanceStockID, category: .stock)
        let bond = try rebalanceAsset(id: rebalanceBondID, category: .bond)
        let portfolio = try Portfolio(
            assets: [stock, bond, cash],
            valuations: [
                rebalanceValuation(assetID: cash.id, value: "60"),
                rebalanceValuation(assetID: stock.id, value: "30"),
                rebalanceValuation(assetID: bond.id, value: "10")
            ]
        )
        let policy = try rebalancePolicy(ranges: [
            rebalanceRange(.cash, minimum: "0.30", target: "0.40", maximum: "0.50"),
            rebalanceRange(.stock, minimum: "0.35", target: "0.40", maximum: "0.50"),
            rebalanceRange(.bond, minimum: "0.10", target: "0.20", maximum: "0.25")
        ])

        let result = RebalancingEngine().analyze(
            try rebalanceInput(portfolio: portfolio, policy: policy)
        )
        let metrics = try requireRebalancingMetrics(result)
        let cashMetric = try #require(metrics.categories.first { $0.category == .cash })
        let stockMetric = try #require(metrics.categories.first { $0.category == .stock })
        let bondMetric = try #require(metrics.categories.first { $0.category == .bond })

        #expect(metrics.totalAssetValue == (try rebalanceMoney("100")))
        #expect(cashMetric.currentValue == (try rebalanceMoney("60")))
        #expect(cashMetric.currentWeight == (try rebalanceDecimal("0.6")))
        #expect(cashMetric.minimumValue == (try rebalanceMoney("30")))
        #expect(cashMetric.targetValue == (try rebalanceMoney("40")))
        #expect(cashMetric.maximumValue == (try rebalanceMoney("50")))
        #expect(cashMetric.status == .aboveMaximum)
        #expect(cashMetric.weightDeviationFromTarget == (try rebalanceDecimal("0.2")))
        #expect(cashMetric.adjustmentToNearestBoundary == (try rebalanceMoney("-10")))
        #expect(cashMetric.adjustmentToTarget == (try rebalanceMoney("-20")))

        #expect(stockMetric.status == .belowMinimum)
        #expect(stockMetric.adjustmentToNearestBoundary == (try rebalanceMoney("5")))
        #expect(stockMetric.adjustmentToTarget == (try rebalanceMoney("10")))
        #expect(bondMetric.status == .withinRange)
        #expect(bondMetric.adjustmentToNearestBoundary == (try rebalanceMoney("0")))
        #expect(bondMetric.adjustmentToTarget == (try rebalanceMoney("10")))
        #expect(metrics.targetAdjustmentSum == Money.zero(currency: .cny))
        #expect(metrics.targetReconciliationResidual == Money.zero(currency: .cny))
        #expect(result.formulaVersion == "category-rebalancing-v1")
        #expect(result.valuationSelectionPolicyVersion == "latest-valuation-on-or-before-asof-v1")
        #expect(result.conversionPolicyVersion == "category-currency-bucket-v1")
        #expect(result.roundingPolicyVersion == "minor-unit-largest-remainder-v1")
    }

    @Test("Largest remainder allocation reconciles target values to the last cent")
    func largestRemainder() throws {
        let cash = try rebalanceAsset(id: rebalanceCashID, category: .cash)
        let fund = try rebalanceAsset(id: rebalanceFundID, category: .fund)
        let stock = try rebalanceAsset(id: rebalanceStockID, category: .stock)
        let portfolio = try Portfolio(
            assets: [cash, fund, stock],
            valuations: [
                rebalanceValuation(assetID: cash.id, value: "20.01"),
                rebalanceValuation(assetID: fund.id, value: "30.00"),
                rebalanceValuation(assetID: stock.id, value: "50.00")
            ]
        )
        let policy = try rebalancePolicy(ranges: [
            rebalanceRange(.cash, minimum: "0", target: "0.2", maximum: "1"),
            rebalanceRange(.fund, minimum: "0", target: "0.3", maximum: "1"),
            rebalanceRange(.stock, minimum: "0", target: "0.5", maximum: "1")
        ])

        let metrics = try requireRebalancingMetrics(
            RebalancingEngine().analyze(
                try rebalanceInput(portfolio: portfolio, policy: policy)
            )
        )
        let cashMetric = try #require(metrics.categories.first { $0.category == .cash })
        let fundMetric = try #require(metrics.categories.first { $0.category == .fund })
        let stockMetric = try #require(metrics.categories.first { $0.category == .stock })

        #expect(cashMetric.targetValue == (try rebalanceMoney("20.00")))
        #expect(fundMetric.targetValue == (try rebalanceMoney("30.00")))
        #expect(stockMetric.targetValue == (try rebalanceMoney("50.01")))
        #expect(cashMetric.adjustmentToTarget == (try rebalanceMoney("-0.01")))
        #expect(fundMetric.adjustmentToTarget == Money.zero(currency: .cny))
        #expect(stockMetric.adjustmentToTarget == (try rebalanceMoney("0.01")))
        #expect(metrics.targetAdjustmentSum == Money.zero(currency: .cny))
        #expect(metrics.targetReconciliationResidual == Money.zero(currency: .cny))

        let oneCentAsset = try rebalanceAsset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000005")!,
            category: .cash
        )
        let oneCentPortfolio = try Portfolio(
            assets: [oneCentAsset],
            valuations: [
                rebalanceValuation(assetID: oneCentAsset.id, value: "0.01")
            ]
        )
        let oneCentPolicy = try rebalancePolicy(ranges: [
            rebalanceRange(.cash, minimum: "0", target: "0.34", maximum: "0.35"),
            rebalanceRange(.fund, minimum: "0", target: "0.33", maximum: "0.35"),
            rebalanceRange(.stock, minimum: "0", target: "0.33", maximum: "0.35")
        ])
        let oneCentMetrics = try requireRebalancingMetrics(
            RebalancingEngine().analyze(
                try rebalanceInput(
                    portfolio: oneCentPortfolio,
                    policy: oneCentPolicy
                )
            )
        )
        let oneCentCash = try #require(
            oneCentMetrics.categories.first { $0.category == .cash }
        )

        // Largest remainder assigns the only cent to cash. Its independently
        // rounded 35% maximum is 0.00, so the reported boundary must be
        // coordinated upward to the reconciled 0.01 target.
        #expect(oneCentCash.targetValue == (try rebalanceMoney("0.01")))
        #expect(oneCentCash.maximumValue == (try rebalanceMoney("0.01")))
        #expect(oneCentMetrics.targetAdjustmentSum == Money.zero(currency: .cny))
        #expect(oneCentMetrics.targetReconciliationResidual == Money.zero(currency: .cny))
    }

    @Test("Range boundaries round inward so an out-of-range weight never suggests zero")
    func rangeBoundaryRounding() throws {
        let cash = try rebalanceAsset(id: rebalanceCashID, category: .cash)
        let stock = try rebalanceAsset(id: rebalanceStockID, category: .stock)

        let belowPortfolio = try Portfolio(
            assets: [cash, stock],
            valuations: [
                rebalanceValuation(assetID: cash.id, value: "50.00"),
                rebalanceValuation(assetID: stock.id, value: "50.01")
            ]
        )
        let belowPolicy = try rebalancePolicy(ranges: [
            rebalanceRange(.cash, minimum: "0.5", target: "0.51", maximum: "0.6"),
            rebalanceRange(.stock, minimum: "0", target: "0.49", maximum: "0.5")
        ])
        let belowMetrics = try requireRebalancingMetrics(
            RebalancingEngine().analyze(
                try rebalanceInput(portfolio: belowPortfolio, policy: belowPolicy)
            )
        )
        let belowCash = try #require(
            belowMetrics.categories.first { $0.category == .cash }
        )

        #expect(belowCash.status == .belowMinimum)
        #expect(belowCash.minimumValue == (try rebalanceMoney("50.01")))
        #expect(
            belowCash.adjustmentToNearestBoundary
                == (try rebalanceMoney("0.01"))
        )

        let abovePortfolio = try Portfolio(
            assets: [cash, stock],
            valuations: [
                rebalanceValuation(assetID: cash.id, value: "50.01"),
                rebalanceValuation(assetID: stock.id, value: "50.00")
            ]
        )
        let abovePolicy = try rebalancePolicy(ranges: [
            rebalanceRange(.cash, minimum: "0", target: "0.49", maximum: "0.5"),
            rebalanceRange(.stock, minimum: "0.5", target: "0.51", maximum: "1")
        ])
        let aboveMetrics = try requireRebalancingMetrics(
            RebalancingEngine().analyze(
                try rebalanceInput(portfolio: abovePortfolio, policy: abovePolicy)
            )
        )
        let aboveCash = try #require(
            aboveMetrics.categories.first { $0.category == .cash }
        )

        #expect(aboveCash.status == .aboveMaximum)
        #expect(aboveCash.maximumValue == (try rebalanceMoney("50.00")))
        #expect(
            aboveCash.adjustmentToNearestBoundary
                == (try rebalanceMoney("-0.01"))
        )
    }

    @Test("Only active assets and the latest valuation on or before as-of are selected")
    func activeLatestEligibleValuation() throws {
        let active = try rebalanceAsset(id: rebalanceCashID, category: .cash)
        let archived = try rebalanceAsset(
            id: rebalanceStockID,
            category: .stock,
            archived: true
        )
        let eligible = try rebalanceValuation(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000201")!,
            assetID: active.id,
            value: "20",
            asOf: rebalancingPast
        )
        let portfolio = try Portfolio(
            assets: [archived, active],
            valuations: [
                rebalanceValuation(assetID: active.id, value: "10", asOf: rebalancingOlder),
                rebalanceValuation(assetID: active.id, value: "999", asOf: rebalancingFuture),
                eligible,
                rebalanceValuation(assetID: archived.id, value: "1000", asOf: rebalancingPast)
            ]
        )
        let policy = try rebalancePolicy(ranges: [
            rebalanceRange(.cash, minimum: "0", target: "1", maximum: "1")
        ])

        let metrics = try requireRebalancingMetrics(
            RebalancingEngine().analyze(
                try rebalanceInput(portfolio: portfolio, policy: policy)
            )
        )

        #expect(metrics.totalAssetValue == (try rebalanceMoney("20")))
        #expect(metrics.selectedValuations == [eligible])
        #expect(metrics.categories.first { $0.category == .stock }?.currentValue == Money.zero(currency: .cny))
    }

    @Test("An active asset with no valuation is unavailable")
    func missingValuation() throws {
        let asset = try rebalanceAsset(id: rebalanceCashID, category: .cash)
        let policy = try rebalancePolicy(ranges: [
            rebalanceRange(.cash, minimum: "0", target: "1", maximum: "1")
        ])
        let result = RebalancingEngine().analyze(
            try rebalanceInput(
                portfolio: Portfolio(assets: [asset]),
                policy: policy
            )
        )

        #expect(try requireRebalancingUnavailable(result) == .missingValuation(assetID: asset.id))
    }

    @Test("A future-only valuation is not silently backfilled")
    func futureOnlyValuation() throws {
        let asset = try rebalanceAsset(id: rebalanceCashID, category: .cash)
        let portfolio = try Portfolio(
            assets: [asset],
            valuations: [
                rebalanceValuation(assetID: asset.id, value: "1", asOf: rebalancingFuture)
            ]
        )
        let policy = try rebalancePolicy(ranges: [
            rebalanceRange(.cash, minimum: "0", target: "1", maximum: "1")
        ])
        let result = RebalancingEngine().analyze(
            try rebalanceInput(portfolio: portfolio, policy: policy)
        )

        #expect(
            try requireRebalancingUnavailable(result)
                == .noValuationOnOrBefore(assetID: asset.id, asOf: rebalancingAsOf)
        )
    }

    @Test("Negative current valuations are unavailable instead of becoming short weights")
    func negativeValuation() throws {
        let asset = try rebalanceAsset(id: rebalanceCashID, category: .cash)
        let portfolio = try Portfolio(
            assets: [asset],
            valuations: [rebalanceValuation(assetID: asset.id, value: "-1")]
        )
        let policy = try rebalancePolicy(ranges: [
            rebalanceRange(.cash, minimum: "0", target: "1", maximum: "1")
        ])
        let result = RebalancingEngine().analyze(
            try rebalanceInput(portfolio: portfolio, policy: policy)
        )

        #expect(try requireRebalancingUnavailable(result) == .negativeValuation(assetID: asset.id))
    }

    @Test("Direct inverse and identity conversions retain quoted-rate evidence")
    func exchangeRateEvidence() throws {
        let cny = try rebalanceAsset(id: rebalanceCashID, category: .fund)
        let hkd = try rebalanceAsset(id: rebalanceFundID, category: .fund, currency: .hkd)
        let usd = try rebalanceAsset(id: rebalanceStockID, category: .fund, currency: .usd)
        let direct = try ExchangeRate(
            base: .hkd,
            quote: .cny,
            rate: rebalanceDecimal("0.9"),
            asOf: rebalancingPast,
            source: "HKD-direct"
        )
        let inverse = try ExchangeRate(
            base: .cny,
            quote: .usd,
            rate: rebalanceDecimal("0.125"),
            asOf: rebalancingPast,
            source: "USD-inverse"
        )
        let portfolio = try Portfolio(
            assets: [usd, cny, hkd],
            valuations: [
                rebalanceValuation(assetID: cny.id, value: "10"),
                rebalanceValuation(assetID: hkd.id, value: "100", currency: .hkd),
                rebalanceValuation(assetID: usd.id, value: "10", currency: .usd)
            ]
        )
        let policy = try rebalancePolicy(ranges: [
            rebalanceRange(.fund, minimum: "0", target: "1", maximum: "1")
        ])
        let metrics = try requireRebalancingMetrics(
            RebalancingEngine().analyze(
                try rebalanceInput(
                    portfolio: portfolio,
                    policy: policy,
                    book: rebalanceBook(rates: [inverse, direct])
                )
            )
        )
        let identityEvidence = try #require(
            metrics.appliedExchangeRates.first { $0.sourceCurrency == .cny }
        )
        let directEvidence = try #require(
            metrics.appliedExchangeRates.first { $0.sourceCurrency == .hkd }
        )
        let inverseEvidence = try #require(
            metrics.appliedExchangeRates.first { $0.sourceCurrency == .usd }
        )

        #expect(metrics.totalAssetValue == (try rebalanceMoney("180")))
        #expect(identityEvidence.direction == .identity)
        #expect(identityEvidence.quotedRate == nil)
        #expect(directEvidence.direction == .direct)
        #expect(directEvidence.quotedRate == (try rebalanceDecimal("0.9")))
        #expect(directEvidence.quotedBase == .hkd)
        #expect(directEvidence.quotedQuote == .cny)
        #expect(directEvidence.asOf == rebalancingPast)
        #expect(directEvidence.source == "HKD-direct")
        #expect(inverseEvidence.direction == .inverse)
        #expect(inverseEvidence.quotedRate == (try rebalanceDecimal("0.125")))
        #expect(inverseEvidence.quotedBase == .cny)
        #expect(inverseEvidence.quotedQuote == .usd)
        #expect(inverseEvidence.source == "USD-inverse")
    }

    @Test("Same-category same-currency values are bucketed before conversion rounding")
    func categoryCurrencyBucketConversion() throws {
        let first = try rebalanceAsset(
            id: rebalanceFundID,
            category: .fund,
            currency: .usd
        )
        let second = try rebalanceAsset(
            id: rebalanceStockID,
            category: .fund,
            currency: .usd
        )
        let portfolio = try Portfolio(
            assets: [second, first],
            valuations: [
                rebalanceValuation(
                    assetID: first.id,
                    value: "0.01",
                    currency: .usd
                ),
                rebalanceValuation(
                    assetID: second.id,
                    value: "0.01",
                    currency: .usd
                )
            ]
        )
        let rate = try ExchangeRate(
            base: .usd,
            quote: .cny,
            rate: rebalanceDecimal("0.5"),
            asOf: rebalancingPast,
            source: "bucket-rounding"
        )
        let policy = try rebalancePolicy(ranges: [
            rebalanceRange(.fund, minimum: "0", target: "1", maximum: "1")
        ])

        let metrics = try requireRebalancingMetrics(
            RebalancingEngine().analyze(
                try rebalanceInput(
                    portfolio: portfolio,
                    policy: policy,
                    book: rebalanceBook(rates: [rate])
                )
            )
        )

        // Each 0.01 USD item would independently round to 0.00 CNY. The
        // policy instead converts the 0.02 USD category/currency bucket once.
        #expect(metrics.totalAssetValue == (try rebalanceMoney("0.01")))
        #expect(
            metrics.categories.first { $0.category == .fund }?.currentValue
                == (try rebalanceMoney("0.01"))
        )
        #expect(metrics.selectedValuations.count == 2)
    }

    @Test("A missing exchange rate does not partially analyze the portfolio")
    func missingExchangeRate() throws {
        let asset = try rebalanceAsset(
            id: rebalanceStockID,
            category: .stock,
            currency: .usd
        )
        let portfolio = try Portfolio(
            assets: [asset],
            valuations: [
                rebalanceValuation(assetID: asset.id, value: "10", currency: .usd)
            ]
        )
        let policy = try rebalancePolicy(ranges: [
            rebalanceRange(.stock, minimum: "0", target: "1", maximum: "1")
        ])
        let result = RebalancingEngine().analyze(
            try rebalanceInput(portfolio: portfolio, policy: policy)
        )

        #expect(
            try requireRebalancingUnavailable(result)
                == .missingExchangeRate(base: .usd, quote: .cny)
        )
    }

    @Test("A policy that is not yet effective is explicit")
    func futurePolicy() throws {
        let asset = try rebalanceAsset(id: rebalanceCashID, category: .cash)
        let portfolio = try Portfolio(
            assets: [asset],
            valuations: [rebalanceValuation(assetID: asset.id, value: "1")]
        )
        let policy = try rebalancePolicy(
            ranges: [rebalanceRange(.cash, minimum: "0", target: "1", maximum: "1")],
            effectiveAt: rebalancingFuture
        )
        let result = RebalancingEngine().analyze(
            try rebalanceInput(portfolio: portfolio, policy: policy)
        )

        #expect(
            try requireRebalancingUnavailable(result)
                == .policyNotEffective(effectiveAt: rebalancingFuture, asOf: rebalancingAsOf)
        )
    }

    @Test("An exchange-rate snapshot from the future is rejected even for CNY-only assets")
    func futureExchangeRateBook() throws {
        let asset = try rebalanceAsset(id: rebalanceCashID, category: .cash)
        let portfolio = try Portfolio(
            assets: [asset],
            valuations: [rebalanceValuation(assetID: asset.id, value: "1")]
        )
        let policy = try rebalancePolicy(ranges: [
            rebalanceRange(.cash, minimum: "0", target: "1", maximum: "1")
        ])
        let result = RebalancingEngine().analyze(
            try rebalanceInput(
                portfolio: portfolio,
                policy: policy,
                book: rebalanceBook(snapshotDate: rebalancingFuture)
            )
        )

        #expect(
            try requireRebalancingUnavailable(result)
                == .futureExchangeRateSnapshot(
                    snapshotDate: rebalancingFuture,
                    asOf: rebalancingAsOf
                )
        )
    }

    @Test("Zero total active asset value remains unavailable")
    func zeroTotalValue() throws {
        let asset = try rebalanceAsset(id: rebalanceCashID, category: .cash)
        let portfolio = try Portfolio(
            assets: [asset],
            valuations: [rebalanceValuation(assetID: asset.id, value: "0")]
        )
        let policy = try rebalancePolicy(ranges: [
            rebalanceRange(.cash, minimum: "0", target: "1", maximum: "1")
        ])
        let result = RebalancingEngine().analyze(
            try rebalanceInput(portfolio: portfolio, policy: policy)
        )

        #expect(try requireRebalancingUnavailable(result) == .zeroTotalAssetValue)
    }

    @Test("A portfolio with no active assets is explicitly empty")
    func emptyPortfolio() throws {
        let policy = try rebalancePolicy(ranges: [
            rebalanceRange(.cash, minimum: "0", target: "1", maximum: "1")
        ])
        let result = RebalancingEngine().analyze(
            try rebalanceInput(portfolio: Portfolio(), policy: policy)
        )

        #expect(try requireRebalancingUnavailable(result) == .emptyPortfolio)
    }

    @Test("Asset valuation rate and policy input order never changes the result")
    func randomizedInputOrder() throws {
        let cash = try rebalanceAsset(id: rebalanceCashID, category: .cash)
        let stock = try rebalanceAsset(
            id: rebalanceStockID,
            category: .stock,
            currency: .usd
        )
        let cashValue = try rebalanceValuation(assetID: cash.id, value: "30")
        let stockValue = try rebalanceValuation(
            assetID: stock.id,
            value: "10",
            currency: .usd
        )
        let olderRate = try ExchangeRate(
            base: .usd,
            quote: .cny,
            rate: 6,
            asOf: rebalancingOlder,
            source: "older"
        )
        let latestRate = try ExchangeRate(
            base: .usd,
            quote: .cny,
            rate: 7,
            asOf: rebalancingPast,
            source: "latest"
        )
        let cashRange = try rebalanceRange(
            .cash,
            minimum: "0.2",
            target: "0.5",
            maximum: "0.8"
        )
        let stockRange = try rebalanceRange(
            .stock,
            minimum: "0.2",
            target: "0.5",
            maximum: "0.8"
        )
        let forward = try rebalanceInput(
            portfolio: Portfolio(
                assets: [cash, stock],
                valuations: [cashValue, stockValue]
            ),
            policy: rebalancePolicy(ranges: [cashRange, stockRange]),
            book: rebalanceBook(rates: [olderRate, latestRate])
        )
        let reversed = try rebalanceInput(
            portfolio: Portfolio(
                assets: [stock, cash],
                valuations: [stockValue, cashValue]
            ),
            policy: rebalancePolicy(ranges: [stockRange, cashRange]),
            book: rebalanceBook(rates: [latestRate, olderRate])
        )

        #expect(
            RebalancingEngine().analyze(forward)
                == RebalancingEngine().analyze(reversed)
        )
    }

    @Test("Result Codable round trip rejects formula and derived-metric tampering")
    func codableTampering() throws {
        let asset = try rebalanceAsset(id: rebalanceCashID, category: .cash)
        let portfolio = try Portfolio(
            assets: [asset],
            valuations: [rebalanceValuation(assetID: asset.id, value: "100")]
        )
        let policy = try rebalancePolicy(ranges: [
            rebalanceRange(.cash, minimum: "0", target: "1", maximum: "1")
        ])
        let result = RebalancingEngine().analyze(
            try rebalanceInput(portfolio: portfolio, policy: policy)
        )
        let encoded = try JSONEncoder().encode(result)

        #expect(try JSONDecoder().decode(RebalancingResult.self, from: encoded) == result)

        var object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object["formulaVersion"] = "tampered"
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                RebalancingResult.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }

        object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object["roundingPolicyVersion"] = "tampered"
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                RebalancingResult.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }

        object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        var outcome = try #require(object["outcome"] as? [String: Any])
        var metrics = try #require(outcome["metrics"] as? [String: Any])
        metrics["targetAdjustmentSum"] = ["amount": 1, "currency": "CNY"]
        outcome["metrics"] = metrics
        object["outcome"] = outcome
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                RebalancingResult.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }
    }

    @Test("Category metrics expose no asset-level recommendation or trade instruction")
    func categoryOnlyRecommendationBoundary() throws {
        let asset = try rebalanceAsset(id: rebalanceCashID, category: .cash)
        let portfolio = try Portfolio(
            assets: [asset],
            valuations: [rebalanceValuation(assetID: asset.id, value: "100")]
        )
        let policy = try rebalancePolicy(ranges: [
            rebalanceRange(.cash, minimum: "0", target: "1", maximum: "1")
        ])
        let metrics = try requireRebalancingMetrics(
            RebalancingEngine().analyze(
                try rebalanceInput(portfolio: portfolio, policy: policy)
            )
        )
        let category = try #require(metrics.categories.first)
        let labels = Set(
            Mirror(reflecting: category).children.compactMap(\.label)
        )

        #expect(labels.contains("category"))
        #expect(labels.contains("adjustmentToTarget"))
        #expect(!labels.contains("assetID"))
        #expect(!labels.contains("assetIDs"))
        #expect(!labels.contains("securityID"))
        #expect(!labels.contains("recommendedAssetID"))
        #expect(!labels.contains("recommendedSecurity"))
        #expect(!labels.contains("tradeInstruction"))
    }
}
