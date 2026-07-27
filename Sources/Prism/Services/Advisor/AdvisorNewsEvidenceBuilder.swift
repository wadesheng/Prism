import Foundation

public enum AdvisorNewsCoverageStatus: String, Codable, Equatable, Sendable {
    case included
    case noBrief
    case noEligibleNews
    case unavailable
}

public struct AdvisorNewsCoverage: Codable, Equatable, Sendable {
    public let status: AdvisorNewsCoverageStatus
    public let briefItemCount: Int
    public let selectedCount: Int
    public let permissionExcludedCount: Int
    public let byteBudgetExcludedCount: Int
    public let truncatedItemCount: Int
    public let relationshipGapCount: Int
    public let failedSourceCount: Int

    public init(
        status: AdvisorNewsCoverageStatus,
        briefItemCount: Int,
        selectedCount: Int,
        permissionExcludedCount: Int,
        byteBudgetExcludedCount: Int,
        truncatedItemCount: Int = 0,
        relationshipGapCount: Int = 0,
        failedSourceCount: Int
    ) {
        self.status = status
        self.briefItemCount = briefItemCount
        self.selectedCount = selectedCount
        self.permissionExcludedCount = permissionExcludedCount
        self.byteBudgetExcludedCount = byteBudgetExcludedCount
        self.truncatedItemCount = truncatedItemCount
        self.relationshipGapCount = relationshipGapCount
        self.failedSourceCount = failedSourceCount
    }

    public static let noBrief = AdvisorNewsCoverage(
        status: .noBrief,
        briefItemCount: 0,
        selectedCount: 0,
        permissionExcludedCount: 0,
        byteBudgetExcludedCount: 0,
        truncatedItemCount: 0,
        relationshipGapCount: 0,
        failedSourceCount: 0
    )

    public static let unavailable = AdvisorNewsCoverage(
        status: .unavailable,
        briefItemCount: 0,
        selectedCount: 0,
        permissionExcludedCount: 0,
        byteBudgetExcludedCount: 0,
        truncatedItemCount: 0,
        relationshipGapCount: 0,
        failedSourceCount: 0
    )

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case status, briefItemCount, selectedCount, permissionExcludedCount
        case byteBudgetExcludedCount, truncatedItemCount, relationshipGapCount
        case failedSourceCount
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeySets(
            decoder,
            keySets: [
                CodingKeys.allCases.map(\.rawValue),
                CodingKeys.allCases.filter { $0 != .relationshipGapCount }.map(\.rawValue),
            ],
            field: "newsCoverage"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let status = try values.decode(AdvisorNewsCoverageStatus.self, forKey: .status)
        let briefItemCount = try values.decode(Int.self, forKey: .briefItemCount)
        let selectedCount = try values.decode(Int.self, forKey: .selectedCount)
        let permissionExcludedCount = try values.decode(Int.self, forKey: .permissionExcludedCount)
        let byteBudgetExcludedCount = try values.decode(Int.self, forKey: .byteBudgetExcludedCount)
        let truncatedItemCount = try values.decodeIfPresent(
            Int.self,
            forKey: .truncatedItemCount
        ) ?? 0
        let relationshipGapCount = try values.decodeIfPresent(
            Int.self,
            forKey: .relationshipGapCount
        ) ?? 0
        let failedSourceCount = try values.decode(Int.self, forKey: .failedSourceCount)
        guard (0...20).contains(briefItemCount), (0...20).contains(selectedCount),
              permissionExcludedCount >= 0, byteBudgetExcludedCount >= 0,
              truncatedItemCount >= 0, truncatedItemCount <= selectedCount,
              relationshipGapCount >= 0, relationshipGapCount <= briefItemCount,
              failedSourceCount >= 0, selectedCount <= briefItemCount,
              selectedCount + permissionExcludedCount + byteBudgetExcludedCount
                <= briefItemCount,
              briefItemCount - selectedCount - permissionExcludedCount
                - byteBudgetExcludedCount <= relationshipGapCount,
              (status == .included) == (selectedCount > 0) else {
            throw AdvisorReportError.invalidField("newsCoverage")
        }
        self.init(
            status: status,
            briefItemCount: briefItemCount,
            selectedCount: selectedCount,
            permissionExcludedCount: permissionExcludedCount,
            byteBudgetExcludedCount: byteBudgetExcludedCount,
            truncatedItemCount: truncatedItemCount,
            relationshipGapCount: relationshipGapCount,
            failedSourceCount: failedSourceCount
        )
    }
}

