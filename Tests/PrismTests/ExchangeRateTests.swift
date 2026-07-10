import Foundation
import Testing
@testable import Prism

@Suite("ExchangeRateTests")
struct ExchangeRateTests {
    private let snapshot = Date(timeIntervalSinceReferenceDate: 1_000)

    @Test("Direct conversion uses the latest eligible direct rate")
    func directConversionUsesLatestRate() throws {
        let rates = [
            try ExchangeRate(base: .usd, quote: .cny, rate: 7, asOf: Date(timeIntervalSinceReferenceDate: 100), source: "Old"),
            try ExchangeRate(base: .usd, quote: .cny, rate: 8, asOf: Date(timeIntervalSinceReferenceDate: 900), source: "Current")
        ]
        let book = try ExchangeRateBook(rates: rates, snapshotDate: snapshot)

        #expect(try book.convert(Money(10, currency: .usd), to: .cny) == Money(80, currency: .cny))
    }

    @Test("Inverse conversion divides the source amount directly by the inverse rate")
    func inverseConversion() throws {
        let rate = try #require(Decimal(string: "0.125"))
        let book = try ExchangeRateBook(
            rates: [try ExchangeRate(base: .cny, quote: .usd, rate: rate, asOf: snapshot, source: "Bank")],
            snapshotDate: snapshot
        )

        #expect(try book.convert(Money(10, currency: .usd), to: .cny) == Money(80, currency: .cny))
    }

    @Test("Inverse conversion avoids reciprocal overflow at the Decimal finite limit")
    func inverseConversionAtFiniteLimit() throws {
        let book = try ExchangeRateBook(
            rates: [try ExchangeRate(base: .cny, quote: .usd, rate: .greatestFiniteMagnitude, asOf: snapshot, source: "Bank")],
            snapshotDate: snapshot
        )

        #expect(try book.convert(Money(.greatestFiniteMagnitude, currency: .usd), to: .cny) == Money(1, currency: .cny))
    }

    @Test("Inverse conversion supports inexact Decimal division")
    func inverseConversionOfOneSeventh() throws {
        let book = try ExchangeRateBook(
            rates: [try ExchangeRate(base: .cny, quote: .usd, rate: 7, asOf: snapshot, source: "Bank")],
            snapshotDate: snapshot
        )

        #expect(try book.convert(Money(1, currency: .usd), to: .cny) == Money(0.14, currency: .cny))
    }

    @Test("Inverse conversion applies bankers rounding at half a minor unit")
    func inverseConversionRoundsHalfCent() throws {
        let book = try ExchangeRateBook(
            rates: [try ExchangeRate(base: .cny, quote: .usd, rate: 200, asOf: snapshot, source: "Bank")],
            snapshotDate: snapshot
        )

        #expect(try book.convert(Money(1, currency: .usd), to: .cny) == Money(0, currency: .cny))
    }

