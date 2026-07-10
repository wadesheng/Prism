import Foundation

public struct DataQualityEvaluator: Sendable {
    public let referenceDate: Date
    public let staleAfterDays: Int

    public init(referenceDate: Date, staleAfterDays: Int) {
        self.referenceDate = referenceDate
        self.staleAfterDays = staleAfterDays
    }

    public func evaluate(
        portfolio: Portfolio,
        reportingCurrency: Currency,
        exchangeRateBook: ExchangeRateBook
    ) -> [DataQualityIssue] {
        var issues: [DataQualityIssue] = []

        for asset in portfolio.activeAssets {
            if asset.category != .cash, asset.costBasis == nil {
                issues.append(DataQualityIssue(
                    severity: .warning,
                    kind: .missingCost,
                    title: "Missing cost basis",
                    detail: "The asset has no cost basis.",
                    entityID: asset.id
                ))
            }

            if let valuation = portfolio.latestValuation(for: asset.id) {
                let staleInterval = TimeInterval(staleAfterDays) * 86_400
                if referenceDate.timeIntervalSince(valuation.asOf) > staleInterval {
                    issues.append(DataQualityIssue(
                        severity: .warning,
                        kind: .staleValuation,
                        title: "Stale valuation",
                        detail: "The latest valuation is older than the configured threshold.",
                        entityID: asset.id
                    ))
                }
            } else {
                issues.append(DataQualityIssue(
                    severity: .critical,
                    kind: .missingValuation,
                    title: "Missing valuation",
                    detail: "The asset has no valuation.",
                    entityID: asset.id
                ))
            }

            if asset.currency != reportingCurrency,
               !canConvert(from: asset.currency, to: reportingCurrency, using: exchangeRateBook) {
                issues.append(DataQualityIssue(
                    severity: .critical,
                    kind: .missingExchangeRate,
                    title: "Missing exchange rate",
                    detail: "No direct or inverse exchange rate is available for the reporting currency.",
                    entityID: asset.id
                ))
            }
        }

        return issues.sorted(by: DataQualityIssue.areInDeterministicOrder)
    }

    public func evaluateOrphanValuations(
        assets: [Asset],
        valuations: [Valuation]
    ) -> [DataQualityIssue] {
        let assetIDs = Set(assets.map(\.id))
        return valuations
            .filter { !assetIDs.contains($0.assetID) }
            .map { valuation in
                DataQualityIssue(
                    severity: .critical,
                    kind: .orphanValuation,
                    title: "Orphan valuation",
                    detail: "Valuation references an asset that is not present.",
                    entityID: valuation.id
                )
            }
            .sorted(by: DataQualityIssue.areInDeterministicOrder)
    }

    private func canConvert(
        from source: Currency,
        to destination: Currency,
        using book: ExchangeRateBook
    ) -> Bool {
        do {
            let probe = try Money(.zero, currency: source)
            _ = try book.convert(probe, to: destination)
            return true
        } catch {
            return false
        }
    }
}
