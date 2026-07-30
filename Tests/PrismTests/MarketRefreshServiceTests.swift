import Foundation
import Testing
@testable import Prism

@Suite("Validated market refresh application")
struct MarketRefreshServiceTests {
    private let now = Date(timeIntervalSince1970: 1_783_728_000)

    @Test("Builds a read-only proposal and applies quotes and FX in one ledger revision")
    @MainActor
    func happyPathIsAtomic() async throws {
        let asset = try makeAsset(quantity: 10)
        let snapshot = try makeSnapshot(asset: asset, revision: 4)
        let quote = try makeQuote(instrument: asset.instrumentIdentifier!, price: 20)
        let fx = try makeFXRate(base: .usd, quote: .cny, rate: 7.2)
        let service = MarketRefreshService(
            quoteProvider: try RefreshQuoteProvider(quotes: [quote]),
            fxProvider: try RefreshFXProvider(rates: [fx])
        )

        let proposal = try await service.refresh(snapshot: snapshot, now: now)
        let expectedValue = try Money(200, currency: .usd)

        #expect(proposal.ledgerRevision == 4)
        #expect(proposal.valuationUpdates.count == 1)
        #expect(proposal.valuationUpdates[0].valuation.value == expectedValue)
        #expect(proposal.valuationUpdates[0].valuation.source.contains("fake-quotes"))
        #expect(proposal.valuationUpdates[0].valuation.source.contains("marketTimeMs="))
        #expect(proposal.valuationUpdates[0].valuation.source.contains("retrievedAtMs="))
        #expect(proposal.fxRateUpdates.map(\.rate.rate) == [7.2])
        #expect(proposal.issues.isEmpty)

        let repository = RefreshLedgerRepository(snapshot: snapshot, suspendSave: true)
        let store = AppStore(repository: repository, clock: RefreshClock(now))
        await store.load()
        let task = Task { @MainActor in await store.applyMarketData(proposal) }
        await repository.waitUntilSaveSuspends()
        #expect(store.snapshot == snapshot)
        #expect(!(await store.applyMarketData(proposal)))
        #expect(store.lastError == .busy)
        await repository.resumeSave()
        #expect(await task.value)
        #expect(store.snapshot?.revision == 5)
        #expect(store.snapshot?.portfolio.latestValuation(for: asset.id)?.value == expectedValue)
        #expect(store.snapshot?.exchangeRateBook.rates.last?.rate == 7.2)
        #expect(await repository.saveCount == 1)
    }

    @Test("Refresh applies an official company-name change without changing the saved security")
    @MainActor
    func officialStockNameRefresh() async throws {
        let asset = try makeAsset(quantity: 10)
        let snapshot = try makeSnapshot(
            asset: asset,
            revision: 4
        )
        let security = try ListedCompanyStock(
            officialName: "Apple Inc",
            instrument: asset.instrumentIdentifier!
        )
        let service = MarketRefreshService(
            directoryProvider:
                RefreshDirectoryProvider(
                    securities: [security]
                )
        )

        let proposal = try await service.refresh(
            snapshot: snapshot,
            now: now
        )
        #expect(
            proposal.stockNameUpdates
                == [
                    StockOfficialNameUpdate(
                        instrument:
                            security.instrument,
                        officialName:
                            security.officialName
                    )
                ]
        )

