import Foundation

public struct HoldingsIntelligenceRefreshResult: Sendable {
    public let state: IntelligenceState
    public let snapshot: NewsSnapshot
    public let brief: DailyBrief
}

public enum HoldingsIntelligenceNarrativeError: Error, Equatable, Sendable {
    case notConfigured
    case missingState
    case staleInput
}

public protocol HoldingsIntelligenceRefreshing: Sendable {
    func refresh(
        exposures: ExposureIndex,
        timeZone: TimeZone,
        now: Date,
        force: Bool
    ) async throws -> HoldingsIntelligenceRefreshResult

    func generateNarrative(
        snapshot: NewsSnapshot,
        brief: DailyBrief,
        exposures: ExposureIndex,
        now: Date
    ) async throws -> HoldingsIntelligenceRefreshResult
}

public extension HoldingsIntelligenceRefreshing {
    func generateNarrative(
        snapshot: NewsSnapshot,
        brief: DailyBrief,
        exposures: ExposureIndex,
        now: Date
    ) async throws -> HoldingsIntelligenceRefreshResult {
        throw HoldingsIntelligenceNarrativeError.notConfigured
    }
}

public protocol NewsClassifying: Sendable {
    func classify(_ items: [NewsItem]) throws -> [NewsClassificationEvidence]
}

public struct OfficialNewsClassifier: NewsClassifying {
    public init() {}

    public func classify(_ items: [NewsItem]) throws -> [NewsClassificationEvidence] {
        try items.map { item in
            let evidence = Self.evidence(for: item.sourceID)
            return try NewsClassificationEvidence(
                newsItemID: item.id,
                entityNames: [],
                providerIdentifiers: [:],
                categoryKeys: evidence.categories,
                currencyCodes: evidence.currencies,
                macroTopics: evidence.topics
            )
        }
    }

    private static func evidence(
        for sourceID: String
    ) -> (categories: [String], currencies: [String], topics: Set<MacroTopic>) {
        switch sourceID {
        case "official.federal-reserve.press-all":
            return ([AssetCategory.bond.rawValue, AssetCategory.cash.rawValue], ["USD"],
                    [.interestRates, .inflation, .financialStability])
        case "official.ecb.press":
            return ([AssetCategory.bond.rawValue, AssetCategory.cash.rawValue], [],
                    [.interestRates, .inflation, .financialStability, .currencyPolicy])
        case "official.hkma.press-releases":
            return ([AssetCategory.cash.rawValue, AssetCategory.bond.rawValue], ["HKD"],
                    [.interestRates, .financialStability, .currencyPolicy])
        case "official.sec.press-releases":
            return ([AssetCategory.stock.rawValue, AssetCategory.fund.rawValue], [],
                    [.financialStability])
        default:
            return ([], [], [])
        }
    }
}

public struct HoldingsIntelligenceService: HoldingsIntelligenceRefreshing {
    private let repository: any IntelligenceRepository
    private let provider: any NewsProvider
    private let classifier: any NewsClassifying
    private let narrativeProvider: (any BriefNarrativeProviding)?
    private let narrativeValidator: BriefNarrativeValidator
    private let retentionPolicy: IntelligenceRetentionPolicy
    private let configuredSources: [NewsSourceDescriptor]
    private let deduplicator = NewsDeduplicator()
    private let relationshipEngine = NewsRelationshipEngine()
    private let briefEngine = DailyBriefEngine()

    public init(
        repository: any IntelligenceRepository,
        provider: any NewsProvider,
        classifier: any NewsClassifying = OfficialNewsClassifier(),
        narrativeProvider: (any BriefNarrativeProviding)? = nil,
        narrativeValidator: BriefNarrativeValidator = BriefNarrativeValidator(),
        retentionPolicy: IntelligenceRetentionPolicy = .standard,
        configuredSources: [NewsSourceDescriptor] = OfficialNewsSources.all
    ) {
        self.repository = repository
        self.provider = provider
        self.classifier = classifier
        self.narrativeProvider = narrativeProvider
        self.narrativeValidator = narrativeValidator
        self.retentionPolicy = retentionPolicy
        self.configuredSources = configuredSources.sorted { $0.sourceID < $1.sourceID }
    }

