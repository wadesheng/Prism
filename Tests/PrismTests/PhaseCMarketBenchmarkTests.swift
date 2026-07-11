import Foundation
import Testing
@testable import Prism

@Suite("Phase C market foundation benchmark")
struct PhaseCMarketBenchmarkTests {
    private let now = Date(timeIntervalSince1970: 1_783_728_000)

    @Test("1,000 applied instruments and 10,000 encrypted cached quotes remain bounded")
    @MainActor
    func maximumSupportedMarketLoad() async throws {
        let location = try makeTemporaryLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let assets = try (0..<1_000).map { index in
            try Asset(
                id: phaseCMarketUUID(index),
                name: "Mapped Asset \(index)",
                category: .stock,
                market: .unitedStates,
                currency: .usd,
                liquidity: .high,
                instrumentIdentifier: InstrumentIdentifier(
                    venue: .nasdaq,
                    symbol: String(format: "M%04d", index)
                ),
                quantity: 10
            )
        }
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(assets: assets),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .usd,
            revision: 7,
            updatedAt: now
        )
        let ledgerRepository = try await EncryptedSQLiteLedgerRepository.open(
            databaseURL: location.ledger,
            keyProvider: FixedLedgerKeyProvider(key: Data(repeating: 0x71, count: 32)),
            initialSnapshot: ledger
        )
        let store = AppStore(
            repository: ledgerRepository,
            clock: PhaseCMarketBenchmarkClock(
                value: now.addingTimeInterval(10)
            )
        )
        await store.load()

        var refreshMilliseconds: [Double] = []
        var lastProposal: MarketRefreshProposal?
        var everyApplicationSucceeded = true
        for run in 0..<5 {
            let retrievalTime = now.addingTimeInterval(Double(run))
            let provider = try PhaseCMarketBenchmarkQuoteProvider(
                retrievedAt: retrievalTime,
                marketTime: now.addingTimeInterval(-60)
            )
            let service = MarketRefreshService(quoteProvider: provider)
            let snapshot = try #require(store.snapshot)
            let started = ContinuousClock.now
            let proposal = try await service.refresh(
                snapshot: snapshot,
                now: retrievalTime
            )
            everyApplicationSucceeded = await store.applyMarketData(proposal)
                && everyApplicationSucceeded
            lastProposal = proposal
            refreshMilliseconds.append(milliseconds(since: started))
        }

        let cachedQuotes = try (0..<MarketCacheSnapshot.maximumQuoteCount).map {
            index in
            try PhaseCMarketBenchmarkQuoteProvider.quote(
                instrument: InstrumentIdentifier(
                    venue: .nasdaq,
                    symbol: String(format: "Q%05d", index)
                ),
                price: Decimal(index + 1),
                retrievedAt: now,
                marketTime: now.addingTimeInterval(-60)
            )
        }
        let reverseOrderedQuotes = Array(cachedQuotes.reversed())
        let cacheRepository = try await EncryptedMarketCacheRepository.open(
            fileURL: location.cache,
            keyProvider: FixedMarketCacheKeyProvider(
                key: Data(repeating: 0x72, count: 32)
            )
        )
        var cacheMilliseconds: [Double] = []
        var decodedCount = 0
        for run in 0..<5 {
            let started = ContinuousClock.now
            let cache = try MarketCacheSnapshot(
                quotes: reverseOrderedQuotes,
                fxRates: [],
                revision: run,
                updatedAt: now.addingTimeInterval(Double(run))
            )
            try await cacheRepository.save(
                cache,
                expectedRevision: run == 0 ? nil : run - 1
            )
            let decoded = try #require(await cacheRepository.load())
            cacheMilliseconds.append(milliseconds(since: started))
            decodedCount = decoded.quotes.count
        }
        let encryptedByteCount = try encryptedFileSize(location.cache)

