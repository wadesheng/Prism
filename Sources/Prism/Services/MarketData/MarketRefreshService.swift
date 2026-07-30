import Foundation

public enum MarketRefreshServiceError: Error, Equatable, Sendable {
    case invalidNow
}

public enum MarketRefreshIssue: Equatable, Sendable {
    case missingQuantity(assetID: UUID)
    case invalidQuantity(assetID: UUID)
    case quoteProvider(ProviderError)
    case directoryProvider(ProviderError)
    case fxProvider(ProviderError)
    case futureQuote(assetID: UUID)
    case staleQuote(assetID: UUID)
    case olderQuote(assetID: UUID)
    case invalidQuote(assetID: UUID)
    case futureFX(CurrencyPair)
    case staleFX(CurrencyPair)
    case olderFX(CurrencyPair)
    case invalidFX(CurrencyPair)
    case cacheLoadFailed
    case cacheSaveFailed
}

public struct StockOfficialNameUpdate:
    Equatable, Sendable {
    public let instrument: InstrumentIdentifier
    public let officialName: String

    init(
        instrument: InstrumentIdentifier,
        officialName: String
    ) {
        self.instrument = instrument
        self.officialName = officialName
    }
}

public struct StaleQuoteFallback: Equatable, Sendable {
    public let assetID: UUID
    public let quote: MarketQuote
    public let age: TimeInterval
    public let failure: ProviderError
    public let licenseValidThrough: Date?

    init(
        assetID: UUID,
        quote: MarketQuote,
        age: TimeInterval,
        failure: ProviderError,
        licenseValidThrough: Date? = nil
    ) {
        self.assetID = assetID
        self.quote = quote
        self.age = age
        self.failure = failure
        self.licenseValidThrough = licenseValidThrough
    }
}

public struct StaleFXFallback: Equatable, Sendable {
    public let pair: CurrencyPair
    public let rate: ExternalFXRate
    public let age: TimeInterval
    public let failure: ProviderError
    public let licenseValidThrough: Date?

    init(
        pair: CurrencyPair,
        rate: ExternalFXRate,
        age: TimeInterval,
        failure: ProviderError,
        licenseValidThrough: Date? = nil
    ) {
        self.pair = pair
        self.rate = rate
        self.age = age
        self.failure = failure
        self.licenseValidThrough = licenseValidThrough
    }
}

public struct MarketValuationUpdate: Equatable, Sendable {
    public let assetID: UUID
    public let instrument: InstrumentIdentifier
    public let quantity: Decimal
    public let quote: MarketQuote
    public let valuation: Valuation
    public let freshThrough: Date
    public let licenseValidThrough: Date?

    init(
        assetID: UUID,
        instrument: InstrumentIdentifier,
        quantity: Decimal,
        quote: MarketQuote,
        valuation: Valuation,
        freshThrough: Date,
        licenseValidThrough: Date?
    ) {
        self.assetID = assetID
        self.instrument = instrument
        self.quantity = quantity
        self.quote = quote
        self.valuation = valuation
        self.freshThrough = freshThrough
        self.licenseValidThrough = licenseValidThrough
    }
}

public struct MarketFXRateUpdate: Equatable, Sendable {
    public let externalRate: ExternalFXRate
    public let rate: ExchangeRate
    public let freshThrough: Date
    public let licenseValidThrough: Date?

    init(
        externalRate: ExternalFXRate,
        rate: ExchangeRate,
        freshThrough: Date,
        licenseValidThrough: Date?
    ) {
        self.externalRate = externalRate
        self.rate = rate
        self.freshThrough = freshThrough
        self.licenseValidThrough = licenseValidThrough
    }
}

public struct MarketRefreshProposal: Equatable, Sendable {
    public let ledgerRevision: Int
    public let generatedAt: Date
    public let valuationUpdates: [MarketValuationUpdate]
    public let fxRateUpdates: [MarketFXRateUpdate]
    public let stockNameUpdates:
        [StockOfficialNameUpdate]
    public let issues: [MarketRefreshIssue]
    public let staleQuoteFallbacks: [StaleQuoteFallback]
    public let staleFXFallbacks: [StaleFXFallback]

