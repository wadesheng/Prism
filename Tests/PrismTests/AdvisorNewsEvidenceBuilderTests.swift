import Foundation
import Testing
@testable import Prism

@Suite("Advisor cloud-eligible news evidence")
struct AdvisorNewsEvidenceBuilderTests {
    private let now = Date(timeIntervalSince1970: 1_784_006_400)
    private let beijing = TimeZone(identifier: "Asia/Shanghai")!

    @Test("Cloud eligibility fails closed unless all three reviewed permissions are granted")
    func permissionGateIsIndependentAndFailClosed() throws {
        let denied = try source(permissions: .denied)
        #expect(!denied.cloudPermissions.isEligible)

        let partial = try source(permissions: CloudNewsPermissions(
            allowsCloudProcessing: true,
            allowsLongTermEvidenceRetention: true,
            allowsExportAttribution: false
        ))
        #expect(!partial.cloudPermissions.isEligible)

        let eligible = try source(permissions: .eligible)
        #expect(eligible.cloudPermissions.isEligible)

        let legacy = try JSONSerialization.data(withJSONObject: [
            "sourceID": denied.sourceID,
            "displayName": denied.displayName,
            "feedURL": denied.feedURL.absoluteString,
            "homepageURL": denied.homepageURL.absoluteString,
            "termsURL": denied.termsURL.absoluteString,
            "sourceKind": denied.sourceKind.rawValue,
            "languages": denied.languages,
            "licenseID": denied.licenseID,
            "permittedUse": denied.permittedUse.rawValue,
            "attributionText": denied.attributionText,
            "minimumRefreshSeconds": denied.minimumRefreshSeconds,
            "maximumEntriesPerResponse": denied.maximumEntriesPerResponse,
            "isEnabled": denied.isEnabled,
        ])
        let decoded = try JSONDecoder().decode(NewsSourceDescriptor.self, from: legacy)
        #expect(decoded.cloudPermissions == .denied)
    }