extension AdvisorNewsCoverage {
    var advisorDataGapIDs: [String] {
        var values: [String] = []
        switch status {
        case .included:
            break
        case .noBrief:
            values.append("news.brief.missing")
        case .noEligibleNews:
            values.append("news.selection.noEligibleNews")
        case .unavailable:
            values.append("news.source.unavailable")
        }
        if permissionExcludedCount > 0 {
            values.append("news.selection.permissionExcluded")
        }
        if byteBudgetExcludedCount > 0 {
            values.append("news.selection.byteBudgetExcluded")
        }
        if truncatedItemCount > 0 {
            values.append("news.selection.textTruncated")
        }
        if relationshipGapCount > 0 {
            values.append("news.relationship.coverageIncomplete")
        }
        if failedSourceCount > 0 {
            values.append("news.source.refreshFailed")
        }
        return values.sorted()
    }

    var advisorConfidenceCeiling: Double {
        if status == .noBrief || status == .unavailable || failedSourceCount > 0
            || relationshipGapCount > 0 {
            return 0.5
        }
        if status == .noEligibleNews || permissionExcludedCount > 0
            || byteBudgetExcludedCount > 0 || truncatedItemCount > 0 {
            return 0.6
        }
        return 0.8
    }
}

public struct AdvisorNewsRelationshipFact: Codable, Equatable, Sendable {
    public let kind: NewsRelationshipKind
    public let strength: NewsRelationshipStrength
    public let anonymousExposureID: String

    public init(
        kind: NewsRelationshipKind,
        strength: NewsRelationshipStrength,
        anonymousExposureID: String
    ) throws {
        guard let value = IntelligenceValidation.boundedText(
            anonymousExposureID,
            maximumBytes: 128
        ), !value.lowercased().contains("asset:") else {
            throw AdvisorInputError.invalidField("officialNewsFacts.relationships.anonymousExposureID")
        }
        self.kind = kind
        self.strength = strength
        self.anonymousExposureID = value
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case kind, strength, anonymousExposureID
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder,
            keys: CodingKeys.allCases.map(\.rawValue),
            field: "officialNewsRelationship"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            kind: values.decode(NewsRelationshipKind.self, forKey: .kind),
            strength: values.decode(NewsRelationshipStrength.self, forKey: .strength),
            anonymousExposureID: values.decode(String.self, forKey: .anonymousExposureID)
        )
    }
}

public struct AdvisorOfficialNewsFact: Codable, Equatable, Sendable, Identifiable {
    public let newsItemID: String
    public let title: String
    public let excerpt: String?
    public let sourceID: String
    public let publishedAt: Date
    public let relationships: [AdvisorNewsRelationshipFact]

    public var id: String { newsItemID }

    public init(
        newsItemID: String,
        title: String,
        excerpt: String?,
        sourceID: String,
        publishedAt: Date,
        relationships: [AdvisorNewsRelationshipFact]
    ) throws {
        guard IntelligenceValidation.isSHA256(newsItemID) else {
            throw AdvisorInputError.invalidField("officialNewsFacts.newsItemID")
        }
        guard let title = IntelligenceValidation.boundedText(title, maximumBytes: 512) else {
            throw AdvisorInputError.invalidField("officialNewsFacts.title")
        }
        if let excerpt,
           IntelligenceValidation.boundedText(excerpt, maximumBytes: 1_024) == nil {
            throw AdvisorInputError.invalidField("officialNewsFacts.excerpt")
        }
        guard let sourceID = IntelligenceValidation.boundedText(sourceID, maximumBytes: 128) else {
            throw AdvisorInputError.invalidField("officialNewsFacts.sourceID")
        }
        guard BusinessDateValidator.isSupportedUTCInstant(publishedAt) else {
            throw AdvisorInputError.invalidField("officialNewsFacts.publishedAt")
        }
        guard !relationships.isEmpty, relationships.count <= 50 else {
            throw AdvisorInputError.invalidCollection("officialNewsFacts.relationships")
        }
        let canonical = relationships.sorted {
            ($0.kind.rawValue, $0.strength.rawValue, $0.anonymousExposureID)
                < ($1.kind.rawValue, $1.strength.rawValue, $1.anonymousExposureID)
        }
        guard Set(canonical.map {
            "\($0.kind.rawValue)|\($0.strength.rawValue)|\($0.anonymousExposureID)"
        }).count == canonical.count else {
            throw AdvisorInputError.invalidCollection("officialNewsFacts.relationships")
        }
        self.newsItemID = newsItemID
        self.title = title
        self.excerpt = excerpt
        self.sourceID = sourceID
        self.publishedAt = publishedAt
        self.relationships = canonical
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case newsItemID, title, excerpt, sourceID, publishedAt, relationships
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder,
            keys: CodingKeys.allCases.map(\.rawValue),
            field: "officialNewsFact"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            newsItemID: values.decode(String.self, forKey: .newsItemID),
            title: values.decode(String.self, forKey: .title),
            excerpt: values.decodeIfPresent(String.self, forKey: .excerpt),
            sourceID: values.decode(String.self, forKey: .sourceID),
            publishedAt: values.decode(Date.self, forKey: .publishedAt),
            relationships: AdvisorReportValidation.decodeBoundedArray(
                from: values,
                forKey: .relationships,
                limit: 50,
                field: "officialNewsFact.relationships"
            )
        )
    }
}

