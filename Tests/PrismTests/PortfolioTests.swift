import Foundation
import Testing
@testable import Prism

private final class FakeMoneyConverter: MoneyConverting, @unchecked Sendable {
    private(set) var conversions: [(Money, Currency)] = []

    func convert(_ money: Money, to currency: Currency) throws -> Money {
        conversions.append((money, currency))
        let multiplier: Decimal = money.currency == .usd ? 7 : 1
        return try Money(money.amount * multiplier, currency: currency)
    }
}

private struct IncorrectCurrencyConverter: MoneyConverting {
    func convert(_ money: Money, to currency: Currency) throws -> Money {
        try Money(money.amount, currency: .usd)
    }
}

@Suite("PortfolioTests")
struct PortfolioTests {
    @Test("Active net worth subtracts liabilities from latest asset valuations")
    func activeNetWorth() throws {
        let asset = try Asset(name: "Home", category: .realEstate, market: .mainlandChina, currency: .cny, liquidity: .illiquid)
        let interestRate = try #require(Decimal(string: "0.03"))
        let liability = try Liability(name: "Mortgage", kind: .mortgage, balance: Money(20_000, currency: .cny), annualInterestRate: interestRate)
        let valuation = try Valuation(assetID: asset.id, value: Money(100_000, currency: .cny), asOf: Date(), source: "Appraiser", method: .appraisal)
        let portfolio = try Portfolio(assets: [asset], liabilities: [liability], valuations: [valuation])

        #expect(try portfolio.assetsTotal(in: .cny, using: FakeMoneyConverter()) == Money(100_000, currency: .cny))
        #expect(try portfolio.liabilitiesTotal(in: .cny, using: FakeMoneyConverter()) == Money(20_000, currency: .cny))
        #expect(try portfolio.netWorth(in: .cny, using: FakeMoneyConverter()) == Money(80_000, currency: .cny))
    }

    @Test("Archived assets and liabilities are excluded")
    func excludesArchivedItems() throws {
        let activeAsset = try Asset(name: "Cash", category: .cash, market: .notApplicable, currency: .cny, liquidity: .high)
        let archivedAsset = try Asset(name: "Old fund", category: .fund, market: .mainlandChina, currency: .cny, liquidity: .medium, isArchived: true)
        let activeLiability = try Liability(name: "Card", kind: .creditCard, balance: Money(20, currency: .cny), annualInterestRate: 0)
        let archivedLiability = try Liability(name: "Old loan", kind: .consumerLoan, balance: Money(50, currency: .cny), annualInterestRate: 0, isArchived: true)
        let portfolio = try Portfolio(
            assets: [activeAsset, archivedAsset],
            liabilities: [activeLiability, archivedLiability],
            valuations: [
                try Valuation(assetID: activeAsset.id, value: Money(100, currency: .cny), asOf: Date(), source: "Bank", method: .marketPrice),
                try Valuation(assetID: archivedAsset.id, value: Money(500, currency: .cny), asOf: Date(), source: "Broker", method: .marketPrice)
            ]
        )

        #expect(portfolio.activeAssets == [activeAsset])
        #expect(portfolio.activeLiabilities == [activeLiability])
        #expect(try portfolio.netWorth(in: .cny, using: FakeMoneyConverter()) == Money(80, currency: .cny))
    }

    @Test("Latest valuation is selected by as-of date")
    func selectsLatestValuation() throws {
        let asset = try Asset(name: "Stock", category: .stock, market: .unitedStates, currency: .usd, liquidity: .high)
        let older = try Valuation(assetID: asset.id, value: Money(10, currency: .usd), asOf: Date(timeIntervalSince1970: 1), source: "Old", method: .marketPrice)
        let newer = try Valuation(assetID: asset.id, value: Money(20, currency: .usd), asOf: Date(timeIntervalSince1970: 2), source: "New", method: .marketPrice)
        let portfolio = try Portfolio(assets: [asset], valuations: [newer, older])

        #expect(portfolio.latestValuation(for: asset.id) == newer)
    }