        let repository =
            RefreshLedgerRepository(
                snapshot: snapshot
            )
        let store = AppStore(
            repository: repository,
            clock: RefreshClock(now)
        )
        await store.load()
        #expect(
            await store.applyMarketData(
                proposal
            )
        )
        let updated = try #require(
            store.snapshot?.portfolio
                .activeAssets.first
        )
        #expect(updated.name == "Apple Inc")
        #expect(
            updated.instrumentIdentifier
                == asset.instrumentIdentifier
        )
    }

    @Test(
        "A latest USD cash event requests FX and becomes a current forecast after persistence"
    )
    @MainActor
    func expectedCashEventFXRecovery()
        async throws
    {
        let analysisDate = try FinancialDate(
            year: 2026,
            month: 7,
            day: 11
        )
        let cash = try Asset(
            name: "CNY cash",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let valuation = try Valuation(
            assetID: cash.id,
            value: Money(
                1_000,
                currency: .cny
            ),
            asOf:
                now.addingTimeInterval(-60),
            source: "test",
            method: .manual
        )
        let baselineValuation = try Valuation(
            assetID: cash.id,
            value: Money(
                1_000,
                currency: .cny
            ),
            asOf: FinancialDate(
                year: 2026,
                month: 6,
                day: 30
            ).utcStartDate,
            source: "test baseline",
            method: .manual
        )
        let baselineFact = MonthEndAssetFact(
            asset: cash,
            ownership:
                MonthEndAccountOwnership(
                    accountID: nil,
                    accountName: nil,
                    institutionID: nil,
                    institutionName: nil
                ),
            valuation: baselineValuation,
            evidenceDate: try FinancialDate(
                year: 2026,
                month: 6,
                day: 30
            ),
            reviewCadence: .monthly,
            status: .reconciled,
            reviewConfirmation: nil,
            convertedValue: try Money(
                1_000,
                currency: .cny
            )
        )
        let baseline =
            try MonthEndFinancialBaseline(
                cutoff: FinancialDate(
                    year: 2026,
                    month: 6,
                    day: 30
                ),
                reportingCurrency: .cny,
                sourceLedgerRevision: 4,
                version: 1,
                createdAt:
                    analysisDate.utcStartDate,
                assets: [baselineFact],
                liabilities: [],
                exchangeRates: [],
                coverage: MonthEndCoverage(
                    objectCount: 1,
                    convertedObjectCount: 1,
                    convertedAssetValue:
                        Money(
                            1_000,
                            currency: .cny
                        ),
                    convertedLiabilityValue:
                        Money.zero(
                            currency: .cny
                        ),
                    unconvertedValues: []
                )
            )
        let eventID = UUID()
        let firstVersion =
            try ExpectedCashEventVersion(
                eventID: eventID,
                version: 1,
                name: "Original HKD payment",
                direction: .outflow,
                amount:
                    ExpectedCashAmountRange(
                        Money(
                            10,
                            currency: .hkd
                        )
                    ),
                occurrenceDate:
                    FinancialDate(
                        year: 2026,
                        month: 7,
                        day: 20
                    ),
                necessity: .necessary,
                createdAt:
                    now.addingTimeInterval(
                        -7_200
                    )
            )
        let latestVersion =
            try ExpectedCashEventVersion(
                eventID: eventID,
                version: 2,
                name: "Corrected USD payment",
                direction: .outflow,
                amount:
                    ExpectedCashAmountRange(
                        Money(
                            10,
                            currency: .usd
                        )
                    ),
                occurrenceDate:
                    firstVersion
                    .occurrenceDate,
                necessity: .necessary,
                createdAt:
                    now.addingTimeInterval(
                        -3_600
                    )
            )
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [cash],
                valuations: [valuation]
            ),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate:
                        now.addingTimeInterval(
                            -3_600
                        )
                ),
            reportingCurrency: .cny,
            monthEndBaselineHistory:
                MonthEndBaselineHistory(
                    baselines: [baseline]
                ),
            expectedCashEventHistory:
                ExpectedCashEventHistory(
                    versions: [
                        firstVersion,
                        latestVersion,
                    ]
                ),
            revision: 4,
            updatedAt: now
        )
        let activeCurrencies = Set<Currency>(
            snapshot.portfolio
                .activeAssets.map(\.currency)
        )
        #expect(activeCurrencies == [.cny])
        #expect(
            snapshot.portfolio
                .activeLiabilities.isEmpty
        )
        #expect(
            CashSafetyForecastSelector()
                .availability(
                    in: snapshot,
                    analysisDate:
                        analysisDate
                ) == .missing
        )
        let requestedPair = try CurrencyPair(
            base: .usd,
            quote: .cny
        )
        let recorder =
            RefreshFXPairRecorder()
        let fx = try makeFXRate(
            base: .usd,
            quote: .cny,
            rate: 7.2
        )
        let service = try MarketRefreshService(
            fxProvider:
                RecordingRefreshFXProvider(
                    rates: [fx],
                    recorder: recorder
                )
        )

        let proposal = try await service
            .refresh(
                snapshot: snapshot,
                now: now
            )

        #expect(
            await recorder.requestedPairs()
                == [requestedPair]
        )
        #expect(
            proposal.fxRateUpdates.compactMap {
                try? CurrencyPair(
                    base: $0.rate.base,
                    quote: $0.rate.quote
                )
            } == [requestedPair]
        )
        let repository =
            RefreshLedgerRepository(
                snapshot: snapshot
            )
        let store = AppStore(
            repository: repository,
            clock: RefreshClock(now)
        )
        await store.load()
        #expect(
            await store.applyMarketData(
                proposal
            )
        )
        let didPersistRate =
            store.snapshot?
                .exchangeRateBook.rates
                .contains {
                    $0.base == Currency.usd
                        && $0.quote == Currency.cny
                }
                ?? false
        #expect(didPersistRate)
        #expect(
            await store
                .generateCashSafetyForecast(
                    analysisDate:
                        analysisDate,
                    reportingCurrency:
                        Currency.cny,
                    timeZone:
                        TimeZone.gmt,
                    at: now
                )
        )
        let saved = try #require(
            store.snapshot
        )
        let forecast = try #require(
            saved.cashSafetyForecastHistory
                .forecasts.last
        )
        #expect(forecast.gaps.isEmpty)
        #expect(
            CashSafetyForecastSelector()
                .availability(
                    in: saved,
                    analysisDate:
                        analysisDate
                ) == .current(forecast)
        )
    }

    @Test("Same-timestamp valuation and reciprocal FX evidence are replaced, not duplicated")
    @MainActor
    func sameTimestampEvidenceIsReplaced() async throws {
        let asset = try makeAsset(quantity: 10)
        let marketTime = now.addingTimeInterval(-120)
        let existingValuation = try Valuation(
            assetID: asset.id,
            value: Money(100, currency: .usd),
            asOf: marketTime,
            source: "manual",
            method: .manual
        )
        let reciprocal = try ExchangeRate(
            base: .cny,
            quote: .usd,
            rate: 0.14,
            asOf: marketTime,
            source: "older reciprocal"
        )
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [asset],
                valuations: [existingValuation]
            ),
            exchangeRateBook: ExchangeRateBook(
                rates: [reciprocal],
                snapshotDate: now
            ),
            reportingCurrency: .cny,
            revision: 9,
            updatedAt: now.addingTimeInterval(-3_600)
        )
        let quote = try makeQuote(
            instrument: asset.instrumentIdentifier!,
            price: 20,
            marketTime: marketTime,
            retrievedAt: now
        )
        let fx = try makeFXRate(base: .usd, quote: .cny, rate: 7.2)
        let proposal = try await MarketRefreshService(
            quoteProvider: try RefreshQuoteProvider(quotes: [quote]),
            fxProvider: try RefreshFXProvider(rates: [fx])
        ).refresh(snapshot: snapshot, now: now)
        let repository = RefreshLedgerRepository(snapshot: snapshot)
        let store = AppStore(repository: repository, clock: RefreshClock(now))
        await store.load()
        let expectedValue = try Money(200, currency: .usd)

        #expect(await store.applyMarketData(proposal))
        #expect(store.snapshot?.portfolio.valuations.count == 1)
        #expect(store.snapshot?.portfolio.valuations.first?.value == expectedValue)
        #expect(store.snapshot?.exchangeRateBook.rates.count == 1)
        #expect(store.snapshot?.exchangeRateBook.rates.first?.base == .usd)
        #expect(store.snapshot?.exchangeRateBook.rates.first?.rate == 7.2)
    }

    @Test("Missing quantity is explicit and a quote failure does not erase valid FX")
    func partialFailure() async throws {
        let asset = try makeAsset(quantity: nil)
        let quotedAsset = try makeAsset(quantity: 10)
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset, quotedAsset]),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: now.addingTimeInterval(-3_600)
            ),
            reportingCurrency: .cny,
            revision: 1,
            updatedAt: now.addingTimeInterval(-3_600)
        )
        let fx = try makeFXRate(base: .usd, quote: .cny, rate: 7.2)
        let service = MarketRefreshService(
            quoteProvider: try RefreshQuoteProvider(error: .timeout),
            fxProvider: try RefreshFXProvider(rates: [fx])
        )

        let proposal = try await service.refresh(snapshot: snapshot, now: now)

        #expect(proposal.valuationUpdates.isEmpty)
        #expect(proposal.fxRateUpdates.count == 1)
        #expect(proposal.issues.contains(.missingQuantity(assetID: asset.id)))
        #expect(proposal.issues.contains(.quoteProvider(.timeout)))
    }

    @Test("Future, stale, unlicensed, mismatched, and older evidence is never proposed")
    func rejectsInvalidEvidence() async throws {
        let asset = try makeAsset(quantity: 10)
        let later = now.addingTimeInterval(-60)
        let existing = try Valuation(
            assetID: asset.id,
            value: Money(100, currency: .usd),
            asOf: later,
            source: "newer local evidence",
            method: .marketPrice
        )
        let snapshot = try makeSnapshot(asset: asset, valuations: [existing], revision: 2)
        let oldQuote = try makeQuote(
            instrument: asset.instrumentIdentifier!,
            price: 20,
            marketTime: later.addingTimeInterval(-60),
            retrievedAt: now
        )
        let service = MarketRefreshService(
            quoteProvider: try RefreshQuoteProvider(quotes: [oldQuote]),
            fxProvider: nil
        )

        let proposal = try await service.refresh(snapshot: snapshot, now: now)

        #expect(proposal.valuationUpdates.isEmpty)
        #expect(proposal.issues.contains(.olderQuote(assetID: asset.id)))

        let wrong = try InstrumentIdentifier(venue: .nasdaq, symbol: "MSFT")
        let mismatchService = MarketRefreshService(
            quoteProvider: try RefreshQuoteProvider(quotes: [makeQuote(instrument: wrong, price: 30)]),
            fxProvider: nil
        )
        let mismatch = try await mismatchService.refresh(snapshot: snapshot, now: now)
        #expect(mismatch.issues.contains(.quoteProvider(.malformedResponse)))
    }

    @Test("Rejects future, stale, and commercially unlicensed quotes")
    func rejectsUnsafeQuoteEvidence() async throws {
        let asset = try makeAsset(quantity: 10)
        let snapshot = try makeSnapshot(asset: asset, revision: 2)
        let instrument = try #require(asset.instrumentIdentifier)

        let future = try makeQuote(
            instrument: instrument,
            price: 20,
            marketTime: now.addingTimeInterval(60),
            retrievedAt: now.addingTimeInterval(120)
        )
        let futureProposal = try await MarketRefreshService(
            quoteProvider: try RefreshQuoteProvider(quotes: [future])
        ).refresh(snapshot: snapshot, now: now)
        #expect(futureProposal.issues.contains(.futureQuote(assetID: asset.id)))

        let stale = try makeQuote(
            instrument: instrument,
            price: 20,
            marketTime: now.addingTimeInterval(-5_000),
            retrievedAt: now.addingTimeInterval(-4_000)
        )
        let staleProposal = try await MarketRefreshService(
            quoteProvider: try RefreshQuoteProvider(quotes: [stale])
        ).refresh(snapshot: snapshot, now: now)
        #expect(staleProposal.issues.contains(.staleQuote(assetID: asset.id)))

        let unlicensedProvenance = try makeProvenance(
            providerID: "fake-quotes",
            marketTime: now.addingTimeInterval(-120),
            retrievedAt: now,
            permittedUse: .personalOnly
        )
        let unlicensed = try MarketQuote(
            instrument: instrument,
            price: Money(20, currency: .usd),
            marketTime: unlicensedProvenance.marketTime,
            provenance: unlicensedProvenance
        )
        let unlicensedProposal = try await MarketRefreshService(
            quoteProvider: try RefreshQuoteProvider(quotes: [unlicensed])
        ).refresh(snapshot: snapshot, now: now)
        #expect(unlicensedProposal.issues.contains(.quoteProvider(.licenseNotPermitted)))
    }

    @Test("Rejects stale revisions and tampered market proposals before repository access")
    @MainActor
    func appStoreRevalidatesProposal() async throws {
        let asset = try makeAsset(quantity: 10)
        let snapshot = try makeSnapshot(asset: asset, revision: 3)
        let service = MarketRefreshService(
            quoteProvider: try RefreshQuoteProvider(
                quotes: [makeQuote(instrument: asset.instrumentIdentifier!, price: 20)]
            )
        )
        let valid = try await service.refresh(snapshot: snapshot, now: now)
        let repository = RefreshLedgerRepository(snapshot: snapshot)
        let store = AppStore(repository: repository, clock: RefreshClock(now))
        await store.load()

        let stale = MarketRefreshProposal(
            ledgerRevision: 2,
            generatedAt: valid.generatedAt,
            valuationUpdates: valid.valuationUpdates,
            fxRateUpdates: valid.fxRateUpdates,
            issues: valid.issues
        )
        #expect(!(await store.applyMarketData(stale)))
        #expect(store.lastError == .marketDataRevisionMismatch(expected: 3, actual: 2))

        let update = try #require(valid.valuationUpdates.first)
        let tamperedUpdate = MarketValuationUpdate(
            assetID: update.assetID,
            instrument: update.instrument,
            quantity: 11,
            quote: update.quote,
            valuation: update.valuation,
            freshThrough: update.freshThrough,
            licenseValidThrough: update.licenseValidThrough
        )
        let tampered = MarketRefreshProposal(
            ledgerRevision: 3,
            generatedAt: valid.generatedAt,
            valuationUpdates: [tamperedUpdate],
            fxRateUpdates: [],
            issues: []
        )
        #expect(!(await store.applyMarketData(tampered)))
        #expect(store.lastError == .invalidMarketDataProposal)
        #expect(store.snapshot == snapshot)
        #expect(await repository.saveCount == 0)
    }

    @Test("An empty valid proposal is a successful no-op without disk I/O")
    @MainActor
    func emptyProposalDoesNotSave() async throws {
        let asset = try makeAsset(quantity: 10)
        let snapshot = try makeSnapshot(asset: asset, revision: 7)
        let proposal = try await MarketRefreshService().refresh(
            snapshot: snapshot,
            now: now
        )
        let repository = RefreshLedgerRepository(snapshot: snapshot)
        let store = AppStore(repository: repository, clock: RefreshClock(now))
        await store.load()

        #expect(await store.applyMarketData(proposal))
        #expect(store.snapshot == snapshot)
        #expect(await repository.saveCount == 0)
    }

    @Test("More than one provider batch is refreshed without exceeding the contract limit")
    func quoteRequestsAreBatched() async throws {
        let instruments = try (0..<101).map {
            try InstrumentIdentifier(venue: .nasdaq, symbol: "A\($0)")
        }
        let assets = try instruments.map {
            try Asset(
                name: $0.symbol,
                category: .stock,
                market: .unitedStates,
                currency: .usd,
                liquidity: .high,
                instrumentIdentifier: $0,
                quantity: 1
            )
        }
        let quotes = try instruments.map { try makeQuote(instrument: $0, price: 10) }
        let recorder = RefreshBatchRecorder()
        let provider = try RefreshBatchQuoteProvider(quotes: quotes, recorder: recorder)
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(assets: assets),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .cny,
            revision: 1,
            updatedAt: now
        )

        let proposal = try await MarketRefreshService(quoteProvider: provider)
            .refresh(snapshot: snapshot, now: now)

        #expect(proposal.valuationUpdates.count == 101)
        #expect(await recorder.batchSizes == [100, 1])
        #expect(!proposal.issues.contains(.quoteProvider(.batchTooLarge(maximum: 100, actual: 101))))
    }

    @Test("Fresh encrypted cache avoids a provider request and retains full evidence")
    func freshCacheIsUsed() async throws {
        let asset = try makeAsset(quantity: 10)
        let snapshot = try makeSnapshot(asset: asset, revision: 1)
        let quote = try makeQuote(instrument: asset.instrumentIdentifier!, price: 20)
        let cache = RefreshMarketCacheRepository(
            snapshot: try MarketCacheSnapshot(
                quotes: [quote],
                fxRates: [],
                revision: 2,
                updatedAt: now
            )
        )
        let recorder = RefreshBatchRecorder()
        let provider = try CacheAwareQuoteProvider(
            quotes: [],
            error: .timeout,
            recorder: recorder
        )

        let proposal = try await MarketRefreshService(
            quoteProvider: provider,
            cacheRepository: cache
        ).refresh(snapshot: snapshot, now: now)

        #expect(proposal.valuationUpdates.count == 1)
        #expect(await recorder.batchSizes.isEmpty)
        #expect(proposal.valuationUpdates[0].quote.provenance.termsURL.absoluteString.contains("terms"))
        #expect(proposal.staleQuoteFallbacks.isEmpty)
    }

    @Test("Provider failure exposes stale cached evidence without applying it")
    func staleCacheIsExplicit() async throws {
        let asset = try makeAsset(quantity: 10)
        let snapshot = try makeSnapshot(asset: asset, revision: 1)
        let quote = try makeQuote(
            instrument: asset.instrumentIdentifier!,
            price: 19,
            marketTime: now.addingTimeInterval(-5_000),
            retrievedAt: now.addingTimeInterval(-4_000)
        )
        let cache = RefreshMarketCacheRepository(
            snapshot: try MarketCacheSnapshot(
                quotes: [quote],
                fxRates: [],
                revision: 2,
                updatedAt: now
            )
        )
        let provider = try CacheAwareQuoteProvider(
            quotes: [],
            error: .timeout,
            recorder: RefreshBatchRecorder()
        )

        let proposal = try await MarketRefreshService(
            quoteProvider: provider,
            cacheRepository: cache
        ).refresh(snapshot: snapshot, now: now)

        #expect(proposal.valuationUpdates.isEmpty)
        #expect(proposal.issues.contains(.quoteProvider(.timeout)))
        #expect(proposal.staleQuoteFallbacks.count == 1)
        #expect(proposal.staleQuoteFallbacks[0].assetID == asset.id)
        #expect(proposal.staleQuoteFallbacks[0].quote == quote)
        #expect(proposal.staleQuoteFallbacks[0].age == 4_000)
        #expect(proposal.staleQuoteFallbacks[0].failure == .timeout)
    }

    @Test("New provider evidence is merged into the separate cache with one CAS save")
    func refreshedEvidenceIsCached() async throws {
        let asset = try makeAsset(quantity: 10)
        let snapshot = try makeSnapshot(asset: asset, revision: 1)
        let quote = try makeQuote(instrument: asset.instrumentIdentifier!, price: 20)
        let cache = RefreshMarketCacheRepository(snapshot: nil)

        let proposal = try await MarketRefreshService(
            quoteProvider: try RefreshQuoteProvider(quotes: [quote]),
            cacheRepository: cache
        ).refresh(snapshot: snapshot, now: now)

        #expect(proposal.valuationUpdates.count == 1)
        #expect(await cache.snapshot?.quotes == [quote])
        #expect(await cache.snapshot?.revision == 0)
        #expect(await cache.saveCount == 1)
    }

    @Test("A revoked entitlement cannot revive previously licensed cached quotes")
    func revokedEntitlementRejectsCache() async throws {
        let asset = try makeAsset(quantity: 10)
        let snapshot = try makeSnapshot(asset: asset, revision: 1)
        let quote = try makeQuote(instrument: asset.instrumentIdentifier!, price: 20)
        let cache = RefreshMarketCacheRepository(
            snapshot: try MarketCacheSnapshot(
                quotes: [quote],
                fxRates: [],
                revision: 0,
                updatedAt: now
            )
        )
        let recorder = RefreshBatchRecorder()
        let provider = try CacheAwareQuoteProvider(
            quotes: [],
            error: .licenseNotPermitted,
            cacheUseError: .licenseNotPermitted,
            recorder: recorder
        )

        let proposal = try await MarketRefreshService(
            quoteProvider: provider,
            cacheRepository: cache
        ).refresh(snapshot: snapshot, now: now)

        #expect(proposal.valuationUpdates.isEmpty)
        #expect(proposal.staleQuoteFallbacks.isEmpty)
        #expect(proposal.issues.contains(.quoteProvider(.licenseNotPermitted)))
        #expect(await recorder.batchSizes.isEmpty)
    }

    @Test("FX provider failure exposes full stale FX evidence without applying it")
    func staleFXCacheIsExplicit() async throws {
        let asset = try makeAsset(quantity: 10)
        let snapshot = try makeSnapshot(asset: asset, revision: 1)
        let marketTime = now.addingTimeInterval(-5_000)
        let externalRate = try ExternalFXRate(
            base: .usd,
            quote: .cny,
            rate: 7.1,
            marketTime: marketTime,
            provenance: makeProvenance(
                providerID: "fake-fx",
                marketTime: marketTime,
                retrievedAt: now.addingTimeInterval(-4_000)
            )
        )
        let cache = RefreshMarketCacheRepository(
            snapshot: try MarketCacheSnapshot(
                quotes: [],
                fxRates: [externalRate],
                revision: 0,
                updatedAt: now
            )
        )
        let recorder = RefreshBatchRecorder()
        let provider = try CacheAwareFXProvider(
            error: .timeout,
            recorder: recorder
        )

        let proposal = try await MarketRefreshService(
            fxProvider: provider,
            cacheRepository: cache
        ).refresh(snapshot: snapshot, now: now)

        #expect(proposal.fxRateUpdates.isEmpty)
        #expect(proposal.issues.contains(.fxProvider(.timeout)))
        #expect(proposal.staleFXFallbacks.count == 1)
        #expect(proposal.staleFXFallbacks[0].rate == externalRate)
        #expect(proposal.staleFXFallbacks[0].age == 4_000)
        #expect(await recorder.batchSizes == [1])
    }

    @Test("Cache cancellation propagates instead of becoming a partial proposal")
    func cacheCancellationPropagates() async throws {
        let asset = try makeAsset(quantity: 10)
        let snapshot = try makeSnapshot(asset: asset, revision: 1)
        let cache = RefreshMarketCacheRepository(snapshot: nil, cancelOnLoad: true)

        do {
            _ = try await MarketRefreshService(cacheRepository: cache)
                .refresh(snapshot: snapshot, now: now)
            Issue.record("Expected cancellation to propagate")
        } catch {
            #expect(error is CancellationError)
        }
    }

    @Test("Repository failure rolls back the complete market proposal")
    @MainActor
    func repositoryRollback() async throws {
        let asset = try makeAsset(quantity: 10)
        let snapshot = try makeSnapshot(asset: asset, revision: 3)
        let service = MarketRefreshService(
            quoteProvider: try RefreshQuoteProvider(
                quotes: [makeQuote(instrument: asset.instrumentIdentifier!, price: 20)]
            ),
            fxProvider: nil
        )
        let proposal = try await service.refresh(snapshot: snapshot, now: now)
        let repository = RefreshLedgerRepository(snapshot: snapshot, failSave: true)
        let store = AppStore(repository: repository, clock: RefreshClock(now))
        await store.load()

        #expect(!(await store.applyMarketData(proposal)))
        #expect(store.snapshot == snapshot)
        #expect(store.lastError == .repository(.saveFailed))
    }

    @Test("A proposal that expires before application is rejected without saving")
    @MainActor
    func delayedApplicationPastTTLIsRejected() async throws {
        let asset = try makeAsset(quantity: 10)
        let snapshot = try makeSnapshot(asset: asset, revision: 3)
        let proposal = try await MarketRefreshService(
            quoteProvider: try RefreshQuoteProvider(
                quotes: [makeQuote(instrument: asset.instrumentIdentifier!, price: 20)]
            )
        ).refresh(snapshot: snapshot, now: now)
        let repository = RefreshLedgerRepository(snapshot: snapshot)
        let store = AppStore(
            repository: repository,
            clock: RefreshClock(now.addingTimeInterval(3_601))
        )
        await store.load()

        #expect(!(await store.applyMarketData(proposal)))
        #expect(store.lastError == .invalidMarketDataProposal)
        #expect(store.snapshot == snapshot)
        #expect(await repository.saveCount == 0)
    }

    @Test("A proposal cannot outlive its provider license even when data TTL remains valid")
    @MainActor
    func delayedApplicationPastLicenseIsRejected() async throws {
        let asset = try makeAsset(quantity: 10)
        let snapshot = try makeSnapshot(asset: asset, revision: 3)
        let licenseExpiry = now.addingTimeInterval(600)
        let provider = try CacheAwareQuoteProvider(
            quotes: [makeQuote(instrument: asset.instrumentIdentifier!, price: 20)],
            error: nil,
            licenseValidThrough: licenseExpiry,
            recorder: RefreshBatchRecorder()
        )
        let proposal = try await MarketRefreshService(quoteProvider: provider)
            .refresh(snapshot: snapshot, now: now)
        let update = try #require(proposal.valuationUpdates.first)
        #expect(update.licenseValidThrough == licenseExpiry)
        #expect(update.freshThrough == licenseExpiry)

        let repository = RefreshLedgerRepository(snapshot: snapshot)
        let store = AppStore(
            repository: repository,
            clock: RefreshClock(licenseExpiry.addingTimeInterval(1))
        )
        await store.load()

        #expect(!(await store.applyMarketData(proposal)))
        #expect(store.lastError == .invalidMarketDataProposal)
        #expect(await repository.saveCount == 0)
    }

    private func makeAsset(quantity: Decimal?) throws -> Asset {
        try Asset(
            name: "Apple",
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .high,
            instrumentIdentifier: InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL"),
            quantity: quantity
        )
    }

    private func makeSnapshot(
        asset: Asset,
        valuations: [Valuation] = [],
        revision: Int
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset], valuations: valuations),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now.addingTimeInterval(-3_600)),
            reportingCurrency: .cny,
            revision: revision,
            updatedAt: now.addingTimeInterval(-3_600)
        )
    }

    private func makeQuote(
        instrument: InstrumentIdentifier,
        price: Decimal,
        marketTime: Date? = nil,
        retrievedAt: Date? = nil
    ) throws -> MarketQuote {
        let marketTime = marketTime ?? now.addingTimeInterval(-120)
        let retrievedAt = retrievedAt ?? now
        let provenance = try makeProvenance(
            providerID: "fake-quotes",
            marketTime: marketTime,
            retrievedAt: retrievedAt
        )
        return try MarketQuote(
            instrument: instrument,
            price: Money(price, currency: instrument.currency),
            marketTime: marketTime,
            provenance: provenance
        )
    }

    private func makeFXRate(base: Currency, quote: Currency, rate: Decimal) throws -> ExternalFXRate {
        let marketTime = now.addingTimeInterval(-120)
        return try ExternalFXRate(
            base: base,
            quote: quote,
            rate: rate,
            marketTime: marketTime,
            provenance: makeProvenance(
                providerID: "fake-fx",
                marketTime: marketTime,
                retrievedAt: now
            )
        )
    }

    private func makeProvenance(
        providerID: String,
        marketTime: Date,
        retrievedAt: Date,
        permittedUse: ExternalDataUse = .commercialDisplay
    ) throws -> ExternalDataProvenance {
        try ExternalDataProvenance(
            providerID: providerID,
            sourceName: providerID,
            sourceURL: URL(string: "https://example.com/data")!,
            retrievedAt: retrievedAt,
            marketTime: marketTime,
            isDelayed: true,
            delaySeconds: nil,
            licenseID: "commercial-test",
            permittedUse: permittedUse,
            termsURL: URL(string: "https://example.com/terms")!
        )
    }
}

