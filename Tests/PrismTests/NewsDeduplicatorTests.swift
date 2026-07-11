import Foundation
import Testing
@testable import Prism

@Suite("Deterministic intelligence deduplication")
struct NewsDeduplicatorTests {
    private let retrievedAt = Date(timeIntervalSince1970: 1_783_737_600)

    @Test("Source item identity updates merge before URL rules")
    func sourceItemUpdate() throws {
        let older = try item(
            sourceID: "official.sec", sourceItemID: "filing-1",
            url: "https://www.sec.gov/filing/1", title: "Initial filing",
            updatedAt: nil, retrievedOffset: -600
        )
        let correction = try item(
            sourceID: "official.sec", sourceItemID: "filing-1",
            url: "https://www.sec.gov/filing/1?utm_source=rss", title: "Corrected filing",
            updatedAt: retrievedAt.addingTimeInterval(-60), retrievedOffset: 0
        )
        let result = try NewsDeduplicator().deduplicate([older, correction])
        #expect(result.items.count == 1)
        #expect(result.items[0].title == "Corrected filing")
        #expect(result.items[0].publishedAt == older.publishedAt)
        #expect(result.decisions.count == 1)
        #expect(result.decisions[0].ruleID == "source-item-id")
        #expect(result.decisions[0].mergedItem.id == older.id)
    }

    @Test("Tracking parameters and fragments do not prevent cross-source URL merging")
    func canonicalURLMerge() throws {
        let first = try item(
            sourceID: "official.fed", sourceItemID: "a",
            url: "https://example.gov/policy?id=7&utm_medium=rss#top", title: "Policy decision"
        )
        let second = try item(
            sourceID: "official.archive", sourceItemID: "b",
            url: "https://example.gov/policy?id=7", title: "Policy decision"
        )
        let distinct = try item(
            sourceID: "official.archive", sourceItemID: "c",
            url: "https://example.gov/policy?id=8", title: "Policy decision"
        )
        let result = try NewsDeduplicator().deduplicate([first, second, distinct])
        #expect(result.items.count == 2)
        #expect(result.decisions.map(\.ruleID) == ["canonical-url"])
        #expect(result.items.contains { $0.canonicalURL.query == "id=8" })
    }

    @Test("Input order never changes items or audit decisions")
    func inputOrderIndependence() throws {
        let values = [
            try item(sourceID: "source.b", sourceItemID: "2", url: "https://example.gov/a?utm_source=x", title: "A"),
            try item(sourceID: "source.a", sourceItemID: "1", url: "https://example.gov/a", title: "A"),
            try item(sourceID: "source.a", sourceItemID: "3", url: "https://example.gov/b", title: "B")
        ]
        let expected = try NewsDeduplicator().deduplicate(values)
        for permutation in [values.reversed(), [values[1], values[2], values[0]]] {
            let actual = try NewsDeduplicator().deduplicate(Array(permutation))
            #expect(actual == expected)
        }
    }

    private func item(
        sourceID: String,
        sourceItemID: String,
        url: String,
        title: String,
        updatedAt: Date? = nil,
        retrievedOffset: TimeInterval = 0
    ) throws -> NewsItem {
        try NewsItem(
            sourceID: sourceID,
            sourceItemID: sourceItemID,
            canonicalURL: URL(string: url)!,
            originalURL: URL(string: url)!,
            title: title,
            excerpt: "Official evidence",
            publishedAt: retrievedAt.addingTimeInterval(-3_600),
            updatedAt: updatedAt,
            retrievedAt: retrievedAt.addingTimeInterval(retrievedOffset),
            language: "en-US",
            authors: ["Official"],
            sourceName: sourceID,
            licenseID: "official-public",
            permittedUse: .commercialDisplay,
            termsURL: URL(string: "https://example.gov/terms")!
        )
    }
}
