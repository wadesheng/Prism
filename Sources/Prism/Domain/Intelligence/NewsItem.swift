import CryptoKit
import Foundation

public enum NewsItemValidationError: Error, Equatable, Sendable {
    case invalidSourceID
    case invalidSourceItemID
    case invalidCanonicalURL
    case invalidOriginalURL
    case invalidTitle
    case invalidExcerpt
    case invalidPublishedAt
    case invalidUpdatedAt
    case invalidRetrievedAt
    case publishedAfterRetrieval
    case updatedBeforePublication
    case updatedAfterRetrieval
    case invalidLanguage
    case invalidAuthors
    case invalidSourceName
    case invalidLicenseID
    case invalidTermsURL
    case fingerprintMismatch
    case identityMismatch
}

public struct NewsItem: Codable, Hashable, Sendable {
    public static let maximumTitleBytes = 512
    public static let maximumExcerptBytes = 4_096
    public static let maximumAuthors = 16

    public let id: String
    public let sourceID: String
    public let sourceItemID: String?
    public let canonicalURL: URL
    public let originalURL: URL
    public let title: String
    public let excerpt: String?
    public let publishedAt: Date
    public let updatedAt: Date?
    public let retrievedAt: Date
    public let language: String?
    public let authors: [String]
    public let sourceName: String
    public let licenseID: String
    public let permittedUse: ExternalDataUse
    public let termsURL: URL
    public let contentFingerprint: String

