import Foundation
import Testing
@testable import Prism

@Suite("Deterministic holdings news relationships")
struct NewsRelationshipEngineTests {
    private let now = Date(timeIntervalSince1970: 1_783_737_600)
    private let assetID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    @Test("Confirmed provider identifiers create strong direct-holding evidence")
    func directProviderIdentifier() throws {
        let index = try exposureIndex(
            asset: stockAsset(name: "Apple Inc."),
            metadata: ConfirmedExposureMetadata(
                assetID: assetID,
                aliases: ["Apple"],
                providerIdentifiers: ["sec.cik": "0000320193"]
            )
        )
        let item = try newsItem(title: "Annual filing")
        let evidence = try NewsClassificationEvidence(
            newsItemID: item.id,
            entityNames: [],
            providerIdentifiers: ["sec.cik": "0000320193"],
            categoryKeys: [], currencyCodes: [], macroTopics: []
        )

        let result = try NewsRelationshipEngine().relationships(
            for: [item], classifications: [evidence], exposures: index
        )
        #expect(result.count == 1)
        #expect(result[0].kind == .directHolding)
        #expect(result[0].strength == .strong)
        #expect(result[0].entityID == "asset:\(assetID.uuidString.lowercased())")
        #expect(result[0].evidence == "sec.cik:0000320193")
        #expect(result[0].ruleID == "direct.provider-id")
    }

    @Test("Exact confirmed aliases match but short tickers never do")
    func aliasAndTickerSafety() throws {
        let index = try exposureIndex(
            asset: stockAsset(name: "Agilent Technologies", symbol: "A"),
            metadata: ConfirmedExposureMetadata(
                assetID: assetID,
                aliases: ["Agilent"],
                providerIdentifiers: [:]
            )
        )
        let item = try newsItem(title: "Company update")
        let alias = try NewsClassificationEvidence(
            newsItemID: item.id,
            entityNames: ["Agilent"], providerIdentifiers: [:],
            categoryKeys: [], currencyCodes: [], macroTopics: []
        )
        #expect(try NewsRelationshipEngine().relationships(
            for: [item], classifications: [alias], exposures: index
        ).count == 1)

        let ticker = try NewsClassificationEvidence(
            newsItemID: item.id,
            entityNames: ["A"], providerIdentifiers: [:],
            categoryKeys: [], currencyCodes: [], macroTopics: []
        )
        #expect(try NewsRelationshipEngine().relationships(
            for: [item], classifications: [ticker], exposures: index
        ).isEmpty)
    }

    @Test("Category, currency and enabled macro evidence remain separate and explainable")
    func contextualRelationships() throws {
        let bond = try Asset(
            id: assetID, name: "USD Treasury Bond", category: .bond,
            market: .unitedStates, currency: .usd, liquidity: .medium
        )
        let index = try exposureIndex(
            asset: bond,
            metadata: ConfirmedExposureMetadata(
                assetID: assetID, aliases: [], providerIdentifiers: [:]
            ),
            topics: [.interestRates]
        )
        let item = try newsItem(title: "Interest rate decision")
        let classification = try NewsClassificationEvidence(
            newsItemID: item.id,
            entityNames: [], providerIdentifiers: [:],
            categoryKeys: [AssetCategory.bond.rawValue],
            currencyCodes: [Currency.usd.isoCode],
            macroTopics: [.interestRates]
        )
        let result = try NewsRelationshipEngine().relationships(
            for: [item], classifications: [classification], exposures: index
        )
        #expect(result.map(\.kind) == [.assetCategory, .currency, .macroTopic])
        #expect(result.map(\.strength) == [.moderate, .moderate, .contextual])
    }

    @Test("Classification input order never changes relationship output")
    func inputOrderIndependence() throws {
        let index = try exposureIndex(
            asset: stockAsset(name: "Apple Inc."),
            metadata: ConfirmedExposureMetadata(
                assetID: assetID, aliases: ["Apple"],
                providerIdentifiers: ["sec.cik": "0000320193"]
            )
        )
        let first = try newsItem(title: "First", sourceItemID: "first")
        let second = try newsItem(title: "Second", sourceItemID: "second")
        let classifications = try [first, second].map {
            try NewsClassificationEvidence(
                newsItemID: $0.id, entityNames: [],
                providerIdentifiers: ["sec.cik": "0000320193"],
                categoryKeys: [], currencyCodes: [], macroTopics: []
            )
        }
        let engine = NewsRelationshipEngine()
        let expected = try engine.relationships(
            for: [first, second], classifications: classifications, exposures: index
        )
        let reversed = try engine.relationships(
            for: [second, first], classifications: classifications.reversed(), exposures: index
        )
        #expect(reversed == expected)
    }

    private func stockAsset(name: String, symbol: String = "AAPL") throws -> Asset {
        try Asset(
            id: assetID, name: name, category: .stock,
            market: .unitedStates, currency: .usd, liquidity: .high,
            instrumentIdentifier: InstrumentIdentifier(venue: .nasdaq, symbol: symbol)
        )
    }

    private func exposureIndex(
        asset: Asset,
        metadata: ConfirmedExposureMetadata,
        topics: Set<MacroTopic> = []
    ) throws -> ExposureIndex {
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .cny,
            revision: 4,
            updatedAt: now
        )
        return try ExposureIndex(
            snapshot: snapshot,
            confirmedMetadata: [metadata],
            enabledMacroTopics: topics
        )
    }

    private func newsItem(
        title: String,
        sourceItemID: String = "item-1"
    ) throws -> NewsItem {
        try NewsItem(
            sourceID: "official.sec", sourceItemID: sourceItemID,
            canonicalURL: URL(string: "https://example.gov/\(sourceItemID)")!,
            originalURL: URL(string: "https://example.gov/\(sourceItemID)")!,
            title: title, excerpt: "Official evidence",
            publishedAt: now.addingTimeInterval(-3_600), updatedAt: nil,
            retrievedAt: now, language: "en-US", authors: ["Official"],
            sourceName: "Official", licenseID: "official-public",
            permittedUse: .commercialDisplay,
            termsURL: URL(string: "https://example.gov/terms")!
        )
    }
}