private struct RefreshClock: AppClock {
    let value: Date
    init(_ value: Date) { self.value = value }
    func now() -> Date { value }
}

private struct RefreshDirectoryProvider:
    SecurityDirectoryProvider {
    let providerID = "fake-directory"
    let securities: [ListedCompanyStock]

    func companyStocks(
        matchingExact code: String,
        in market: Market
    ) async throws -> [ListedCompanyStock] {
        securities.filter {
            $0.instrument.symbol == code
                && $0.instrument.market
                    == market
        }
    }
}

private struct RefreshQuoteProvider: QuoteProvider {
    let descriptor: ProviderDescriptor
    let quotes: [MarketQuote]
    let error: ProviderError?

    init(quotes: [MarketQuote] = [], error: ProviderError? = nil) throws {
        descriptor = try ProviderDescriptor(
            providerID: "fake-quotes", displayName: "Fake Quotes",
            quoteTTLSeconds: 3_600, fxTTLSeconds: nil
        )
        self.quotes = quotes
        self.error = error
    }

    func quotes(for instruments: [InstrumentIdentifier]) async throws -> [MarketQuote] {
        if let error { throw error }
        return quotes
    }

    func commercialUseValidThrough(
        for instruments: [InstrumentIdentifier],
        now: Date
    ) throws -> Date? { nil }
}

