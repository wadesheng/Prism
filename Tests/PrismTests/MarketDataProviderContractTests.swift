import Foundation
import Testing
@testable import Prism

@Suite("Market data provider contract")
struct MarketDataProviderContractTests {
    private let marketTime = Date(timeIntervalSince1970: 1_767_225_600)
    private let retrievedAt = Date(timeIntervalSince1970: 1_767_225_900)

    @Test("Quote contract canonicalizes a complete valid response")
    func quoteSuccess() async throws {
        let aapl = try InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL")
        let tencent = try InstrumentIdentifier(venue: .hongKong, symbol: "0700")
        let provider = try FakeQuoteProvider { instruments in
            #expect(instruments.map(\.canonical) == ["XHKG:0700", "XNAS:AAPL"])
            return try [
                self.makeQuote(instrument: aapl, price: 210),
                self.makeQuote(instrument: tencent, price: 420)
            ]
        }

        let quotes = try await ProviderContract.quotes(
            from: provider,
            for: [aapl, tencent]
        )

        #expect(quotes.map(\.instrument.canonical) == ["XHKG:0700", "XNAS:AAPL"])
    }

    @Test("Typed provider failures survive the contract boundary")
    func typedFailures() async throws {
        let instrument = try InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL")
        for expected in [
            ProviderError.timeout,
            .rateLimited(retryAfter: 30),
            .unauthorized,
            .licenseNotPermitted,
            .unsupportedInstrument(instrument)
        ] {
            let provider = try FakeQuoteProvider { _ in throw expected }
            await #expect(throws: expected) {
                try await ProviderContract.quotes(from: provider, for: [instrument])
            }
        }
    }

    @Test("Contract rejects missing, duplicate, unexpected, and wrong-provider quotes")
    func malformedResponses() async throws {
        let requested = try InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL")
        let unexpected = try InstrumentIdentifier(venue: .nasdaq, symbol: "MSFT")
        let valid = try makeQuote(instrument: requested, price: 210)

        let responses: [[MarketQuote]] = [
            [],
            [valid, valid],
            [try makeQuote(instrument: unexpected, price: 400)],
            [try makeQuote(instrument: requested, price: 210, providerID: "other")]
        ]
        for response in responses {
            let provider = try FakeQuoteProvider { _ in response }
            await #expect(throws: ProviderError.malformedResponse) {
                try await ProviderContract.quotes(from: provider, for: [requested])
            }
        }
    }

    @Test("Contract maps cooperative task cancellation to a stable error")
    func cancellation() async throws {
        let instrument = try InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL")
        let provider = try FakeQuoteProvider { _ in
            try await Task.sleep(for: .seconds(30))
            return []
        }
        let task = Task {
            try await ProviderContract.quotes(from: provider, for: [instrument])
        }
        task.cancel()

        await #expect(throws: ProviderError.cancelled) {
            try await task.value
        }
    }

    @Test("Oversized requests fail before invoking a provider")
    func oversizedBatch() async throws {
        let calls = CallCounter()
        let provider = try FakeQuoteProvider { instruments in
            await calls.record()
            return try instruments.map { try self.makeQuote(instrument: $0, price: 1) }
        }
        let instruments = try (0...ProviderContract.maximumBatchSize).map {
            try InstrumentIdentifier(venue: .nasdaq, symbol: "S\($0)")
        }

        await #expect(
            throws: ProviderError.batchTooLarge(
                maximum: ProviderContract.maximumBatchSize,
                actual: ProviderContract.maximumBatchSize + 1
            )
        ) {
            try await ProviderContract.quotes(from: provider, for: instruments)
        }
        #expect(await calls.value == 0)
    }

    @Test("FX contract validates pairs, response identity, and deterministic order")
    func fxContract() async throws {
        let usdCNY = try CurrencyPair(base: .usd, quote: .cny)
        let hkdCNY = try CurrencyPair(base: .hkd, quote: .cny)
        let provider = try FakeFXProvider { pairs in
            #expect(pairs == [hkdCNY, usdCNY])
            return try [
                self.makeFXRate(pair: usdCNY, rate: 7.2),
                self.makeFXRate(pair: hkdCNY, rate: 0.92)
            ]
        }

        let rates = try await ProviderContract.rates(
            from: provider,
            for: [usdCNY, hkdCNY]
        )
        #expect(rates.map { try? CurrencyPair(base: $0.base, quote: $0.quote) } == [hkdCNY, usdCNY])

        let malformed = try FakeFXProvider { _ in
            [try self.makeFXRate(pair: usdCNY, rate: 7.2, providerID: "other")]
        }
        await #expect(throws: ProviderError.malformedResponse) {
            try await ProviderContract.rates(from: malformed, for: [usdCNY])
        }
    }

    @Test("Descriptor and currency pair decoding cannot bypass validation")
    func valueValidation() throws {
        #expect(throws: CurrencyPairError.identicalCurrencies) {
            try CurrencyPair(base: .usd, quote: .usd)
        }
        #expect(throws: ProviderDescriptorError.invalidQuoteTTL) {
            try ProviderDescriptor(
                providerID: "provider",
                displayName: "Provider",
                quoteTTLSeconds: ProviderDescriptor.maximumTTLSeconds + 1,
                fxTTLSeconds: nil
            )
        }

        let malformedPair = Data(#"{"base":"USD","quote":"USD"}"#.utf8)
        #expect(throws: CurrencyPairError.identicalCurrencies) {
            try JSONDecoder().decode(CurrencyPair.self, from: malformedPair)
        }
    }

    private func makeQuote(
        instrument: InstrumentIdentifier,
        price: Decimal,
        providerID: String = "fake-provider"
    ) throws -> MarketQuote {
        let provenance = try makeProvenance(providerID: providerID)
        return try MarketQuote(
            instrument: instrument,
            price: Money(price, currency: instrument.currency),
            marketTime: marketTime,
            provenance: provenance
        )
    }

    private func makeFXRate(
        pair: CurrencyPair,
        rate: Decimal,
        providerID: String = "fake-provider"
    ) throws -> ExternalFXRate {
        try ExternalFXRate(
            base: pair.base,
            quote: pair.quote,
            rate: rate,
            marketTime: marketTime,
            provenance: makeProvenance(providerID: providerID)
        )
    }

    private func makeProvenance(providerID: String) throws -> ExternalDataProvenance {
        try ExternalDataProvenance(
            providerID: providerID,
            sourceName: "Fake Provider",
            sourceURL: URL(string: "https://example.com/data")!,
            retrievedAt: retrievedAt,
            marketTime: marketTime,
            isDelayed: false,
            delaySeconds: nil,
            licenseID: "commercial-test",
            permittedUse: .commercialDisplay,
            termsURL: URL(string: "https://example.com/terms")!
        )
    }
}

