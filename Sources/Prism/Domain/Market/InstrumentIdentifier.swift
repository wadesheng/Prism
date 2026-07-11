import Foundation

public enum InstrumentIdentifierError: Error, Equatable, Sendable {
    case invalidSymbol
}

public enum TradingVenue: String, CaseIterable, Codable, Hashable, Sendable {
    case shanghai = "XSHG"
    case shenzhen = "XSHE"
    case hongKong = "XHKG"
    case nasdaq = "XNAS"
    case newYork = "XNYS"
    case nyseArca = "ARCX"

    public var market: Market {
        switch self {
        case .shanghai, .shenzhen: .mainlandChina
        case .hongKong: .hongKong
        case .nasdaq, .newYork, .nyseArca: .unitedStates
        }
    }

    public var currency: Currency {
        switch self {
        case .shanghai, .shenzhen: .cny
        case .hongKong: .hkd
        case .nasdaq, .newYork, .nyseArca: .usd
        }
    }

    public var displayName: String {
        switch self {
        case .shanghai: "上海证券交易所（XSHG）"
        case .shenzhen: "深圳证券交易所（XSHE）"
        case .hongKong: "香港交易所（XHKG）"
        case .nasdaq: "纳斯达克（XNAS）"
        case .newYork: "纽约证券交易所（XNYS）"
        case .nyseArca: "NYSE Arca（ARCX）"
        }
    }
}

public struct InstrumentIdentifier: Codable, Hashable, Sendable {
    public let venue: TradingVenue
    public let symbol: String

    public var canonical: String { "\(venue.rawValue):\(symbol)" }
    public var market: Market { venue.market }
    public var currency: Currency { venue.currency }

    public init(venue: TradingVenue, symbol: String) throws {
        let normalized = symbol
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased(with: Locale(identifier: "en_US_POSIX"))
        guard (1...32).contains(normalized.utf8.count),
              normalized.range(
                of: #"^[A-Z0-9][A-Z0-9.\-]*$"#,
                options: .regularExpression
              ) != nil else {
            throw InstrumentIdentifierError.invalidSymbol
        }
        self.venue = venue
        self.symbol = normalized
    }

    private enum CodingKeys: String, CodingKey { case venue, symbol }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            venue: container.decode(TradingVenue.self, forKey: .venue),
            symbol: container.decode(String.self, forKey: .symbol)
        )
    }
}