private struct RefreshFXProvider: FXRateProvider {
    let descriptor: ProviderDescriptor
    let values: [ExternalFXRate]
    let error: ProviderError?

    init(rates: [ExternalFXRate] = [], error: ProviderError? = nil) throws {
        descriptor = try ProviderDescriptor(
            providerID: "fake-fx", displayName: "Fake FX",
            quoteTTLSeconds: nil, fxTTLSeconds: 3_600
        )
        values = rates
        self.error = error
    }

    func rates(for pairs: [CurrencyPair]) async throws -> [ExternalFXRate] {
        if let error { throw error }
        return values
    }

    func commercialUseValidThrough(
        for pairs: [CurrencyPair],
        now: Date
    ) throws -> Date? { nil }
}

private actor RefreshFXPairRecorder {
    private var pairs:
        [CurrencyPair] = []

    func record(
        _ values: [CurrencyPair]
    ) {
        pairs.append(contentsOf: values)
    }

    func requestedPairs()
        -> [CurrencyPair]
    {
        pairs
    }
}

private struct RecordingRefreshFXProvider:
    FXRateProvider
{
    let descriptor: ProviderDescriptor
    let ratesByPair:
        [CurrencyPair: ExternalFXRate]
    let recorder: RefreshFXPairRecorder

    init(
        rates: [ExternalFXRate],
        recorder: RefreshFXPairRecorder
    ) throws {
        descriptor = try ProviderDescriptor(
            providerID: "fake-fx",
            displayName:
                "Recording Fake FX",
            quoteTTLSeconds: nil,
            fxTTLSeconds: 3_600
        )
        ratesByPair = try Dictionary(
            uniqueKeysWithValues:
                rates.map {
                    (
                        try CurrencyPair(
                            base: $0.base,
                            quote: $0.quote
                        ),
                        $0
                    )
                }
        )
        self.recorder = recorder
    }

    func rates(
        for pairs: [CurrencyPair]
    ) async throws -> [ExternalFXRate] {
        await recorder.record(pairs)
        return pairs.compactMap {
            ratesByPair[$0]
        }
    }

    func commercialUseValidThrough(
        for pairs: [CurrencyPair],
        now: Date
    ) throws -> Date? {
        nil
    }
}