public struct AdvisorReportNewsEvidenceSnapshot: Codable, Equatable, Sendable, Identifiable {
    public let cloudFact: AdvisorOfficialNewsFact
    public let sourceName: String
    public let originalURL: URL
    public let attributionText: String
    public let licenseID: String

    public var id: String { cloudFact.newsItemID }

    public init(
        cloudFact: AdvisorOfficialNewsFact,
        sourceName: String,
        originalURL: URL,
        attributionText: String,
        licenseID: String
    ) throws {
        guard let sourceName = IntelligenceValidation.boundedText(sourceName, maximumBytes: 256),
              IntelligenceValidation.isHTTPSURL(originalURL, maximumBytes: 2_048),
              let attributionText = IntelligenceValidation.boundedText(
                  attributionText,
                  maximumBytes: 512
              ),
              let licenseID = IntelligenceValidation.boundedText(licenseID, maximumBytes: 256)
        else {
            throw AdvisorInputError.invalidField("reportNewsEvidence")
        }
        self.cloudFact = cloudFact
        self.sourceName = sourceName
        self.originalURL = originalURL
        self.attributionText = attributionText
        self.licenseID = licenseID
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case cloudFact, sourceName, originalURL, attributionText, licenseID
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder,
            keys: CodingKeys.allCases.map(\.rawValue),
            field: "reportNewsEvidence"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            cloudFact: values.decode(AdvisorOfficialNewsFact.self, forKey: .cloudFact),
            sourceName: values.decode(String.self, forKey: .sourceName),
            originalURL: values.decode(URL.self, forKey: .originalURL),
            attributionText: values.decode(String.self, forKey: .attributionText),
            licenseID: values.decode(String.self, forKey: .licenseID)
        )
    }
}

public struct AdvisorNewsSelection: Equatable, Sendable {
    public let cloudFacts: [AdvisorOfficialNewsFact]
    public let localEvidence: [AdvisorReportNewsEvidenceSnapshot]
    public let coverage: AdvisorNewsCoverage

    public init(
        cloudFacts: [AdvisorOfficialNewsFact],
        localEvidence: [AdvisorReportNewsEvidenceSnapshot],
        coverage: AdvisorNewsCoverage
    ) {
        self.cloudFacts = cloudFacts
        self.localEvidence = localEvidence
        self.coverage = coverage
    }

    public static let noBrief = AdvisorNewsSelection(
        cloudFacts: [],
        localEvidence: [],
        coverage: .noBrief
    )

    public static let unavailable = AdvisorNewsSelection(
        cloudFacts: [],
        localEvidence: [],
        coverage: .unavailable
    )
}

public struct AdvisorNewsEvidenceBuilder: Sendable {
    public static let maximumCloudNewsItems = 20
    public static let maximumCloudNewsBytes = 24 * 1_024

    public init() {}

