import Foundation

public enum ExternalDataUse: String, CaseIterable, Codable, Hashable, Sendable {
    case developmentOnly
    case personalOnly
    case commercialInternal
    case commercialDisplay
}

public enum ExternalDataProvenanceError: Error, Equatable, Sendable {
    case invalidProviderID
    case invalidSourceName
    case invalidSourceURL
    case invalidRetrievedAt
    case invalidMarketTime
    case marketTimeAfterRetrieval
    case invalidDelay
    case inconsistentDelay
    case invalidLicenseID
    case invalidTermsURL
}

public struct ExternalDataProvenance: Codable, Hashable, Sendable {
    public static let maximumTextLength = 256

    public let providerID: String
    public let sourceName: String
    public let sourceURL: URL
    public let retrievedAt: Date
    public let marketTime: Date
    public let isDelayed: Bool
    public let delaySeconds: Int?
    public let licenseID: String
    public let permittedUse: ExternalDataUse
    public let termsURL: URL

    public init(
        providerID: String,
        sourceName: String,
        sourceURL: URL,
        retrievedAt: Date,
        marketTime: Date,
        isDelayed: Bool,
        delaySeconds: Int?,
        licenseID: String,
        permittedUse: ExternalDataUse,
        termsURL: URL
    ) throws {
        guard let providerID = Self.boundedText(providerID) else {
            throw ExternalDataProvenanceError.invalidProviderID
        }
        guard let sourceName = Self.boundedText(sourceName) else {
            throw ExternalDataProvenanceError.invalidSourceName
        }
        guard Self.isPublicHTTPSURL(sourceURL) else {
            throw ExternalDataProvenanceError.invalidSourceURL
        }
        guard BusinessDateValidator.isSupportedUTCInstant(retrievedAt) else {
            throw ExternalDataProvenanceError.invalidRetrievedAt
        }
        guard BusinessDateValidator.isSupportedUTCInstant(marketTime) else {
            throw ExternalDataProvenanceError.invalidMarketTime
        }
        guard marketTime <= retrievedAt else {
            throw ExternalDataProvenanceError.marketTimeAfterRetrieval
        }
        if let delaySeconds, delaySeconds < 0 {
            throw ExternalDataProvenanceError.invalidDelay
        }
        if !isDelayed, let delaySeconds, delaySeconds != 0 {
            throw ExternalDataProvenanceError.inconsistentDelay
        }
        guard let licenseID = Self.boundedText(licenseID) else {
            throw ExternalDataProvenanceError.invalidLicenseID
        }
        guard Self.isPublicHTTPSURL(termsURL) else {
            throw ExternalDataProvenanceError.invalidTermsURL
        }

        self.providerID = providerID
        self.sourceName = sourceName
        self.sourceURL = sourceURL
        self.retrievedAt = retrievedAt
        self.marketTime = marketTime
        self.isDelayed = isDelayed
        self.delaySeconds = delaySeconds
        self.licenseID = licenseID
        self.permittedUse = permittedUse
        self.termsURL = termsURL
    }

    private enum CodingKeys: String, CodingKey {
        case providerID
        case sourceName
        case sourceURL
        case retrievedAt
        case marketTime
        case isDelayed
        case delaySeconds
        case licenseID
        case permittedUse
        case termsURL
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            providerID: container.decode(String.self, forKey: .providerID),
            sourceName: container.decode(String.self, forKey: .sourceName),
            sourceURL: container.decode(URL.self, forKey: .sourceURL),
            retrievedAt: container.decode(Date.self, forKey: .retrievedAt),
            marketTime: container.decode(Date.self, forKey: .marketTime),
            isDelayed: container.decode(Bool.self, forKey: .isDelayed),
            delaySeconds: container.decodeIfPresent(Int.self, forKey: .delaySeconds),
            licenseID: container.decode(String.self, forKey: .licenseID),
            permittedUse: container.decode(ExternalDataUse.self, forKey: .permittedUse),
            termsURL: container.decode(URL.self, forKey: .termsURL)
        )
    }

    private static func boundedText(_ value: String) -> String? {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...maximumTextLength).contains(normalized.utf8.count) else {
            return nil
        }
        return normalized
    }

    private static func isPublicHTTPSURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              let host = components.host,
              !host.isEmpty,
              components.user == nil,
              components.password == nil else {
            return false
        }
        return true
    }
}