private actor RefreshBatchRecorder {
    private(set) var batchSizes: [Int] = []

    func record(_ count: Int) {
        batchSizes.append(count)
    }
}

private struct RefreshBatchQuoteProvider: QuoteProvider {
    let descriptor: ProviderDescriptor
    let quotesByInstrument: [InstrumentIdentifier: MarketQuote]
    let recorder: RefreshBatchRecorder

    init(quotes: [MarketQuote], recorder: RefreshBatchRecorder) throws {
        descriptor = try ProviderDescriptor(
            providerID: "fake-quotes",
            displayName: "Fake Batch Quotes",
            quoteTTLSeconds: 3_600,
            fxTTLSeconds: nil
        )
        quotesByInstrument = Dictionary(
            uniqueKeysWithValues: quotes.map { ($0.instrument, $0) }
        )
        self.recorder = recorder
    }

    func quotes(for instruments: [InstrumentIdentifier]) async throws -> [MarketQuote] {
        await recorder.record(instruments.count)
        return instruments.compactMap { quotesByInstrument[$0] }
    }

    func commercialUseValidThrough(
        for instruments: [InstrumentIdentifier],
        now: Date
    ) throws -> Date? { nil }
}

private struct CacheAwareQuoteProvider: QuoteProvider {
    let descriptor: ProviderDescriptor
    let quotesByInstrument: [InstrumentIdentifier: MarketQuote]
    let error: ProviderError?
    let cacheUseError: ProviderError?
    let licenseValidThrough: Date?
    let recorder: RefreshBatchRecorder