        let refresh = summary(refreshMilliseconds)
        let cache = summary(cacheMilliseconds)
        print(
            "PHASE_C_MARKET_BENCHMARK instruments=1000 cache_observations=10000 "
                + "runs=5 applied_refresh_median_ms=\(format(refresh.median)) "
                + "applied_refresh_max_ms=\(format(refresh.maximum)) "
                + "encrypted_cache_median_ms=\(format(cache.median)) "
                + "encrypted_cache_max_ms=\(format(cache.maximum)) "
                + "encrypted_bytes=\(encryptedByteCount)"
        )

        #expect(everyApplicationSucceeded)
        #expect(lastProposal?.valuationUpdates.count == 1_000)
        #expect(lastProposal?.issues.isEmpty == true)
        #expect(store.snapshot?.revision == ledger.revision + 5)
        #expect(store.snapshot?.portfolio.valuations.count == 1_000)
        #expect(decodedCount == MarketCacheSnapshot.maximumQuoteCount)
        if PerformanceAssertionGate.isEnabled {
            #expect(refresh.maximum < 5_000)
            #expect(cache.maximum < 5_000)
        }
    }

    private func milliseconds(since started: ContinuousClock.Instant) -> Double {
        let elapsed = started.duration(to: .now)
        return Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) / 1e15
    }

    private func summary(_ values: [Double]) -> (median: Double, maximum: Double) {
        let ordered = values.sorted()
        return (ordered[ordered.count / 2], ordered.last ?? 0)
    }

    private func format(_ value: Double) -> String {
        String(format: "%.3f", value)
    }

    private func makeTemporaryLocation() throws -> (
        directory: URL,
        ledger: URL,
        cache: URL
    ) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-phase-c-benchmark-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return (
            directory,
            directory.appendingPathComponent("ledger.sqlite3"),
            directory.appendingPathComponent("market-cache.enc")
        )
    }

    private func encryptedFileSize(_ file: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        return try #require((attributes[.size] as? NSNumber)?.intValue)
    }
}

private struct PhaseCMarketBenchmarkQuoteProvider: QuoteProvider {
    let descriptor: ProviderDescriptor
    let retrievedAt: Date
    let marketTime: Date

    init(retrievedAt: Date, marketTime: Date) throws {
        descriptor = try ProviderDescriptor(
            providerID: "phase-c-benchmark",
            displayName: "Phase C Benchmark",
            quoteTTLSeconds: 3_600,
            fxTTLSeconds: nil
        )
        self.retrievedAt = retrievedAt
        self.marketTime = marketTime
    }

    func commercialUseValidThrough(
        for instruments: [InstrumentIdentifier],
        now: Date
    ) throws -> Date? { nil }

    func quotes(for instruments: [InstrumentIdentifier]) async throws -> [MarketQuote] {
        try instruments.enumerated().map { offset, instrument in
            try Self.quote(
                instrument: instrument,
                price: Decimal(offset + 100),
                retrievedAt: retrievedAt,
                marketTime: marketTime
            )
        }
    }

    static func quote(
        instrument: InstrumentIdentifier,
        price: Decimal,
        retrievedAt: Date,
        marketTime: Date
    ) throws -> MarketQuote {
        let provenance = try ExternalDataProvenance(
            providerID: "phase-c-benchmark",
            sourceName: "Phase C Benchmark",
            sourceURL: URL(string: "https://example.com/phase-c-benchmark")!,
            retrievedAt: retrievedAt,
            marketTime: marketTime,
            isDelayed: true,
            delaySeconds: 60,
            licenseID: "commercial-benchmark",
            permittedUse: .commercialDisplay,
            termsURL: URL(string: "https://example.com/terms")!
        )
        return try MarketQuote(
            instrument: instrument,
            price: Money(price, currency: .usd),
            marketTime: marketTime,
            provenance: provenance
        )
    }
}

private struct PhaseCMarketBenchmarkClock: AppClock {
    let value: Date
    func now() -> Date { value }
}

private func phaseCMarketUUID(_ value: Int) -> UUID {
    let suffix = String(format: "%012x", value)
    return UUID(uuidString: "71000000-0000-0000-0000-\(suffix)")!
}