    @Test("Builder reuses Beijing same-day Daily Brief order and sends only minimal fields")
    func reusesSameDayBriefWithMinimalFields() throws {
        let ledger = try PreviewData.sampleSnapshot()
        let eligible = try source(permissions: .eligible)
        let fixture = try state(ledger: ledger, source: eligible, itemCount: 3)

        let selection = try AdvisorNewsEvidenceBuilder().build(
            state: fixture,
            ledger: ledger,
            generatedAt: now,
            timeZone: beijing,
            reviewedSources: [eligible]
        )

        #expect(selection.cloudFacts.map(\.newsItemID) == fixture.briefs[0].selectedItemIDs)
        #expect(selection.cloudFacts.count == 3)
        #expect(selection.coverage.status == .included)
        #expect(selection.localEvidence.count == 3)
        #expect(selection.cloudFacts.allSatisfy { $0.title.utf8.count <= 512 })
        #expect(selection.cloudFacts.allSatisfy { ($0.excerpt?.utf8.count ?? 0) <= 1_024 })
        #expect(selection.cloudFacts.allSatisfy {
            $0.relationships.allSatisfy { !$0.anonymousExposureID.contains("00000000-") }
        })

        let encoded = try JSONEncoder().encode(selection.cloudFacts)
        let json = String(decoding: encoded, as: UTF8.self)
        #expect(encoded.count <= AdvisorNewsEvidenceBuilder.maximumCloudNewsBytes)
        #expect(!json.contains("originalURL"))
        #expect(!json.contains("sourceName"))
        #expect(!json.contains("authors"))
        #expect(!json.contains("licenseID"))
        #expect(!json.contains("attribution"))
        #expect(!json.contains("terms"))
        #expect(!json.contains("canonicalURL"))
    }

    @Test("Unreviewed, partial, missing and stale news degrade to finance-only coverage")
    func ineligibleAndMissingBriefsDegrade() throws {
        let ledger = try PreviewData.sampleSnapshot()
        let eligible = try source(permissions: .eligible)
        let state = try state(ledger: ledger, source: eligible, itemCount: 1)
        let builder = AdvisorNewsEvidenceBuilder()

        let notReviewed = try builder.build(
            state: state,
            ledger: ledger,
            generatedAt: now,
            timeZone: beijing,
            reviewedSources: []
        )
        #expect(notReviewed.cloudFacts.isEmpty)
        #expect(notReviewed.coverage.status == .noEligibleNews)

        let partial = try source(permissions: CloudNewsPermissions(
            allowsCloudProcessing: true,
            allowsLongTermEvidenceRetention: false,
            allowsExportAttribution: true
        ))
        let partialState = try self.state(ledger: ledger, source: partial, itemCount: 1)
        let filtered = try builder.build(
            state: partialState,
            ledger: ledger,
            generatedAt: now,
            timeZone: beijing,
            reviewedSources: [partial]
        )
        #expect(filtered.cloudFacts.isEmpty)
        #expect(filtered.coverage.status == .noEligibleNews)

        let missing = try builder.build(
            state: nil,
            ledger: ledger,
            generatedAt: now,
            timeZone: beijing,
            reviewedSources: [eligible]
        )
        #expect(missing.cloudFacts.isEmpty)
        #expect(missing.coverage.status == .noBrief)
    }

    @Test("Cloud news stays within 20 items and the aggregate 24 KiB budget")
    func aggregateBudgetIsDeterministic() throws {
        let ledger = try PreviewData.sampleSnapshot()
        let eligible = try source(permissions: .eligible)
        let fixture = try state(
            ledger: ledger,
            source: eligible,
            itemCount: 20,
            excerpt: String(repeating: "资", count: 1_300),
            titlePrefix: String(repeating: "T", count: 490),
            directHolding: false,
            relationshipCount: 20
        )

        let first = try AdvisorNewsEvidenceBuilder().build(
            state: fixture,
            ledger: ledger,
            generatedAt: now,
            timeZone: beijing,
            reviewedSources: [eligible]
        )
        let second = try AdvisorNewsEvidenceBuilder().build(
            state: fixture,
            ledger: ledger,
            generatedAt: now,
            timeZone: beijing,
            reviewedSources: [eligible]
        )

        #expect(first == second)
        #expect(first.cloudFacts.count <= 20)
        #expect(first.coverage.byteBudgetExcludedCount > 0)
        #expect(first.coverage.truncatedItemCount == first.cloudFacts.count)
        #expect(try JSONEncoder().encode(first.cloudFacts).count <= 24 * 1_024)
        let input = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: ledger,
            generatedAt: now,
            timeZone: beijing,
            officialNewsFacts: first.cloudFacts
        )
        let request = try OpenAIAdvisorRequestFactory().make(input: input, apiKey: "test-key")
        #expect(try #require(request.httpBody).count <= 65_536)
    }

    @Test("Missing relationship evidence is retained as a bounded coverage gap")
    func incompleteRelationshipCoverage() throws {
        let ledger = try PreviewData.sampleSnapshot()
        let eligible = try source(permissions: .eligible)
        let fixture = try state(ledger: ledger, source: eligible, itemCount: 1)
        let brief = try #require(fixture.briefs.first)
        let fact = try #require(brief.facts.first)
        let missingRelationshipID = String(repeating: "f", count: 64)
        let incompleteFact = try DailyBriefFact(
            newsItemID: fact.newsItemID,
            relationshipIDs: fact.relationshipIDs + [missingRelationshipID],
            title: fact.title,
            excerpt: fact.excerpt,
            sourceID: fact.sourceID,
            sourceName: fact.sourceName,
            originalURL: fact.originalURL,
            publishedAt: fact.publishedAt
        )
        let incompleteBrief = try DailyBrief(
            date: brief.date,
            timeZoneID: brief.timeZoneID,
            revision: brief.revision,
            ledgerRevision: brief.ledgerRevision,
            newsSnapshotRevision: brief.newsSnapshotRevision,
            inputDigest: brief.inputDigest,
            selectedItemIDs: brief.selectedItemIDs,
            relationshipIDs: brief.relationshipIDs + [missingRelationshipID],
            facts: [incompleteFact],
            sourceCoverage: brief.sourceCoverage,
            generatedAt: brief.generatedAt,
            briefRuleVersion: brief.briefRuleVersion
        )
        let incompleteState = try IntelligenceState(
            revision: fixture.revision,
            updatedAt: fixture.updatedAt,
            sources: fixture.sources,
            snapshot: fixture.snapshot,
            briefs: [incompleteBrief],
            conditionalStates: fixture.conditionalStates
        )

        let selection = try AdvisorNewsEvidenceBuilder().build(
            state: incompleteState,
            ledger: ledger,
            generatedAt: now,
            timeZone: beijing,
            reviewedSources: [eligible]
        )

        #expect(selection.cloudFacts.count == 1)
        #expect(selection.coverage.relationshipGapCount == 1)
        let input = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: ledger,
            generatedAt: now,
            timeZone: beijing,
            officialNewsFacts: selection.cloudFacts,
            newsCoverage: selection.coverage
        )
        #expect(input.dataGapIDs.contains("news.relationship.coverageIncomplete"))
        #expect(input.maximumAllowedConfidence <= 0.5)
    }

    @Test("Read state never changes advisor news eligibility or evidence")
    func readStateIsIndependentFromAdvisorEvidence() throws {
        let ledger = try PreviewData.sampleSnapshot()
        let eligible = try source(permissions: .eligible)
        let unreadState = try state(
            ledger: ledger,
            source: eligible,
            itemCount: 2
        )
        let readID = try #require(unreadState.snapshot?.items.first?.id)
        let readState = try IntelligenceState(
            revision: unreadState.revision + 1,
            updatedAt: unreadState.updatedAt,
            sources: unreadState.sources,
            snapshot: unreadState.snapshot,
            briefs: unreadState.briefs,
            conditionalStates: unreadState.conditionalStates,
            readEventIDs: [readID]
        )
        let builder = AdvisorNewsEvidenceBuilder()

        let before = try builder.build(
            state: unreadState,
            ledger: ledger,
            generatedAt: now,
            timeZone: beijing,
            reviewedSources: [eligible]
        )
        let after = try builder.build(
            state: readState,
            ledger: ledger,
            generatedAt: now,
            timeZone: beijing,
            reviewedSources: [eligible]
        )

        #expect(after == before)
    }

    private func source(permissions: CloudNewsPermissions) throws -> NewsSourceDescriptor {
        try NewsSourceDescriptor(
            sourceID: "official.example.releases",
            displayName: "Example Authority",
            feedURL: URL(string: "https://example.gov/releases.xml")!,
            homepageURL: URL(string: "https://example.gov/releases")!,
            termsURL: URL(string: "https://example.gov/terms")!,
            sourceKind: .officialBuiltIn,
            languages: ["en-US"],
            licenseID: "EXAMPLE-OFFICIAL",
            permittedUse: .commercialDisplay,
            attributionText: "Source: Example Authority",
            minimumRefreshSeconds: 3_600,
            maximumEntriesPerResponse: 100,
            isEnabled: true,
            cloudPermissions: permissions
        )
    }

    private func state(
        ledger: LedgerSnapshot,
        source: NewsSourceDescriptor,
        itemCount: Int,
        excerpt: String = "Official summary",
        titlePrefix: String = "Official release",
        directHolding: Bool = true,
        relationshipCount: Int = 1
    ) throws -> IntelligenceState {
        let activeAsset = try #require(ledger.portfolio.activeAssets.first)
        var items: [NewsItem] = []
        var relationships: [NewsRelationship] = []
        for index in 0..<itemCount {
            let item = try NewsItem(
                sourceID: source.sourceID,
                sourceItemID: "release-\(index)",
                canonicalURL: URL(string: "https://example.gov/releases/\(index)")!,
                originalURL: URL(string: "https://example.gov/releases/\(index)?local=1")!,
                title: "\(titlePrefix) \(index)",
                excerpt: excerpt,
                publishedAt: now.addingTimeInterval(-Double(index * 60)),
                updatedAt: nil,
                retrievedAt: now,
                language: "en-US",
                authors: ["Private Author Metadata"],
                sourceName: source.displayName,
                licenseID: source.licenseID,
                permittedUse: source.permittedUse,
                termsURL: source.termsURL
            )
            items.append(item)
            for relationshipIndex in 0..<relationshipCount {
                let category = AssetCategory.allCases[
                    relationshipIndex % AssetCategory.allCases.count
                ]
                let strength = NewsRelationshipStrength.allCases[
                    (relationshipIndex / AssetCategory.allCases.count)
                        % NewsRelationshipStrength.allCases.count
                ]
                relationships.append(try NewsRelationship(
                    newsItemID: item.id,
                    kind: directHolding ? .directHolding : .assetCategory,
                    entityID: directHolding
                        ? "asset:\(activeAsset.id.uuidString.lowercased())"
                        : "category:\(category.rawValue)",
                    strength: directHolding ? .strong : strength,
                    evidence: directHolding
                        ? "confirmed-alias:private-name"
                        : "official-category:\(category.rawValue)-\(strength.rawValue)",
                    ruleID: directHolding
                        ? "direct.confirmed-alias"
                        : "category.official-classification",
                    ruleVersion: 1
                ))
            }
        }
        let snapshot = try NewsSnapshot(
            revision: 4,
            generatedAt: now,
            sourceResults: [try NewsSourceRefreshResult(
                sourceID: source.sourceID,
                status: .success,
                retrievedAt: now,
                itemCount: itemCount,
                errorCode: nil,
                retryAfter: nil
            )],
            items: items,
            deduplicationDecisions: [],
            relationships: relationships,
            ledgerRevision: ledger.revision,
            exposureDigest: String(repeating: "d", count: 64)
        )
        let brief = try DailyBriefEngine().makeBrief(
            date: FinancialDate(year: 2026, month: 7, day: 14),
            timeZoneID: beijing.identifier,
            snapshot: snapshot,
            generatedAt: now
        )
        return try IntelligenceState(
            revision: 1,
            updatedAt: now,
            sources: [source],
            snapshot: snapshot,
            briefs: [brief],
            conditionalStates: [:]
        )
    }
}
