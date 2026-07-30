import Foundation
import Testing
@testable import Prism

@Suite("Stock position creation")
struct StockPositionCreationControllerTests {
    private let now = Date(timeIntervalSince1970: 1_783_728_000)

    @Test("User creates a verified stock position with a market-backed valuation")
    @MainActor
    func createsVerifiedPosition() async throws {
        let store = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: try emptySnapshot()
            ),
            clock: StockCreationClock(now)
        )
        await store.load()
        let instrument = try InstrumentIdentifier(
            venue: .nasdaq,
            symbol: "AAPL"
        )
        let security = try ListedCompanyStock(
            officialName: "Apple Inc.",
            instrument: instrument
        )
        let quote = try marketQuote(
            instrument: instrument,
            price: 25
        )
        let controller = StockPositionCreationController(
            store: store,
            directoryProvider: StockCreationDirectoryProvider(
                matches: [security]
            ),
            quoteProvider: try StockCreationQuoteProvider(
                quote: quote
            ),
            clock: StockCreationClock(now)
        )

        await controller.search(
            market: .unitedStates,
            exactCode: " aapl "
        )
        #expect(controller.matches == [security])
        await controller.confirm(security)

        let saved = await controller.save(
            StockPositionCreationInput(
                quantity: "4",
                averageCostPerShare: "20",
                accountID: nil
            )
        )

        #expect(saved)
        let snapshot = try #require(store.snapshot)
        let asset = try #require(snapshot.portfolio.activeAssets.first)
        #expect(asset.name == "Apple Inc.")
        #expect(asset.category == .stock)
        #expect(asset.instrumentIdentifier == instrument)
        #expect(asset.market == .unitedStates)
        #expect(asset.currency == .usd)
        #expect(asset.quantity == 4)
        let expectedCost = try Money(
            80,
            currency: .usd
        )
        #expect(asset.costBasis == expectedCost)
        let valuation = try #require(
            snapshot.portfolio.latestValuation(
                for: asset.id
            )
        )
        let expectedValue = try Money(
            100,
            currency: .usd
        )
        #expect(valuation.value == expectedValue)
        #expect(valuation.asOf == quote.marketTime)
        #expect(valuation.method == .marketPrice)
        #expect(valuation.source == "Stock Creation Provider")
    }

    @Test("Verified stock uses explicit manual unit price when quote is unavailable")
    @MainActor
    func manualPriceFallback() async throws {
        let store = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: try emptySnapshot()
            ),
            clock: StockCreationClock(now)
        )
        await store.load()
        let instrument = try InstrumentIdentifier(
            venue: .hongKong,
            symbol: "00700"
        )
        let security = try ListedCompanyStock(
            officialName: "腾讯控股",
            instrument: instrument
        )
        let controller = StockPositionCreationController(
            store: store,
            directoryProvider: StockCreationDirectoryProvider(
                matches: [security]
            ),
            quoteProvider:
                try FailingStockCreationQuoteProvider(
                    error: .serviceUnavailable
                ),
            clock: StockCreationClock(now)
        )

        await controller.search(
            market: .hongKong,
            exactCode: "00700"
        )
        await controller.confirm(security)
        let saved = await controller.save(
            StockPositionCreationInput(
                quantity: "3",
                averageCostPerShare: "",
                accountID: nil,
                manualUnitPrice: "320",
                manualValuationDate: now,
                manualValuationSource: "券商结单"
            )
        )

        #expect(saved)
        let snapshot = try #require(store.snapshot)
        let asset = try #require(
            snapshot.portfolio.activeAssets.first
        )
        #expect(asset.costBasis == nil)
        let valuation = try #require(
            snapshot.portfolio.latestValuation(
                for: asset.id
            )
        )
        let expectedValue = try Money(
            960,
            currency: .hkd
        )
        #expect(valuation.value == expectedValue)
        #expect(valuation.asOf == now)
        #expect(valuation.source == "券商结单")
        #expect(valuation.method == .manual)
    }

    @Test("Same account cannot contain duplicate active stock positions")
    @MainActor
    func rejectsDuplicateActivePosition() async throws {
        let store = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: try emptySnapshot()
            ),
            clock: StockCreationClock(now)
        )
        await store.load()
        let instrument = try InstrumentIdentifier(
            venue: .nasdaq,
            symbol: "AAPL"
        )
        let security = try ListedCompanyStock(
            officialName: "Apple Inc.",
            instrument: instrument
        )
        let quote = try marketQuote(
            instrument: instrument,
            price: 25
        )

        for expectedSuccess in [true, false] {
            let controller =
                StockPositionCreationController(
                    store: store,
                    directoryProvider:
                        StockCreationDirectoryProvider(
                            matches: [security]
                        ),
                    quoteProvider:
                        try StockCreationQuoteProvider(
                            quote: quote
                        ),
                    clock:
                        StockCreationClock(now)
                )
            await controller.search(
                market: .unitedStates,
                exactCode: "AAPL"
            )
            await controller.confirm(security)
            #expect(
                await controller.save(
                    StockPositionCreationInput(
                        quantity: "2",
                        accountID: nil
                    )
                ) == expectedSuccess
            )
        }

        #expect(
            store.snapshot?.portfolio
                .activeAssets.count == 1
        )
    }

    @Test("Closing a position archives it and a later purchase creates a new active position")
    @MainActor
    func closesAndReopensAsNewPosition() async throws {
        let store = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: try emptySnapshot()
            ),
            clock: StockCreationClock(now)
        )
        await store.load()
        let instrument = try InstrumentIdentifier(
            venue: .shanghai,
            symbol: "600519"
        )
        let security = try ListedCompanyStock(
            officialName: "贵州茅台",
            instrument: instrument
        )
        let quote = try marketQuote(
            instrument: instrument,
            price: 1_500
        )

        func createPosition() async throws -> Bool {
            let controller = StockPositionCreationController(
                store: store,
                directoryProvider:
                    StockCreationDirectoryProvider(
                        matches: [security]
                    ),
                quoteProvider:
                    try StockCreationQuoteProvider(
                        quote: quote
                    ),
                clock: StockCreationClock(now)
            )
            await controller.search(
                market: .mainlandChina,
                exactCode: "600519"
            )
            await controller.confirm(security)
            return await controller.save(
                StockPositionCreationInput(
                    quantity: "1",
                    accountID: nil
                )
            )
        }

        #expect(try await createPosition())
        let originalID = try #require(
            store.snapshot?.portfolio
                .activeAssets.first?.id
        )
        await store.archiveAsset(
            id: originalID
        )
        #expect(try await createPosition())

        let assets = try #require(
            store.snapshot?.portfolio.assets
        )
        #expect(assets.count == 2)
        #expect(
            assets.filter(\.isArchived)
                .map(\.id) == [originalID]
        )
        let active = try #require(
            assets.first {
                !$0.isArchived
            }
        )
        #expect(active.id != originalID)
        #expect(
            active.instrumentIdentifier
                == instrument
        )
    }

    @Test("Clearing a confirming stock prevents its late quote from being saved")
    @MainActor
    func invalidatesLateConfirmationQuote() async throws {
        let store = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: try emptySnapshot()
            ),
            clock: StockCreationClock(now)
        )
        await store.load()
        let instrument = try InstrumentIdentifier(
            venue: .nasdaq,
            symbol: "AAPL"
        )
        let security = try ListedCompanyStock(
            officialName: "Apple Inc.",
            instrument: instrument
        )
        let provider =
            try SuspendedStockCreationQuoteProvider(
                quote: marketQuote(
                    instrument: instrument,
                    price: 25
                )
            )
        let controller =
            StockPositionCreationController(
                store: store,
                directoryProvider:
                    StockCreationDirectoryProvider(
                        matches: [security]
                    ),
                quoteProvider: provider,
                clock:
                    StockCreationClock(now)
            )
        await controller.search(
            market: .unitedStates,
            exactCode: "AAPL"
        )
        let task = Task {
            await controller.confirm(
                security
            )
        }
        await provider.waitUntilStarted()

        #expect(controller.isConfirming)
        #expect(
            !(await controller.save(
                StockPositionCreationInput(
                    quantity: "1",
                    accountID: nil
                )
            ))
        )
        controller.clearSelection()
        provider.resume()
        await task.value

        #expect(
            controller.confirmedSecurity
                == nil
        )
        #expect(controller.quote == nil)
        #expect(
            store.snapshot?.portfolio
                .assets.isEmpty == true
        )
    }

    private func emptySnapshot() throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: now
            ),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: now
        )
    }

    private func marketQuote(
        instrument: InstrumentIdentifier,
        price: Decimal
    ) throws -> MarketQuote {
        let marketTime = now.addingTimeInterval(-300)
        return try MarketQuote(
            instrument: instrument,
            price: Money(
                price,
                currency: instrument.currency
            ),
            marketTime: marketTime,
            provenance: ExternalDataProvenance(
                providerID: "stock-creation-test",
                sourceName: "Stock Creation Provider",
                sourceURL: URL(
                    string: "https://example.com/quotes"
                )!,
                retrievedAt: now,
                marketTime: marketTime,
                isDelayed: true,
                delaySeconds: 300,
                licenseID: "commercial-test",
                permittedUse: .commercialDisplay,
                termsURL: URL(
                    string: "https://example.com/terms"
                )!
            )
        )
    }
}

