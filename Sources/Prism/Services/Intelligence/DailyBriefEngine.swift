import CryptoKit
import Foundation

public enum DailyBriefEngineError: Error, Equatable, Sendable {
    case invalidGenerationTime
    case generationBeforeSnapshot
    case tooManyRelationshipsForItem
}

public struct DailyBriefEngine: Sendable {
    public static let ruleVersion = 1
    public static let maximumItems = 20
    public static let maximumItemsPerSource = 10
    public static let maximumItemsPerDirectHolding = 5

    public init() {}

    public func makeBrief(
        date: FinancialDate,
        timeZoneID: String,
        snapshot: NewsSnapshot,
        generatedAt: Date
    ) throws -> DailyBrief {
        guard BusinessDateValidator.isSupportedUTCInstant(generatedAt) else {
            throw DailyBriefEngineError.invalidGenerationTime
        }
        guard generatedAt >= snapshot.generatedAt else {
            throw DailyBriefEngineError.generationBeforeSnapshot
        }
        let itemsByID = Dictionary(uniqueKeysWithValues: snapshot.items.map { ($0.id, $0) })
        let grouped = Dictionary(grouping: snapshot.relationships, by: \.newsItemID)
        var candidates: [Candidate] = []
        for itemID in grouped.keys.sorted() {
            guard let item = itemsByID[itemID], let relationships = grouped[itemID],
                  !relationships.isEmpty else { continue }
            guard relationships.count <= 50 else {
                throw DailyBriefEngineError.tooManyRelationshipsForItem
            }
            candidates.append(Candidate(item: item, relationships: relationships))
        }
        candidates.sort(by: Candidate.precedes)

        var selected: [Candidate] = []
        var sourceCounts: [String: Int] = [:]
        var directHoldingCounts: [String: Int] = [:]
        for candidate in candidates {
            guard selected.count < Self.maximumItems else { break }
            guard sourceCounts[candidate.item.sourceID, default: 0] < Self.maximumItemsPerSource else {
                continue
            }
            let directEntities = Set(candidate.relationships.compactMap {
                $0.kind == .directHolding ? $0.entityID : nil
            })
            guard directEntities.allSatisfy({
                directHoldingCounts[$0, default: 0] < Self.maximumItemsPerDirectHolding
            }) else { continue }
            selected.append(candidate)
            sourceCounts[candidate.item.sourceID, default: 0] += 1
            for entity in directEntities { directHoldingCounts[entity, default: 0] += 1 }
        }

        let facts = try selected.map { candidate in
            try DailyBriefFact(
                newsItemID: candidate.item.id,
                relationshipIDs: candidate.relationships.map(\.id),
                title: candidate.item.title,
                excerpt: candidate.item.excerpt,
                sourceID: candidate.item.sourceID,
                sourceName: candidate.item.sourceName,
                originalURL: candidate.item.originalURL,
                publishedAt: candidate.item.publishedAt
            )
        }
        let successful = snapshot.sourceResults.filter {
            $0.status == .success || $0.status == .notModified
        }.count
        let failedIDs = snapshot.sourceResults.filter { $0.status == .failed }.map(\.sourceID)
        var gaps: [String] = []
        if !failedIDs.isEmpty { gaps.append("部分来源本次刷新失败") }
        if selected.count < min(candidates.count, Self.maximumItems) {
            gaps.append("部分相关事件因来源或持仓多样性限制未进入简报")
        }
        let selectedIDs = selected.map { $0.item.id }
        let relationshipIDs = selected.flatMap { $0.relationships.map(\.id) }
        return try DailyBrief(
            date: date,
            timeZoneID: timeZoneID,
            revision: 0,
            ledgerRevision: snapshot.ledgerRevision,
            newsSnapshotRevision: snapshot.revision,
            inputDigest: Self.inputDigest(snapshot: snapshot, selectedIDs: selectedIDs),
            selectedItemIDs: selectedIDs,
            relationshipIDs: relationshipIDs,
            facts: facts,
            sourceCoverage: BriefSourceCoverage(
                successfulSourceCount: successful,
                totalSourceCount: snapshot.sourceResults.count,
                failedSourceIDs: failedIDs,
                dataGaps: gaps
            ),
            narrative: nil,
            generatedAt: generatedAt,
            briefRuleVersion: Self.ruleVersion,
            aiPromptVersion: nil
        )
    }

    private static func inputDigest(snapshot: NewsSnapshot, selectedIDs: [String]) -> String {
        let fields = [
            String(snapshot.revision), String(snapshot.ledgerRevision), snapshot.exposureDigest
        ] + selectedIDs
        var data = Data()
        for field in fields {
            let bytes = Data(field.utf8)
            var length = UInt64(bytes.count).bigEndian
            withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
            data.append(bytes)
        }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private struct Candidate {
        let item: NewsItem
        let relationships: [NewsRelationship]

        var strongest: NewsRelationshipStrength {
            relationships.map(\.strength).max() ?? .contextual
        }

        var hasDirectHolding: Bool {
            relationships.contains { $0.kind == .directHolding }
        }

        static func precedes(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
            if lhs.strongest != rhs.strongest { return lhs.strongest > rhs.strongest }
            if lhs.hasDirectHolding != rhs.hasDirectHolding { return lhs.hasDirectHolding }
            if lhs.item.publishedAt != rhs.item.publishedAt {
                return lhs.item.publishedAt > rhs.item.publishedAt
            }
            if lhs.item.sourceID != rhs.item.sourceID { return lhs.item.sourceID < rhs.item.sourceID }
            return lhs.item.id < rhs.item.id
        }
    }
}
