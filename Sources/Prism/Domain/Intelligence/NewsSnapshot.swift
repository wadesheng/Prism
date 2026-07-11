import Foundation

public enum NewsSourceRefreshStatus: String, CaseIterable, Codable, Hashable, Sendable {
    case success
    case notModified
    case failed
    case disabled
}

public enum NewsSourceRefreshResultError: Error, Equatable, Sendable {
    case invalidSourceID
    case invalidRetrievedAt
    case invalidItemCount
    case invalidErrorCode
    case inconsistentError
    case invalidRetryAfter
}

public struct NewsSourceRefreshResult: Codable, Hashable, Sendable {
    public let sourceID: String
    public let status: NewsSourceRefreshStatus
    public let retrievedAt: Date
    public let itemCount: Int
    public let errorCode: String?
    public let retryAfter: Date?

    public init(
        sourceID: String,
        status: NewsSourceRefreshStatus,
        retrievedAt: Date,
        itemCount: Int,
        errorCode: String?,
        retryAfter: Date?
    ) throws {
        guard let sourceID = IntelligenceValidation.boundedText(sourceID, maximumBytes: 128) else {
            throw NewsSourceRefreshResultError.invalidSourceID
        }
        guard BusinessDateValidator.isSupportedUTCInstant(retrievedAt) else {
            throw NewsSourceRefreshResultError.invalidRetrievedAt
        }
        guard (0...NewsSourceDescriptor.maximumEntriesPerResponse).contains(itemCount) else {
            throw NewsSourceRefreshResultError.invalidItemCount
        }
        let normalizedError: String?
        if let errorCode {
            guard let value = IntelligenceValidation.boundedText(errorCode, maximumBytes: 128) else {
                throw NewsSourceRefreshResultError.invalidErrorCode
            }
            normalizedError = value
        } else { normalizedError = nil }
        guard (status == .failed) == (normalizedError != nil) else {
            throw NewsSourceRefreshResultError.inconsistentError
        }
        if let retryAfter {
            guard BusinessDateValidator.isSupportedUTCInstant(retryAfter), retryAfter >= retrievedAt else {
                throw NewsSourceRefreshResultError.invalidRetryAfter
            }
        }
        self.sourceID = sourceID
        self.status = status
        self.retrievedAt = retrievedAt
        self.itemCount = itemCount
        self.errorCode = normalizedError
        self.retryAfter = retryAfter
    }

    private enum CodingKeys: String, CodingKey {
        case sourceID, status, retrievedAt, itemCount, errorCode, retryAfter
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            sourceID: values.decode(String.self, forKey: .sourceID),
            status: values.decode(NewsSourceRefreshStatus.self, forKey: .status),
            retrievedAt: values.decode(Date.self, forKey: .retrievedAt),
            itemCount: values.decode(Int.self, forKey: .itemCount),
            errorCode: values.decodeIfPresent(String.self, forKey: .errorCode),
            retryAfter: values.decodeIfPresent(Date.self, forKey: .retryAfter)
        )
    }
}

public struct DeduplicationDecision: Codable, Hashable, Sendable {
    public let retainedItemID: String
    public let mergedItem: NewsItem
    public let ruleID: String

    public var mergedItemID: String { mergedItem.id }

    public init(retainedItemID: String, mergedItem: NewsItem, ruleID: String) throws {
        guard IntelligenceValidation.isSHA256(retainedItemID),
              let ruleID = IntelligenceValidation.boundedText(ruleID, maximumBytes: 128) else {
            throw NewsSnapshotValidationError.invalidDeduplicationDecision
        }
        self.retainedItemID = retainedItemID
        self.mergedItem = mergedItem
        self.ruleID = ruleID
    }

    private enum CodingKeys: String, CodingKey { case retainedItemID, mergedItem, ruleID }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            retainedItemID: values.decode(String.self, forKey: .retainedItemID),
            mergedItem: values.decode(NewsItem.self, forKey: .mergedItem),
            ruleID: values.decode(String.self, forKey: .ruleID)
        )
    }
}

public struct NewsCoverage: Codable, Hashable, Sendable {
    public let successfulSourceCount: Int
    public let totalSourceCount: Int
    public let relatedItemCount: Int
    public let earliestPublishedAt: Date?
    public let latestPublishedAt: Date?
}

public enum NewsSnapshotValidationError: Error, Equatable, Sendable {
    case invalidRevision
    case invalidGeneratedAt
    case invalidLedgerRevision
    case invalidExposureDigest
    case tooManySourceResults
    case tooManyItems
    case tooManyRelationships
    case duplicateSourceResult
    case duplicateItem
    case duplicateRelationship
    case unknownRelationshipItem
    case invalidDeduplicationDecision
    case coverageMismatch
}

public struct NewsSnapshot: Codable, Hashable, Sendable {
    public static let maximumSources = 128
    public static let maximumItems = 10_000
    public static let maximumRelationships = 50_000

