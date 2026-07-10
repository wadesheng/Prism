import Foundation
import Testing
@testable import Prism

@Suite("DataQualityTests")
struct DataQualityTests {
    private let referenceDate = Date(timeIntervalSinceReferenceDate: 10_000_000)

    @Test("Active non-cash assets without cost basis produce warnings")
    func missingCost() throws {
        let asset = try makeAsset(category: .stock)
        let valuation = try makeValuation(for: asset, ageInDays: 0)
        let issues = try evaluate(asset: asset, valuation: valuation)

        #expect(issues.contains { $0.kind == .missingCost && $0.severity == .warning && $0.entityType == .asset && $0.entityID == asset.id })
    }

    @Test("Cash assets are exempt from missing-cost issues")
    func cashCostExemption() throws {
        let asset = try makeAsset(category: .cash)
        let valuation = try makeValuation(for: asset, ageInDays: 0)
        let issues = try evaluate(asset: asset, valuation: valuation)

        #expect(!issues.contains { $0.kind == .missingCost })
    }

    @Test("An active asset without a valuation produces a critical issue")
    func missingValuation() throws {
        let asset = try makeAsset(category: .cash)
        let issues = try evaluate(asset: asset, valuation: nil)

        #expect(issues.contains { $0.kind == .missingValuation && $0.severity == .critical && $0.entityID == asset.id })
    }

    @Test("Valuations become stale only after the exact day boundary")
    func staleBoundary() throws {
        let asset = try makeAsset(category: .cash)
        let exactlyThirtyDays = try makeValuation(for: asset, ageInDays: 30)
        let beyondThirtyDays = try Valuation(
            assetID: asset.id,
            value: Money(1, currency: asset.currency),
            asOf: referenceDate.addingTimeInterval(-(30 * 86_400 + 1)),
            source: "Bank",
            method: .marketPrice
        )
        let evaluator = try DataQualityEvaluator(referenceDate: referenceDate, staleAfterDays: 30)
        let book = try ExchangeRateBook(rates: [], snapshotDate: referenceDate)

        let boundaryPortfolio = try Portfolio(assets: [asset], valuations: [exactlyThirtyDays])
        #expect(try !evaluator.evaluate(portfolio: boundaryPortfolio, reportingCurrency: .cny, exchangeRateBook: book).contains { $0.kind == .staleValuation })

        let stalePortfolio = try Portfolio(assets: [asset], valuations: [beyondThirtyDays])
        #expect(try evaluator.evaluate(portfolio: stalePortfolio, reportingCurrency: .cny, exchangeRateBook: book).contains { $0.kind == .staleValuation && $0.severity == .warning })
    }

    @Test("Cross-currency assets without a rate produce critical issues")
    func missingExchangeRate() throws {
        let asset = try makeAsset(category: .cash, currency: .usd)
        let valuation = try makeValuation(for: asset, ageInDays: 0)
        let issues = try evaluate(asset: asset, valuation: valuation, reportingCurrency: .cny)

        #expect(issues.contains { $0.kind == .missingExchangeRate && $0.severity == .critical && $0.entityID == asset.id })
    }

    @Test("An available inverse rate satisfies exchange-rate quality even when its reciprocal is inexact")
    func inverseRateIsAvailableForQuality() throws {
        let asset = try makeAsset(category: .cash, currency: .usd)
        let valuation = try makeValuation(for: asset, ageInDays: 0)
        let portfolio = try Portfolio(assets: [asset], valuations: [valuation])
        let rate = try ExchangeRate(base: .cny, quote: .usd, rate: 7, asOf: referenceDate, source: "Bank")
        let book = try ExchangeRateBook(rates: [rate], snapshotDate: referenceDate)

        let issues = try DataQualityEvaluator(referenceDate: referenceDate, staleAfterDays: 30)
            .evaluate(portfolio: portfolio, reportingCurrency: .cny, exchangeRateBook: book)

        #expect(!issues.contains { $0.kind == .missingExchangeRate })
    }

    @Test("Raw orphan valuations are detected without constructing a portfolio")
    func orphanValuation() throws {
        let asset = try makeAsset(category: .cash)
        let orphan = try Valuation(assetID: UUID(), value: Money(1, currency: .cny), asOf: referenceDate, source: "Manual", method: .manual)
        let evaluator = try DataQualityEvaluator(referenceDate: referenceDate, staleAfterDays: 30)
        let issues = evaluator.evaluateOrphanValuations(assets: [asset], valuations: [orphan])

        #expect(issues == [DataQualityIssue(severity: .critical, kind: .orphanValuation, title: "Orphan valuation", detail: "Valuation references an asset that is not present.", entityType: .valuation, entityID: orphan.id)])
    }

    @Test("Issues have stable identifiers and deterministic severity-first ordering")
    func stableOrdering() throws {
        let laterID = try #require(UUID(uuidString: "ffffffff-ffff-ffff-ffff-ffffffffffff"))
        let earlierID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let later = try makeAsset(id: laterID, category: .stock)
        let earlier = try makeAsset(id: earlierID, category: .stock)
        let evaluator = try DataQualityEvaluator(referenceDate: referenceDate, staleAfterDays: 30)
        let portfolio = try Portfolio(assets: [later, earlier])
        let book = try ExchangeRateBook(rates: [], snapshotDate: referenceDate)

        let first = try evaluator.evaluate(portfolio: portfolio, reportingCurrency: .cny, exchangeRateBook: book)
        let second = try evaluator.evaluate(portfolio: portfolio, reportingCurrency: .cny, exchangeRateBook: book)

        #expect(first == second)
        #expect(first.map(\.severity) == [.critical, .critical, .warning, .warning])
        #expect(first.map(\.entityID) == [earlierID, laterID, earlierID, laterID])
        #expect(Set(first.map(\.id)).count == first.count)
    }