private final class SuspendedStockCreationQuoteProvider:
    QuoteProvider,
    @unchecked Sendable {
    let descriptor: ProviderDescriptor
    private let quote: MarketQuote
    private let lock = NSLock()
    private var started = false
    private var continuation:
        CheckedContinuation<
            [MarketQuote],
            Never
        >?

    init(quote: MarketQuote) throws {
        descriptor = try ProviderDescriptor(
            providerID:
                quote.provenance.providerID,
            displayName:
                quote.provenance.sourceName,
            quoteTTLSeconds: 3_600,
            fxTTLSeconds: nil
        )
        self.quote = quote
    }

    func quotes(
        for instruments:
            [InstrumentIdentifier]
    ) async throws -> [MarketQuote] {
        await withCheckedContinuation {
            continuation in
            lock.withLock {
                started = true
                self.continuation =
                    continuation
            }
        }
    }

    func waitUntilStarted() async {
        while !lock.withLock({
            started
        }) {
            await Task.yield()
        }
    }

    func resume() {
        let continuation =
            lock.withLock {
                let value =
                    self.continuation
                self.continuation = nil
                return value
            }
        continuation?.resume(
            returning: [quote]
        )
    }
}

private struct StockCreationClock: AppClock {
    let value: Date

    init(_ value: Date) {
        self.value = value
    }