    public func refresh(
        exposures: ExposureIndex,
        timeZone: TimeZone,
        now: Date,
        force: Bool
    ) async throws -> HoldingsIntelligenceRefreshResult {
        guard BusinessDateValidator.isSupportedUTCInstant(now) else {
            throw NewsProviderError.malformedResponse
        }
        let current = try await repository.load()
        guard current.map({ now >= $0.updatedAt }) ?? true else {
            throw NewsProviderError.malformedResponse
        }
        let sources = configuredSources
        let sourceIDs = Set(sources.map(\.sourceID))
        let retainedBriefs = (current?.briefs ?? []).filter {
            $0.generatedAt >= now.addingTimeInterval(
                -TimeInterval(retentionPolicy.briefRetentionDays) * 86_400
            )
        }
        let referencedItemIDs = Set(retainedBriefs.flatMap(\.selectedItemIDs))
        let metadataCutoff = now.addingTimeInterval(
            -TimeInterval(retentionPolicy.metadataRetentionDays) * 86_400
        )
        let previousRawItems = rawItems(from: current?.snapshot).filter {
            $0.publishedAt >= metadataCutoff || referencedItemIDs.contains($0.id)
        }
        let previousBySource = Dictionary(grouping: previousRawItems, by: \.sourceID)
        let previousResults = Dictionary(uniqueKeysWithValues:
            (current?.snapshot?.sourceResults ?? []).map { ($0.sourceID, $0) }
        )

        var outcomes: [FetchOutcome] = []
        var dueSources: [NewsSourceDescriptor] = []
        for source in sources {
            let priorItems = previousBySource[source.sourceID] ?? []
            if !source.isEnabled || !isSourcePermitted(source) {
                outcomes.append(try disabledOutcome(source: source, itemCount: priorItems.count, now: now))
            } else if isRetryLimited(previousResults[source.sourceID], at: now)
                || (!force && !isDue(
                    source: source,
                    previous: previousResults[source.sourceID],
                    now: now
                )) {
                outcomes.append(try skippedOutcome(
                    source: source, itemCount: priorItems.count,
                    previous: previousResults[source.sourceID], now: now
                ))
            } else {
                dueSources.append(source)
            }
        }
        outcomes.append(contentsOf: try await fetchSources(
            dueSources,
            conditionalStates: current?.conditionalStates ?? [:],
            now: now
        ))
        try Task.checkCancellation()

        var rawItems = previousRawItems
        var conditionalStates = (current?.conditionalStates ?? [:]).filter {
            sourceIDs.contains($0.key)
        }
        for outcome in outcomes {
            if outcome.replacesPriorItems {
                rawItems.removeAll { $0.sourceID == outcome.sourceID }
                rawItems.append(contentsOf: outcome.items)
            }
            if let conditional = outcome.conditionalState {
                conditionalStates[outcome.sourceID] = conditional
            }
        }
        let deduplicated = try deduplicator.deduplicate(rawItems)
        let classifications = try classifier.classify(deduplicated.items)
        let relationships = try relationshipEngine.relationships(
            for: deduplicated.items,
            classifications: classifications,
            exposures: exposures
        )
        let snapshotRevision = try nextRevision(current?.snapshot?.revision)
        let snapshot = try NewsSnapshot(
            revision: snapshotRevision,
            generatedAt: now,
            sourceResults: outcomes.map(\.result),
            items: deduplicated.items,
            deduplicationDecisions: deduplicated.decisions,
            relationships: relationships,
            ledgerRevision: exposures.ledgerRevision,
            exposureDigest: exposures.digest
        )
        let date = try financialDate(now, timeZone: timeZone)
        let draftBrief = try briefEngine.makeBrief(
            date: date,
            timeZoneID: timeZone.identifier,
            snapshot: snapshot,
            generatedAt: now
        )
        let brief = try withNextRevision(draftBrief, existing: current?.briefs ?? [])
        var briefs = retainedBriefs
        if briefs.count >= IntelligenceState.maximumBriefRevisions {
            briefs.removeFirst(briefs.count - IntelligenceState.maximumBriefRevisions + 1)
        }
        briefs.append(brief)
        let state = try IntelligenceState(
            revision: try nextRevision(current?.revision),
            updatedAt: now,
            sources: sources,
            snapshot: snapshot,
            briefs: briefs,
            conditionalStates: conditionalStates
        )
        try Task.checkCancellation()
        try await repository.save(state, expectedRevision: current?.revision)
        return HoldingsIntelligenceRefreshResult(state: state, snapshot: snapshot, brief: brief)
    }