    func commercialUseValidThrough(
        for instruments: [InstrumentIdentifier],
        now: Date
    ) throws -> Date? {
        if let cacheUseError { throw cacheUseError }
        return licenseValidThrough
    }

    init(
        quotes: [MarketQuote],
        error: ProviderError?,
        cacheUseError: ProviderError? = nil,
        licenseValidThrough: Date? = nil,
        recorder: RefreshBatchRecorder
    ) throws {
        descriptor = try ProviderDescriptor(
            providerID: "fake-quotes",
            displayName: "Fake Cache Quotes",
            quoteTTLSeconds: 3_600,
            fxTTLSeconds: nil
        )
        quotesByInstrument = Dictionary(
            uniqueKeysWithValues: quotes.map { ($0.instrument, $0) }
        )
        self.error = error
        self.cacheUseError = cacheUseError
        self.licenseValidThrough = licenseValidThrough
        self.recorder = recorder
    }

    func quotes(for instruments: [InstrumentIdentifier]) async throws -> [MarketQuote] {
        await recorder.record(instruments.count)
        if let error { throw error }
        return instruments.compactMap { quotesByInstrument[$0] }
    }
}

private struct CacheAwareFXProvider: FXRateProvider {
    let descriptor: ProviderDescriptor
    let error: ProviderError?
    let recorder: RefreshBatchRecorder

