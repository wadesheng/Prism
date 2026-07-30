import Foundation
import Testing
@testable import Prism

@Suite("Market instrument identity")
struct InstrumentIdentifierTests {
    @Test("Venue namespace prevents equal-looking ticker collisions")
    func venueNamespace() throws {
        let shanghai = try InstrumentIdentifier(venue: .shanghai, symbol: "600519")
        let hongKong = try InstrumentIdentifier(venue: .hongKong, symbol: "600519")

        #expect(shanghai != hongKong)
        #expect(shanghai.canonical == "XSHG:600519")
        #expect(hongKong.canonical == "XHKG:600519")
    }

    @Test("Supported stock venues cover Beijing and NYSE American")
    func newlySupportedStockVenues() throws {
        let beijing = try InstrumentIdentifier(
            venue: .beijing,
            symbol: "920000"
        )
        let nyseAmerican =
            try InstrumentIdentifier(
                venue: .nyseAmerican,
                symbol: "AMEX"
            )

        #expect(beijing.market == .mainlandChina)
        #expect(beijing.currency == .cny)
        #expect(
            nyseAmerican.market
                == .unitedStates
        )
        #expect(nyseAmerican.currency == .usd)
    }

    @Test("Listed company stocks reject venues outside the supported company-stock scope")
    func listedCompanyStockVenueScope() throws {
        let arca = try InstrumentIdentifier(
            venue: .nyseArca,
            symbol: "SPY"
        )
        #expect(throws: ListedCompanyStockError.unsupportedMarket) {
            try ListedCompanyStock(
                officialName: "SPDR S&P 500 ETF Trust",
                instrument: arca
            )
        }
    }

    @Test("Symbols normalize deterministically and reject unsafe input")
    func symbolValidation() throws {
        let identifier = try InstrumentIdentifier(venue: .nasdaq, symbol: " aapl ")
        #expect(identifier.symbol == "AAPL")
        #expect(identifier.market == .unitedStates)
        #expect(identifier.currency == .usd)

        #expect(throws: InstrumentIdentifierError.invalidSymbol) {
            try InstrumentIdentifier(venue: .nasdaq, symbol: "")
        }
        #expect(throws: InstrumentIdentifierError.invalidSymbol) {
            try InstrumentIdentifier(venue: .nasdaq, symbol: "AA PL")
        }
        #expect(throws: InstrumentIdentifierError.invalidSymbol) {
            try InstrumentIdentifier(venue: .nasdaq, symbol: String(repeating: "A", count: 33))
        }
    }

    @Test("Asset requires identifier venue, market, and currency to agree")
    func assetConsistency() throws {
        let identifier = try InstrumentIdentifier(venue: .hongKong, symbol: "0700")
        let asset = try Asset(
            name: "腾讯控股",
            category: .stock,
            market: .hongKong,
            currency: .hkd,
            liquidity: .medium,
            instrumentIdentifier: identifier
        )
        #expect(asset.instrumentIdentifier == identifier)

        #expect(throws: AssetError.instrumentMarketMismatch) {
            try Asset(
                name: "错误市场",
                category: .stock,
                market: .mainlandChina,
                currency: .hkd,
                liquidity: .medium,
                instrumentIdentifier: identifier
            )
        }
        #expect(throws: AssetError.instrumentCurrencyMismatch) {
            try Asset(
                name: "错误币种",
                category: .stock,
                market: .hongKong,
                currency: .cny,
                liquidity: .medium,
                instrumentIdentifier: identifier
            )
        }
        #expect(throws: AssetError.instrumentCategoryMismatch) {
            try Asset(
                name: "错误类别",
                category: .cash,
                market: .hongKong,
                currency: .hkd,
                liquidity: .high,
                instrumentIdentifier: identifier
            )
        }
    }

    @Test("Legacy asset JSON without an instrument identifier still decodes")
    func legacyAssetDecoding() throws {
        let json = Data(#"""
        {
          "id":"70000000-0000-0000-0000-000000000001",
          "name":"旧资产",
          "category":"cash",
          "market":"notApplicable",
          "currency":"CNY",
          "liquidity":"high",
          "isArchived":false
        }
        """#.utf8)

        let asset = try JSONDecoder().decode(Asset.self, from: json)
        #expect(asset.instrumentIdentifier == nil)
    }

    @Test("Identifier Codable round trip reuses validation")
    func codableValidation() throws {
        let identifier = try InstrumentIdentifier(venue: .newYork, symbol: "BRK.B")
        let data = try JSONEncoder().encode(identifier)
        #expect(try JSONDecoder().decode(InstrumentIdentifier.self, from: data) == identifier)

        let malformed = Data(#"{"venue":"XNAS","symbol":"A A"}"#.utf8)
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(InstrumentIdentifier.self, from: malformed)
        }
    }
}