    @Test("Conversion propagates Decimal arithmetic errors")
    func conversionPropagatesArithmeticErrors() throws {
        let book = try ExchangeRateBook(
            rates: [try ExchangeRate(base: .usd, quote: .cny, rate: .greatestFiniteMagnitude, asOf: snapshot, source: "Bank")],
            snapshotDate: snapshot
        )

        #expect(throws: ExchangeRateBookError.overflow) {
            try book.convert(Money(.greatestFiniteMagnitude, currency: .usd), to: .cny)
        }
    }

    @Test("Same-currency conversion returns the original money")
    func sameCurrencyConversion() throws {
        let book = try ExchangeRateBook(rates: [], snapshotDate: snapshot)
        let money = try Money(12, currency: .hkd)

        #expect(try book.convert(money, to: .hkd) == money)
    }

    @Test("Future rates are ignored")
    func futureRatesAreIgnored() throws {
        let book = try ExchangeRateBook(
            rates: [try ExchangeRate(base: .usd, quote: .cny, rate: 9, asOf: snapshot.addingTimeInterval(1), source: "Future")],
            snapshotDate: snapshot
        )

        #expect(throws: ExchangeRateBookError.missingRate(base: .usd, quote: .cny)) {
            try book.convert(Money(1, currency: .usd), to: .cny)
        }
    }

    @Test("The newest eligible rate wins across direct and inverse directions")
    func newestDirectionWins() throws {
        let book = try ExchangeRateBook(
            rates: [
                try ExchangeRate(base: .usd, quote: .cny, rate: 7, asOf: Date(timeIntervalSinceReferenceDate: 100), source: "Direct"),
                try ExchangeRate(base: .cny, quote: .usd, rate: 0.125, asOf: Date(timeIntervalSinceReferenceDate: 900), source: "Inverse")
            ],
            snapshotDate: snapshot
        )

        #expect(try book.convert(Money(10, currency: .usd), to: .cny) == Money(80, currency: .cny))
    }

    @Test("Rate selection exposes the selected direction without converting money")
    func structuredRateSelection() throws {
        let rate = try ExchangeRate(base: .cny, quote: .usd, rate: 7, asOf: snapshot, source: "Bank")
        let book = try ExchangeRateBook(rates: [rate], snapshotDate: snapshot)

        #expect(try book.rateSelection(from: .usd, to: .cny) == .inverse(rate))
    }

    @Test("Missing rates do not use triangular derivation")
    func missingRateDoesNotTriangulate() throws {
        let book = try ExchangeRateBook(
            rates: [
                try ExchangeRate(base: .usd, quote: .hkd, rate: 8, asOf: snapshot, source: "One"),
                try ExchangeRate(base: .hkd, quote: .cny, rate: 1, asOf: snapshot, source: "Two")
            ],
            snapshotDate: snapshot
        )

        #expect(throws: ExchangeRateBookError.missingRate(base: .usd, quote: .cny)) {
            try book.convert(Money(1, currency: .usd), to: .cny)
        }
    }

    @Test("Exchange rates validate pair, value, date, and source")
    func exchangeRateValidation() throws {
        #expect(throws: ExchangeRateError.identicalCurrencies) {
            try ExchangeRate(base: .usd, quote: .usd, rate: 1, asOf: snapshot, source: "Bank")
        }
        #expect(throws: ExchangeRateError.invalidRate) {
            try ExchangeRate(base: .usd, quote: .cny, rate: 0, asOf: snapshot, source: "Bank")
        }
        #expect(throws: ExchangeRateError.invalidRate) {
            try ExchangeRate(base: .usd, quote: .cny, rate: .nan, asOf: snapshot, source: "Bank")
        }
        #expect(throws: ExchangeRateError.invalidDate) {
            try ExchangeRate(base: .usd, quote: .cny, rate: 1, asOf: Date(timeIntervalSinceReferenceDate: .infinity), source: "Bank")
        }
        #expect(throws: ExchangeRateError.invalidSource) {
            try ExchangeRate(base: .usd, quote: .cny, rate: 1, asOf: snapshot, source: " \n")
        }
    }

    @Test("Exchange-rate decoding reuses domain validation")
    func decodingValidates() {
        let json = Data(#"{"base":"USD","quote":"USD","rate":1,"asOf":0,"source":"Bank"}"#.utf8)

        #expect(throws: ExchangeRateError.identicalCurrencies) {
            try JSONDecoder().decode(ExchangeRate.self, from: json)
        }
    }

    @Test("A rate book rejects duplicate pair timestamps")
    func duplicateRatesAreRejected() throws {
        let date = Date(timeIntervalSinceReferenceDate: 42)
        let first = try ExchangeRate(base: .usd, quote: .cny, rate: 7, asOf: date, source: "A")
        let second = try ExchangeRate(base: .usd, quote: .cny, rate: 8, asOf: date, source: "B")

        #expect(throws: ExchangeRateBookError.duplicateRate(base: .usd, quote: .cny, asOf: date)) {
            try ExchangeRateBook(rates: [first, second], snapshotDate: snapshot)
        }
    }

    @Test("A rate book rejects reciprocal rates at the same timestamp")
    func conflictingReciprocalRatesAreRejected() throws {
        let date = Date(timeIntervalSinceReferenceDate: 42)
        let direct = try ExchangeRate(base: .usd, quote: .cny, rate: 7, asOf: date, source: "A")
        let inverse = try ExchangeRate(base: .cny, quote: .usd, rate: 0.14, asOf: date, source: "B")

        #expect(throws: ExchangeRateBookError.conflictingReciprocalRate(base: .cny, quote: .usd, asOf: date)) {
            try ExchangeRateBook(rates: [direct, inverse], snapshotDate: snapshot)
        }
    }
}