    func now() -> Date {
        value
    }
}

private struct StockCreationDirectoryProvider:
    SecurityDirectoryProvider {
    let providerID = "stock-creation-test"
    let matches: [ListedCompanyStock]

    func companyStocks(
        matchingExact code: String,
        in market: Market
    ) async throws -> [ListedCompanyStock] {
        matches
    }
}

private struct StockCreationQuoteProvider: QuoteProvider {
    let descriptor: ProviderDescriptor
    let quote: MarketQuote

    init(quote: MarketQuote) throws {
        descriptor = try ProviderDescriptor(
            providerID: quote.provenance.providerID,
            displayName:
                quote.provenance.sourceName,
            quoteTTLSeconds: 3_600,
            fxTTLSeconds: nil
        )
        self.quote = quote
    }

    func quotes(
        for instruments: [InstrumentIdentifier]
    ) async throws -> [MarketQuote] {
        [quote]
    }
}

private struct FailingStockCreationQuoteProvider:
    QuoteProvider {
    let descriptor: ProviderDescriptor
    let error: ProviderError

    init(error: ProviderError) throws {
        descriptor = try ProviderDescriptor(
            providerID: "stock-creation-test",
            displayName:
                "Stock Creation Provider",
            quoteTTLSeconds: 3_600,
            fxTTLSeconds: nil
        )
        self.error = error
    }

    func quotes(
        for instruments: [InstrumentIdentifier]
    ) async throws -> [MarketQuote] {
        throw error
    }
}