    public func build(
        state: IntelligenceState?,
        ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone,
        reviewedSources: [NewsSourceDescriptor],
        providerID: String = "openai.responses"
    ) throws -> AdvisorNewsSelection {
        guard let state, let snapshot = state.snapshot else { return .noBrief }
        guard let date = Self.financialDate(generatedAt, timeZone: timeZone) else {
            return .noBrief
        }
        let brief = state.briefs
            .filter {
                $0.date == date
                    && $0.timeZoneID == timeZone.identifier
                    && $0.ledgerRevision == ledger.revision
                    && $0.newsSnapshotRevision == snapshot.revision
            }
            .max {
                ($0.revision, $0.generatedAt) < ($1.revision, $1.generatedAt)
            }
        guard let brief else { return .noBrief }

        let stateSources = Dictionary(uniqueKeysWithValues: state.sources.map { ($0.sourceID, $0) })
        let trustedSources = Dictionary(uniqueKeysWithValues: reviewedSources.map { ($0.sourceID, $0) })
        let factsByID = Dictionary(uniqueKeysWithValues: brief.facts.map { ($0.newsItemID, $0) })
        let relationshipsByID = Dictionary(uniqueKeysWithValues: snapshot.relationships.map { ($0.id, $0) })

        var permissionExcluded = 0
        var relationshipGapCount = 0
        var candidates: [(AdvisorOfficialNewsFact, AdvisorReportNewsEvidenceSnapshot, Bool)] = []
        for itemID in brief.selectedItemIDs.prefix(Self.maximumCloudNewsItems) {
            guard let fact = factsByID[itemID],
                  let stateSource = stateSources[fact.sourceID],
                  let trustedSource = trustedSources[fact.sourceID],
                  trustedSource.cloudPermissions.isEligible(for: providerID),
                  stateSource.hasSameReviewedIdentity(as: trustedSource)
            else {
                permissionExcluded += 1
                continue
            }
            var relationships: [AdvisorNewsRelationshipFact] = []
            var hasRelationshipGap = fact.relationshipIDs.isEmpty
            for relationshipID in fact.relationshipIDs {
                guard let relationship = relationshipsByID[relationshipID],
                      let cloudRelationship = try Self.cloudRelationship(
                        relationship,
                        ledger: ledger
                      ) else {
                    hasRelationshipGap = true
                    continue
                }
                relationships.append(cloudRelationship)
            }
            if hasRelationshipGap { relationshipGapCount += 1 }
            guard !relationships.isEmpty else { continue }
            let cloudFact = try AdvisorOfficialNewsFact(
                newsItemID: fact.newsItemID,
                title: try Self.boundedPrefix(fact.title, maximumBytes: 512),
                excerpt: try fact.excerpt.map {
                    try Self.boundedPrefix($0, maximumBytes: 1_024)
                },
                sourceID: fact.sourceID,
                publishedAt: fact.publishedAt,
                relationships: relationships
            )
            let local = try AdvisorReportNewsEvidenceSnapshot(
                cloudFact: cloudFact,
                sourceName: trustedSource.displayName,
                originalURL: fact.originalURL,
                attributionText: trustedSource.attributionText,
                licenseID: trustedSource.licenseID
            )
            let wasTruncated = fact.title.utf8.count > 512
                || (fact.excerpt?.utf8.count ?? 0) > 1_024
            candidates.append((cloudFact, local, wasTruncated))
        }

        var selectedFacts: [AdvisorOfficialNewsFact] = []
        var selectedLocal: [AdvisorReportNewsEvidenceSnapshot] = []
        var byteBudgetExcluded = 0
        var truncatedItemCount = 0
        for candidate in candidates {
            let proposed = selectedFacts + [candidate.0]
            guard try Self.encodedSize(proposed) <= Self.maximumCloudNewsBytes else {
                byteBudgetExcluded += 1
                continue
            }
            selectedFacts.append(candidate.0)
            selectedLocal.append(candidate.1)
            if candidate.2 { truncatedItemCount += 1 }
        }
        let status: AdvisorNewsCoverageStatus = selectedFacts.isEmpty
            ? .noEligibleNews : .included
        return AdvisorNewsSelection(
            cloudFacts: selectedFacts,
            localEvidence: selectedLocal,
            coverage: AdvisorNewsCoverage(
                status: status,
                briefItemCount: brief.selectedItemIDs.count,
                selectedCount: selectedFacts.count,
                permissionExcludedCount: permissionExcluded,
                byteBudgetExcludedCount: byteBudgetExcluded,
                truncatedItemCount: truncatedItemCount,
                relationshipGapCount: relationshipGapCount,
                failedSourceCount: brief.sourceCoverage.failedSourceIDs.count
            )
        )
    }

