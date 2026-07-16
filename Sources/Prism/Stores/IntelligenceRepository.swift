import Foundation

public enum IntelligenceStateError: Error, Equatable, Sendable {
    case invalidRevision
    case invalidUpdatedAt
    case tooManySources
    case duplicateSource
    case tooManyBriefs
    case duplicateBriefRevision
    case evidenceAfterUpdate
    case unknownSnapshotSource
    case invalidConditionalState
    case unknownReadEvent
    case duplicateReadEvent
    case tooManyReadEvents
}

public struct IntelligenceState: Codable, Equatable, Sendable {
    public static let maximumSources = 128
    public static let maximumBriefRevisions = 730

    public let revision: Int
    public let updatedAt: Date
    public let sources: [NewsSourceDescriptor]
    public let snapshot: NewsSnapshot?
    public let briefs: [DailyBrief]
    public let conditionalStates: [String: NewsConditionalState]
    public let readEventIDs: Set<String>

    public init(
        revision: Int,
        updatedAt: Date,
        sources: [NewsSourceDescriptor],
        snapshot: NewsSnapshot?,
        briefs: [DailyBrief],
        conditionalStates: [String: NewsConditionalState],
        readEventIDs: Set<String> = []
    ) throws {
        guard revision >= 0 else { throw IntelligenceStateError.invalidRevision }
        guard BusinessDateValidator.isSupportedUTCInstant(updatedAt) else {
            throw IntelligenceStateError.invalidUpdatedAt
        }
        guard sources.count <= Self.maximumSources else { throw IntelligenceStateError.tooManySources }
        let sourceIDs = Set(sources.map(\.sourceID))
        guard sourceIDs.count == sources.count else { throw IntelligenceStateError.duplicateSource }
        guard briefs.count <= Self.maximumBriefRevisions else { throw IntelligenceStateError.tooManyBriefs }
        let briefKeys = briefs.map {
            "\(Self.dateKey($0.date))|\($0.timeZoneID)|\($0.revision)"
        }
        guard Set(briefKeys).count == briefKeys.count else {
            throw IntelligenceStateError.duplicateBriefRevision
        }
        guard snapshot?.generatedAt ?? updatedAt <= updatedAt,
              briefs.allSatisfy({ $0.generatedAt <= updatedAt }) else {
            throw IntelligenceStateError.evidenceAfterUpdate
        }
        if let snapshot {
            guard snapshot.sourceResults.allSatisfy({ sourceIDs.contains($0.sourceID) }) else {
                throw IntelligenceStateError.unknownSnapshotSource
            }
        }
        guard conditionalStates.count <= Self.maximumSources,
              conditionalStates.keys.allSatisfy(sourceIDs.contains) else {
            throw IntelligenceStateError.invalidConditionalState
        }
        guard readEventIDs.count <= NewsSnapshot.maximumItems else {
            throw IntelligenceStateError.tooManyReadEvents
        }
        let snapshotItemIDs = Set(snapshot?.items.map(\.id) ?? [])
        guard readEventIDs.isSubset(of: snapshotItemIDs) else {
            throw IntelligenceStateError.unknownReadEvent
        }
        self.revision = revision
        self.updatedAt = updatedAt
        self.sources = canonicalizedIntelligenceStateValues(sources) {
            $0.sourceID < $1.sourceID
        }
        self.snapshot = snapshot
        self.briefs = canonicalizedIntelligenceStateValues(briefs) {
            if $0.date != $1.date { return Self.dateKey($0.date) < Self.dateKey($1.date) }
            if $0.timeZoneID != $1.timeZoneID { return $0.timeZoneID < $1.timeZoneID }
            return $0.revision < $1.revision
        }
        self.conditionalStates = conditionalStates
        self.readEventIDs = readEventIDs
    }

    private static func dateKey(_ date: FinancialDate) -> Int {
        date.year * 10_000 + date.month * 100 + date.day
    }

    private enum CodingKeys: String, CodingKey {
        case revision, updatedAt, sources, snapshot, briefs, conditionalStates
        case readEventIDs
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let decodedReadEventIDs = try values.decodeIfPresent(
            [String].self,
            forKey: .readEventIDs
        ) ?? []
        guard decodedReadEventIDs.count <= NewsSnapshot.maximumItems else {
            throw IntelligenceStateError.tooManyReadEvents
        }
        guard Set(decodedReadEventIDs).count == decodedReadEventIDs.count else {
            throw IntelligenceStateError.duplicateReadEvent
        }
        try self.init(
            revision: values.decode(Int.self, forKey: .revision),
            updatedAt: values.decode(Date.self, forKey: .updatedAt),
            sources: values.decode([NewsSourceDescriptor].self, forKey: .sources),
            snapshot: values.decodeIfPresent(NewsSnapshot.self, forKey: .snapshot),
            briefs: values.decode([DailyBrief].self, forKey: .briefs),
            conditionalStates: values.decode([String: NewsConditionalState].self, forKey: .conditionalStates),
            readEventIDs: Set(decodedReadEventIDs)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(revision, forKey: .revision)
        try values.encode(updatedAt, forKey: .updatedAt)
        try values.encode(sources, forKey: .sources)
        try values.encodeIfPresent(snapshot, forKey: .snapshot)
        try values.encode(briefs, forKey: .briefs)
        try values.encode(conditionalStates, forKey: .conditionalStates)
        try values.encode(readEventIDs.sorted(), forKey: .readEventIDs)
    }

