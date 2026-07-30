import Foundation

public struct TwelveDataSecurityDirectoryProvider:
    SecurityDirectoryProvider,
    CustomStringConvertible {
    public static let maximumResponseBytes = 1_024 * 1_024
    public static let requestTimeout: TimeInterval = 15

    public let providerID = TwelveDataQuoteProvider.providerID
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
        self.httpClient = httpClient
        self.keyStore = keyStore
        self.entitlement = entitlement
        self.clock = clock
    }

    public var description: String {
        "TwelveDataSecurityDirectoryProvider(providerID: twelve-data)"
    }

    public func companyStocks(
        matchingExact code: String,
        in market: Market
    ) async throws -> [ListedCompanyStock] {
        let venues = Self.supportedVenues(for: market)
        let now = clock.now()
        guard !venues.isEmpty,
              BusinessDateValidator.isSupportedUTCInstant(now),
              entitlement.providerID == providerID,
              entitlement.permitsCommercialDisplay,
              !entitlement.approvedVenues.isDisjoint(with: venues),
              entitlement.expiresAt.map({ $0 > now }) ?? true else {
            throw ProviderError.licenseNotPermitted
        }

        let apiKey: String
        do {
            apiKey = try await ProviderAPIKeyBackgroundAccess.apiKey(
                in: keyStore,
                for: providerID
            )
        } catch {
            throw ProviderError.unauthorized
        }

        let request = try makeRequest(code: code, apiKey: apiKey)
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
        return try parse(
            response.body,
            exactCode: code,
            requestedVenues: venues,
            authorizedVenues: venues.intersection(entitlement.approvedVenues)
        )
    }

    private static func supportedVenues(for market: Market) -> Set<TradingVenue> {
        switch market {
        case .mainlandChina:
            [.shanghai, .shenzhen, .beijing]
        case .hongKong:
            [.hongKong]
        case .unitedStates:
            [.nasdaq, .newYork, .nyseAmerican]
        case .notApplicable:
            []
        }
    }

    private func makeRequest(code: String, apiKey: String) throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.twelvedata.com"
        components.path = "/stocks"
        components.queryItems = [
            URLQueryItem(name: "symbol", value: code),
            URLQueryItem(name: "type", value: "Common Stock"),
            URLQueryItem(name: "format", value: "JSON"),
            URLQueryItem(name: "include_delisted", value: "false"),
            URLQueryItem(name: "outputsize", value: "100"),
            URLQueryItem(name: "apikey", value: apiKey)
        ]
        guard let url = components.url else {
            throw ProviderError.malformedResponse
        }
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
            throw ProviderError.rateLimited(
                retryAfter: response.header(named: "Retry-After").flatMap(TimeInterval.init)
            )
        case 500...599:
            throw ProviderError.serviceUnavailable
        default:
            throw ProviderError.malformedResponse
        }
    }

    private func parse(
        _ data: Data,
        exactCode: String,
        requestedVenues: Set<TradingVenue>,
        authorizedVenues: Set<TradingVenue>
    ) throws -> [ListedCompanyStock] {
        guard !data.isEmpty,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ProviderError.malformedResponse
        }
        if (object["status"] as? String)?.lowercased() == "error" {
            throw mapAPIError(object)
        }
        guard (object["status"] as? String)?.lowercased() == "ok",
              let entries = object["data"] as? [[String: Any]],
              entries.count <= 100 else {
            throw ProviderError.malformedResponse
        }

        return try entries.compactMap { entry in
            guard let symbol = entry["symbol"] as? String,
                  let type = entry["type"] as? String,
                  let mic = entry["mic_code"] as? String else {
                throw ProviderError.malformedResponse
            }
            let normalizedSymbol = symbol
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased(with: Locale(identifier: "en_US_POSIX"))
            guard normalizedSymbol == exactCode,
                  type == "Common Stock",
                  let venue = Self.venue(
                      forProviderMIC: mic
                  ),
                  requestedVenues.contains(venue) else {
                return nil
            }
            guard authorizedVenues.contains(venue) else {
                throw ProviderError.licenseNotPermitted
            }
            guard let name = entry["name"] as? String,
                  let currencyCode = entry["currency"] as? String,
                  let currency = Currency(rawValue: currencyCode),
                  currency == venue.currency else {
                throw ProviderError.malformedResponse
            }
            do {
                return try ListedCompanyStock(
                    officialName: name,
                    instrument: InstrumentIdentifier(venue: venue, symbol: normalizedSymbol)
                )
            } catch {
                throw ProviderError.malformedResponse
            }
        }
    }

    private static func venue(
        forProviderMIC mic: String
    ) -> TradingVenue? {
        switch mic {
        case "XNGS", "XNMS", "XNCM":
            .nasdaq
        default:
            TradingVenue(rawValue: mic)
        }
    }

    private func mapAPIError(_ object: [String: Any]) -> ProviderError {
        let code: Int?
        if let value = object["code"] as? Int {
            code = value
        } else if let value = object["code"] as? String {
            code = Int(value)
        } else {
            code = nil
        }
        guard let code else { return .malformedResponse }
        switch code {
        case 401, 403:
            return .unauthorized
        case 429:
            return .rateLimited(retryAfter: nil)
        case 500...599:
            return .serviceUnavailable
        default:
            return .malformedResponse
        }
    }

    private func map(_ error: HTTPClientError) -> ProviderError {
        switch error {
        case .timeout:
            .timeout
        case .cancelled:
            .cancelled
        case .transportUnavailable:
            .transportUnavailable
        case .invalidResponse, .responseTooLarge:
            .malformedResponse
        }
    }
}
