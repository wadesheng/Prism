import Foundation

public enum ProviderContract {
    public static let maximumBatchSize = 100

    public static func quotes<Provider: QuoteProvider>(
        from provider: Provider,
        for instruments: [InstrumentIdentifier]
    ) async throws -> [MarketQuote] {
        guard instruments.count <= maximumBatchSize else {
            throw ProviderError.batchTooLarge(
                maximum: maximumBatchSize,
                actual: instruments.count
            )
        }
        guard !instruments.isEmpty else { return [] }
        guard provider.descriptor.quoteTTLSeconds != nil else {
            throw ProviderError.malformedResponse
        }

        let requested = Set(instruments)
        guard requested.count == instruments.count else {
            throw ProviderError.malformedResponse
        }
        let orderedRequest = instruments.sorted { $0.canonical < $1.canonical }

        do {
            try Task.checkCancellation()
            let response = try await provider.quotes(for: orderedRequest)
            try Task.checkCancellation()
            return try validateQuotes(
                response,
                requested: requested,
                providerID: provider.descriptor.providerID
            )
        } catch {
            throw normalized(error)
        }
    }

    public static func rates<Provider: FXRateProvider>(
        from provider: Provider,
        for pairs: [CurrencyPair]
    ) async throws -> [ExternalFXRate] {
        guard pairs.count <= maximumBatchSize else {
            throw ProviderError.batchTooLarge(
                maximum: maximumBatchSize,
                actual: pairs.count
            )
        }
        guard !pairs.isEmpty else { return [] }
        guard provider.descriptor.fxTTLSeconds != nil else {
            throw ProviderError.malformedResponse
        }

        let requested = Set(pairs)
        guard requested.count == pairs.count else {
            throw ProviderError.malformedResponse
        }
        let orderedRequest = pairs.sorted { $0.canonical < $1.canonical }

        do {
            try Task.checkCancellation()
            let response = try await provider.rates(for: orderedRequest)
            try Task.checkCancellation()
            return try validateRates(
                response,
                requested: requested,
                providerID: provider.descriptor.providerID
            )
        } catch {
            throw normalized(error)
        }
    }

    public static func companyStocks<
        Provider: SecurityDirectoryProvider
    >(
        from provider: Provider,
        matchingExact rawCode: String,
        in market: Market
    ) async throws -> [ListedCompanyStock] {
        let code = rawCode
            .trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            .uppercased(
                with: Locale(
                    identifier: "en_US_POSIX"
                )
            )
        guard market != .notApplicable,
              (1...32).contains(
                  code.utf8.count
              ),
              code.range(
                  of:
                      #"^[A-Z0-9][A-Z0-9.\-]*$"#,
                  options: .regularExpression
              ) != nil
        else {
            throw ProviderError
                .malformedResponse
        }
        do {
            try Task.checkCancellation()
            let response =
                try await provider.companyStocks(
                    matchingExact: code,
                    in: market
                )
            try Task.checkCancellation()
            var seen =
                Set<InstrumentIdentifier>()
            guard response.allSatisfy({
                $0.instrument.symbol == code
                    && $0.instrument.market
                        == market
                    && ListedCompanyStock
                        .supportedVenues
                        .contains(
                            $0.instrument
                                .venue
                        )
                    && seen.insert(
                        $0.instrument
                    ).inserted
            }) else {
                throw ProviderError
                    .malformedResponse
            }
            return response.sorted {
                $0.instrument.canonical
                    < $1.instrument.canonical
            }
        } catch {
            throw normalized(error)
        }
    }

    private static func validateQuotes(
        _ quotes: [MarketQuote],
        requested: Set<InstrumentIdentifier>,
        providerID: String
    ) throws -> [MarketQuote] {
        guard quotes.count == requested.count else {
            throw ProviderError.malformedResponse
        }
        var seen = Set<InstrumentIdentifier>()
        for quote in quotes {
            guard requested.contains(quote.instrument),
                  seen.insert(quote.instrument).inserted,
                  quote.provenance.providerID == providerID else {
                throw ProviderError.malformedResponse
            }
            guard quote.provenance.permittedUse == .commercialDisplay else {
                throw ProviderError.licenseNotPermitted
            }
        }
        return quotes.sorted { $0.instrument.canonical < $1.instrument.canonical }
    }

    private static func validateRates(
        _ rates: [ExternalFXRate],
        requested: Set<CurrencyPair>,
        providerID: String
    ) throws -> [ExternalFXRate] {
        guard rates.count == requested.count else {
            throw ProviderError.malformedResponse
        }
        var seen = Set<CurrencyPair>()
        for rate in rates {
            guard let pair = try? CurrencyPair(base: rate.base, quote: rate.quote),
                  requested.contains(pair),
                  seen.insert(pair).inserted,
                  rate.provenance.providerID == providerID else {
                throw ProviderError.malformedResponse
            }
            guard rate.provenance.permittedUse == .commercialDisplay else {
                throw ProviderError.licenseNotPermitted
            }
        }
        return rates.sorted {
            let lhs = "\($0.base.isoCode)/\($0.quote.isoCode)"
            let rhs = "\($1.base.isoCode)/\($1.quote.isoCode)"
            return lhs < rhs
        }
    }

    private static func normalized(_ error: any Error) -> ProviderError {
        if Task.isCancelled || error is CancellationError {
            return .cancelled
        }
        if let providerError = error as? ProviderError {
            return providerError
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled:
                return .cancelled
            case .timedOut:
                return .timeout
            case .notConnectedToInternet,
                 .networkConnectionLost,
                 .cannotConnectToHost,
                 .cannotFindHost,
                 .dnsLookupFailed:
                return .transportUnavailable
            default:
                return .malformedResponse
            }
        }
        return .malformedResponse
    }
}