    public init(
        sourceID: String,
        sourceItemID: String?,
        canonicalURL: URL,
        originalURL: URL,
        title: String,
        excerpt: String?,
        publishedAt: Date,
        updatedAt: Date?,
        retrievedAt: Date,
        language: String?,
        authors: [String],
        sourceName: String,
        licenseID: String,
        permittedUse: ExternalDataUse,
        termsURL: URL
    ) throws {
        guard let sourceID = IntelligenceValidation.boundedText(sourceID, maximumBytes: 128) else {
            throw NewsItemValidationError.invalidSourceID
        }
        let normalizedSourceItemID: String?
        if let sourceItemID {
            guard let value = IntelligenceValidation.boundedText(sourceItemID, maximumBytes: 512) else {
                throw NewsItemValidationError.invalidSourceItemID
            }
            normalizedSourceItemID = value
        } else {
            normalizedSourceItemID = nil
        }
        guard IntelligenceValidation.isHTTPSURL(canonicalURL, maximumBytes: 2_048) else {
            throw NewsItemValidationError.invalidCanonicalURL
        }
        guard IntelligenceValidation.isHTTPSURL(originalURL, maximumBytes: 2_048) else {
            throw NewsItemValidationError.invalidOriginalURL
        }
        guard let title = IntelligenceValidation.boundedText(title, maximumBytes: Self.maximumTitleBytes) else {
            throw NewsItemValidationError.invalidTitle
        }
        let normalizedExcerpt: String?
        if let excerpt {
            guard let value = IntelligenceValidation.boundedText(
                excerpt, maximumBytes: Self.maximumExcerptBytes
            ) else { throw NewsItemValidationError.invalidExcerpt }
            normalizedExcerpt = value
        } else {
            normalizedExcerpt = nil
        }
        guard BusinessDateValidator.isSupportedUTCInstant(publishedAt) else {
            throw NewsItemValidationError.invalidPublishedAt
        }
        guard BusinessDateValidator.isSupportedUTCInstant(retrievedAt) else {
            throw NewsItemValidationError.invalidRetrievedAt
        }
        guard publishedAt <= retrievedAt else {
            throw NewsItemValidationError.publishedAfterRetrieval
        }
        if let updatedAt {
            guard BusinessDateValidator.isSupportedUTCInstant(updatedAt) else {
                throw NewsItemValidationError.invalidUpdatedAt
            }
            guard updatedAt >= publishedAt else { throw NewsItemValidationError.updatedBeforePublication }
            guard updatedAt <= retrievedAt else { throw NewsItemValidationError.updatedAfterRetrieval }
        }
        if let language, !IntelligenceValidation.isLanguageTag(language) {
            throw NewsItemValidationError.invalidLanguage
        }
        guard authors.count <= Self.maximumAuthors,
              authors.allSatisfy({ IntelligenceValidation.boundedText($0, maximumBytes: 128) != nil }) else {
            throw NewsItemValidationError.invalidAuthors
        }
        guard let sourceName = IntelligenceValidation.boundedText(sourceName, maximumBytes: 256) else {
            throw NewsItemValidationError.invalidSourceName
        }
        guard let licenseID = IntelligenceValidation.boundedText(licenseID, maximumBytes: 256) else {
            throw NewsItemValidationError.invalidLicenseID
        }
        guard IntelligenceValidation.isHTTPSURL(termsURL, maximumBytes: 2_048) else {
            throw NewsItemValidationError.invalidTermsURL
        }

        self.sourceID = sourceID
        self.sourceItemID = normalizedSourceItemID
        self.canonicalURL = canonicalURL
        self.originalURL = originalURL
        self.title = title
        self.excerpt = normalizedExcerpt
        self.publishedAt = publishedAt
        self.updatedAt = updatedAt
        self.retrievedAt = retrievedAt
        self.language = language
        self.authors = authors.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        self.sourceName = sourceName
        self.licenseID = licenseID
        self.permittedUse = permittedUse
        self.termsURL = termsURL
        contentFingerprint = Self.digest([
            title, normalizedExcerpt ?? "", Self.stableDate(updatedAt ?? publishedAt)
        ])
        if let normalizedSourceItemID {
            id = Self.digest([sourceID, normalizedSourceItemID])
        } else {
            id = Self.digest([
                sourceID, canonicalURL.absoluteString, Self.stableDate(publishedAt), title
            ])
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, sourceID, sourceItemID, canonicalURL, originalURL, title, excerpt
        case publishedAt, updatedAt, retrievedAt, language, authors, sourceName
        case licenseID, permittedUse, termsURL, contentFingerprint
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let encodedID = try values.decode(String.self, forKey: .id)
        let encodedFingerprint = try values.decode(String.self, forKey: .contentFingerprint)
        try self.init(
            sourceID: values.decode(String.self, forKey: .sourceID),
            sourceItemID: values.decodeIfPresent(String.self, forKey: .sourceItemID),
            canonicalURL: values.decode(URL.self, forKey: .canonicalURL),
            originalURL: values.decode(URL.self, forKey: .originalURL),
            title: values.decode(String.self, forKey: .title),
            excerpt: values.decodeIfPresent(String.self, forKey: .excerpt),
            publishedAt: values.decode(Date.self, forKey: .publishedAt),
            updatedAt: values.decodeIfPresent(Date.self, forKey: .updatedAt),
            retrievedAt: values.decode(Date.self, forKey: .retrievedAt),
            language: values.decodeIfPresent(String.self, forKey: .language),
            authors: values.decode([String].self, forKey: .authors),
            sourceName: values.decode(String.self, forKey: .sourceName),
            licenseID: values.decode(String.self, forKey: .licenseID),
            permittedUse: values.decode(ExternalDataUse.self, forKey: .permittedUse),
            termsURL: values.decode(URL.self, forKey: .termsURL)
        )
        guard encodedFingerprint == contentFingerprint else {
            throw NewsItemValidationError.fingerprintMismatch
        }
        guard encodedID == id else { throw NewsItemValidationError.identityMismatch }
    }

    private static func digest(_ fields: [String]) -> String {
        var bytes = Data()
        for field in fields {
            let value = Data(field.utf8)
            var length = UInt64(value.count).bigEndian
            withUnsafeBytes(of: &length) { bytes.append(contentsOf: $0) }
            bytes.append(value)
        }
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    private static func stableDate(_ date: Date) -> String {
        String(Int64((date.timeIntervalSince1970 * 1_000).rounded()))
    }
}
