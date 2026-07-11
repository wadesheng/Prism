import Foundation
import Testing
@testable import Prism

@Suite("External market data provenance")
struct ExternalMarketDataTests {
    private let marketTime = Date(timeIntervalSince1970: 1_767_225_600)
    private let retrievedAt = Date(timeIntervalSince1970: 1_767_225_900)

    @Test("Quote retains market time, retrieval time, and commercial license evidence")
    func quoteRetainsProvenance() throws {
        let provenance = try makeProvenance(isDelayed: true, delaySeconds: 300)
        let quote = try MarketQuote(
            instrument: InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL"),
            price: Money(210, currency: .usd),
            marketTime: marketTime,
            provenance: provenance
        )

        #expect(quote.marketTime == marketTime)
        #expect(quote.provenance.retrievedAt == retrievedAt)
        #expect(quote.provenance.isDelayed)
        #expect(quote.provenance.delaySeconds == 300)
        #expect(quote.provenance.licenseID == "twelve-data-business")
        #expect(quote.provenance.permittedUse == .commercialDisplay)
    }

    @Test("Provenance bounds text, requires HTTPS URLs, and validates delay metadata")
    func provenanceValidation() throws {
        #expect(throws: ExternalDataProvenanceError.invalidProviderID) {
            try makeProvenance(providerID: " ")
        }
        #expect(throws: ExternalDataProvenanceError.invalidSourceName) {
            try makeProvenance(sourceName: String(repeating: "数", count: 100))
        }
        #expect(throws: ExternalDataProvenanceError.invalidLicenseID) {
            try makeProvenance(licenseID: String(repeating: "a", count: 257))
        }
        #expect(throws: ExternalDataProvenanceError.invalidSourceURL) {
            try makeProvenance(sourceURL: URL(string: "http://example.com/quotes")!)
        }
        #expect(throws: ExternalDataProvenanceError.invalidTermsURL) {
            try makeProvenance(termsURL: URL(string: "file:///tmp/terms")!)
        }
        #expect(throws: ExternalDataProvenanceError.invalidDelay) {
            try makeProvenance(isDelayed: true, delaySeconds: -1)
        }
        #expect(throws: ExternalDataProvenanceError.inconsistentDelay) {
            try makeProvenance(isDelayed: false, delaySeconds: 15)
        }
    }

    @Test("Provenance rejects unsupported or causally impossible timestamps")
    func provenanceTimeValidation() throws {
        #expect(throws: ExternalDataProvenanceError.invalidMarketTime) {
            try makeProvenance(marketTime: Date(timeIntervalSinceReferenceDate: .infinity))
        }
        #expect(throws: ExternalDataProvenanceError.invalidRetrievedAt) {
            try makeProvenance(retrievedAt: Date(timeIntervalSinceReferenceDate: .infinity))
        }
        #expect(throws: ExternalDataProvenanceError.marketTimeAfterRetrieval) {
            try makeProvenance(
                retrievedAt: retrievedAt,
                marketTime: retrievedAt.addingTimeInterval(1)
            )
        }
    }

    @Test("Quote validates positive price, venue currency, and bound market time")
    func quoteValidation() throws {
        let provenance = try makeProvenance()
        let instrument = try InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL")

        #expect(throws: MarketQuoteError.invalidPrice) {
            try MarketQuote(
                instrument: instrument,
                price: Money.zero(currency: .usd),
                marketTime: marketTime,
                provenance: provenance
            )
        }
        #expect(throws: MarketQuoteError.currencyMismatch) {
            try MarketQuote(
                instrument: instrument,
                price: Money(210, currency: .hkd),
                marketTime: marketTime,
                provenance: provenance
            )
        }
        #expect(throws: MarketQuoteError.marketTimeMismatch) {
            try MarketQuote(
                instrument: instrument,
                price: Money(210, currency: .usd),
                marketTime: marketTime.addingTimeInterval(-1),
                provenance: provenance
            )
        }
    }

    @Test("External FX rate validates pair, positive value, and bound market time")
    func fxValidation() throws {
        let provenance = try makeProvenance()
        let valid = try ExternalFXRate(
            base: .usd,
            quote: .cny,
            rate: 7.2,
            marketTime: marketTime,
            provenance: provenance
        )
        #expect(valid.base == .usd)
        #expect(valid.quote == .cny)

        #expect(throws: ExternalFXRateError.identicalCurrencies) {
            try ExternalFXRate(
                base: .usd,
                quote: .usd,
                rate: 1,
                marketTime: marketTime,
                provenance: provenance
            )
        }
        #expect(throws: ExternalFXRateError.invalidRate) {
            try ExternalFXRate(
                base: .usd,
                quote: .cny,
                rate: 0,
                marketTime: marketTime,
                provenance: provenance
            )
        }
        #expect(throws: ExternalFXRateError.marketTimeMismatch) {
            try ExternalFXRate(
                base: .usd,
                quote: .cny,
                rate: 7.2,
                marketTime: marketTime.addingTimeInterval(-1),
                provenance: provenance
            )
        }
    }

    @Test("Codable round trips and revalidates every immutable envelope")
    func codableValidation() throws {
        let provenance = try makeProvenance(isDelayed: true, delaySeconds: 300)
        let quote = try MarketQuote(
            instrument: InstrumentIdentifier(venue: .newYork, symbol: "BRK.B"),
            price: Money(500, currency: .usd),
            marketTime: marketTime,
            provenance: provenance
        )
        let fx = try ExternalFXRate(
            base: .usd,
            quote: .cny,
            rate: 7.2,
            marketTime: marketTime,
            provenance: provenance
        )

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        #expect(try decoder.decode(MarketQuote.self, from: encoder.encode(quote)) == quote)
        #expect(try decoder.decode(ExternalFXRate.self, from: encoder.encode(fx)) == fx)

        var quoteObject = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(quote)) as? [String: Any]
        )
        var priceObject = try #require(quoteObject["price"] as? [String: Any])
        priceObject["amount"] = 0
        quoteObject["price"] = priceObject
        let tamperedQuote = try JSONSerialization.data(withJSONObject: quoteObject)
        #expect(throws: (any Error).self) {
            try decoder.decode(MarketQuote.self, from: tamperedQuote)
        }

        var provenanceObject = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(provenance)) as? [String: Any]
        )
        provenanceObject["delaySeconds"] = -1
        let tamperedProvenance = try JSONSerialization.data(withJSONObject: provenanceObject)
        #expect(throws: ExternalDataProvenanceError.invalidDelay) {
            try decoder.decode(ExternalDataProvenance.self, from: tamperedProvenance)
        }
    }

    private func makeProvenance(
        providerID: String = "twelve-data",
        sourceName: String = "Twelve Data",
        sourceURL: URL = URL(string: "https://twelvedata.com/quotes")!,
        retrievedAt: Date? = nil,
        marketTime: Date? = nil,
        isDelayed: Bool = false,
        delaySeconds: Int? = nil,
        licenseID: String = "twelve-data-business",
        termsURL: URL = URL(string: "https://twelvedata.com/terms")!
    ) throws -> ExternalDataProvenance {
        try ExternalDataProvenance(
            providerID: providerID,
            sourceName: sourceName,
            sourceURL: sourceURL,
            retrievedAt: retrievedAt ?? self.retrievedAt,
            marketTime: marketTime ?? self.marketTime,
            isDelayed: isDelayed,
            delaySeconds: delaySeconds,
            licenseID: licenseID,
            permittedUse: .commercialDisplay,
            termsURL: termsURL
        )
    }
}
