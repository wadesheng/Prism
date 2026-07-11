import Foundation
import Testing
@testable import Prism

@Suite("Market data status presentation")
struct MarketDataPresentationTests {
    private let now = Date(timeIntervalSince1970: 1_783_728_000)

    @Test("Fresh and delayed evidence retain complete provenance and asset relation")
    func freshAndDelayedRows() throws {
        let first = try makeAsset(name: "Apple", symbol: "AAPL")
        let second = try makeAsset(name: "Microsoft", symbol: "MSFT")
        let snapshot = try makeSnapshot(assets: [first, second])
        let fresh = try makeUpdate(asset: first, delayed: false)
        let delayed = try makeUpdate(asset: second, delayed: true)
        let proposal = MarketRefreshProposal(
            ledgerRevision: snapshot.revision - 1,
            generatedAt: now,
            valuationUpdates: [fresh, delayed],
            fxRateUpdates: [],
            issues: []
        )

        let presentation = MarketDataPresentation.make(
            snapshot: snapshot,
            proposal: proposal,
            now: now
        )

        #expect(presentation.overallStatus == .available)
        #expect(presentation.rows.map(\.status) == [.fresh, .delayed])
        let row = try #require(presentation.rows.first)
        #expect(row.title == "Apple")
        #expect(row.relation == "XNAS:AAPL · 持仓估值")
        #expect(row.sourceName == "Licensed Test Feed")
        #expect(row.providerID == "licensed-test")
        #expect(row.marketTime == now.addingTimeInterval(-120))
        #expect(row.retrievedAt == now)
        #expect(row.age == 0)
        #expect(row.licenseID == "commercial-test")
        #expect(row.termsURL?.absoluteString == "https://example.com/terms")
    }

    @Test("Stale fallback and provider failure are explicit and produce a partial result")
    func staleAndPartialRows() throws {
        let first = try makeAsset(name: "Apple", symbol: "AAPL")
        let second = try makeAsset(name: "Microsoft", symbol: "MSFT")
        let snapshot = try makeSnapshot(assets: [first, second])
        let update = try makeUpdate(asset: first, delayed: false)
        let staleQuote = try makeQuote(
            instrument: second.instrumentIdentifier!,
            delayed: true,
            marketTime: now.addingTimeInterval(-5_000),
            retrievedAt: now.addingTimeInterval(-4_000)
        )
        let proposal = MarketRefreshProposal(
            ledgerRevision: snapshot.revision - 1,
            generatedAt: now,
            valuationUpdates: [update],
            fxRateUpdates: [],
            issues: [.quoteProvider(.timeout)],
            staleQuoteFallbacks: [
                StaleQuoteFallback(
                    assetID: second.id,
                    quote: staleQuote,
                    age: 4_000,
                    failure: .timeout
                )
            ]
        )

        let presentation = MarketDataPresentation.make(
            snapshot: snapshot,
            proposal: proposal,
            now: now
        )

        #expect(presentation.overallStatus == .partial)
        #expect(presentation.rows.map(\.status) == [.fresh, .stale])
        #expect(presentation.rows[1].failure == .timeout)
        #expect(presentation.rows[1].age == 4_000)
        #expect(presentation.summary.contains("1 项使用过期缓存"))
    }

    @Test("Missing and unlicensed providers never look available")
    func unavailableAndUnlicensedRows() throws {
        let asset = try makeAsset(name: "Apple", symbol: "AAPL")
        let snapshot = try makeSnapshot(assets: [asset])

        let unavailable = MarketDataPresentation.make(
            snapshot: snapshot,
            proposal: nil,
            now: now
        )
        #expect(unavailable.overallStatus == .unavailable)
        #expect(unavailable.rows.first?.status == .unavailable)

        let proposal = MarketRefreshProposal(
            ledgerRevision: snapshot.revision,
            generatedAt: now,
            valuationUpdates: [],
            fxRateUpdates: [],
            issues: [.quoteProvider(.licenseNotPermitted)]
        )
        let unlicensed = MarketDataPresentation.make(
            snapshot: snapshot,
            proposal: proposal,
            now: now
        )
        #expect(unlicensed.overallStatus == .unlicensed)
        #expect(unlicensed.rows.first?.status == .unlicensed)
        #expect(unlicensed.summary.contains("商业展示授权"))

        let emptySnapshot = try makeSnapshot(assets: [])
        let empty = MarketDataPresentation.make(
            snapshot: emptySnapshot,
            proposal: nil,
            now: now
        )
        #expect(empty.overallStatus == .available)
        #expect(empty.summary.contains("没有需要行情数据"))
    }

