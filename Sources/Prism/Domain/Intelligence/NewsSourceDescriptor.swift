import Foundation

public enum NewsSourceKind: String, CaseIterable, Codable, Hashable, Sendable {
    case officialBuiltIn
    case userSupplied
    case licensedProvider
}

public enum NewsSourceValidationError: Error, Equatable, Sendable {
    case invalidSourceID
    case invalidDisplayName
    case invalidFeedURL
    case invalidHomepageURL
    case invalidTermsURL
    case invalidLanguages
    case invalidLicenseID
    case invalidAttribution
    case invalidRefreshInterval
    case invalidEntryLimit
}

public struct CloudNewsPermissions: Codable, Hashable, Sendable {
    public let allowsCloudProcessing: Bool
    public let allowsLongTermEvidenceRetention: Bool
    public let allowsExportAttribution: Bool

    public var isEligible: Bool {
        allowsCloudProcessing
            && allowsLongTermEvidenceRetention
            && allowsExportAttribution
    }

    public func isEligible(for providerID: String) -> Bool {
        isEligible && providerID == CloudAdvisorProviderID.openAIResponses.rawValue
    }

    public init(
        allowsCloudProcessing: Bool,
        allowsLongTermEvidenceRetention: Bool,
        allowsExportAttribution: Bool
    ) {
        self.allowsCloudProcessing = allowsCloudProcessing
        self.allowsLongTermEvidenceRetention = allowsLongTermEvidenceRetention
        self.allowsExportAttribution = allowsExportAttribution
    }

    public static let denied = CloudNewsPermissions(
        allowsCloudProcessing: false,
        allowsLongTermEvidenceRetention: false,
        allowsExportAttribution: false
    )

    public static let eligible = CloudNewsPermissions(
        allowsCloudProcessing: true,
        allowsLongTermEvidenceRetention: true,
        allowsExportAttribution: true
    )
}

public struct NewsSourceDescriptor: Codable, Hashable, Sendable {
    public static let maximumSourceIDBytes = 128
    public static let maximumDisplayNameBytes = 256
    public static let maximumURLBytes = 2_048
    public static let maximumLanguages = 8
    public static let minimumRefreshSeconds = 900
    public static let maximumRefreshSeconds = 86_400
    public static let maximumEntriesPerResponse = 500

    public let sourceID: String
    public let displayName: String
    public let feedURL: URL
    public let homepageURL: URL
    public let termsURL: URL
    public let sourceKind: NewsSourceKind
    public let languages: [String]
    public let licenseID: String
    public let permittedUse: ExternalDataUse
    public let attributionText: String
    public let minimumRefreshSeconds: Int
    public let maximumEntriesPerResponse: Int
    public let isEnabled: Bool
    public let cloudPermissions: CloudNewsPermissions