    init(
        ledgerRevision: Int,
        generatedAt: Date,
        valuationUpdates: [MarketValuationUpdate],
        fxRateUpdates: [MarketFXRateUpdate],
        stockNameUpdates:
            [StockOfficialNameUpdate] = [],
        issues: [MarketRefreshIssue],
        staleQuoteFallbacks: [StaleQuoteFallback] = [],
        staleFXFallbacks: [StaleFXFallback] = []
    ) {
        self.ledgerRevision = ledgerRevision
        self.generatedAt = generatedAt
        self.valuationUpdates = valuationUpdates
        self.fxRateUpdates = fxRateUpdates
        self.stockNameUpdates =
            stockNameUpdates
        self.issues = issues
        self.staleQuoteFallbacks = staleQuoteFallbacks
        self.staleFXFallbacks = staleFXFallbacks
    }
}

private struct StockDirectoryLookupResult:
    Sendable {
    let instrument: InstrumentIdentifier
    let result:
        Result<
            ListedCompanyStock?,
            ProviderError
        >
}

public struct MarketRefreshService: Sendable {
    static let maximumNameRefreshLookupsPerRun =
        16
    private let quoteProvider: (any QuoteProvider)?
    private let directoryProvider:
        (any SecurityDirectoryProvider)?
    private let fxProvider: (any FXRateProvider)?
    private let cacheRepository: (any MarketCacheRepository)?

    public init(
        quoteProvider: (any QuoteProvider)? = nil,
        directoryProvider:
            (any SecurityDirectoryProvider)? = nil,
        fxProvider: (any FXRateProvider)? = nil,
        cacheRepository: (any MarketCacheRepository)? = nil
    ) {
        self.quoteProvider = quoteProvider
        self.directoryProvider =
            directoryProvider
        self.fxProvider = fxProvider
        self.cacheRepository = cacheRepository
    }

