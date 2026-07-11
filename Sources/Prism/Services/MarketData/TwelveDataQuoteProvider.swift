import Foundation

public enum ProviderCommercialEntitlementError: Error, Equatable, Sendable {
    case invalidProviderID
    case invalidLicenseID
    case invalidApprovedVenues
    case invalidExpiration
}

public struct ProviderCommercialEntitlement: Codable, Equatable, Sendable {
    public let providerID: String
    public let licenseID: String
    public let permitsCommercialDisplay: Bool
    public let approvedVenues: Set<TradingVenue>
    public let expiresAt: Date?

    public init(
        providerID: String,
        licenseID: String,
        permitsCommercialDisplay: Bool,
        approvedVenues: Set<TradingVenue>,
        expiresAt: Date?
    ) throws {
        guard let providerID = Self.bounded(providerID) else {
            throw ProviderCommercialEntitlementError.invalidProviderID
        }
        guard let licenseID = Self.bounded(licenseID) else {
            throw ProviderCommercialEntitlementError.invalidLicenseID
        }
        guard !approvedVenues.isEmpty,
              approvedVenues.count <= TradingVenue.allCases.count else {
            throw ProviderCommercialEntitlementError.invalidApprovedVenues
        }
        if let expiresAt, !BusinessDateValidator.isSupportedUTCInstant(expiresAt) {
            throw ProviderCommercialEntitlementError.invalidExpiration
        }
        self.providerID = providerID
        self.licenseID = licenseID
        self.permitsCommercialDisplay = permitsCommercialDisplay
        self.approvedVenues = approvedVenues
        self.expiresAt = expiresAt
    }

    private enum CodingKeys: String, CodingKey {
        case providerID, licenseID, permitsCommercialDisplay, approvedVenues, expiresAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            providerID: container.decode(String.self, forKey: .providerID),
            licenseID: container.decode(String.self, forKey: .licenseID),
            permitsCommercialDisplay: container.decode(Bool.self, forKey: .permitsCommercialDisplay),
            approvedVenues: container.decode(Set<TradingVenue>.self, forKey: .approvedVenues),
            expiresAt: container.decodeIfPresent(Date.self, forKey: .expiresAt)
        )
    }

    private static func bounded(_ value: String) -> String? {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...256).contains(normalized.utf8.count) ? normalized : nil
    }
}

public struct TwelveDataQuoteProvider: QuoteProvider, CustomStringConvertible {
    public static let providerID = "twelve-data"
    public static let maximumResponseBytes = 1_024 * 1_024
    public static let requestTimeout: TimeInterval = 15

    public let descriptor: ProviderDescriptor
    private let httpClient: any HTTPClient
    private let keyStore: any ProviderAPIKeyReading
    private let entitlement: ProviderCommercialEntitlement
    private let clock: any AppClock

    public init(
        httpClient: any HTTPClient,
        keyStore: any ProviderAPIKeyReading,
        entitlement: ProviderCommercialEntitlement,
        clock: any AppClock = SystemAppClock()
    ) throws {
        descriptor = try ProviderDescriptor(
            providerID: Self.providerID,
            displayName: "Twelve Data",
            quoteTTLSeconds: ProviderDescriptor.maximumTTLSeconds,
            fxTTLSeconds: nil
        )
        self.httpClient = httpClient
        self.keyStore = keyStore
        self.entitlement = entitlement
        self.clock = clock
    }

    public var description: String { "TwelveDataQuoteProvider(providerID: twelve-data)" }

    public func commercialUseValidThrough(
        for instruments: [InstrumentIdentifier],
        now: Date
    ) throws -> Date? {
        guard !instruments.isEmpty,
              Set(instruments).count == instruments.count else {
            throw ProviderError.malformedResponse
        }
        try validateEntitlement(for: Set(instruments), now: now)
        return entitlement.expiresAt
    }

    public func quotes(for instruments: [InstrumentIdentifier]) async throws -> [MarketQuote] {
        guard instruments.count <= ProviderContract.maximumBatchSize else {
            throw ProviderError.batchTooLarge(
                maximum: ProviderContract.maximumBatchSize,
                actual: instruments.count
            )
        }
        guard !instruments.isEmpty else { return [] }
        let requested = Set(instruments)
        guard requested.count == instruments.count else {
            throw ProviderError.malformedResponse
        }
        let now = clock.now()
        try validateEntitlement(for: requested, now: now)
        let apiKey: String
        do {
            apiKey = try await ProviderAPIKeyBackgroundAccess.apiKey(
                in: keyStore,
                for: Self.providerID
            )
        } catch {
            throw ProviderError.unauthorized
        }
        let request = try makeRequest(for: requested, apiKey: apiKey)
        let response: HTTPResponse
        do {
            response = try await httpClient.send(
                request,
                timeout: Self.requestTimeout,
                maximumResponseBytes: Self.maximumResponseBytes
            )
        } catch let error as HTTPClientError {
            throw map(error)
        } catch {
            throw ProviderError.malformedResponse
        }
        try validateHTTPStatus(response)
        return try parse(response.body, requested: requested, retrievedAt: now)
    }

