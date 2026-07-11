import Foundation
import Testing
@testable import Prism

@Suite("Read-only holdings exposure index")
struct ExposureIndexTests {
    private let now = Date(timeIntervalSince1970: 1_783_737_600)
    private let activeID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let archivedID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

    @Test("Includes only active holdings with confirmed metadata")
    func activeHoldingsOnly() throws {
        let snapshot = try ledgerSnapshot(assets: [
            asset(id: activeID, name: "Apple Inc.", archived: false),
            asset(id: archivedID, name: "Archived Corp", archived: true)
        ])
        let metadata = try ConfirmedExposureMetadata(
            assetID: activeID,
            aliases: ["Apple", "Apple Computer"],
            providerIdentifiers: ["sec.cik": "0000320193"]
        )
        let index = try ExposureIndex(
            snapshot: snapshot,
            confirmedMetadata: [metadata],
            enabledMacroTopics: [.interestRates]
        )

        #expect(index.records.map(\.assetID) == [activeID])
        #expect(index.records[0].normalizedAliases == ["apple", "apple computer", "apple inc."])
        #expect(index.records[0].providerIdentifiers["sec.cik"] == "0000320193")
        #expect(index.categoryKeys == [AssetCategory.stock.rawValue])
        #expect(index.currencyCodes == [Currency.usd.isoCode])
        #expect(index.enabledMacroTopics == [.interestRates])
        #expect(index.digest.utf8.count == 64)
    }

    @Test("A short ticker is retained as an instrument but never promoted to an alias")
    func shortTickerIsNotAlias() throws {
        let snapshot = try ledgerSnapshot(assets: [
            asset(id: activeID, name: "Agilent Technologies", symbol: "A", archived: false)
        ])
        let index = try ExposureIndex(
            snapshot: snapshot,
            confirmedMetadata: [],
            enabledMacroTopics: []
        )
        #expect(index.records[0].instrumentIdentifier?.symbol == "A")
        #expect(!index.records[0].normalizedAliases.contains("a"))
    }

    @Test("Metadata for an archived or unknown asset fails closed")
    func rejectsOrphanMetadata() throws {
        let snapshot = try ledgerSnapshot(assets: [
            asset(id: archivedID, name: "Archived Corp", archived: true)
        ])
        let metadata = try ConfirmedExposureMetadata(
            assetID: archivedID, aliases: ["Archived"], providerIdentifiers: [:]
        )
        #expect(throws: ExposureIndexError.metadataForInactiveAsset(archivedID)) {
            try ExposureIndex(
                snapshot: snapshot,
                confirmedMetadata: [metadata],
                enabledMacroTopics: []
            )
        }
    }

    @Test("Exposure metadata and index Codable decoding revalidate immutable fields")
    func codableValidation() throws {
        let snapshot = try ledgerSnapshot(assets: [
            asset(id: activeID, name: "Apple Inc.", archived: false)
        ])
        let metadata = try ConfirmedExposureMetadata(
            assetID: activeID, aliases: ["Apple"],
            providerIdentifiers: ["sec.cik": "0000320193"]
        )
        let index = try ExposureIndex(
            snapshot: snapshot,
            confirmedMetadata: [metadata],
            enabledMacroTopics: [.interestRates]
        )
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        #expect(try decoder.decode(ExposureIndex.self, from: encoder.encode(index)) == index)

        var indexObject = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(index)) as? [String: Any]
        )
        indexObject["digest"] = String(repeating: "0", count: 64)
        #expect(throws: ExposureIndexError.digestMismatch) {
            try decoder.decode(
                ExposureIndex.self,
                from: JSONSerialization.data(withJSONObject: indexObject)
            )
        }

        var metadataObject = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(metadata)) as? [String: Any]
        )
        metadataObject["aliases"] = [" "]
        #expect(throws: ExposureIndexError.invalidAlias) {
            try decoder.decode(
                ConfirmedExposureMetadata.self,
                from: JSONSerialization.data(withJSONObject: metadataObject)
            )
        }
    }

    private func asset(
        id: UUID,
        name: String,
        symbol: String = "AAPL",
        archived: Bool
    ) throws -> Asset {
        try Asset(
            id: id,
            name: name,
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .high,
            instrumentIdentifier: InstrumentIdentifier(venue: .nasdaq, symbol: symbol),
            quantity: 1,
            costBasis: Money(100, currency: .usd),
            isArchived: archived
        )
    }

    private func ledgerSnapshot(assets: [Asset]) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: assets),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .cny,
            revision: 4,
            updatedAt: now
        )
    }
}