    public func refresh(
        snapshot: LedgerSnapshot,
        now: Date = Date()
    ) async throws -> MarketRefreshProposal {
        try Task.checkCancellation()
        guard BusinessDateValidator.isSupportedUTCInstant(now) else {
            throw MarketRefreshServiceError.invalidNow
        }

        var issues: [MarketRefreshIssue] = []
        let cachedSnapshot: MarketCacheSnapshot?
        if let cacheRepository {
            do {
                cachedSnapshot = try await cacheRepository.load()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                cachedSnapshot = nil
                issues.append(.cacheLoadFailed)
            }
        } else {
            cachedSnapshot = nil
        }
        try Task.checkCancellation()
        let mappedAssets = snapshot.portfolio.activeAssets
            .filter { $0.instrumentIdentifier != nil }
            .sorted { $0.id.uuidString < $1.id.uuidString }
        var assetsByInstrument: [InstrumentIdentifier: [Asset]] = [:]
        for asset in mappedAssets {
            guard let quantity = asset.quantity else {
                issues.append(.missingQuantity(assetID: asset.id))
                continue
            }
            guard !quantity.isNaN, quantity > .zero else {
                issues.append(.invalidQuantity(assetID: asset.id))
                continue
            }
            assetsByInstrument[asset.instrumentIdentifier!, default: []].append(asset)
        }

        var stockNameUpdates:
            [StockOfficialNameUpdate] = []
        if let directoryProvider {
            let stockInstruments = Set(
                mappedAssets.compactMap {
                    $0.category == .stock
                        ? $0.instrumentIdentifier
                        : nil
                }
            ).sorted {
                $0.canonical < $1.canonical
            }
            let scheduled =
                Self.rotatedNameRefreshBatch(
                    stockInstruments,
                    revision: snapshot.revision,
                    now: now
                )
            let results = await withTaskGroup(
                of:
                    StockDirectoryLookupResult
                    .self,
                returning:
                    [StockDirectoryLookupResult]
                    .self
            ) { group in
                for instrument in scheduled {
                    group.addTask {
                        do {
                            let matches =
                                try await ProviderContract
                                    .companyStocks(
                                        from:
                                            directoryProvider,
                                        matchingExact:
                                            instrument
                                                .symbol,
                                        in:
                                            instrument
                                                .market
                                    )
                            return StockDirectoryLookupResult(
                                instrument:
                                    instrument,
                                result:
                                    .success(
                                        matches.first {
                                            $0.instrument
                                                == instrument
                                        }
                                    )
                            )
                        } catch let error
                            as ProviderError {
                            return StockDirectoryLookupResult(
                                instrument:
                                    instrument,
                                result:
                                    .failure(
                                        error
                                    )
                            )
                        } catch {
                            return StockDirectoryLookupResult(
                                instrument:
                                    instrument,
                                result:
                                    .failure(
                                        .malformedResponse
                                    )
                            )
                        }
                    }
                }
                var collected:
                    [StockDirectoryLookupResult] = []
                for await result in group {
                    collected.append(result)
                }
                return collected
            }
            for result in results.sorted(
                by: {
                    $0.instrument.canonical
                        < $1.instrument
                            .canonical
                }
            ) {
                switch result.result {
                case .success(let security):
                    guard let security else {
                        continue
                    }
                    let needsUpdate =
                        assetsByInstrument[
                            result.instrument,
                            default: []
                        ].contains {
                            $0.category == .stock
                                && $0.name
                                    != security
                                        .officialName
                        }
                    if needsUpdate {
                        stockNameUpdates.append(
                            StockOfficialNameUpdate(
                                instrument:
                                    result.instrument,
                                officialName:
                                    security
                                        .officialName
                            )
                        )
                    }
                case .failure(let error):
                    if error == .cancelled {
                        throw CancellationError()
                    }
                    let issue =
                        MarketRefreshIssue
                            .directoryProvider(
                                error
                            )
                    if !issues.contains(issue) {
                        issues.append(issue)
                    }
                }
            }
        }

        let instruments = assetsByInstrument.keys.sorted {
            $0.canonical < $1.canonical
        }
        let latestValuationDates = snapshot.portfolio.valuations.reduce(
            into: [UUID: Date]()
        ) { result, valuation in
            result[valuation.assetID] = max(
                result[valuation.assetID] ?? .distantPast,
                valuation.asOf
            )
        }
        let cachedQuotes = Dictionary(
            uniqueKeysWithValues: (cachedSnapshot?.quotes ?? []).map {
                ($0.instrument, $0)
            }
        )
        var refreshedQuotes: [MarketQuote] = []
        var staleQuoteFallbacks: [StaleQuoteFallback] = []
        var valuationUpdates: [MarketValuationUpdate] = []
        if let quoteProvider, !instruments.isEmpty {
            let descriptor = quoteProvider.descriptor
            let quoteTTLSeconds = descriptor.quoteTTLSeconds ?? -1
            let licenseValidThrough: Date?
            let commercialUsePermitted: Bool
            do {
                licenseValidThrough = try quoteProvider.commercialUseValidThrough(
                    for: instruments,
                    now: now
                )
                commercialUsePermitted = licenseValidThrough.map { $0 > now } ?? true
                if !commercialUsePermitted {
                    issues.append(.quoteProvider(.licenseNotPermitted))
                }
            } catch let error as ProviderError {
                licenseValidThrough = nil
                commercialUsePermitted = false
                issues.append(.quoteProvider(error))
            } catch {
                licenseValidThrough = nil
                commercialUsePermitted = false
                issues.append(.quoteProvider(.malformedResponse))
            }
            var resolvedQuotes: [MarketQuote] = []
            var staleQuotesByInstrument: [InstrumentIdentifier: MarketQuote] = [:]
            var instrumentsToFetch: [InstrumentIdentifier] = []
            let cachedInstrumentCandidates = instruments.filter {
                guard let cached = cachedQuotes[$0] else { return false }
                return Self.isUsableCachedQuote(
                    cached,
                    providerID: descriptor.providerID,
                    now: now
                )
            }
            let cacheUsePermitted = commercialUsePermitted
                && !cachedInstrumentCandidates.isEmpty
            for instrument in instruments {
                guard commercialUsePermitted else { continue }
                guard cacheUsePermitted,
                      let cached = cachedQuotes[instrument],
                      Self.isUsableCachedQuote(cached, providerID: descriptor.providerID, now: now) else {
                    instrumentsToFetch.append(instrument)
                    continue
                }
                let age = now.timeIntervalSince(cached.provenance.retrievedAt)
                if age <= TimeInterval(quoteTTLSeconds) {
                    resolvedQuotes.append(cached)
                } else {
                    staleQuotesByInstrument[instrument] = cached
                    instrumentsToFetch.append(instrument)
                }
            }

            for batch in instrumentsToFetch.chunked(
                maximumCount: ProviderContract.maximumBatchSize
            ) {
                do {
                    let quotes = try await ProviderContract.quotes(
                        from: quoteProvider,
                        for: batch
                    )
                    resolvedQuotes.append(contentsOf: quotes)
                    refreshedQuotes.append(contentsOf: quotes)
                } catch let error as ProviderError {
                    if error == .cancelled { throw CancellationError() }
                    issues.append(.quoteProvider(error))
                    Self.appendStaleQuoteFallbacks(
                        for: batch,
                        cached: staleQuotesByInstrument,
                        assetsByInstrument: assetsByInstrument,
                        now: now,
                        failure: error,
                        licenseValidThrough: licenseValidThrough,
                        to: &staleQuoteFallbacks
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    issues.append(.quoteProvider(.malformedResponse))
                    Self.appendStaleQuoteFallbacks(
                        for: batch,
                        cached: staleQuotesByInstrument,
                        assetsByInstrument: assetsByInstrument,
                        now: now,
                        failure: .malformedResponse,
                        licenseValidThrough: licenseValidThrough,
                        to: &staleQuoteFallbacks
                    )
                }
            }

            for quote in resolvedQuotes.sorted(by: {
                $0.instrument.canonical < $1.instrument.canonical
            }) {
                for asset in assetsByInstrument[quote.instrument] ?? [] {
                    guard let quantity = asset.quantity else { continue }
                    if let issue = Self.quoteIssue(
                        quote,
                        for: asset,
                        latestValuationDate: latestValuationDates[asset.id],
                        now: now,
                        ttlSeconds: quoteTTLSeconds
                    ) {
                        issues.append(issue)
                        continue
                    }
                    do {
                        let valuation = try Valuation(
                            assetID: asset.id,
                            value: quote.price.multiplied(by: quantity),
                            asOf: quote.marketTime,
                            source: Self.sourceDescription(
                                quote.provenance,
                                usage: nil
                            ),
                            method: .marketPrice
                        )
                        valuationUpdates.append(
                            MarketValuationUpdate(
                                assetID: asset.id,
                                instrument: quote.instrument,
                                quantity: quantity,
                                quote: quote,
                                valuation: valuation,
                                freshThrough: Self.freshThrough(
                                    retrievedAt: quote.provenance.retrievedAt,
                                    ttlSeconds: quoteTTLSeconds,
                                    licenseValidThrough: licenseValidThrough
                                ),
                                licenseValidThrough: licenseValidThrough
                            )
                        )
                    } catch {
                        issues.append(.invalidQuote(assetID: asset.id))
                    }
                }
            }
        }

        let pairs = Self.requiredCurrencyPairs(in: snapshot)
        let latestFXDates = snapshot.exchangeRateBook.rates.reduce(
            into: [ReciprocalCurrencyPairKey: Date]()
        ) { result, rate in
            let key = ReciprocalCurrencyPairKey(base: rate.base, quote: rate.quote)
            result[key] = max(result[key] ?? .distantPast, rate.asOf)
        }
        let cachedFXRates: [CurrencyPair: ExternalFXRate] = Dictionary(
            uniqueKeysWithValues: (cachedSnapshot?.fxRates ?? []).compactMap { rate in
                guard let pair = try? CurrencyPair(base: rate.base, quote: rate.quote) else {
                    return nil
                }
                return (pair, rate)
            }
        )
        var refreshedFXRates: [ExternalFXRate] = []
        var staleFXFallbacks: [StaleFXFallback] = []
        var fxRateUpdates: [MarketFXRateUpdate] = []
        if let fxProvider, !pairs.isEmpty {
            let descriptor = fxProvider.descriptor
            let fxTTLSeconds = descriptor.fxTTLSeconds ?? -1
            let licenseValidThrough: Date?
            let commercialUsePermitted: Bool
            do {
                licenseValidThrough = try fxProvider.commercialUseValidThrough(
                    for: pairs,
                    now: now
                )
                commercialUsePermitted = licenseValidThrough.map { $0 > now } ?? true
                if !commercialUsePermitted {
                    issues.append(.fxProvider(.licenseNotPermitted))
                }
            } catch let error as ProviderError {
                licenseValidThrough = nil
                commercialUsePermitted = false
                issues.append(.fxProvider(error))
            } catch {
                licenseValidThrough = nil
                commercialUsePermitted = false
                issues.append(.fxProvider(.malformedResponse))
            }
            var resolvedRates: [ExternalFXRate] = []
            var staleRatesByPair: [CurrencyPair: ExternalFXRate] = [:]
            var pairsToFetch: [CurrencyPair] = []
            let cachedPairCandidates = pairs.filter {
                guard let cached = cachedFXRates[$0] else { return false }
                return Self.isUsableCachedFX(
                    cached,
                    providerID: descriptor.providerID,
                    now: now
                )
            }
            let cacheUsePermitted = commercialUsePermitted
                && !cachedPairCandidates.isEmpty
            for pair in pairs {
                guard commercialUsePermitted else { continue }
                guard cacheUsePermitted,
                      let cached = cachedFXRates[pair],
                      Self.isUsableCachedFX(cached, providerID: descriptor.providerID, now: now) else {
                    pairsToFetch.append(pair)
                    continue
                }
                let age = now.timeIntervalSince(cached.provenance.retrievedAt)
                if age <= TimeInterval(fxTTLSeconds) {
                    resolvedRates.append(cached)
                } else {
                    staleRatesByPair[pair] = cached
                    pairsToFetch.append(pair)
                }
            }
            for batch in pairsToFetch.chunked(
                maximumCount: ProviderContract.maximumBatchSize
            ) {
                do {
                    let fetched = try await ProviderContract.rates(
                        from: fxProvider,
                        for: batch
                    )
                    resolvedRates.append(contentsOf: fetched)
                    refreshedFXRates.append(contentsOf: fetched)
                } catch let error as ProviderError {
                    if error == .cancelled { throw CancellationError() }
                    issues.append(.fxProvider(error))
                    Self.appendStaleFXFallbacks(
                        for: batch,
                        cached: staleRatesByPair,
                        now: now,
                        failure: error,
                        licenseValidThrough: licenseValidThrough,
                        to: &staleFXFallbacks
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    issues.append(.fxProvider(.malformedResponse))
                    Self.appendStaleFXFallbacks(
                        for: batch,
                        cached: staleRatesByPair,
                        now: now,
                        failure: .malformedResponse,
                        licenseValidThrough: licenseValidThrough,
                        to: &staleFXFallbacks
                    )
                }
            }

            for externalRate in resolvedRates.sorted(by: {
                Self.canonicalPair(base: $0.base, quote: $0.quote)
                    < Self.canonicalPair(base: $1.base, quote: $1.quote)
            }) {
                let pair = try CurrencyPair(
                    base: externalRate.base,
                    quote: externalRate.quote
                )
                if let issue = Self.fxIssue(
                    externalRate,
                    pair: pair,
                    latestExistingDate: latestFXDates[
                        ReciprocalCurrencyPairKey(
                            base: pair.base,
                            quote: pair.quote
                        )
                    ],
                    now: now,
                    ttlSeconds: fxTTLSeconds
                ) {
                    issues.append(issue)
                    continue
                }
                do {
                    let rate = try ExchangeRate(
                        base: externalRate.base,
                        quote: externalRate.quote,
                        rate: externalRate.rate,
                        asOf: externalRate.marketTime,
                        source: Self.sourceDescription(
                            externalRate.provenance,
                            usage: externalRate.usage
                        )
                    )
                    fxRateUpdates.append(
                        MarketFXRateUpdate(
                            externalRate: externalRate,
                            rate: rate,
                            freshThrough: Self.freshThrough(
                                retrievedAt: externalRate.provenance.retrievedAt,
                                ttlSeconds: fxTTLSeconds,
                                licenseValidThrough: licenseValidThrough
                            ),
                            licenseValidThrough: licenseValidThrough
                        )
                    )
                } catch {
                    issues.append(.invalidFX(pair))
                }
            }
        }

        if let cacheRepository,
           (!refreshedQuotes.isEmpty || !refreshedFXRates.isEmpty) {
            do {
                try await Self.saveCache(
                    cachedSnapshot,
                    refreshedQuotes: refreshedQuotes,
                    refreshedFXRates: refreshedFXRates,
                    now: now,
                    to: cacheRepository
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                issues.append(.cacheSaveFailed)
            }
        }

        valuationUpdates.sort { $0.assetID.uuidString < $1.assetID.uuidString }
        fxRateUpdates.sort {
            Self.canonicalPair(base: $0.rate.base, quote: $0.rate.quote)
                < Self.canonicalPair(base: $1.rate.base, quote: $1.rate.quote)
        }
        staleQuoteFallbacks.sort { $0.assetID.uuidString < $1.assetID.uuidString }
        staleFXFallbacks.sort { $0.pair.canonical < $1.pair.canonical }
        try Task.checkCancellation()
        return MarketRefreshProposal(
            ledgerRevision: snapshot.revision,
            generatedAt: now,
            valuationUpdates: valuationUpdates,
            fxRateUpdates: fxRateUpdates,
            stockNameUpdates:
                stockNameUpdates,
            issues: issues,
            staleQuoteFallbacks: staleQuoteFallbacks,
            staleFXFallbacks: staleFXFallbacks
        )
    }

    static func requiredCurrencyPairs(in snapshot: LedgerSnapshot) -> [CurrencyPair] {
        let assetCurrencies = snapshot.portfolio.activeAssets.map(\.currency)
        let liabilityCurrencies = snapshot.portfolio.activeLiabilities.map {
            $0.balance.currency
        }
        let expectedCashEventCurrencies =
            snapshot.expectedCashEventHistory
                .latest.map {
                    $0.amount.minimum.currency
                }
        return Set(
            assetCurrencies
                + liabilityCurrencies
                + expectedCashEventCurrencies
        )
            .filter { $0 != snapshot.reportingCurrency }
            .compactMap {
                try? CurrencyPair(base: $0, quote: snapshot.reportingCurrency)
            }
            .sorted { $0.canonical < $1.canonical }
    }

    private static func rotatedNameRefreshBatch(
        _ instruments: [InstrumentIdentifier],
        revision: Int,
        now: Date
    ) -> [InstrumentIdentifier] {
        guard !instruments.isEmpty else {
            return []
        }
        let day = Int64(
            floor(
                now.timeIntervalSince1970
                    / 86_400
            )
        )
        let seed = Int64(revision)
            + day
        let count = Int64(
            instruments.count
        )
        let start = Int(
            (seed % count + count)
                % count
        )
        let rotated =
            Array(instruments[start...])
                + Array(
                    instruments[..<start]
                )
        return Array(
            rotated.prefix(
                maximumNameRefreshLookupsPerRun
            )
        )
    }

    static func sourceDescription(
        _ provenance: ExternalDataProvenance,
        usage: ExternalFXRateUsage?
    ) -> String {
        var fields = [
            "provider=\(provenance.providerID)",
            "source=\(provenance.sourceName)",
            "license=\(provenance.licenseID)",
            "use=\(provenance.permittedUse.rawValue)",
            "marketTimeMs=\(millisecondsSince1970(provenance.marketTime))",
            "retrievedAtMs=\(millisecondsSince1970(provenance.retrievedAt))"
        ]
        if let usage { fields.append("rateUsage=\(usage.rawValue)") }
        fields.append("url=\(provenance.sourceURL.absoluteString)")
        return fields.joined(separator: "; ")
    }

    private static func isUsableCachedQuote(
        _ quote: MarketQuote,
        providerID: String,
        now: Date
    ) -> Bool {
        quote.provenance.providerID == providerID
            && quote.provenance.permittedUse == .commercialDisplay
            && quote.marketTime <= now
            && quote.provenance.retrievedAt <= now
    }

    private static func isUsableCachedFX(
        _ rate: ExternalFXRate,
        providerID: String,
        now: Date
    ) -> Bool {
        rate.provenance.providerID == providerID
            && rate.provenance.permittedUse == .commercialDisplay
            && rate.marketTime <= now
            && rate.provenance.retrievedAt <= now
    }

    private static func appendStaleQuoteFallbacks(
        for instruments: [InstrumentIdentifier],
        cached: [InstrumentIdentifier: MarketQuote],
        assetsByInstrument: [InstrumentIdentifier: [Asset]],
        now: Date,
        failure: ProviderError,
        licenseValidThrough: Date?,
        to fallbacks: inout [StaleQuoteFallback]
    ) {
        for instrument in instruments {
            guard let quote = cached[instrument] else { continue }
            let age = now.timeIntervalSince(quote.provenance.retrievedAt)
            for asset in assetsByInstrument[instrument] ?? [] {
                fallbacks.append(
                    StaleQuoteFallback(
                        assetID: asset.id,
                        quote: quote,
                        age: age,
                        failure: failure,
                        licenseValidThrough: licenseValidThrough
                    )
                )
            }
        }
    }

    private static func appendStaleFXFallbacks(
        for pairs: [CurrencyPair],
        cached: [CurrencyPair: ExternalFXRate],
        now: Date,
        failure: ProviderError,
        licenseValidThrough: Date?,
        to fallbacks: inout [StaleFXFallback]
    ) {
        for pair in pairs {
            guard let rate = cached[pair] else { continue }
            fallbacks.append(
                StaleFXFallback(
                    pair: pair,
                    rate: rate,
                    age: now.timeIntervalSince(rate.provenance.retrievedAt),
                    failure: failure,
                    licenseValidThrough: licenseValidThrough
                )
            )
        }
    }

    private static func saveCache(
        _ cached: MarketCacheSnapshot?,
        refreshedQuotes: [MarketQuote],
        refreshedFXRates: [ExternalFXRate],
        now: Date,
        to repository: any MarketCacheRepository
    ) async throws {
        var quotes = Dictionary(
            uniqueKeysWithValues: (cached?.quotes ?? []).map {
                ($0.instrument, $0)
            }
        )
        for quote in refreshedQuotes where quote.provenance.retrievedAt <= now {
            if let existing = quotes[quote.instrument],
               existing.marketTime > quote.marketTime
                || (existing.marketTime == quote.marketTime
                    && existing.provenance.retrievedAt >= quote.provenance.retrievedAt) {
                continue
            }
            quotes[quote.instrument] = quote
        }

        var rates: [CurrencyPair: ExternalFXRate] = Dictionary(
            uniqueKeysWithValues: (cached?.fxRates ?? []).compactMap { rate in
                guard let pair = try? CurrencyPair(base: rate.base, quote: rate.quote) else {
                    return nil
                }
                return (pair, rate)
            }
        )
        for rate in refreshedFXRates where rate.provenance.retrievedAt <= now {
            let pair = try CurrencyPair(base: rate.base, quote: rate.quote)
            if let existing = rates[pair] {
                if existing.marketTime > rate.marketTime
                    || (existing.marketTime == rate.marketTime
                        && existing.provenance.retrievedAt
                            >= rate.provenance.retrievedAt) {
                    continue
                }
            }
            rates[pair] = rate
        }

        let orderedQuotes = quotes.values.sorted {
            $0.instrument.canonical < $1.instrument.canonical
        }
        let orderedRates = rates.values.sorted {
            canonicalPair(base: $0.base, quote: $0.quote)
                < canonicalPair(base: $1.base, quote: $1.quote)
        }
        guard orderedQuotes != cached?.quotes || orderedRates != cached?.fxRates else {
            return
        }
        let revision: Int
        if let current = cached?.revision {
            let (next, overflow) = current.addingReportingOverflow(1)
            guard !overflow else { throw MarketCacheSnapshotError.invalidRevision }
            revision = next
        } else {
            revision = 0
        }
        let snapshot = try MarketCacheSnapshot(
            quotes: orderedQuotes,
            fxRates: orderedRates,
            revision: revision,
            updatedAt: now
        )
        try await repository.save(snapshot, expectedRevision: cached?.revision)
    }

    private static func quoteIssue(
        _ quote: MarketQuote,
        for asset: Asset,
        latestValuationDate: Date?,
        now: Date,
        ttlSeconds: Int
    ) -> MarketRefreshIssue? {
        guard quote.instrument == asset.instrumentIdentifier,
              quote.price.currency == asset.currency,
              quote.provenance.permittedUse == .commercialDisplay else {
            return .invalidQuote(assetID: asset.id)
        }
        guard quote.marketTime <= now, quote.provenance.retrievedAt <= now else {
            return .futureQuote(assetID: asset.id)
        }
        guard now.timeIntervalSince(quote.provenance.retrievedAt)
                <= TimeInterval(ttlSeconds) else {
            return .staleQuote(assetID: asset.id)
        }
        if let latestValuationDate, quote.marketTime < latestValuationDate {
            return .olderQuote(assetID: asset.id)
        }
        return nil
    }

    private static func fxIssue(
        _ externalRate: ExternalFXRate,
        pair: CurrencyPair,
        latestExistingDate: Date?,
        now: Date,
        ttlSeconds: Int
    ) -> MarketRefreshIssue? {
        guard externalRate.provenance.permittedUse == .commercialDisplay,
              externalRate.base == pair.base,
              externalRate.quote == pair.quote else {
            return .invalidFX(pair)
        }
        guard externalRate.marketTime <= now,
              externalRate.provenance.retrievedAt <= now else {
            return .futureFX(pair)
        }
        guard now.timeIntervalSince(externalRate.provenance.retrievedAt)
                <= TimeInterval(ttlSeconds) else {
            return .staleFX(pair)
        }
        return latestExistingDate.map { $0 > externalRate.marketTime } == true
            ? .olderFX(pair)
            : nil
    }

    private static func canonicalPair(base: Currency, quote: Currency) -> String {
        "\(base.isoCode)/\(quote.isoCode)"
    }

    private static func freshThrough(
        retrievedAt: Date,
        ttlSeconds: Int,
        licenseValidThrough: Date?
    ) -> Date {
        let dataExpiry = retrievedAt.addingTimeInterval(TimeInterval(ttlSeconds))
        return licenseValidThrough.map { min(dataExpiry, $0) } ?? dataExpiry
    }

    private static func millisecondsSince1970(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000).rounded(.towardZero))
    }
}

struct ReciprocalCurrencyPairKey: Hashable, Sendable {
    let first: Currency
    let second: Currency

    init(base: Currency, quote: Currency) {
        if base.rawValue < quote.rawValue {
            first = base
            second = quote
        } else {
            first = quote
            second = base
        }
    }
}

private extension Array {
    func chunked(maximumCount: Int) -> [[Element]] {
        guard maximumCount > 0 else { return [] }
        return stride(from: 0, to: count, by: maximumCount).map {
            Array(self[$0..<Swift.min($0 + maximumCount, count)])
        }
    }
}