    private static func cloudRelationship(
        _ relationship: NewsRelationship,
        ledger: LedgerSnapshot
    ) throws -> AdvisorNewsRelationshipFact? {
        guard let entityID = relationship.entityID else { return nil }
        let anonymousExposureID: String
        switch relationship.kind {
        case .directHolding:
            let prefix = "asset:"
            guard entityID.hasPrefix(prefix),
                  let id = UUID(uuidString: String(entityID.dropFirst(prefix.count))),
                  let asset = ledger.portfolio.activeAssets.first(where: { $0.id == id })
            else { return nil }
            anonymousExposureID = "direct:\(asset.category.rawValue):\(asset.currency.isoCode)"
        case .assetCategory:
            let prefix = "category:"
            let value = String(entityID.dropFirst(prefix.count))
            guard entityID.hasPrefix(prefix), AssetCategory(rawValue: value) != nil else { return nil }
            anonymousExposureID = entityID
        case .currency:
            let prefix = "currency:"
            let value = String(entityID.dropFirst(prefix.count))
            guard entityID.hasPrefix(prefix), Currency.allCases.contains(where: {
                $0.isoCode == value
            }) else { return nil }
            anonymousExposureID = entityID
        case .macroTopic:
            let prefix = "macro:"
            let value = String(entityID.dropFirst(prefix.count))
            guard entityID.hasPrefix(prefix), MacroTopic(rawValue: value) != nil else { return nil }
            anonymousExposureID = entityID
        }
        return try AdvisorNewsRelationshipFact(
            kind: relationship.kind,
            strength: relationship.strength,
            anonymousExposureID: anonymousExposureID
        )
    }

    private static func financialDate(_ date: Date, timeZone: TimeZone) -> FinancialDate? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let parts = BusinessDateValidator.supportedComponents(for: date, calendar: calendar)
        else { return nil }
        return try? FinancialDate(year: parts.year, month: parts.month, day: parts.day)
    }

    private static func boundedPrefix(_ value: String, maximumBytes: Int) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw AdvisorInputError.invalidField("officialNewsFacts.text")
        }
        guard normalized.utf8.count > maximumBytes else { return normalized }
        var data = Data(normalized.utf8.prefix(maximumBytes))
        while !data.isEmpty, String(data: data, encoding: .utf8) == nil {
            data.removeLast()
        }
        guard let result = String(data: data, encoding: .utf8), !result.isEmpty else {
            throw AdvisorInputError.invalidField("officialNewsFacts.text")
        }
        return result
    }

    private static func encodedSize(_ facts: [AdvisorOfficialNewsFact]) throws -> Int {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return try encoder.encode(facts).count
    }
}

public protocol AdvisorNewsEvidenceLoading: Sendable {
    func selection(
        for ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone
    ) async throws -> AdvisorNewsSelection
    func selection(
        for ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone,
        providerID: String
    ) async throws -> AdvisorNewsSelection
}

public extension AdvisorNewsEvidenceLoading {
    func selection(
        for ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone,
        providerID: String
    ) async throws -> AdvisorNewsSelection {
        guard providerID == CloudAdvisorProviderID.openAIResponses.rawValue else {
            return .noBrief
        }
        return try await selection(
            for: ledger,
            generatedAt: generatedAt,
            timeZone: timeZone
        )
    }
}

public struct FinanceOnlyAdvisorNewsEvidenceLoader: AdvisorNewsEvidenceLoading, Sendable {
    public init() {}

    public func selection(
        for ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone
    ) async throws -> AdvisorNewsSelection {
        _ = ledger
        _ = generatedAt
        _ = timeZone
        return .noBrief
    }
}

public struct RepositoryAdvisorNewsEvidenceLoader: AdvisorNewsEvidenceLoading, Sendable {
    private let repository: any IntelligenceRepository
    private let reviewedSources: [NewsSourceDescriptor]

    public init(
        repository: any IntelligenceRepository,
        reviewedSources: [NewsSourceDescriptor] = OfficialNewsSources.all
    ) {
        self.repository = repository
        self.reviewedSources = reviewedSources
    }

    public func selection(
        for ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone
    ) async throws -> AdvisorNewsSelection {
        let state = try await repository.load()
        return try AdvisorNewsEvidenceBuilder().build(
            state: state,
            ledger: ledger,
            generatedAt: generatedAt,
            timeZone: timeZone,
            reviewedSources: reviewedSources
        )
    }

    public func selection(
        for ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone,
        providerID: String
    ) async throws -> AdvisorNewsSelection {
        let state = try await repository.load()
        return try AdvisorNewsEvidenceBuilder().build(
            state: state,
            ledger: ledger,
            generatedAt: generatedAt,
            timeZone: timeZone,
            reviewedSources: reviewedSources,
            providerID: providerID
        )
    }
}