    @Test("Expired TTL is stale while an expired license redacts vendor evidence")
    func expiryBoundaries() throws {
        let staleAsset = try makeAsset(name: "Apple", symbol: "AAPL")
        let unlicensedAsset = try makeAsset(name: "Microsoft", symbol: "MSFT")
        let snapshot = try makeSnapshot(assets: [staleAsset, unlicensedAsset])
        let stale = try makeUpdate(
            asset: staleAsset,
            delayed: false,
            freshThrough: now.addingTimeInterval(-1)
        )
        let unlicensed = try makeUpdate(
            asset: unlicensedAsset,
            delayed: false,
            freshThrough: now,
            licenseValidThrough: now
        )
        let proposal = MarketRefreshProposal(
            ledgerRevision: snapshot.revision - 1,
            generatedAt: now.addingTimeInterval(-3_600),
            valuationUpdates: [stale, unlicensed],
            fxRateUpdates: [],
            issues: []
        )

        let presentation = MarketDataPresentation.make(
            snapshot: snapshot,
            proposal: proposal,
            now: now
        )

        #expect(presentation.rows.map(\.status) == [.stale, .unlicensed])
        #expect(presentation.rows[0].sourceName == "Licensed Test Feed")
        #expect(presentation.rows[1].sourceName == nil)
        #expect(presentation.rows[1].licenseID == nil)
        #expect(presentation.rows[1].failure == .licenseNotPermitted)
    }

    @Test("A later ledger revision cannot present an obsolete applied proposal")
    func obsoleteProposal() throws {
        let asset = try makeAsset(name: "Apple", symbol: "AAPL")
        let snapshot = try makeSnapshot(assets: [asset])
        let update = try makeUpdate(asset: asset, delayed: false)
        let obsolete = MarketRefreshProposal(
            ledgerRevision: snapshot.revision - 2,
            generatedAt: now,
            valuationUpdates: [update],
            fxRateUpdates: [],
            issues: []
        )

        let presentation = MarketDataPresentation.make(
            snapshot: snapshot,
            proposal: obsolete,
            now: now
        )

        #expect(presentation.overallStatus == .unavailable)
        #expect(presentation.rows.first?.sourceName == nil)
        #expect(presentation.generatedAt == nil)
    }

    @Test("A stale fallback is redacted at its exact license expiry")
    func fallbackLicenseExpiry() throws {
        let asset = try makeAsset(name: "Apple", symbol: "AAPL")
        let snapshot = try makeSnapshot(assets: [asset])
        let quote = try makeQuote(
            instrument: asset.instrumentIdentifier!,
            delayed: true,
            marketTime: now.addingTimeInterval(-5_000),
            retrievedAt: now.addingTimeInterval(-4_000)
        )
        let proposal = MarketRefreshProposal(
            ledgerRevision: snapshot.revision,
            generatedAt: now,
            valuationUpdates: [],
            fxRateUpdates: [],
            issues: [.quoteProvider(.timeout)],
            staleQuoteFallbacks: [
                StaleQuoteFallback(
                    assetID: asset.id,
                    quote: quote,
                    age: 4_000,
                    failure: .timeout,
                    licenseValidThrough: now
                )
            ]
        )

        let presentation = MarketDataPresentation.make(
            snapshot: snapshot,
            proposal: proposal,
            now: now
        )

        #expect(presentation.overallStatus == .unlicensed)
        #expect(presentation.rows.first?.sourceName == nil)
        #expect(presentation.rows.first?.failure == .licenseNotPermitted)
    }

    private func makeAsset(name: String, symbol: String) throws -> Asset {
        try Asset(
            name: name,
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .high,
            instrumentIdentifier: InstrumentIdentifier(venue: .nasdaq, symbol: symbol),
            quantity: 10
        )
    }

    private func makeSnapshot(assets: [Asset]) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: assets),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .usd,
            revision: 4,
            updatedAt: now
        )
    }

    private func makeUpdate(
        asset: Asset,
        delayed: Bool,
        freshThrough: Date? = nil,
        licenseValidThrough: Date? = nil
    ) throws -> MarketValuationUpdate {
        let quote = try makeQuote(
            instrument: asset.instrumentIdentifier!,
            delayed: delayed,
            marketTime: now.addingTimeInterval(-120),
            retrievedAt: now
        )
        let valuation = try Valuation(
            assetID: asset.id,
            value: quote.price.multiplied(by: asset.quantity!),
            asOf: quote.marketTime,
            source: MarketRefreshService.sourceDescription(quote.provenance, usage: nil),
            method: .marketPrice
        )
        return MarketValuationUpdate(
            assetID: asset.id,
            instrument: asset.instrumentIdentifier!,
            quantity: asset.quantity!,
            quote: quote,
            valuation: valuation,
            freshThrough: freshThrough ?? now.addingTimeInterval(3_600),
            licenseValidThrough: licenseValidThrough
        )
    }

    private func makeQuote(
        instrument: InstrumentIdentifier,
        delayed: Bool,
        marketTime: Date,
        retrievedAt: Date
    ) throws -> MarketQuote {
        let provenance = try ExternalDataProvenance(
            providerID: "licensed-test",
            sourceName: "Licensed Test Feed",
            sourceURL: URL(string: "https://example.com/data")!,
            retrievedAt: retrievedAt,
            marketTime: marketTime,
            isDelayed: delayed,
            delaySeconds: delayed ? 900 : 0,
            licenseID: "commercial-test",
            permittedUse: .commercialDisplay,
            termsURL: URL(string: "https://example.com/terms")!
        )
        return try MarketQuote(
            instrument: instrument,
            price: Money(20, currency: .usd),
            marketTime: marketTime,
            provenance: provenance
        )
    }
}