    private func validateEntitlement(
        for instruments: Set<InstrumentIdentifier>,
        now: Date
    ) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(now),
              entitlement.providerID == Self.providerID,
              entitlement.permitsCommercialDisplay,
              instruments.allSatisfy({ entitlement.approvedVenues.contains($0.venue) }),
              entitlement.expiresAt.map({ $0 > now }) ?? true else {
            throw ProviderError.licenseNotPermitted
        }
    }

    private func makeRequest(
        for instruments: Set<InstrumentIdentifier>,
        apiKey: String
    ) throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.twelvedata.com"
        components.path = "/time_series"
        components.queryItems = [
            URLQueryItem(
                name: "symbol",
                value: instruments.sorted { $0.canonical < $1.canonical }
                    .map { "\($0.symbol):\($0.venue.rawValue)" }
                    .joined(separator: ",")
            ),
            URLQueryItem(name: "interval", value: "1day"),
            URLQueryItem(name: "outputsize", value: "1"),
            URLQueryItem(name: "order", value: "DESC"),
            URLQueryItem(name: "apikey", value: apiKey)
        ]
        guard let url = components.url else { throw ProviderError.malformedResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func validateHTTPStatus(_ response: HTTPResponse) throws {
        switch response.statusCode {
        case 200...299:
            return
        case 401, 403:
            throw ProviderError.unauthorized
        case 429:
            let retry = response.header(named: "Retry-After").flatMap(TimeInterval.init)
            throw ProviderError.rateLimited(retryAfter: retry)
        case 500...599:
            throw ProviderError.serviceUnavailable
        default:
            throw ProviderError.malformedResponse
        }
    }

    private func parse(
        _ data: Data,
        requested: Set<InstrumentIdentifier>,
        retrievedAt: Date
    ) throws -> [MarketQuote] {
        guard !data.isEmpty,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ProviderError.malformedResponse
        }
        if (object["status"] as? String)?.lowercased() == "error" {
            throw mapAPIError(object)
        }
        let payloads: [[String: Any]]
        if object["meta"] != nil {
            payloads = [object]
        } else {
            payloads = try object.values.map { value in
                guard let wrapper = value as? [String: Any] else {
                    throw ProviderError.malformedResponse
                }
                if (wrapper["status"] as? String)?.lowercased() == "error" {
                    throw mapAPIError(wrapper)
                }
                if let data = wrapper["data"] as? [String: Any] { return data }
                return wrapper
            }
        }
        guard payloads.count == requested.count else {
            throw ProviderError.malformedResponse
        }
        var seen = Set<InstrumentIdentifier>()
        let quotes = try payloads.map { payload -> MarketQuote in
            guard (payload["status"] as? String)?.lowercased() == "ok",
                  let meta = payload["meta"] as? [String: Any],
                  let symbol = meta["symbol"] as? String,
                  let mic = meta["mic_code"] as? String,
                  let venue = TradingVenue(rawValue: mic),
                  let currencyCode = meta["currency"] as? String,
                  let currency = Currency(rawValue: currencyCode),
                  let timezoneName = meta["exchange_timezone"] as? String,
                  timezoneName.utf8.count <= 128,
                  let timezone = TimeZone(identifier: timezoneName),
                  let values = payload["values"] as? [[String: Any]],
                  values.count == 1,
                  let value = values.first,
                  let dateText = value["datetime"] as? String,
                  dateText.utf8.count <= 32,
                  let closeText = value["close"] as? String,
                  closeText.utf8.count <= 64,
                  let close = Decimal(string: closeText, locale: Locale(identifier: "en_US_POSIX"))
            else { throw ProviderError.malformedResponse }

            let instrument: InstrumentIdentifier
            do {
                instrument = try InstrumentIdentifier(venue: venue, symbol: symbol)
            } catch {
                throw ProviderError.malformedResponse
            }
            guard requested.contains(instrument),
                  seen.insert(instrument).inserted,
                  currency == instrument.currency,
                  close > .zero,
                  let marketTime = Self.parseMarketTime(dateText, timezone: timezone),
                  marketTime <= retrievedAt else {
                throw ProviderError.malformedResponse
            }
            let provenance = try ExternalDataProvenance(
                providerID: Self.providerID,
                sourceName: "Twelve Data",
                sourceURL: URL(string: "https://twelvedata.com/market-data")!,
                retrievedAt: retrievedAt,
                marketTime: marketTime,
                isDelayed: true,
                delaySeconds: nil,
                licenseID: entitlement.licenseID,
                permittedUse: .commercialDisplay,
                termsURL: URL(string: "https://twelvedata.com/terms")!
            )
            return try MarketQuote(
                instrument: instrument,
                price: Money(close, currency: currency),
                marketTime: marketTime,
                provenance: provenance
            )
        }
        guard seen == requested else { throw ProviderError.malformedResponse }
        return quotes.sorted { $0.instrument.canonical < $1.instrument.canonical }
    }

    private func mapAPIError(_ object: [String: Any]) -> ProviderError {
        let code: Int?
        if let value = object["code"] as? Int { code = value }
        else if let value = object["code"] as? String { code = Int(value) }
        else { code = nil }
        guard let code else { return .malformedResponse }
        switch code {
        case 401, 403: return .unauthorized
        case 429: return .rateLimited(retryAfter: nil)
        case 500...599: return .serviceUnavailable
        default: return .malformedResponse
        }
    }

    private func map(_ error: HTTPClientError) -> ProviderError {
        switch error {
        case .timeout: .timeout
        case .cancelled: .cancelled
        case .transportUnavailable: .transportUnavailable
        case .invalidResponse, .responseTooLarge: .malformedResponse
        }
    }

    private static func parseMarketTime(_ value: String, timezone: TimeZone) -> Date? {
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = timezone
            formatter.dateFormat = format
            formatter.isLenient = false
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }
}