    public func generateNarrative(
        snapshot: NewsSnapshot,
        brief: DailyBrief,
        exposures: ExposureIndex,
        now: Date
    ) async throws -> HoldingsIntelligenceRefreshResult {
        guard let narrativeProvider else {
            throw HoldingsIntelligenceNarrativeError.notConfigured
        }
        guard BusinessDateValidator.isSupportedUTCInstant(now) else {
            throw HoldingsIntelligenceNarrativeError.staleInput
        }
        guard let current = try await repository.load(),
              let persistedSnapshot = current.snapshot else {
            throw HoldingsIntelligenceNarrativeError.missingState
        }
        guard now >= current.updatedAt,
              persistedSnapshot.revision == snapshot.revision,
              persistedSnapshot.ledgerRevision == snapshot.ledgerRevision,
              persistedSnapshot.exposureDigest == snapshot.exposureDigest,
              exposures.ledgerRevision == snapshot.ledgerRevision,
              exposures.digest == snapshot.exposureDigest,
              current.briefs.contains(where: {
                  $0.date == brief.date && $0.timeZoneID == brief.timeZoneID
                      && $0.revision == brief.revision && $0.inputDigest == brief.inputDigest
              }) else {
            throw HoldingsIntelligenceNarrativeError.staleInput
        }
        let input = try narrativeInput(
            snapshot: snapshot,
            brief: brief,
            exposures: exposures,
            generatedAt: now
        )
        let output = try await narrativeProvider.generate(input: input)
        try Task.checkCancellation()
        guard output.generatedAt <= now else {
            throw HoldingsIntelligenceNarrativeError.staleInput
        }
        let narrative = try narrativeValidator.validate(output, against: input)
        let revision = (current.briefs.filter {
            $0.date == brief.date && $0.timeZoneID == brief.timeZoneID
        }.map(\.revision).max() ?? -1) + 1
        let narratedBrief = try DailyBrief(
            date: brief.date,
            timeZoneID: brief.timeZoneID,
            revision: revision,
            ledgerRevision: brief.ledgerRevision,
            newsSnapshotRevision: brief.newsSnapshotRevision,
            inputDigest: brief.inputDigest,
            selectedItemIDs: brief.selectedItemIDs,
            relationshipIDs: brief.relationshipIDs,
            facts: brief.facts,
            sourceCoverage: brief.sourceCoverage,
            narrative: narrative,
            generatedAt: now,
            briefRuleVersion: brief.briefRuleVersion,
            aiPromptVersion: narrative.promptVersion
        )
        var briefs = current.briefs
        if briefs.count >= IntelligenceState.maximumBriefRevisions {
            briefs.removeFirst(briefs.count - IntelligenceState.maximumBriefRevisions + 1)
        }
        briefs.append(narratedBrief)
        let state = try IntelligenceState(
            revision: try nextRevision(current.revision),
            updatedAt: now,
            sources: current.sources,
            snapshot: persistedSnapshot,
            briefs: briefs,
            conditionalStates: current.conditionalStates
        )
        try Task.checkCancellation()
        try await repository.save(state, expectedRevision: current.revision)
        return HoldingsIntelligenceRefreshResult(
            state: state,
            snapshot: persistedSnapshot,
            brief: narratedBrief
        )
    }

