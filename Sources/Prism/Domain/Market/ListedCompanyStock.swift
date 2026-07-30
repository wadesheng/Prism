import Foundation

public enum ListedCompanyStockError:
    Error, Equatable, Sendable {
    case invalidOfficialName
    case unsupportedMarket
}

public struct ListedCompanyStock:
    Codable, Hashable, Sendable {
    public static let maximumOfficialNameBytes =
        256
    public static let supportedVenues:
        Set<TradingVenue> = [
            .shanghai, .shenzhen, .beijing,
            .hongKong, .nasdaq, .newYork,
            .nyseAmerican
        ]

    public let officialName: String
    public let instrument: InstrumentIdentifier

    public init(
        officialName: String,
        instrument: InstrumentIdentifier
    ) throws {
        let normalizedName =
            officialName.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
        guard
            (1...Self.maximumOfficialNameBytes)
                .contains(
                    normalizedName.utf8.count
                )
        else {
            throw ListedCompanyStockError
                .invalidOfficialName
        }
        guard Self.supportedVenues
            .contains(instrument.venue)
        else {
            throw ListedCompanyStockError
                .unsupportedMarket
        }
        self.officialName = normalizedName
        self.instrument = instrument
    }

    private enum CodingKeys:
        String, CodingKey {
        case officialName, instrument
    }

    public init(from decoder: Decoder) throws {
        let container =
            try decoder.container(
                keyedBy: CodingKeys.self
            )
        try self.init(
            officialName:
                container.decode(
                    String.self,
                    forKey: .officialName
                ),
            instrument:
                container.decode(
                    InstrumentIdentifier.self,
                    forKey: .instrument
                )
        )
    }
}
