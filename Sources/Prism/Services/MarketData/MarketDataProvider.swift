import Foundation

public enum CurrencyPairError: Error, Equatable, Sendable {
    case identicalCurrencies
}

public struct CurrencyPair: Codable, Hashable, Sendable {
    public let base: Currency
    public let quote: Currency

    public var canonical: String { "\(base.isoCode)/\(quote.isoCode)" }

    public init(base: Currency, quote: Currency) throws {
        guard base != quote else {
            throw CurrencyPairError.identicalCurrencies
        }
        self.base = base
        self.quote = quote
    }

    private enum CodingKeys: String, CodingKey { case base, quote }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            base: container.decode(Currency.self, forKey: .base),
            quote: container.decode(Currency.self, forKey: .quote)
        )
    }
}

public enum ProviderDescriptorError: Error, Equatable, Sendable {
    case invalidProviderID
    case invalidDisplayName
    case invalidQuoteTTL
    case invalidFXTTL
    case noSupportedData
}

public struct ProviderDescriptor: Codable, Hashable, Sendable {
    public static let maximumTextLength = 256
    public static let maximumTTLSeconds = 36 * 60 * 60

    public let providerID: String
    public let displayName: String
    public let quoteTTLSeconds: Int?
    public let fxTTLSeconds: Int?

    public init(
        providerID: String,
        displayName: String,
        quoteTTLSeconds: Int?,
        fxTTLSeconds: Int?
    ) throws {
        guard let providerID = Self.boundedText(providerID) else {
            throw ProviderDescriptorError.invalidProviderID
        }
        guard let displayName = Self.boundedText(displayName) else {
            throw ProviderDescriptorError.invalidDisplayName
        }
        if let quoteTTLSeconds,
           !(1...Self.maximumTTLSeconds).contains(quoteTTLSeconds) {
            throw ProviderDescriptorError.invalidQuoteTTL
        }
        if let fxTTLSeconds,
           !(1...Self.maximumTTLSeconds).contains(fxTTLSeconds) {
            throw ProviderDescriptorError.invalidFXTTL
        }
        guard quoteTTLSeconds != nil || fxTTLSeconds != nil else {
            throw ProviderDescriptorError.noSupportedData
        }

        self.providerID = providerID
        self.displayName = displayName
        self.quoteTTLSeconds = quoteTTLSeconds
        self.fxTTLSeconds = fxTTLSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case providerID, displayName, quoteTTLSeconds, fxTTLSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            providerID: container.decode(String.self, forKey: .providerID),
            displayName: container.decode(String.self, forKey: .displayName),
            quoteTTLSeconds: container.decodeIfPresent(Int.self, forKey: .quoteTTLSeconds),
            fxTTLSeconds: container.decodeIfPresent(Int.self, forKey: .fxTTLSeconds)
        )
    }

    private static func boundedText(_ value: String) -> String? {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...maximumTextLength).contains(normalized.utf8.count) else {
            return nil
        }
        return normalized
    }
}

public enum ProviderError: Error, Equatable, Sendable {
    case timeout
    case rateLimited(retryAfter: TimeInterval?)
    case unauthorized
    case licenseNotPermitted
    case malformedResponse
    case unsupportedInstrument(InstrumentIdentifier)
    case cancelled
    case batchTooLarge(maximum: Int, actual: Int)
    case transportUnavailable
    case serviceUnavailable
}

public protocol QuoteProvider: Sendable {
    var descriptor: ProviderDescriptor { get }
    func quotes(for instruments: [InstrumentIdentifier]) async throws -> [MarketQuote]
    func commercialUseValidThrough(
        for instruments: [InstrumentIdentifier],
        now: Date
    ) throws -> Date?
}

public protocol FXRateProvider: Sendable {
    var descriptor: ProviderDescriptor { get }
    func rates(for pairs: [CurrencyPair]) async throws -> [ExternalFXRate]
    func commercialUseValidThrough(
        for pairs: [CurrencyPair],
        now: Date
    ) throws -> Date?
}

public protocol SecurityDirectoryProvider:
    Sendable {
    var providerID: String { get }

    func companyStocks(
        matchingExact code: String,
        in market: Market
    ) async throws -> [ListedCompanyStock]
}

public extension QuoteProvider {
    func commercialUseValidThrough(
        for instruments: [InstrumentIdentifier],
        now: Date
    ) throws -> Date? {
        throw ProviderError.licenseNotPermitted
    }
}

public extension FXRateProvider {
    func commercialUseValidThrough(
        for pairs: [CurrencyPair],
        now: Date
    ) throws -> Date? {
        throw ProviderError.licenseNotPermitted
    }
}