    init(error: ProviderError?, recorder: RefreshBatchRecorder) throws {
        descriptor = try ProviderDescriptor(
            providerID: "fake-fx",
            displayName: "Fake Cache FX",
            quoteTTLSeconds: nil,
            fxTTLSeconds: 3_600
        )
        self.error = error
        self.recorder = recorder
    }

    func commercialUseValidThrough(
        for pairs: [CurrencyPair],
        now: Date
    ) throws -> Date? { nil }

    func rates(for pairs: [CurrencyPair]) async throws -> [ExternalFXRate] {
        await recorder.record(pairs.count)
        if let error { throw error }
        return []
    }
}

private actor RefreshMarketCacheRepository: MarketCacheRepository {
    private(set) var snapshot: MarketCacheSnapshot?
    private(set) var saveCount = 0
    private let cancelOnLoad: Bool

    init(snapshot: MarketCacheSnapshot?, cancelOnLoad: Bool = false) {
        self.snapshot = snapshot
        self.cancelOnLoad = cancelOnLoad
    }

    func load() async throws -> MarketCacheSnapshot? {
        if cancelOnLoad { throw CancellationError() }
        return snapshot
    }

    func save(_ snapshot: MarketCacheSnapshot, expectedRevision: Int?) async throws {
        guard self.snapshot?.revision == expectedRevision else {
            throw MarketCacheRepositoryError.staleRevision(
                current: self.snapshot?.revision,
                attempted: expectedRevision
            )
        }
        self.snapshot = snapshot
        saveCount += 1
    }
}

private actor RefreshLedgerRepository: LedgerRepository {
    private let initial: LedgerSnapshot
    private let failSave: Bool
    private var suspendSave: Bool
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var saveCount = 0

    init(snapshot: LedgerSnapshot, failSave: Bool = false, suspendSave: Bool = false) {
        initial = snapshot
        self.failSave = failSave
        self.suspendSave = suspendSave
    }

    func load() async throws -> LedgerSnapshot { initial }

    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        if suspendSave {
            await withCheckedContinuation { continuation = $0 }
        }
        if failSave { throw LedgerRepositoryError.saveFailed }
        saveCount += 1
    }

    func waitUntilSaveSuspends() async {
        while continuation == nil { await Task.yield() }
    }

    func resumeSave() {
        suspendSave = false
        continuation?.resume()
        continuation = nil
    }
}
