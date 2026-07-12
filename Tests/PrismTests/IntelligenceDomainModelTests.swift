import Foundation
import Testing
@testable import Prism

@Suite("Holdings intelligence domain models")
struct IntelligenceDomainModelTests {
    private let retrievedAt = Date(timeIntervalSince1970: 1_783_737_600)

    @Test("News sources require bounded public HTTPS metadata")
    func sourceValidation() throws {
        let source = try makeSource()
        #expect(source.sourceID == "official.sec")
        #expect(source.permittedUse == .commercialDisplay)

        #expect(throws: NewsSourceValidationError.invalidFeedURL) {
            try makeSource(feedURL: URL(string: "http://example.com/feed")!)
        }
        #expect(throws: NewsSourceValidationError.invalidSourceID) {
            try makeSource(sourceID: String(repeating: "a", count: 129))
        }
        #expect(throws: NewsSourceValidationError.invalidLanguages) {
            try makeSource(languages: Array(repeating: "en", count: 9))
        }
        #expect(throws: NewsSourceValidationError.invalidRefreshInterval) {
            try makeSource(minimumRefreshSeconds: 899)
        }
        #expect(throws: NewsSourceValidationError.invalidEntryLimit) {
            try makeSource(maximumEntriesPerResponse: 501)
        }
    }

    @Test("News source Codable decoding revalidates immutable fields")
    func sourceCodableRevalidation() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let source = try makeSource()
        #expect(try decoder.decode(NewsSourceDescriptor.self, from: encoder.encode(source)) == source)

        var object = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(source)) as? [String: Any]
        )
        object["feedURL"] = "http://example.com/feed"
        let tampered = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: NewsSourceValidationError.invalidFeedURL) {
            try decoder.decode(NewsSourceDescriptor.self, from: tampered)
        }
    }

    @Test("News items derive stable identity and pure provenance")
    func newsItemIdentity() throws {
        let first = try makeItem()
        let second = try makeItem()
        #expect(first.id == second.id)
        #expect(first.contentFingerprint == second.contentFingerprint)
        #expect(first.id.utf8.count == 64)
        #expect(first.title == "Apple files annual report")
    }

    @Test("News items enforce causality and byte limits")
    func newsItemValidation() throws {
        #expect(throws: NewsItemValidationError.publishedAfterRetrieval) {
            try makeItem(publishedAt: retrievedAt.addingTimeInterval(1))
        }
        #expect(throws: NewsItemValidationError.invalidTitle) {
            try makeItem(title: String(repeating: "数", count: 171))
        }
        #expect(throws: NewsItemValidationError.invalidAuthors) {
            try makeItem(authors: Array(repeating: "Analyst", count: 17))
        }
        #expect(throws: NewsItemValidationError.invalidCanonicalURL) {
            try makeItem(canonicalURL: URL(string: "file:///tmp/story")!)
        }
    }

    @Test("News item Codable decoding rejects a forged fingerprint")
    func newsItemCodableRevalidation() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let item = try makeItem()
        #expect(try decoder.decode(NewsItem.self, from: encoder.encode(item)) == item)

        var object = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(item)) as? [String: Any]
        )
        object["contentFingerprint"] = String(repeating: "0", count: 64)
        let tampered = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: NewsItemValidationError.fingerprintMismatch) {
            try decoder.decode(NewsItem.self, from: tampered)
        }
    }

    @Test("Relationships require typed evidence and consistent entities")
    func relationshipValidation() throws {
        let relationship = try NewsRelationship(
            newsItemID: String(repeating: "a", count: 64),
            kind: .directHolding,
            entityID: "asset:00000000-0000-0000-0000-000000000001",
            strength: .strong,
            evidence: "cik:0000320193",
            ruleID: "direct.provider-id",
            ruleVersion: 1
        )
        #expect(relationship.strength == .strong)
        #expect(throws: NewsRelationshipValidationError.missingEntityID) {
            try NewsRelationship(
                newsItemID: relationship.newsItemID, kind: .directHolding,
                entityID: nil, strength: .strong, evidence: "cik:0000320193",
                ruleID: "direct.provider-id", ruleVersion: 1
            )
        }
        #expect(throws: NewsRelationshipValidationError.invalidRuleVersion) {
            try NewsRelationship(
                newsItemID: relationship.newsItemID, kind: .currency,
                entityID: "currency:USD", strength: .moderate, evidence: "source:fed",
                ruleID: "currency.official-source", ruleVersion: 0
            )
        }
    }

    @Test("Snapshots reject dangling and duplicate relationships")
    func snapshotReferentialIntegrity() throws {
        let item = try makeItem()
        let relationship = try makeRelationship(itemID: item.id)
        let snapshot = try makeSnapshot(item: item, relationships: [relationship])
        #expect(snapshot.items.count == 1)
        #expect(snapshot.coverage.relatedItemCount == 1)

        #expect(throws: NewsSnapshotValidationError.unknownRelationshipItem) {
            try makeSnapshot(
                item: item,
                relationships: [makeRelationship(itemID: String(repeating: "f", count: 64))]
            )
        }
        #expect(throws: NewsSnapshotValidationError.duplicateRelationship) {
            try makeSnapshot(item: item, relationships: [relationship, relationship])
        }
    }

    @Test("Snapshot Codable decoding revalidates its derived coverage")
    func snapshotCodableRevalidation() throws {
        let item = try makeItem()
        let snapshot = try makeSnapshot(item: item, relationships: [makeRelationship(itemID: item.id)])
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        #expect(try decoder.decode(NewsSnapshot.self, from: encoder.encode(snapshot)) == snapshot)

        var object = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(snapshot)) as? [String: Any]
        )
        var coverage = try #require(object["coverage"] as? [String: Any])
        coverage["relatedItemCount"] = 0
        object["coverage"] = coverage
        let tampered = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: NewsSnapshotValidationError.coverageMismatch) {
            try decoder.decode(NewsSnapshot.self, from: tampered)
        }
    }

    @Test("Daily briefs decode legacy narratives but omit them from new encodings")
    func dailyBriefLegacyNarrativeCompatibility() throws {
        let item = try makeItem()
        let relationship = try makeRelationship(itemID: item.id)
        let fact = try DailyBriefFact(
            newsItemID: item.id,
            relationshipIDs: [relationship.id],
            title: item.title,
            excerpt: item.excerpt,
            sourceID: item.sourceID,
            sourceName: item.sourceName,
            originalURL: item.originalURL,
            publishedAt: item.publishedAt
        )
        let narrative = try ValidatedBriefNarrative(
            sourceReportedFacts: [try NarrativeStatement(text: "The filing was published.", newsItemIDs: [item.id])],
            sourceOpinions: [],
            inferences: [], advantages: [], risks: [], dataGaps: ["Single source"],
            confidence: 0.7, maximumAllowedConfidence: 0.8,
            modelID: "legacy-model", providerID: "legacy.provider",
            promptVersion: 1, generatedAt: retrievedAt,
            allowedNewsItemIDs: [item.id], allowedExposureIDs: [relationship.entityID!]
        )
        let brief = try makeBrief(item: item, relationship: relationship, fact: fact)
        #expect(brief.selectedItemIDs == [item.id])

        var object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(brief)) as? [String: Any]
        )
        #expect(object["narrative"] == nil)
        #expect(object["aiPromptVersion"] == nil)
        object["narrative"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(narrative))
        object["aiPromptVersion"] = narrative.promptVersion
        let decoded = try JSONDecoder().decode(
            DailyBrief.self,
            from: JSONSerialization.data(withJSONObject: object)
        )
        #expect(decoded.narrative?.providerID == narrative.providerID)
        #expect(decoded.narrative?.sourceReportedFacts == narrative.sourceReportedFacts)
        #expect(decoded.aiPromptVersion == narrative.promptVersion)

        #expect(throws: DailyBriefValidationError.factNotSelected) {
            try makeBrief(item: item, relationship: relationship, fact: fact, selectedItemIDs: [])
        }
    }

    @Test("Legacy narrative decoding still enforces its historical confidence ceiling")
    func legacyNarrativeConfidenceCeiling() throws {
        let item = try makeItem()
        #expect(throws: BriefNarrativeValidationError.confidenceExceedsMaximum) {
            try ValidatedBriefNarrative(
                sourceReportedFacts: [try NarrativeStatement(text: "Published.", newsItemIDs: [item.id])],
                sourceOpinions: [], inferences: [], advantages: [], risks: [], dataGaps: [],
                confidence: 0.9, maximumAllowedConfidence: 0.8,
                modelID: "legacy-model", providerID: "legacy.provider",
                promptVersion: 1, generatedAt: retrievedAt,
                allowedNewsItemIDs: [item.id], allowedExposureIDs: []
            )
        }
    }

    @Test("Legacy statement decoding rejects oversized UTF-8 text before construction")
    func legacyStatementDecodeBoundsText() throws {
        let payload: [String: Any] = [
            "text": String(repeating: "界", count: 1_366),
            "newsItemIDs": [String(repeating: "a", count: 64)]
        ]
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                NarrativeStatement.self,
                from: JSONSerialization.data(withJSONObject: payload)
            )
        }
    }

    @Test("Legacy statement decoding rejects empty references and malformed IDs")
    func legacyStatementDecodeValidatesReferences() throws {
        for references in [[], ["not-a-digest"]] {
            let payload: [String: Any] = ["text": "Published.", "newsItemIDs": references]
            #expect(throws: (any Error).self) {
                try JSONDecoder().decode(
                    NarrativeStatement.self,
                    from: JSONSerialization.data(withJSONObject: payload)
                )
            }
        }
    }

    @Test("Legacy narrative decoding rejects oversized bound ID arrays")
    func legacyNarrativeDecodeBoundsIDs() throws {
        let item = try makeItem()
        let valid = try ValidatedBriefNarrative(
            sourceReportedFacts: [try NarrativeStatement(
                text: "Published.", newsItemIDs: [item.id]
            )],
            sourceOpinions: [], inferences: [], advantages: [], risks: [], dataGaps: [],
            confidence: 0.5, maximumAllowedConfidence: 0.8,
            modelID: "legacy-model", providerID: "legacy.provider",
            promptVersion: 1, generatedAt: retrievedAt,
            allowedNewsItemIDs: [item.id], allowedExposureIDs: []
        )
        var object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(valid)) as? [String: Any]
        )
        object["boundNewsItemIDs"] = [item.id]
            + (0..<9_999).map { String(format: "%064x", $0 + 1) }

        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                ValidatedBriefNarrative.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }
    }

    @Test("Legacy inference decoding rejects empty support and invalid exposure IDs")
    func legacyInferenceDecodeValidatesReferences() throws {
        let digest = String(repeating: "a", count: 64)
        for payload in [
            ["text": "May matter.", "supportingNewsItemIDs": [],
             "counterevidenceNewsItemIDs": [], "exposureIDs": ["category:cash"]],
            ["text": "May matter.", "supportingNewsItemIDs": [digest],
             "counterevidenceNewsItemIDs": [], "exposureIDs": [""]]
        ] as [[String: Any]] {
            #expect(throws: (any Error).self) {
                try JSONDecoder().decode(
                    NarrativeInference.self,
                    from: JSONSerialization.data(withJSONObject: payload)
                )
            }
        }
    }

    private func makeSource(
        sourceID: String = "official.sec",
        feedURL: URL = URL(string: "https://www.sec.gov/news/pressreleases.rss")!,
        languages: [String] = ["en-US"],
        minimumRefreshSeconds: Int = 3_600,
        maximumEntriesPerResponse: Int = 100
    ) throws -> NewsSourceDescriptor {
        try NewsSourceDescriptor(
            sourceID: sourceID,
            displayName: "SEC",
            feedURL: feedURL,
            homepageURL: URL(string: "https://www.sec.gov")!,
            termsURL: URL(string: "https://www.sec.gov/about/privacy-information")!,
            sourceKind: .officialBuiltIn,
            languages: languages,
            licenseID: "US-GOV-PUBLIC",
            permittedUse: .commercialDisplay,
            attributionText: "U.S. Securities and Exchange Commission",
            minimumRefreshSeconds: minimumRefreshSeconds,
            maximumEntriesPerResponse: maximumEntriesPerResponse,
            isEnabled: true
        )
    }

    private func makeItem(
        title: String = "Apple files annual report",
        canonicalURL: URL = URL(string: "https://www.sec.gov/Archives/edgar/data/320193/report")!,
        publishedAt: Date? = nil,
        authors: [String] = ["SEC"]
    ) throws -> NewsItem {
        try NewsItem(
            sourceID: "official.sec",
            sourceItemID: "filing-1",
            canonicalURL: canonicalURL,
            originalURL: canonicalURL,
            title: title,
            excerpt: "The registrant submitted its annual report.",
            publishedAt: publishedAt ?? retrievedAt.addingTimeInterval(-600),
            updatedAt: nil,
            retrievedAt: retrievedAt,
            language: "en-US",
            authors: authors,
            sourceName: "SEC",
            licenseID: "US-GOV-PUBLIC",
            permittedUse: .commercialDisplay,
            termsURL: URL(string: "https://www.sec.gov/about/privacy-information")!
        )
    }

    private func makeRelationship(itemID: String) throws -> NewsRelationship {
        try NewsRelationship(
            newsItemID: itemID,
            kind: .directHolding,
            entityID: "asset:00000000-0000-0000-0000-000000000001",
            strength: .strong,
            evidence: "cik:0000320193",
            ruleID: "direct.provider-id",
            ruleVersion: 1
        )
    }

    private func makeSnapshot(
        item: NewsItem,
        relationships: [NewsRelationship]
    ) throws -> NewsSnapshot {
        try NewsSnapshot(
            revision: 0,
            generatedAt: retrievedAt,
            sourceResults: [try NewsSourceRefreshResult(
                sourceID: item.sourceID, status: .success,
                retrievedAt: retrievedAt, itemCount: 1,
                errorCode: nil, retryAfter: nil
            )],
            items: [item],
            deduplicationDecisions: [],
            relationships: relationships,
            ledgerRevision: 4,
            exposureDigest: String(repeating: "b", count: 64)
        )
    }

    private func makeBrief(
        item: NewsItem,
        relationship: NewsRelationship,
        fact: DailyBriefFact,
        selectedItemIDs: [String]? = nil
    ) throws -> DailyBrief {
        try DailyBrief(
            date: FinancialDate(year: 2026, month: 7, day: 11),
            timeZoneID: "Asia/Shanghai",
            revision: 0,
            ledgerRevision: 4,
            newsSnapshotRevision: 0,
            inputDigest: String(repeating: "c", count: 64),
            selectedItemIDs: selectedItemIDs ?? [item.id],
            relationshipIDs: [relationship.id],
            facts: [fact],
            sourceCoverage: try BriefSourceCoverage(
                successfulSourceCount: 1, totalSourceCount: 1,
                failedSourceIDs: [], dataGaps: []
            ),
            generatedAt: retrievedAt,
            briefRuleVersion: 1
        )
    }
}
