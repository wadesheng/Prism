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

@Suite("PortfolioTests")
struct PortfolioTests {
    @Test("Active net worth subtracts liabilities from latest asset valuations")
    func activeNetWorth() throws {
        let asset = try Asset(name: "Home", category: .realEstate, market: .mainlandChina, currency: .cny, liquidity: .illiquid)
        let interestRate = try #require(Decimal(string: "0.03"))
        let liability = try Liability(name: "Mortgage", kind: .mortgage, balance: Money(20_000, currency: .cny), annualInterestRate: interestRate)
        let valuation = Valuation(assetID: asset.id, value: try Money(100_000, currency: .cny), asOf: Date(), source: "Appraiser", method: .appraisal)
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
                Valuation(assetID: activeAsset.id, value: try Money(100, currency: .cny), asOf: Date(), source: "Bank", method: .marketPrice),
                Valuation(assetID: archivedAsset.id, value: try Money(500, currency: .cny), asOf: Date(), source: "Broker", method: .marketPrice)
            ]
        )

        #expect(portfolio.activeAssets == [activeAsset])
        #expect(portfolio.activeLiabilities == [activeLiability])
        #expect(try portfolio.netWorth(in: .cny, using: FakeMoneyConverter()) == Money(80, currency: .cny))
    }

    @Test("Latest valuation is selected by as-of date")
    func selectsLatestValuation() throws {
        let asset = try Asset(name: "Stock", category: .stock, market: .unitedStates, currency: .usd, liquidity: .high)
        let older = Valuation(assetID: asset.id, value: try Money(10, currency: .usd), asOf: Date(timeIntervalSince1970: 1), source: "Old", method: .marketPrice)
        let newer = Valuation(assetID: asset.id, value: try Money(20, currency: .usd), asOf: Date(timeIntervalSince1970: 2), source: "New", method: .marketPrice)
        let unrelated = Valuation(assetID: UUID(), value: try Money(30, currency: .usd), asOf: Date(timeIntervalSince1970: 3), source: "Other", method: .manual)
        let portfolio = try Portfolio(assets: [asset], valuations: [newer, unrelated, older])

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
        let valuation = Valuation(assetID: asset.id, value: try Money(10, currency: .usd), asOf: Date(), source: "Exchange", method: .marketPrice)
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
        let first = Valuation(id: id, assetID: UUID(), value: try Money(1, currency: .cny), asOf: Date(), source: "First", method: .manual)
        let second = Valuation(id: id, assetID: UUID(), value: try Money(2, currency: .cny), asOf: Date(), source: "Second", method: .appraisal)

        #expect(throws: PortfolioError.duplicateIdentifier(id)) {
            try Portfolio(valuations: [first, second])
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
        let valuation = Valuation(assetID: asset.id, value: try Money(100, currency: .hkd), asOf: Date(timeIntervalSince1970: 600), source: "Manual", method: .manual)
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
