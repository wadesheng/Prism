import Foundation
import Testing
@testable import Prism

private func decimal(_ value: String) throws -> Decimal {
    try #require(Decimal(string: value))
}

@Suite("MoneyTests")
struct MoneyTests {
    @Test("Currencies expose ISO metadata")
    func currenciesExposeMetadata() {
        #expect(Currency.cny.isoCode == "CNY")
        #expect(Currency.cny.symbol == "¥")
        #expect(Currency.hkd.isoCode == "HKD")
        #expect(Currency.hkd.symbol == "HK$")
        #expect(Currency.usd.isoCode == "USD")
        #expect(Currency.usd.symbol == "$")
        #expect([Currency.cny, .hkd, .usd].allSatisfy { $0.fractionDigits == 2 })
    }

    @Test("Money adds values with the same currency")
    func addsSameCurrency() throws {
        let result = try Money(decimal("12.34"), currency: .cny)
            .adding(Money(decimal("0.66"), currency: .cny))
        let expected = try Money(Decimal(13), currency: .cny)

        #expect(result == expected)
    }

    @Test("Money rejects addition with mismatched currencies")
    func rejectsMismatchedCurrencies() throws {
        let cny = try Money(Decimal(1), currency: .cny)
        let usd = try Money(Decimal(1), currency: .usd)

        #expect(throws: MoneyError.currencyMismatch) {
            try cny.adding(usd)
        }
    }

    @Test("Money subtracts values and preserves negative results")
    func subtractsSameCurrency() throws {
        let result = try Money(Decimal(5), currency: .hkd)
            .subtracting(Money(decimal("12.25"), currency: .hkd))
        let expected = try Money(decimal("-7.25"), currency: .hkd)

        #expect(result == expected)
    }

    @Test("Money multiplies without converting through Double")
    func multipliesByDecimal() throws {
        let amount = try Money(decimal("99999999999999999999.99"), currency: .usd)
        let expected = try Money(decimal("299999999999999999999.97"), currency: .usd)
        let zero = try Money(.zero, currency: .usd)

        #expect(try amount.multiplied(by: Decimal(3)) == expected)
        #expect(try zero.multiplied(by: Decimal(100)) == zero)
    }

    @Test("Money normalizes using bankers rounding")
    func usesBankersRounding() throws {
        let roundedDown = try Money(decimal("1.245"), currency: .cny)
        let roundedUp = try Money(decimal("1.255"), currency: .cny)
        let roundedNegative = try Money(decimal("-1.245"), currency: .cny)
        let expectedDown = try Money(decimal("1.24"), currency: .cny)
        let expectedUp = try Money(decimal("1.26"), currency: .cny)
        let expectedNegative = try Money(decimal("-1.24"), currency: .cny)

        #expect(roundedDown == expectedDown)
        #expect(roundedUp == expectedUp)
        #expect(roundedNegative == expectedNegative)
    }

    @Test("Money survives a Codable round trip")
    func codableRoundTrip() throws {
        let original = try Money(decimal("12345678901234567890.12"), currency: .hkd)

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Money.self, from: data)

        #expect(decoded == original)
    }

    @Test("Money rejects NaN amounts")
    func rejectsNaN() {
        #expect(throws: MoneyError.invalidAmount) {
            try Money(.nan, currency: .usd)
        }
    }

    @Test("Money reports addition overflow")
    func reportsAdditionOverflow() throws {
        let maximum = try Money(.greatestFiniteMagnitude, currency: .usd)

        #expect(throws: MoneyError.overflow) {
            try maximum.adding(maximum)
        }
    }

    @Test("Money reports multiplication overflow")
    func reportsMultiplicationOverflow() throws {
        let maximum = try Money(.greatestFiniteMagnitude, currency: .usd)

        #expect(throws: MoneyError.overflow) {
            try maximum.multiplied(by: Decimal(10))
        }
    }

    @Test("Money decoding normalizes the amount")
    func decodingNormalizesAmount() throws {
        let data = Data(#"{"amount":1.239,"currency":"USD"}"#.utf8)
        let decoded = try JSONDecoder().decode(Money.self, from: data)
        let expected = try Money(decimal("1.24"), currency: .usd)

        #expect(decoded == expected)
    }

    @Test("Money rejects subtraction with mismatched currencies")
    func rejectsMismatchedCurrenciesWhenSubtracting() throws {
        let cny = try Money(Decimal(1), currency: .cny)
        let usd = try Money(Decimal(1), currency: .usd)

        #expect(throws: MoneyError.currencyMismatch) {
            try cny.subtracting(usd)
        }
    }

    @Test("Money multiplication uses bankers rounding")
    func multiplicationUsesBankersRounding() throws {
        let roundsDown = try Money(decimal("1.01"), currency: .usd)
        let roundsUp = try Money(decimal("1.03"), currency: .usd)
        let expectedDown = try Money(decimal("0.50"), currency: .usd)
        let expectedUp = try Money(decimal("0.52"), currency: .usd)

        #expect(try roundsDown.multiplied(by: decimal("0.5")) == expectedDown)
        #expect(try roundsUp.multiplied(by: decimal("0.5")) == expectedUp)
    }
}
