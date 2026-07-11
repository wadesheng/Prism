import Foundation
import Observation

public struct TwelveDataProviderConfiguration: Codable, Equatable, Sendable {
    public let licenseID: String
    public let approvedVenues: Set<TradingVenue>
    public let expiresAt: Date?
    public let commercialDisplayConfirmed: Bool

    public init(
        licenseID: String,
        approvedVenues: Set<TradingVenue>,
        expiresAt: Date?,
        commercialDisplayConfirmed: Bool
    ) throws {
        let entitlement = try ProviderCommercialEntitlement(
            providerID: TwelveDataQuoteProvider.providerID,
            licenseID: licenseID,
            permitsCommercialDisplay: commercialDisplayConfirmed,
            approvedVenues: approvedVenues,
            expiresAt: expiresAt
        )
        self.licenseID = entitlement.licenseID
        self.approvedVenues = entitlement.approvedVenues
        self.expiresAt = entitlement.expiresAt
        self.commercialDisplayConfirmed = commercialDisplayConfirmed
    }

    private enum CodingKeys: String, CodingKey {
        case licenseID, approvedVenues, expiresAt, commercialDisplayConfirmed
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            licenseID: container.decode(String.self, forKey: .licenseID),
            approvedVenues: container.decode(Set<TradingVenue>.self, forKey: .approvedVenues),
            expiresAt: container.decodeIfPresent(Date.self, forKey: .expiresAt),
            commercialDisplayConfirmed: container.decode(
                Bool.self,
                forKey: .commercialDisplayConfirmed
            )
        )
    }
}

@MainActor
@Observable
final class MarketDataProviderPreferences {
    enum StorageKey {
        static let twelveDataConfiguration = "marketData.twelveDataConfiguration"
    }

    private(set) var twelveDataConfiguration: TwelveDataProviderConfiguration?
    @ObservationIgnored private let defaults: UserDefaults

    var entitlement: ProviderCommercialEntitlement? {
        guard let configuration = twelveDataConfiguration,
              configuration.commercialDisplayConfirmed,
              configuration.expiresAt.map({ $0 > Date() }) ?? true else {
            return nil
        }
        return try? ProviderCommercialEntitlement(
            providerID: TwelveDataQuoteProvider.providerID,
            licenseID: configuration.licenseID,
            permitsCommercialDisplay: true,
            approvedVenues: configuration.approvedVenues,
            expiresAt: configuration.expiresAt
        )
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        guard let data = defaults.data(forKey: StorageKey.twelveDataConfiguration) else {
            twelveDataConfiguration = nil
            return
        }
        do {
            twelveDataConfiguration = try JSONDecoder().decode(
                TwelveDataProviderConfiguration.self,
                from: data
            )
        } catch {
            twelveDataConfiguration = nil
            defaults.removeObject(forKey: StorageKey.twelveDataConfiguration)
        }
    }

    func save(_ configuration: TwelveDataProviderConfiguration) {
        twelveDataConfiguration = configuration
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(configuration) {
            defaults.set(data, forKey: StorageKey.twelveDataConfiguration)
        } else {
            twelveDataConfiguration = nil
            defaults.removeObject(forKey: StorageKey.twelveDataConfiguration)
        }
    }

    func clear() {
        twelveDataConfiguration = nil
        defaults.removeObject(forKey: StorageKey.twelveDataConfiguration)
    }
}