    /// Returns true when only the top-level revision and read-event IDs may differ.
    func hasSameRefreshPayload(as other: IntelligenceState) -> Bool {
        updatedAt == other.updatedAt
            && sources == other.sources
            && snapshot == other.snapshot
            && briefs == other.briefs
            && conditionalStates == other.conditionalStates
    }
}

private func canonicalizedIntelligenceStateValues<Element>(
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

public enum IntelligenceRepositoryError: Error, Equatable, Sendable {
    case staleRevision(current: Int?, attempted: Int?)
    case invalidRevisionTransition(expected: Int?, proposed: Int)
    case clearUnsupported
}

public protocol IntelligenceRepository: Sendable {
    func load() async throws -> IntelligenceState?
    func save(_ state: IntelligenceState, expectedRevision: Int?) async throws
    func resetAfterCorruption() async throws
    func clear() async throws
}

public extension IntelligenceRepository {
    func clear() async throws { throw IntelligenceRepositoryError.clearUnsupported }
}

public enum IntelligenceRetentionPolicyError: Error, Equatable, Sendable {
    case invalidRetentionDays
    case invalidAsOf
    case invalidRevisionTransition
}

public struct IntelligenceRetentionPolicy: Sendable {
    public static let standard = IntelligenceRetentionPolicy(
        validatedMetadataRetentionDays: 180,
        briefRetentionDays: 365
    )
    public let metadataRetentionDays: Int
    public let briefRetentionDays: Int

    public init(metadataRetentionDays: Int = 180, briefRetentionDays: Int = 365) throws {
        guard (1...3_650).contains(metadataRetentionDays),
              (1...3_650).contains(briefRetentionDays) else {
            throw IntelligenceRetentionPolicyError.invalidRetentionDays
        }
        self.metadataRetentionDays = metadataRetentionDays
        self.briefRetentionDays = briefRetentionDays
    }

    private init(validatedMetadataRetentionDays: Int, briefRetentionDays: Int) {
        metadataRetentionDays = validatedMetadataRetentionDays
        self.briefRetentionDays = briefRetentionDays
    }

    public func prune(
        _ state: IntelligenceState,
        asOf: Date,
        proposedRevision: Int
    ) throws -> IntelligenceState {
        guard BusinessDateValidator.isSupportedUTCInstant(asOf), asOf >= state.updatedAt else {
            throw IntelligenceRetentionPolicyError.invalidAsOf
        }
        let (expectedRevision, overflow) = state.revision.addingReportingOverflow(1)
        guard !overflow, proposedRevision == expectedRevision else {
            throw IntelligenceRetentionPolicyError.invalidRevisionTransition
        }
        let metadataCutoff = asOf.addingTimeInterval(-TimeInterval(metadataRetentionDays) * 86_400)
        let briefCutoff = asOf.addingTimeInterval(-TimeInterval(briefRetentionDays) * 86_400)
        let retainedBriefs = state.briefs.filter { $0.generatedAt >= briefCutoff }
        let referencedItemIDs = Set(retainedBriefs.flatMap(\.selectedItemIDs))

        let retainedSnapshot: NewsSnapshot?
        if let snapshot = state.snapshot {
            let items = snapshot.items.filter {
                $0.publishedAt >= metadataCutoff || referencedItemIDs.contains($0.id)
            }
            let itemIDs = Set(items.map(\.id))
            let relationships = snapshot.relationships.filter { itemIDs.contains($0.newsItemID) }
            let decisions = snapshot.deduplicationDecisions.filter {
                itemIDs.contains($0.retainedItemID)
            }
            retainedSnapshot = try NewsSnapshot(
                revision: snapshot.revision,
                generatedAt: snapshot.generatedAt,
                sourceResults: snapshot.sourceResults,
                items: items,
                deduplicationDecisions: decisions,
                relationships: relationships,
                ledgerRevision: snapshot.ledgerRevision,
                exposureDigest: snapshot.exposureDigest
            )
        } else {
            retainedSnapshot = nil
        }
        return try IntelligenceState(
            revision: proposedRevision,
            updatedAt: asOf,
            sources: state.sources,
            snapshot: retainedSnapshot,
            briefs: retainedBriefs,
            conditionalStates: state.conditionalStates,
            readEventIDs: state.readEventIDs.intersection(
                Set(retainedSnapshot?.items.map(\.id) ?? [])
            )
        )
    }
}