    private func narrativeInput(
        snapshot: NewsSnapshot,
        brief: DailyBrief,
        exposures: ExposureIndex,
        generatedAt: Date
    ) throws -> BriefAnalysisInput {
        let selected = Set(brief.selectedItemIDs)
        let entityIDs = Set(snapshot.relationships.compactMap {
            selected.contains($0.newsItemID) ? $0.entityID : nil
        })
        let exposureValues = try entityIDs.sorted().map { entityID in
            let displayName: String
            if entityID.hasPrefix("asset:"),
               let uuid = UUID(uuidString: String(entityID.dropFirst("asset:".count))),
               let record = exposures.records.first(where: { $0.assetID == uuid }) {
                displayName = record.displayName
            } else {
                displayName = entityID.split(separator: ":", maxSplits: 1).last.map(String.init)
                    ?? entityID
            }
            return try BriefAnalysisExposure(
                id: entityID,
                displayName: displayName,
                kind: entityID.split(separator: ":", maxSplits: 1).first.map(String.init)
                    ?? "exposure"
            )
        }
        let maximumConfidence = brief.sourceCoverage.failedSourceIDs.isEmpty
            ? Decimal(string: "0.8")! : Decimal(string: "0.6")!
        return try BriefAnalysisInput(
            newsItems: brief.facts.map {
                try BriefAnalysisNewsItem(
                    id: $0.newsItemID,
                    title: $0.title,
                    excerpt: $0.excerpt,
                    sourceName: $0.sourceName,
                    publishedAt: $0.publishedAt
                )
            },
            exposures: exposureValues,
            metrics: [],
            maximumAllowedConfidence: maximumConfidence,
            generatedAt: generatedAt
        )
    }

    private func fetchSources(
        _ sources: [NewsSourceDescriptor],
        conditionalStates: [String: NewsConditionalState],
        now: Date
    ) async throws -> [FetchOutcome] {
        let lanes = hostLanes(sources)
        var outcomes: [FetchOutcome] = []
        for start in stride(from: 0, to: lanes.count, by: 4) {
            let batch = Array(lanes[start..<min(start + 4, lanes.count)])
            let batchOutcomes = try await withThrowingTaskGroup(
                of: [FetchOutcome].self,
                returning: [FetchOutcome].self
            ) { group in
                for lane in batch {
                    group.addTask {
                        var laneOutcomes: [FetchOutcome] = []
                        for source in lane {
                            try Task.checkCancellation()
                            laneOutcomes.append(try await fetchOne(
                                source,
                                conditionalState: conditionalStates[source.sourceID],
                                now: now
                            ))
                        }
                        return laneOutcomes
                    }
                }
                var values: [FetchOutcome] = []
                for try await value in group { values.append(contentsOf: value) }
                return values
            }
            outcomes.append(contentsOf: batchOutcomes)
        }
        return outcomes.sorted { $0.sourceID < $1.sourceID }
    }