    @Test("Missing valuation is reported with its asset identifier")
    func reportsMissingValuation() throws {
        let asset = try Asset(name: "Unknown", category: .other, market: .notApplicable, currency: .cny, liquidity: .low)
        let portfolio = try Portfolio(assets: [asset])

        #expect(throws: PortfolioError.missingValuation(asset.id)) {
            try portfolio.assetsTotal(in: .cny, using: FakeMoneyConverter())
        }
    }

    @Test("Cross-currency totals use the injected converter")
    func usesInjectedConverter() throws {
        let asset = try Asset(name: "US stock", category: .stock, market: .unitedStates, currency: .usd, liquidity: .high)
        let valuation = try Valuation(assetID: asset.id, value: Money(10, currency: .usd), asOf: Date(), source: "Exchange", method: .marketPrice)
        let converter = FakeMoneyConverter()
        let portfolio = try Portfolio(assets: [asset], valuations: [valuation])

        #expect(try portfolio.assetsTotal(in: .cny, using: converter) == Money(70, currency: .cny))
        #expect(converter.conversions.count == 1)
        #expect(converter.conversions.first?.0 == valuation.value)
        #expect(converter.conversions.first?.1 == .cny)
    }

    @Test("Empty portfolio totals are zero in the reporting currency")
    func emptyPortfolioTotalsAreZero() throws {
        let portfolio = try Portfolio()
        let converter = FakeMoneyConverter()

        #expect(try portfolio.assetsTotal(in: .hkd, using: converter) == Money(0, currency: .hkd))
        #expect(try portfolio.liabilitiesTotal(in: .hkd, using: converter) == Money(0, currency: .hkd))
        #expect(try portfolio.netWorth(in: .hkd, using: converter) == Money(0, currency: .hkd))
        #expect(converter.conversions.isEmpty)
    }

    @Test("Asset rejects an empty name")
    func assetRejectsEmptyName() {
        #expect(throws: AssetError.emptyName) {
            try Asset(name: "  ", category: .cash, market: .notApplicable, currency: .cny, liquidity: .high)
        }
    }

    @Test("Asset rejects NaN quantity")
    func assetRejectsNaNQuantity() {
        #expect(throws: AssetError.invalidQuantity) {
            try Asset(name: "Stock", category: .stock, market: .unitedStates, currency: .usd, liquidity: .high, quantity: .nan)
        }
    }

    @Test("Asset rejects cost basis in another currency")
    func assetRejectsMismatchedCostBasisCurrency() throws {
        #expect(throws: AssetError.costBasisCurrencyMismatch) {
            try Asset(name: "Stock", category: .stock, market: .unitedStates, currency: .usd, liquidity: .high, costBasis: Money(1, currency: .cny))
        }
    }

    @Test("Asset decoding rejects cost basis in another currency")
    func assetDecodingRejectsMismatchedCostBasisCurrency() {
        let json = Data(#"{"id":"00000000-0000-0000-0000-000000000001","name":"Stock","category":"stock","market":"unitedStates","currency":"USD","liquidity":"high","costBasis":{"amount":1,"currency":"CNY"},"isArchived":false}"#.utf8)

        #expect(throws: AssetError.costBasisCurrencyMismatch) {
            try JSONDecoder().decode(Asset.self, from: json)
        }
    }

    @Test("Liability rejects an empty name")
    func liabilityRejectsEmptyName() throws {
        #expect(throws: LiabilityError.emptyName) {
            try Liability(name: "\n", kind: .other, balance: Money(1, currency: .cny), annualInterestRate: 0)
        }
    }

    @Test("Liability rejects interest rates outside zero through one")
    func liabilityRejectsOutOfRangeInterestRate() throws {
        let belowRange = try #require(Decimal(string: "-0.01"))
        let aboveRange = try #require(Decimal(string: "1.01"))

        #expect(throws: LiabilityError.invalidAnnualInterestRate) {
            try Liability(name: "Loan", kind: .consumerLoan, balance: Money(1, currency: .cny), annualInterestRate: belowRange)
        }
        #expect(throws: LiabilityError.invalidAnnualInterestRate) {
            try Liability(name: "Loan", kind: .consumerLoan, balance: Money(1, currency: .cny), annualInterestRate: aboveRange)
        }
    }

    @Test("Liability rejects monthly payment in another currency")
    func liabilityRejectsMismatchedMonthlyPayment() throws {
        #expect(throws: LiabilityError.monthlyPaymentCurrencyMismatch) {
            try Liability(name: "Loan", kind: .consumerLoan, balance: Money(1, currency: .cny), annualInterestRate: 0, monthlyPayment: Money(1, currency: .usd))
        }
    }

    @Test("Liability rejects negative balances and monthly payments")
    func liabilityRejectsNegativeMoney() throws {
        #expect(throws: LiabilityError.invalidBalance) {
            try Liability(name: "Loan", kind: .consumerLoan, balance: Money(-1, currency: .cny), annualInterestRate: 0)
        }
        #expect(throws: LiabilityError.invalidMonthlyPayment) {
            try Liability(name: "Loan", kind: .consumerLoan, balance: Money(1, currency: .cny), annualInterestRate: 0, monthlyPayment: Money(-1, currency: .cny))
        }
    }

    @Test("Liability decoding rejects a negative balance")
    func liabilityDecodingRejectsNegativeBalance() {
        let json = Data(#"{"id":"00000000-0000-0000-0000-000000000002","name":"Loan","kind":"consumerLoan","balance":{"amount":-1,"currency":"CNY"},"annualInterestRate":0,"isArchived":false}"#.utf8)

        #expect(throws: LiabilityError.invalidBalance) {
            try JSONDecoder().decode(Liability.self, from: json)
        }
    }

    @Test("Liability decoding rejects a negative monthly payment")
    func liabilityDecodingRejectsNegativeMonthlyPayment() {
        let json = Data(#"{"id":"00000000-0000-0000-0000-000000000005","name":"Loan","kind":"consumerLoan","balance":{"amount":1,"currency":"CNY"},"annualInterestRate":0,"monthlyPayment":{"amount":-1,"currency":"CNY"},"isArchived":false}"#.utf8)

        #expect(throws: LiabilityError.invalidMonthlyPayment) {
            try JSONDecoder().decode(Liability.self, from: json)
        }
    }

    @Test("Valuation rejects blank sources and non-finite dates")
    func valuationRejectsInvalidSourceAndDate() throws {
        #expect(throws: ValuationError.invalidSource) {
            try Valuation(assetID: UUID(), value: Money(1, currency: .cny), asOf: Date(), source: " \n", method: .manual)
        }
        #expect(throws: ValuationError.invalidDate) {
            try Valuation(assetID: UUID(), value: Money(1, currency: .cny), asOf: Date(timeIntervalSinceReferenceDate: .infinity), source: "Manual", method: .manual)
        }
    }

    @Test("Valuation decoding rejects a blank source")
    func valuationDecodingRejectsBlankSource() {
        let json = Data(#"{"id":"00000000-0000-0000-0000-000000000003","assetID":"00000000-0000-0000-0000-000000000004","value":{"amount":1,"currency":"CNY"},"asOf":0,"source":"  ","method":"manual"}"#.utf8)

        #expect(throws: ValuationError.invalidSource) {
            try JSONDecoder().decode(Valuation.self, from: json)
        }
    }

    @Test("Valuation trims notes and treats blank notes as absent")
    func valuationNormalizesNotes() throws {
        let trimmed = try Valuation(
            assetID: UUID(),
            value: Money(1, currency: .cny),
            asOf: Date(),
            source: "Manual",
            method: .manual,
            note: " \n  Private context \t"
        )
        let blank = try Valuation(
            assetID: UUID(),
            value: Money(1, currency: .cny),
            asOf: Date(),
            source: "Manual",
            method: .manual,
            note: " \n\t "
        )

        #expect(trimmed.note == "Private context")
        #expect(blank.note == nil)
    }

    @Test("Valuation accepts notes up to 4096 UTF-8 bytes")
    func valuationAcceptsMaximumNoteLength() throws {
        let note = String(repeating: "é", count: 2_048)

        let valuation = try Valuation(
            assetID: UUID(),
            value: Money(1, currency: .cny),
            asOf: Date(),
            source: "Manual",
            method: .manual,
            note: note
        )

        #expect(valuation.note == note)
        #expect(valuation.note?.utf8.count == 4_096)
    }

    @Test("Valuation rejects notes over 4096 UTF-8 bytes")
    func valuationRejectsOversizedNotes() {
        let note = String(repeating: "é", count: 2_048) + "a"

        #expect(throws: ValuationError.invalidNote) {
            try Valuation(
                assetID: UUID(),
                value: Money(1, currency: .cny),
                asOf: Date(),
                source: "Manual",
                method: .manual,
                note: note
            )
        }
    }

    @Test("Valuation note survives Codable round trip")
    func valuationNoteCodableRoundTrip() throws {
        let valuation = try Valuation(
            assetID: UUID(),
            value: Money(1, currency: .cny),
            asOf: Date(timeIntervalSince1970: 1_700_000_000),
            source: "Manual",
            method: .manual,
            note: "Private context"
        )

        let encoded = try JSONEncoder().encode(valuation)
        let decoded = try JSONDecoder().decode(Valuation.self, from: encoded)

        #expect(decoded == valuation)
        #expect(decoded.note == "Private context")
    }

    @Test("Valuation decodes legacy JSON without a note")
    func valuationDecodesLegacyJSONWithoutNote() throws {
        let valuation = try Valuation(
            assetID: UUID(),
            value: Money(1, currency: .cny),
            asOf: Date(timeIntervalSince1970: 1_700_000_000),
            source: "Manual",
            method: .manual,
            note: "Remove before decoding"
        )
        let encoded = try JSONEncoder().encode(valuation)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "note")
        let legacyJSON = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(Valuation.self, from: legacyJSON)

        #expect(decoded.note == nil)
    }

    @Test("Portfolio rejects duplicate asset identifiers")
    func rejectsDuplicateAssetIdentifiers() throws {
        let id = UUID()
        let first = try Asset(id: id, name: "First", category: .cash, market: .notApplicable, currency: .cny, liquidity: .high)
        let second = try Asset(id: id, name: "Second", category: .deposit, market: .notApplicable, currency: .cny, liquidity: .high)

        #expect(throws: PortfolioError.duplicateIdentifier(id)) {
            try Portfolio(assets: [first, second])
        }
    }

    @Test("Portfolio rejects duplicate liability identifiers")
    func rejectsDuplicateLiabilityIdentifiers() throws {
        let id = UUID()
        let first = try Liability(id: id, name: "First", kind: .creditCard, balance: Money(1, currency: .cny), annualInterestRate: 0)
        let second = try Liability(id: id, name: "Second", kind: .other, balance: Money(2, currency: .cny), annualInterestRate: 0)

        #expect(throws: PortfolioError.duplicateIdentifier(id)) {
            try Portfolio(liabilities: [first, second])
        }
    }

    @Test("Portfolio rejects duplicate valuation identifiers")
    func rejectsDuplicateValuationIdentifiers() throws {
        let id = UUID()
        let asset = try Asset(name: "Cash", category: .cash, market: .notApplicable, currency: .cny, liquidity: .high)
        let first = try Valuation(id: id, assetID: asset.id, value: Money(1, currency: .cny), asOf: Date(timeIntervalSinceReferenceDate: 1), source: "First", method: .manual)
        let second = try Valuation(id: id, assetID: asset.id, value: Money(2, currency: .cny), asOf: Date(timeIntervalSinceReferenceDate: 2), source: "Second", method: .appraisal)

        #expect(throws: PortfolioError.duplicateIdentifier(id)) {
            try Portfolio(assets: [asset], valuations: [first, second])
        }
    }

    @Test("Portfolio rejects valuations whose asset is missing")
    func rejectsValuationWithMissingAsset() throws {
        let assetID = UUID()
        let valuation = try Valuation(assetID: assetID, value: Money(1, currency: .cny), asOf: Date(), source: "Manual", method: .manual)

        #expect(throws: PortfolioError.missingAssetForValuation(assetID)) {
            try Portfolio(valuations: [valuation])
        }
    }

    @Test("Portfolio rejects valuation currency that differs from its asset")
    func rejectsMismatchedValuationCurrency() throws {
        let asset = try Asset(name: "Stock", category: .stock, market: .unitedStates, currency: .usd, liquidity: .high)
        let valuation = try Valuation(assetID: asset.id, value: Money(1, currency: .cny), asOf: Date(), source: "Manual", method: .manual)

        #expect(throws: PortfolioError.valuationCurrencyMismatch(assetID: asset.id, expected: .usd, actual: .cny)) {
            try Portfolio(assets: [asset], valuations: [valuation])
        }
    }

    @Test("Portfolio rejects duplicate valuation timestamps for one asset")
    func rejectsDuplicateValuationTimestamp() throws {
        let asset = try Asset(name: "Cash", category: .cash, market: .notApplicable, currency: .cny, liquidity: .high)
        let asOf = Date(timeIntervalSinceReferenceDate: 100)
        let first = try Valuation(assetID: asset.id, value: Money(1, currency: .cny), asOf: asOf, source: "First", method: .manual)
        let second = try Valuation(assetID: asset.id, value: Money(2, currency: .cny), asOf: asOf, source: "Second", method: .manual)

        #expect(throws: PortfolioError.duplicateValuation(assetID: asset.id, asOf: asOf)) {
            try Portfolio(assets: [asset], valuations: [first, second])
        }
    }

    @Test("Portfolio rejects converter output in the wrong currency")
    func rejectsIncorrectConvertedCurrency() throws {
        let asset = try Asset(name: "Deposit", category: .deposit, market: .notApplicable, currency: .hkd, liquidity: .high)
        let valuation = try Valuation(assetID: asset.id, value: Money(1, currency: .hkd), asOf: Date(), source: "Bank", method: .marketPrice)
        let portfolio = try Portfolio(assets: [asset], valuations: [valuation])

        #expect(throws: PortfolioError.invalidConvertedCurrency(expected: .cny, actual: .usd)) {
            try portfolio.assetsTotal(in: .cny, using: IncorrectCurrencyConverter())
        }
    }

    @Test("Portfolio and all category enums survive a Codable round trip")
    func codableRoundTrip() throws {
        let asset = try Asset(
            name: "Fund",
            category: .wealthManagement,
            market: .hongKong,
            currency: .hkd,
            liquidity: .medium,
            quantity: Decimal(string: "12.5"),
            costBasis: Money(90, currency: .hkd)
        )
        let interestRate = try #require(Decimal(string: "0.04"))
        let liability = try Liability(name: "Mortgage", kind: .mortgage, balance: Money(20, currency: .hkd), annualInterestRate: interestRate, monthlyPayment: Money(1, currency: .hkd), dueDate: Date(timeIntervalSince1970: 500))
        let valuation = try Valuation(assetID: asset.id, value: Money(100, currency: .hkd), asOf: Date(timeIntervalSince1970: 600), source: "Manual", method: .manual)
        let original = try Portfolio(assets: [asset], liabilities: [liability], valuations: [valuation])

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Portfolio.self, from: data)

        #expect(decoded == original)
        #expect(Set(AssetCategory.allCases) == Set([.cash, .deposit, .stock, .fund, .wealthManagement, .bond, .realEstate, .insuranceCashValue, .pension, .other]))
        #expect(Set(Market.allCases) == Set([.mainlandChina, .hongKong, .unitedStates, .notApplicable]))
        #expect(Set(LiquidityLevel.allCases) == Set([.high, .medium, .low, .illiquid]))
        #expect(Set(LiabilityKind.allCases) == Set([.creditCard, .consumerLoan, .mortgage, .other]))
        #expect(Set(ValuationMethod.allCases) == Set([.marketPrice, .manual, .appraisal]))
    }
}
