import Foundation

public enum NewsProviderError: Error, Equatable, Sendable {
    case timeout
    case rateLimited(retryAfter: Date?)
    case unauthorized
    case licenseNotPermitted
    case malformedResponse
    case unsupportedFormat
    case responseTooLarge
    case redirectNotPermitted
    case cancelled
    case transportUnavailable
    case serviceUnavailable
}

public struct NewsConditionalState: Codable, Hashable, Sendable {
    public let eTag: String?
    public let lastModified: String?

    public init(eTag: String?, lastModified: String?) throws {
        let normalizedETag = eTag.flatMap {
            IntelligenceValidation.boundedText($0, maximumBytes: 1_024)
        }
        let normalizedLastModified = lastModified.flatMap {
            IntelligenceValidation.boundedText($0, maximumBytes: 256)
        }
        guard (eTag == nil || normalizedETag != nil),
              (lastModified == nil || normalizedLastModified != nil),
              normalizedETag != nil || normalizedLastModified != nil else {
            throw NewsProviderError.malformedResponse
        }
        self.eTag = normalizedETag
        self.lastModified = normalizedLastModified
    }

    private enum CodingKeys: String, CodingKey { case eTag, lastModified }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            eTag: values.decodeIfPresent(String.self, forKey: .eTag),
            lastModified: values.decodeIfPresent(String.self, forKey: .lastModified)
        )
    }
}

public struct NewsProviderRequest: Sendable {
    public let source: NewsSourceDescriptor
    public let conditionalState: NewsConditionalState?
    public let cutoff: Date
    public let maximumEntries: Int
    public let requestedAt: Date

    public init(
        source: NewsSourceDescriptor,
        conditionalState: NewsConditionalState?,
        cutoff: Date,
        maximumEntries: Int,
        requestedAt: Date
    ) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(cutoff),
              BusinessDateValidator.isSupportedUTCInstant(requestedAt),
              cutoff <= requestedAt,
              (1...source.maximumEntriesPerResponse).contains(maximumEntries) else {
            throw NewsProviderError.malformedResponse
        }
        self.source = source
        self.conditionalState = conditionalState
        self.cutoff = cutoff
        self.maximumEntries = maximumEntries
        self.requestedAt = requestedAt
    }
}

public enum NewsProviderResponseStatus: String, Codable, Hashable, Sendable {
    case modified
    case notModified
}

public struct NewsProviderResponse: Sendable {
    public let status: NewsProviderResponseStatus
    public let entries: [NewsProviderEntry]
    public let conditionalState: NewsConditionalState?
    public let retrievedAt: Date
}

public protocol NewsProvider: Sendable {
    func fetch(_ request: NewsProviderRequest) async throws -> NewsProviderResponse
}