    private func fetchOne(
        _ source: NewsSourceDescriptor,
        conditionalState: NewsConditionalState?,
        now: Date
    ) async throws -> FetchOutcome {
        do {
            let request = try NewsProviderRequest(
                source: source,
                conditionalState: conditionalState,
                cutoff: now.addingTimeInterval(-180 * 86_400),
                maximumEntries: source.maximumEntriesPerResponse,
                requestedAt: now
            )
            let response = try await provider.fetch(request)
            guard response.retrievedAt <= now else {
                throw NewsProviderError.malformedResponse
            }
            if response.status == .notModified {
                return try FetchOutcome(
                    sourceID: source.sourceID,
                    result: NewsSourceRefreshResult(
                        sourceID: source.sourceID, status: .notModified,
                        retrievedAt: now, itemCount: 0, errorCode: nil, retryAfter: nil
                    ),
                    items: [], conditionalState: response.conditionalState,
                    replacesPriorItems: false
                )
            }
            let items = try response.entries.map { entry in
                try NewsItem(
                    sourceID: source.sourceID,
                    sourceItemID: entry.sourceItemID,
                    canonicalURL: entry.url,
                    originalURL: entry.url,
                    title: entry.title,
                    excerpt: entry.excerpt,
                    publishedAt: entry.publishedAt,
                    updatedAt: entry.updatedAt,
                    retrievedAt: response.retrievedAt,
                    language: source.languages.first,
                    authors: entry.authors,
                    sourceName: source.displayName,
                    licenseID: source.licenseID,
                    permittedUse: source.permittedUse,
                    termsURL: source.termsURL
                )
            }
            return try FetchOutcome(
                sourceID: source.sourceID,
                result: NewsSourceRefreshResult(
                    sourceID: source.sourceID, status: .success,
                    retrievedAt: now, itemCount: items.count, errorCode: nil, retryAfter: nil
                ),
                items: items, conditionalState: response.conditionalState,
                replacesPriorItems: true
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as NewsProviderError {
            return try failedOutcome(source: source, error: error, now: now)
        } catch {
            return try failedOutcome(source: source, error: .malformedResponse, now: now)
        }
    }

    private func failedOutcome(
        source: NewsSourceDescriptor, error: NewsProviderError, now: Date
    ) throws -> FetchOutcome {
        if error == .cancelled { throw CancellationError() }
        let retryAfter: Date?
        if case .rateLimited(let value) = error, let value, value >= now { retryAfter = value }
        else { retryAfter = nil }
        return try FetchOutcome(
            sourceID: source.sourceID,
            result: NewsSourceRefreshResult(
                sourceID: source.sourceID, status: .failed, retrievedAt: now,
                itemCount: 0, errorCode: error.code, retryAfter: retryAfter
            ),
            items: [], conditionalState: nil, replacesPriorItems: false
        )
    }

    private func disabledOutcome(
        source: NewsSourceDescriptor, itemCount: Int, now: Date
    ) throws -> FetchOutcome {
        try FetchOutcome(
            sourceID: source.sourceID,
            result: NewsSourceRefreshResult(
                sourceID: source.sourceID, status: .disabled, retrievedAt: now,
                itemCount: itemCount, errorCode: nil, retryAfter: nil
            ),
            items: [], conditionalState: nil, replacesPriorItems: false
        )
    }

    private func skippedOutcome(
        source: NewsSourceDescriptor,
        itemCount: Int,
        previous: NewsSourceRefreshResult?,
        now: Date
    ) throws -> FetchOutcome {
        if let previous, previous.status == .failed,
           let retryAfter = previous.retryAfter, retryAfter > now {
            return try FetchOutcome(
                sourceID: source.sourceID,
                result: NewsSourceRefreshResult(
                    sourceID: source.sourceID, status: .failed, retrievedAt: now,
                    itemCount: itemCount,
                    errorCode: previous.errorCode ?? "rateLimited",
                    retryAfter: retryAfter
                ),
                items: [], conditionalState: nil, replacesPriorItems: false
            )
        }
        return try FetchOutcome(
            sourceID: source.sourceID,
            result: NewsSourceRefreshResult(
                sourceID: source.sourceID, status: .notModified, retrievedAt: now,
                itemCount: itemCount, errorCode: nil, retryAfter: nil
            ),
            items: [], conditionalState: nil, replacesPriorItems: false
        )
    }

    private func isDue(
        source: NewsSourceDescriptor,
        previous: NewsSourceRefreshResult?,
        now: Date
    ) -> Bool {
        guard let previous else { return true }
        if let retryAfter = previous.retryAfter, retryAfter > now { return false }
        return now >= previous.retrievedAt.addingTimeInterval(
            TimeInterval(source.minimumRefreshSeconds)
        )
    }

    private func isRetryLimited(_ previous: NewsSourceRefreshResult?, at now: Date) -> Bool {
        previous?.retryAfter.map { $0 > now } ?? false
    }

    private func isSourcePermitted(_ source: NewsSourceDescriptor) -> Bool {
        source.sourceKind == .officialBuiltIn && source.permittedUse == .commercialDisplay
    }

    private func rawItems(from snapshot: NewsSnapshot?) -> [NewsItem] {
        guard let snapshot else { return [] }
        var byID: [String: NewsItem] = [:]
        for item in snapshot.items + snapshot.deduplicationDecisions.map(\.mergedItem) {
            byID["\(item.id)|\(item.contentFingerprint)|\(item.sourceID)"] = item
        }
        return byID.values.sorted { $0.id < $1.id }
    }

    private func hostLanes(_ sources: [NewsSourceDescriptor]) -> [[NewsSourceDescriptor]] {
        let grouped = Dictionary(grouping: sources) { $0.feedURL.host?.lowercased() ?? $0.sourceID }
        var lanes: [[NewsSourceDescriptor]] = []
        for host in grouped.keys.sorted() {
            let values = grouped[host]!.sorted { $0.sourceID < $1.sourceID }
            var hostLanes = [[NewsSourceDescriptor](), [NewsSourceDescriptor]()]
            for (index, source) in values.enumerated() { hostLanes[index % 2].append(source) }
            lanes.append(contentsOf: hostLanes.filter { !$0.isEmpty })
        }
        return lanes
    }

    private func nextRevision(_ current: Int?) throws -> Int {
        guard let current else { return 0 }
        let (next, overflow) = current.addingReportingOverflow(1)
        guard !overflow else {
            throw IntelligenceRepositoryError.invalidRevisionTransition(
                expected: current, proposed: current
            )
        }
        return next
    }

    private func financialDate(_ date: Date, timeZone: TimeZone) throws -> FinancialDate {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return try FinancialDate(year: parts.year!, month: parts.month!, day: parts.day!)
    }

    private func withNextRevision(
        _ brief: DailyBrief, existing: [DailyBrief]
    ) throws -> DailyBrief {
        let latest = existing.filter { $0.date == brief.date && $0.timeZoneID == brief.timeZoneID }
            .map(\.revision).max() ?? -1
        return try DailyBrief(
            date: brief.date, timeZoneID: brief.timeZoneID, revision: latest + 1,
            ledgerRevision: brief.ledgerRevision,
            newsSnapshotRevision: brief.newsSnapshotRevision,
            inputDigest: brief.inputDigest,
            selectedItemIDs: brief.selectedItemIDs,
            relationshipIDs: brief.relationshipIDs,
            facts: brief.facts,
            sourceCoverage: brief.sourceCoverage,
            narrative: brief.narrative,
            generatedAt: brief.generatedAt,
            briefRuleVersion: brief.briefRuleVersion,
            aiPromptVersion: brief.aiPromptVersion
        )
    }
}

private struct FetchOutcome: Sendable {
    let sourceID: String
    let result: NewsSourceRefreshResult
    let items: [NewsItem]
    let conditionalState: NewsConditionalState?
    let replacesPriorItems: Bool
}

private extension NewsProviderError {
    var code: String {
        switch self {
        case .timeout: "timeout"
        case .rateLimited: "rateLimited"
        case .unauthorized: "unauthorized"
        case .licenseNotPermitted: "licenseNotPermitted"
        case .malformedResponse: "malformedResponse"
        case .unsupportedFormat: "unsupportedFormat"
        case .responseTooLarge: "responseTooLarge"
        case .redirectNotPermitted: "redirectNotPermitted"
        case .cancelled: "cancelled"
        case .transportUnavailable: "transportUnavailable"
        case .serviceUnavailable: "serviceUnavailable"
        }
    }
}