private struct FakeQuoteProvider: QuoteProvider {
    let descriptor: ProviderDescriptor
    let handler: @Sendable ([InstrumentIdentifier]) async throws -> [MarketQuote]

    init(
        handler: @escaping @Sendable ([InstrumentIdentifier]) async throws -> [MarketQuote]
    ) throws {
        descriptor = try ProviderDescriptor(
            providerID: "fake-provider",
            displayName: "Fake Provider",
            quoteTTLSeconds: 3_600,
            fxTTLSeconds: nil
        )
        self.handler = handler
    }

    func quotes(for instruments: [InstrumentIdentifier]) async throws -> [MarketQuote] {
        try await handler(instruments)
    }
}

private struct FakeFXProvider: FXRateProvider {
    let descriptor: ProviderDescriptor
    let handler: @Sendable ([CurrencyPair]) async throws -> [ExternalFXRate]

    init(
        handler: @escaping @Sendable ([CurrencyPair]) async throws -> [ExternalFXRate]
    ) throws {
        descriptor = try ProviderDescriptor(
            providerID: "fake-provider",
            displayName: "Fake Provider",
            quoteTTLSeconds: nil,
            fxTTLSeconds: 3_600
        )
        self.handler = handler
    }

    func rates(for pairs: [CurrencyPair]) async throws -> [ExternalFXRate] {
        try await handler(pairs)
    }
}

private actor CallCounter {
    private(set) var value = 0
    func record() { value += 1 }
}
