import Foundation

public enum DataQualityEvaluatorError: Error, Equatable, Sendable {
    case invalidReferenceDate
    case invalidStaleAfterDays
}

public struct DataQualityEvaluator: Sendable {
    public let referenceDate: Date
    public let staleAfterDays: Int

    public init(referenceDate: Date, staleAfterDays: Int) throws {
        guard referenceDate.timeIntervalSinceReferenceDate.isFinite else {
            throw DataQualityEvaluatorError.invalidReferenceDate
        }
        guard staleAfterDays >= 0 else {
            throw DataQualityEvaluatorError.invalidStaleAfterDays
        }
        self.referenceDate = referenceDate
        self.staleAfterDays = staleAfterDays
    }

    public func evaluate(
        portfolio: Portfolio,
        reportingCurrency: Currency,
        exchangeRateBook: ExchangeRateBook
    ) throws -> [DataQualityIssue] {
        var issues: [DataQualityIssue] = []
        let latestValuations = portfolio.valuations
            .filter { $0.asOf <= referenceDate }
            .reduce(into: [UUID: Valuation]()) { latest, valuation in
                if let existing = latest[valuation.assetID],
                   existing.asOf >= valuation.asOf {
                    return
                }
                latest[valuation.assetID] = valuation
            }

        for asset in portfolio.activeAssets {
            if asset.category != .cash, asset.costBasis == nil {
                issues.append(DataQualityIssue(
                    severity: .warning,
                    kind: .missingCost,
                    title: "Missing cost basis",
                    detail: "The asset has no cost basis.",
                    entityType: .asset,
                    entityID: asset.id
                ))
            }

            if let valuation = latestValuations[asset.id] {
                let staleInterval = TimeInterval(staleAfterDays) * 86_400
                if referenceDate.timeIntervalSince(valuation.asOf) > staleInterval {
                    issues.append(DataQualityIssue(
                        severity: .warning,
                        kind: .staleValuation,
                        title: "Stale valuation",
                        detail: "The latest valuation is older than the configured threshold.",
                        entityType: .asset,
                        entityID: asset.id
                    ))
                }
            } else {
                issues.append(DataQualityIssue(
                    severity: .critical,
                    kind: .missingValuation,
                    title: "Missing valuation",
                    detail: "The asset has no valuation.",
                    entityType: .asset,
                    entityID: asset.id
                ))
            }

            if asset.currency != reportingCurrency {
                try appendMissingExchangeRateIssue(
                    from: asset.currency,
                    to: reportingCurrency,
                    entityType: .asset,
                    entityID: asset.id,
                    using: exchangeRateBook,
                    to: &issues
                )
            }
        }

        for liability in portfolio.activeLiabilities where liability.balance.currency != reportingCurrency {
            try appendMissingExchangeRateIssue(
                from: liability.balance.currency,
                to: reportingCurrency,
                entityType: .liability,
                entityID: liability.id,
                using: exchangeRateBook,
                to: &issues
            )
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
                    entityType: .valuation,
                    entityID: valuation.id
                )
            }
            .sorted(by: DataQualityIssue.areInDeterministicOrder)
    }

    private func appendMissingExchangeRateIssue(
        from source: Currency,
        to destination: Currency,
        entityType: DataQualityEntityType,
        entityID: UUID,
        using book: ExchangeRateBook,
        to issues: inout [DataQualityIssue]
    ) throws {
        do {
            _ = try book.rateSelection(from: source, to: destination)
        } catch ExchangeRateBookError.missingRate {
            issues.append(DataQualityIssue(
                severity: .critical,
                kind: .missingExchangeRate,
                title: "Missing exchange rate",
                detail: "No direct or inverse exchange rate is available for the reporting currency.",
                entityType: entityType,
                entityID: entityID
            ))
        } catch {
            throw error
        }
    }
}