    public let revision: Int
    public let generatedAt: Date
    public let sourceResults: [NewsSourceRefreshResult]
    public let items: [NewsItem]
    public let deduplicationDecisions: [DeduplicationDecision]
    public let relationships: [NewsRelationship]
    public let ledgerRevision: Int
    public let exposureDigest: String
    public let coverage: NewsCoverage
    public let failedSourceCount: Int

    public init(
        revision: Int,
        generatedAt: Date,
        sourceResults: [NewsSourceRefreshResult],
        items: [NewsItem],
        deduplicationDecisions: [DeduplicationDecision],
        relationships: [NewsRelationship],
        ledgerRevision: Int,
        exposureDigest: String
    ) throws {
        guard revision >= 0 else { throw NewsSnapshotValidationError.invalidRevision }
        guard BusinessDateValidator.isSupportedUTCInstant(generatedAt) else {
            throw NewsSnapshotValidationError.invalidGeneratedAt
        }
        guard ledgerRevision >= 0 else { throw NewsSnapshotValidationError.invalidLedgerRevision }
        guard IntelligenceValidation.isSHA256(exposureDigest) else {
            throw NewsSnapshotValidationError.invalidExposureDigest
        }
        guard sourceResults.count <= Self.maximumSources else {
            throw NewsSnapshotValidationError.tooManySourceResults
        }
        guard items.count <= Self.maximumItems else { throw NewsSnapshotValidationError.tooManyItems }
        guard relationships.count <= Self.maximumRelationships else {
            throw NewsSnapshotValidationError.tooManyRelationships
        }
        guard Set(sourceResults.map(\.sourceID)).count == sourceResults.count else {
            throw NewsSnapshotValidationError.duplicateSourceResult
        }
        guard Set(items.map(\.id)).count == items.count else {
            throw NewsSnapshotValidationError.duplicateItem
        }
        guard Set(relationships.map(\.id)).count == relationships.count else {
            throw NewsSnapshotValidationError.duplicateRelationship
        }
        let itemIDs = Set(items.map(\.id))
        guard relationships.allSatisfy({ itemIDs.contains($0.newsItemID) }) else {
            throw NewsSnapshotValidationError.unknownRelationshipItem
        }

        self.revision = revision
        self.generatedAt = generatedAt
        self.sourceResults = intelligenceCanonicalized(sourceResults) {
            $0.sourceID < $1.sourceID
        }
        self.items = intelligenceCanonicalized(items) { $0.id < $1.id }
        self.deduplicationDecisions = intelligenceCanonicalized(deduplicationDecisions) {
            ($0.retainedItemID, $0.mergedItemID) < ($1.retainedItemID, $1.mergedItemID)
        }
        self.relationships = intelligenceCanonicalized(relationships) { $0.id < $1.id }
        self.ledgerRevision = ledgerRevision
        self.exposureDigest = exposureDigest
        let relatedIDs = Set(relationships.map(\.newsItemID))
        let dates = items.map(\.publishedAt)
        coverage = NewsCoverage(
            successfulSourceCount: sourceResults.filter { $0.status == .success || $0.status == .notModified }.count,
            totalSourceCount: sourceResults.count,
            relatedItemCount: relatedIDs.count,
            earliestPublishedAt: dates.min(),
            latestPublishedAt: dates.max()
        )
        failedSourceCount = sourceResults.filter { $0.status == .failed }.count
    }

    private enum CodingKeys: String, CodingKey {
        case revision, generatedAt, sourceResults, items, deduplicationDecisions
        case relationships, ledgerRevision, exposureDigest, coverage, failedSourceCount
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let encodedCoverage = try values.decode(NewsCoverage.self, forKey: .coverage)
        let encodedFailedCount = try values.decode(Int.self, forKey: .failedSourceCount)
        try self.init(
            revision: values.decode(Int.self, forKey: .revision),
            generatedAt: values.decode(Date.self, forKey: .generatedAt),
            sourceResults: values.decode([NewsSourceRefreshResult].self, forKey: .sourceResults),
            items: values.decode([NewsItem].self, forKey: .items),
            deduplicationDecisions: values.decode([DeduplicationDecision].self, forKey: .deduplicationDecisions),
            relationships: values.decode([NewsRelationship].self, forKey: .relationships),
            ledgerRevision: values.decode(Int.self, forKey: .ledgerRevision),
            exposureDigest: values.decode(String.self, forKey: .exposureDigest)
        )
        guard encodedCoverage == coverage, encodedFailedCount == failedSourceCount else {
            throw NewsSnapshotValidationError.coverageMismatch
        }
    }
}

private func intelligenceCanonicalized<Element>(
    _ values: [Element],
    by areInIncreasingOrder: (Element, Element) -> Bool
) -> [Element] {
    guard values.count > 1 else { return values }
    for index in 1..<values.count
    where areInIncreasingOrder(values[index], values[index - 1]) {
        return values.sorted(by: areInIncreasingOrder)
    }
    return values
}
