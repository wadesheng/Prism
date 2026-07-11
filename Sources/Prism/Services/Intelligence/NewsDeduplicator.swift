import Foundation

public enum NewsDeduplicationError: Error, Equatable, Sendable {
    case tooManyItems
    case invalidCanonicalURL
    case mergedItemInvalid
}

public struct NewsDeduplicationResult: Equatable, Sendable {
    public let items: [NewsItem]
    public let decisions: [DeduplicationDecision]
}

public struct NewsDeduplicator: Sendable {
    public init() {}

    public func deduplicate(_ items: [NewsItem]) throws -> NewsDeduplicationResult {
        guard items.count <= NewsSnapshot.maximumItems else {
            throw NewsDeduplicationError.tooManyItems
        }
        let sourcePass = try mergeGroups(
            items,
            ruleID: "source-item-id"
        ) { item in
            item.sourceItemID.map { "\(item.sourceID)\u{1f}\($0)" } ?? "unique:\(item.id)"
        }
        let urlPass = try mergeGroups(
            sourcePass.items,
            ruleID: "canonical-url"
        ) { item in
            try canonicalURL(item.canonicalURL).absoluteString
        }
        let titlePass = try mergeTitleWindow(urlPass.items)
        let decisions = sourcePass.decisions + urlPass.decisions + titlePass.decisions
        return NewsDeduplicationResult(
            items: titlePass.items.sorted { $0.id < $1.id },
            decisions: decisions.sorted {
                if $0.retainedItemID != $1.retainedItemID {
                    return $0.retainedItemID < $1.retainedItemID
                }
                if $0.ruleID != $1.ruleID { return $0.ruleID < $1.ruleID }
                if $0.mergedItem.id != $1.mergedItem.id {
                    return $0.mergedItem.id < $1.mergedItem.id
                }
                return $0.mergedItem.contentFingerprint < $1.mergedItem.contentFingerprint
            }
        )
    }

    private func mergeGroups(
        _ items: [NewsItem],
        ruleID: String,
        key: (NewsItem) throws -> String
    ) throws -> NewsDeduplicationResult {
        var groups: [String: [NewsItem]] = [:]
        for item in items { groups[try key(item), default: []].append(item) }
        var output: [NewsItem] = []
        var decisions: [DeduplicationDecision] = []
        for groupKey in groups.keys.sorted() {
            let group = groups[groupKey]!.sorted(by: stableOrder)
            if group.count == 1 {
                output.append(try withCanonicalURL(group[0]))
            } else {
                let merged = try mergedItem(group)
                output.append(merged)
                for item in group where item.contentFingerprint != merged.contentFingerprint
                    || item.sourceID != merged.sourceID
                    || item.originalURL != merged.originalURL {
                    decisions.append(try DeduplicationDecision(
                        retainedItemID: merged.id, mergedItem: item, ruleID: ruleID
                    ))
                }
            }
        }
        return NewsDeduplicationResult(items: output, decisions: decisions)
    }

    private func mergeTitleWindow(_ items: [NewsItem]) throws -> NewsDeduplicationResult {
        var groups: [String: [NewsItem]] = [:]
        for item in items {
            groups["\(item.sourceID)\u{1f}\(normalizedTitle(item.title))", default: []]
                .append(item)
        }
        var output: [NewsItem] = []
        var decisions: [DeduplicationDecision] = []
        for key in groups.keys.sorted() {
            let ordered = groups[key]!.sorted {
                if $0.publishedAt != $1.publishedAt { return $0.publishedAt < $1.publishedAt }
                return stableOrder($0, $1)
            }
            var cluster: [NewsItem] = []
            var clusterStart: Date?
            func flush() throws {
                guard !cluster.isEmpty else { return }
                if cluster.count == 1 { output.append(cluster[0]) }
                else {
                    let merged = try mergedItem(cluster)
                    output.append(merged)
                    for item in cluster where item.id != merged.id
                        || item.contentFingerprint != merged.contentFingerprint {
                        decisions.append(try DeduplicationDecision(
                            retainedItemID: merged.id,
                            mergedItem: item,
                            ruleID: "title-36-hour-window"
                        ))
                    }
                }
                cluster = []
                clusterStart = nil
            }
            for item in ordered {
                if let clusterStart,
                   item.publishedAt.timeIntervalSince(clusterStart) > 36 * 3_600 {
                    try flush()
                }
                if cluster.isEmpty { clusterStart = item.publishedAt }
                cluster.append(item)
            }
            try flush()
        }
        return NewsDeduplicationResult(items: output, decisions: decisions)
    }

    private func mergedItem(_ items: [NewsItem]) throws -> NewsItem {
        let current = items.max {
            let left = ($0.updatedAt ?? $0.publishedAt, $0.retrievedAt, $0.sourceID, $0.id)
            let right = ($1.updatedAt ?? $1.publishedAt, $1.retrievedAt, $1.sourceID, $1.id)
            return left < right
        }!
        do {
            return try NewsItem(
                sourceID: current.sourceID,
                sourceItemID: current.sourceItemID,
                canonicalURL: canonicalURL(current.canonicalURL),
                originalURL: current.originalURL,
                title: current.title,
                excerpt: current.excerpt,
                publishedAt: items.map(\.publishedAt).min()!,
                updatedAt: items.compactMap(\.updatedAt).max(),
                retrievedAt: items.map(\.retrievedAt).max()!,
                language: current.language,
                authors: current.authors,
                sourceName: current.sourceName,
                licenseID: current.licenseID,
                permittedUse: current.permittedUse,
                termsURL: current.termsURL
            )
        } catch { throw NewsDeduplicationError.mergedItemInvalid }
    }

    private func withCanonicalURL(_ item: NewsItem) throws -> NewsItem {
        let normalized = try canonicalURL(item.canonicalURL)
        guard normalized != item.canonicalURL else { return item }
        do {
            return try NewsItem(
                sourceID: item.sourceID, sourceItemID: item.sourceItemID,
                canonicalURL: normalized, originalURL: item.originalURL,
                title: item.title, excerpt: item.excerpt,
                publishedAt: item.publishedAt, updatedAt: item.updatedAt,
                retrievedAt: item.retrievedAt, language: item.language,
                authors: item.authors, sourceName: item.sourceName,
                licenseID: item.licenseID, permittedUse: item.permittedUse,
                termsURL: item.termsURL
            )
        } catch { throw NewsDeduplicationError.mergedItemInvalid }
    }

    private func canonicalURL(_ url: URL) throws -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw NewsDeduplicationError.invalidCanonicalURL
        }
        components.fragment = nil
        if components.port == 443 { components.port = nil }
        let trackingNames = Set(["gclid", "fbclid"])
        components.queryItems = components.queryItems?.filter {
            let name = $0.name.lowercased()
            return !name.hasPrefix("utm_") && !trackingNames.contains(name)
        }
        if components.queryItems?.isEmpty == true { components.queryItems = nil }
        if components.path.count > 1, components.path.hasSuffix("/") {
            components.path.removeLast()
        }
        guard let result = components.url else { throw NewsDeduplicationError.invalidCanonicalURL }
        return result
    }

    private func normalizedTitle(_ title: String) -> String {
        title.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private func stableOrder(_ lhs: NewsItem, _ rhs: NewsItem) -> Bool {
        let left = (lhs.sourceID, lhs.sourceItemID ?? "", lhs.canonicalURL.absoluteString, lhs.id, lhs.contentFingerprint)
        let right = (rhs.sourceID, rhs.sourceItemID ?? "", rhs.canonicalURL.absoluteString, rhs.id, rhs.contentFingerprint)
        return left < right
    }
}
