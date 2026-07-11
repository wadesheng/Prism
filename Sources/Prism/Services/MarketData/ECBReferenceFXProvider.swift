import Foundation

public struct ECBReferenceFXProvider: FXRateProvider, CustomStringConvertible {
    public static let providerID = "ecb-reference-fx"
    public static let maximumResponseBytes = 512 * 1_024
    public static let requestTimeout: TimeInterval = 15
    public static let sourceURL = URL(
        string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml"
    )!

    public let descriptor: ProviderDescriptor
    private let httpClient: any HTTPClient
    private let clock: any AppClock

    public init(
        httpClient: any HTTPClient,
        clock: any AppClock = SystemAppClock()
    ) throws {
        descriptor = try ProviderDescriptor(
            providerID: Self.providerID,
            displayName: "European Central Bank reference rates",
            quoteTTLSeconds: nil,
            fxTTLSeconds: ProviderDescriptor.maximumTTLSeconds
        )
        self.httpClient = httpClient
        self.clock = clock
    }

    public var description: String {
        "ECBReferenceFXProvider(providerID: ecb-reference-fx, usage: informational)"
    }

    public func commercialUseValidThrough(
        for pairs: [CurrencyPair],
        now: Date
    ) throws -> Date? {
        guard !pairs.isEmpty,
              Set(pairs).count == pairs.count,
              BusinessDateValidator.isSupportedUTCInstant(now) else {
            throw ProviderError.malformedResponse
        }
        return nil
    }

    public func rates(for pairs: [CurrencyPair]) async throws -> [ExternalFXRate] {
        guard pairs.count <= ProviderContract.maximumBatchSize else {
            throw ProviderError.batchTooLarge(
                maximum: ProviderContract.maximumBatchSize,
                actual: pairs.count
            )
        }
        guard !pairs.isEmpty else { return [] }
        let requested = Set(pairs)
        guard requested.count == pairs.count else { throw ProviderError.malformedResponse }

        var request = URLRequest(url: Self.sourceURL)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/xml", forHTTPHeaderField: "Accept")
        let response: HTTPResponse
        do {
            response = try await httpClient.send(
                request,
                timeout: Self.requestTimeout,
                maximumResponseBytes: Self.maximumResponseBytes
            )
        } catch let error as HTTPClientError {
            throw Self.map(error)
        } catch {
            throw ProviderError.malformedResponse
        }
        switch response.statusCode {
        case 200...299: break
        case 500...599: throw ProviderError.serviceUnavailable
        default: throw ProviderError.malformedResponse
        }

        let parsed = try Self.parse(response.body)
        let retrievedAt = clock.now()
        guard BusinessDateValidator.isSupportedUTCInstant(retrievedAt),
              parsed.publicationDate <= retrievedAt else {
            throw ProviderError.malformedResponse
        }
        return try requested.map { pair in
            guard let source = parsed.unitsPerEUR[pair.base],
                  let destination = parsed.unitsPerEUR[pair.quote],
                  let cross = Self.divide(destination, by: source) else {
                throw ProviderError.malformedResponse
            }
            let provenance = try ExternalDataProvenance(
                providerID: Self.providerID,
                sourceName: "European Central Bank reference rates",
                sourceURL: Self.sourceURL,
                retrievedAt: retrievedAt,
                marketTime: parsed.publicationDate,
                isDelayed: true,
                delaySeconds: nil,
                licenseID: "ecb-reference-informational",
                permittedUse: .commercialDisplay,
                termsURL: URL(
                    string: "https://www.ecb.europa.eu/stats/policy_and_exchange_rates/euro_reference_exchange_rates/html/index.en.html"
                )!
            )
            return try ExternalFXRate(
                base: pair.base,
                quote: pair.quote,
                rate: cross,
                marketTime: parsed.publicationDate,
                provenance: provenance,
                usage: .referenceInformational,
                sourceObservations: [
                    try ExternalFXSourceObservation(currency: pair.base, unitsPerEUR: source),
                    try ExternalFXSourceObservation(currency: pair.quote, unitsPerEUR: destination)
                ]
            )
        }.sorted {
            "\($0.base.isoCode)/\($0.quote.isoCode)"
                < "\($1.base.isoCode)/\($1.quote.isoCode)"
        }
    }

    private static func parse(_ data: Data) throws -> ECBParsedReferenceRates {
        guard !data.isEmpty else { throw ProviderError.malformedResponse }
        let delegate = ECBReferenceXMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), !delegate.failure,
              let publicationDate = delegate.publicationDate else {
            throw ProviderError.malformedResponse
        }
        return ECBParsedReferenceRates(
            publicationDate: publicationDate,
            unitsPerEUR: delegate.unitsPerEUR
        )
    }

    private static func divide(_ numerator: Decimal, by denominator: Decimal) -> Decimal? {
        var numerator = numerator
        var denominator = denominator
        var result = Decimal()
        let calculation = NSDecimalDivide(&result, &numerator, &denominator, .bankers)
        guard calculation == .noError || calculation == .lossOfPrecision,
              !result.isNaN,
              result > .zero else { return nil }
        return result
    }

    private static func map(_ error: HTTPClientError) -> ProviderError {
        switch error {
        case .timeout: .timeout
        case .cancelled: .cancelled
        case .transportUnavailable: .transportUnavailable
        case .invalidResponse, .responseTooLarge: .malformedResponse
        }
    }
}

private struct ECBParsedReferenceRates {
    let publicationDate: Date
    let unitsPerEUR: [Currency: Decimal]
}

private final class ECBReferenceXMLDelegate: NSObject, XMLParserDelegate {
    private(set) var publicationDate: Date?
    private(set) var unitsPerEUR: [Currency: Decimal] = [:]
    private(set) var failure = false
    private var cubeCount = 0

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        guard !failure else { return }
        cubeCount += 1
        guard cubeCount <= 256 else { failure = true; parser.abortParsing(); return }
        guard elementName == "Cube" else { return }

        if let time = attributeDict["time"] {
            guard publicationDate == nil,
                  attributeDict.count == 1,
                  let date = Self.parseDate(time) else {
                failure = true
                parser.abortParsing()
                return
            }
            publicationDate = date
            return
        }
        let currencyText = attributeDict["currency"]
        let rateText = attributeDict["rate"]
        guard currencyText != nil || rateText != nil else { return }
        guard publicationDate != nil,
              attributeDict.count == 2,
              let currencyText,
              let rateText,
              rateText.utf8.count <= 64,
              let rate = Decimal(string: rateText, locale: Locale(identifier: "en_US_POSIX")),
              !rate.isNaN,
              rate > .zero else {
            failure = true
            parser.abortParsing()
            return
        }
        guard let currency = Currency(rawValue: currencyText) else { return }
        guard unitsPerEUR.updateValue(rate, forKey: currency) == nil else {
            failure = true
            parser.abortParsing()
            return
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) {
        failure = true
    }

    private static func parseDate(_ value: String) -> Date? {
        guard value.utf8.count == 10 else { return nil }
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              let financialDate = try? FinancialDate(year: year, month: month, day: day) else {
            return nil
        }
        return BusinessDateValidator.startOfDay(
            year: financialDate.year,
            month: financialDate.month,
            day: financialDate.day,
            calendar: BusinessDateValidator.utcGregorianCalendar()
        )
    }
}