    @Test("Decoding recomputes the deterministic issue identifier")
    func decodingPreservesStableIdentifier() throws {
        let entityID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let json = Data(#"{"id":"forged","severity":"warning","kind":"missingCost","title":"Missing cost basis","detail":"Missing.","entityType":"asset","entityID":"00000000-0000-0000-0000-000000000001"}"#.utf8)

        let issue = try JSONDecoder().decode(DataQualityIssue.self, from: json)

        #expect(issue.id == "missingCost:asset:\(entityID.uuidString.lowercased())")
    }

    @Test("Foreign-currency active liabilities report missing exchange rates")
    func liabilityMissingExchangeRate() throws {
        let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000009"))
        let liability = try Liability(id: id, name: "Loan", kind: .consumerLoan, balance: Money(10, currency: .usd), annualInterestRate: 0)
        let portfolio = try Portfolio(liabilities: [liability])
        let book = try ExchangeRateBook(rates: [], snapshotDate: referenceDate)
        let evaluator = try DataQualityEvaluator(referenceDate: referenceDate, staleAfterDays: 30)

        let issues = try evaluator.evaluate(portfolio: portfolio, reportingCurrency: .cny, exchangeRateBook: book)

        #expect(issues.contains { $0.kind == .missingExchangeRate && $0.severity == .critical && $0.entityType == .liability && $0.entityID == id })
    }

    @Test("Asset and liability issues remain unique when their identifiers match")
    func sharedIdentifierAcrossEntityTypes() throws {
        let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000010"))
        let asset = try makeAsset(id: id, category: .cash, currency: .usd)
        let valuation = try makeValuation(for: asset, ageInDays: 0)
        let liability = try Liability(id: id, name: "Loan", kind: .consumerLoan, balance: Money(10, currency: .usd), annualInterestRate: 0)
        let portfolio = try Portfolio(assets: [asset], liabilities: [liability], valuations: [valuation])
        let book = try ExchangeRateBook(rates: [], snapshotDate: referenceDate)
        let evaluator = try DataQualityEvaluator(referenceDate: referenceDate, staleAfterDays: 30)

        let issues = try evaluator.evaluate(portfolio: portfolio, reportingCurrency: .cny, exchangeRateBook: book)
            .filter { $0.kind == .missingExchangeRate }

        #expect(issues.count == 2)
        #expect(Set(issues.map(\.id)).count == 2)
        #expect(Set(issues.map(\.entityType)) == [.asset, .liability])
        #expect(issues.map(\.entityType) == [.asset, .liability])
    }

    @Test("A zero-day stale threshold accepts the reference instant and rejects older valuations")
    func zeroDayThreshold() throws {
        let asset = try makeAsset(category: .cash)
        let current = try makeValuation(for: asset, ageInDays: 0)
        let old = try Valuation(assetID: asset.id, value: Money(1, currency: .cny), asOf: referenceDate.addingTimeInterval(-1), source: "Bank", method: .marketPrice)
        let evaluator = try DataQualityEvaluator(referenceDate: referenceDate, staleAfterDays: 0)
        let book = try ExchangeRateBook(rates: [], snapshotDate: referenceDate)

        let currentIssues = try evaluator.evaluate(portfolio: Portfolio(assets: [asset], valuations: [current]), reportingCurrency: .cny, exchangeRateBook: book)
        let oldIssues = try evaluator.evaluate(portfolio: Portfolio(assets: [asset], valuations: [old]), reportingCurrency: .cny, exchangeRateBook: book)

        #expect(!currentIssues.contains { $0.kind == .staleValuation })
        #expect(oldIssues.contains { $0.kind == .staleValuation })
    }

    @Test("Evaluator initialization validates its explicit time inputs")
    func evaluatorValidation() {
        #expect(throws: DataQualityEvaluatorError.invalidStaleAfterDays) {
            try DataQualityEvaluator(referenceDate: referenceDate, staleAfterDays: -1)
        }
        #expect(throws: DataQualityEvaluatorError.invalidReferenceDate) {
            try DataQualityEvaluator(referenceDate: Date(timeIntervalSinceReferenceDate: .infinity), staleAfterDays: 0)
        }
    }

    private func evaluate(
        asset: Asset,
        valuation: Valuation?,
        reportingCurrency: Currency = .cny
    ) throws -> [DataQualityIssue] {
        let portfolio = try Portfolio(assets: [asset], valuations: valuation.map { [$0] } ?? [])
        let book = try ExchangeRateBook(rates: [], snapshotDate: referenceDate)
        return try DataQualityEvaluator(referenceDate: referenceDate, staleAfterDays: 30)
            .evaluate(portfolio: portfolio, reportingCurrency: reportingCurrency, exchangeRateBook: book)
    }

    private func makeAsset(
        id: UUID = UUID(),
        category: AssetCategory,
        currency: Currency = .cny
    ) throws -> Asset {
        try Asset(
            id: id,
            name: "Asset",
            category: category,
            market: .notApplicable,
            currency: currency,
            liquidity: .high
        )
    }

    private func makeValuation(for asset: Asset, ageInDays: Int) throws -> Valuation {
        try Valuation(
            assetID: asset.id,
            value: Money(1, currency: asset.currency),
            asOf: referenceDate.addingTimeInterval(-TimeInterval(ageInDays * 86_400)),
            source: "Bank",
            method: .marketPrice
        )
    }
}