    public init(
        sourceID: String,
        displayName: String,
        feedURL: URL,
        homepageURL: URL,
        termsURL: URL,
        sourceKind: NewsSourceKind,
        languages: [String],
        licenseID: String,
        permittedUse: ExternalDataUse,
        attributionText: String,
        minimumRefreshSeconds: Int,
        maximumEntriesPerResponse: Int,
        isEnabled: Bool,
        cloudPermissions: CloudNewsPermissions = .denied
    ) throws {
        guard let sourceID = IntelligenceValidation.boundedText(
            sourceID, maximumBytes: Self.maximumSourceIDBytes
        ) else { throw NewsSourceValidationError.invalidSourceID }
        guard let displayName = IntelligenceValidation.boundedText(
            displayName, maximumBytes: Self.maximumDisplayNameBytes
        ) else { throw NewsSourceValidationError.invalidDisplayName }
        guard IntelligenceValidation.isHTTPSURL(feedURL, maximumBytes: Self.maximumURLBytes) else {
            throw NewsSourceValidationError.invalidFeedURL
        }
        guard IntelligenceValidation.isHTTPSURL(homepageURL, maximumBytes: Self.maximumURLBytes) else {
            throw NewsSourceValidationError.invalidHomepageURL
        }
        guard IntelligenceValidation.isHTTPSURL(termsURL, maximumBytes: Self.maximumURLBytes) else {
            throw NewsSourceValidationError.invalidTermsURL
        }
        guard !languages.isEmpty,
              languages.count <= Self.maximumLanguages,
              Set(languages).count == languages.count,
              languages.allSatisfy(IntelligenceValidation.isLanguageTag) else {
            throw NewsSourceValidationError.invalidLanguages
        }
        guard let licenseID = IntelligenceValidation.boundedText(licenseID, maximumBytes: 256) else {
            throw NewsSourceValidationError.invalidLicenseID
        }
        guard let attributionText = IntelligenceValidation.boundedText(
            attributionText, maximumBytes: 512
        ) else { throw NewsSourceValidationError.invalidAttribution }
        guard (Self.minimumRefreshSeconds...Self.maximumRefreshSeconds)
            .contains(minimumRefreshSeconds) else {
            throw NewsSourceValidationError.invalidRefreshInterval
        }
        guard (1...Self.maximumEntriesPerResponse).contains(maximumEntriesPerResponse) else {
            throw NewsSourceValidationError.invalidEntryLimit
        }

        self.sourceID = sourceID
        self.displayName = displayName
        self.feedURL = feedURL
        self.homepageURL = homepageURL
        self.termsURL = termsURL
        self.sourceKind = sourceKind
        self.languages = languages.sorted()
        self.licenseID = licenseID
        self.permittedUse = permittedUse
        self.attributionText = attributionText
        self.minimumRefreshSeconds = minimumRefreshSeconds
        self.maximumEntriesPerResponse = maximumEntriesPerResponse
        self.isEnabled = isEnabled
        self.cloudPermissions = cloudPermissions
    }

    private enum CodingKeys: String, CodingKey {
        case sourceID, displayName, feedURL, homepageURL, termsURL, sourceKind
        case languages, licenseID, permittedUse, attributionText
        case minimumRefreshSeconds, maximumEntriesPerResponse, isEnabled, cloudPermissions
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            sourceID: values.decode(String.self, forKey: .sourceID),
            displayName: values.decode(String.self, forKey: .displayName),
            feedURL: values.decode(URL.self, forKey: .feedURL),
            homepageURL: values.decode(URL.self, forKey: .homepageURL),
            termsURL: values.decode(URL.self, forKey: .termsURL),
            sourceKind: values.decode(NewsSourceKind.self, forKey: .sourceKind),
            languages: values.decode([String].self, forKey: .languages),
            licenseID: values.decode(String.self, forKey: .licenseID),
            permittedUse: values.decode(ExternalDataUse.self, forKey: .permittedUse),
            attributionText: values.decode(String.self, forKey: .attributionText),
            minimumRefreshSeconds: values.decode(Int.self, forKey: .minimumRefreshSeconds),
            maximumEntriesPerResponse: values.decode(Int.self, forKey: .maximumEntriesPerResponse),
            isEnabled: values.decode(Bool.self, forKey: .isEnabled),
            cloudPermissions: values.decodeIfPresent(
                CloudNewsPermissions.self,
                forKey: .cloudPermissions
            ) ?? .denied
        )
    }

    public func hasSameReviewedIdentity(as other: NewsSourceDescriptor) -> Bool {
        sourceID == other.sourceID
            && displayName == other.displayName
            && feedURL == other.feedURL
            && homepageURL == other.homepageURL
            && termsURL == other.termsURL
            && sourceKind == other.sourceKind
            && languages == other.languages
            && licenseID == other.licenseID
            && permittedUse == other.permittedUse
            && attributionText == other.attributionText
            && minimumRefreshSeconds == other.minimumRefreshSeconds
            && maximumEntriesPerResponse == other.maximumEntriesPerResponse
            && cloudPermissions == other.cloudPermissions
    }
}

enum IntelligenceValidation {
    static func boundedText(_ value: String, maximumBytes: Int) -> String? {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, normalized.utf8.count <= maximumBytes else { return nil }
        return normalized
    }

    static func isHTTPSURL(_ url: URL, maximumBytes: Int) -> Bool {
        guard url.absoluteString.utf8.count <= maximumBytes,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else { return false }
        return true
    }

    static func isLanguageTag(_ value: String) -> Bool {
        guard (2...35).contains(value.utf8.count),
              value.first != "-", value.last != "-" else { return false }
        return value.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || $0 == "-"
        }
    }
}
