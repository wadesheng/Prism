import Foundation

enum IntelligenceBriefSectionKind: String, Equatable, Sendable {
    case sourceFacts
    case sourceOpinions
    case localInferences

    var title: String {
        switch self {
        case .sourceFacts: "已核验事实"
        case .sourceOpinions: "来源观点"
        case .localInferences: "本地模型推断"
        }
    }

    var systemImage: String {
        switch self {
        case .sourceFacts: "checkmark.seal"
        case .sourceOpinions: "quote.bubble"
        case .localInferences: "sparkles"
        }
    }
}

struct IntelligenceBriefItem: Identifiable, Equatable, Sendable {
    let id: String
    let text: String
    let detail: String?
    let citations: [String]
}

struct IntelligenceBriefSection: Identifiable, Equatable, Sendable {
    var id: IntelligenceBriefSectionKind { kind }
    let kind: IntelligenceBriefSectionKind
    let items: [IntelligenceBriefItem]
    let accessibilityLabel: String
}

struct IntelligenceEventCard: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let excerpt: String?
    let sourceID: String
    let sourceName: String
    let publishedAt: Date
    let retrievedAt: Date
    let originalURL: URL
    let termsURL: URL
    let attribution: String
    let reason: String
    let relationships: [NewsRelationship]
}

struct IntelligenceFailedSource: Identifiable, Equatable, Sendable {
    var id: String { sourceID }
    let sourceID: String
    let errorCode: String
    let retryAfter: Date?
}

struct IntelligenceSummaryMetrics: Equatable, Sendable {
    let relatedEventCount: Int
    let exposureCount: Int
    let successfulSourceCount: Int
    let totalSourceCount: Int

    var sourceCoverage: Double {
        guard totalSourceCount > 0 else { return 0 }
        return Double(successfulSourceCount) / Double(totalSourceCount)
    }
}

struct IntelligenceAvailabilityPresentation: Equatable, Sendable {
    let status: IntelligenceAvailability
    let title: String
    let message: String
    let systemImage: String
}

struct IntelligenceNarrativeSummary: Equatable, Sendable {
    let advantages: [String]
    let risks: [String]
    let dataGaps: [String]
    let confidence: Decimal?
    let modelID: String?
}

struct IntelligencePresentation: Equatable, Sendable {
    let availability: IntelligenceAvailabilityPresentation
    let metrics: IntelligenceSummaryMetrics
    let briefSections: [IntelligenceBriefSection]
    let eventCards: [IntelligenceEventCard]
    let failedSources: [IntelligenceFailedSource]
    let narrativeSummary: IntelligenceNarrativeSummary
    let lastRefreshAt: Date?
    let errorMessage: String?

    static func make(
        snapshot: NewsSnapshot?,
        brief: DailyBrief?,
        status: IntelligenceAvailability,
        lastRefreshAt: Date?,
        errorMessage: String?
    ) -> IntelligencePresentation {
        let relationships = snapshot?.relationships ?? []
        let groupedRelationships = Dictionary(grouping: relationships, by: \.newsItemID)
        let relatedIDs = Set(groupedRelationships.keys)
        let eventCards = (snapshot?.items ?? []).compactMap { item -> IntelligenceEventCard? in
            guard relatedIDs.contains(item.id), let relations = groupedRelationships[item.id] else {
                return nil
            }
            return IntelligenceEventCard(
                id: item.id,
                title: item.title,
                excerpt: item.excerpt,
                sourceID: item.sourceID,
                sourceName: item.sourceName,
                publishedAt: item.publishedAt,
                retrievedAt: item.retrievedAt,
                originalURL: item.originalURL,
                termsURL: item.termsURL,
                attribution: attribution(for: item.sourceID, fallback: item.sourceName),
                reason: reason(for: relations),
                relationships: relations.sorted { $0.id < $1.id }
            )
        }.sorted {
            if $0.publishedAt != $1.publishedAt { return $0.publishedAt > $1.publishedAt }
            return $0.id < $1.id
        }
        let sourceResults = snapshot?.sourceResults ?? []
        let failed = sourceResults.compactMap { result -> IntelligenceFailedSource? in
            guard result.status == .failed, let errorCode = result.errorCode else { return nil }
            return IntelligenceFailedSource(
                sourceID: result.sourceID,
                errorCode: errorCode,
                retryAfter: result.retryAfter
            )
        }.sorted { $0.sourceID < $1.sourceID }
        let exposureIDs = Set(relationships.compactMap(\.entityID))
        let successful = sourceResults.filter {
            $0.status == .success || $0.status == .notModified
        }.count
        return IntelligencePresentation(
            availability: availability(status, errorMessage: errorMessage),
            metrics: IntelligenceSummaryMetrics(
                relatedEventCount: eventCards.count,
                exposureCount: exposureIDs.count,
                successfulSourceCount: successful,
                totalSourceCount: sourceResults.count
            ),
            briefSections: sections(for: brief),
            eventCards: eventCards,
            failedSources: failed,
            narrativeSummary: IntelligenceNarrativeSummary(
                advantages: brief?.narrative?.advantages ?? [],
                risks: brief?.narrative?.risks ?? [],
                dataGaps: brief?.narrative?.dataGaps ?? brief?.sourceCoverage.dataGaps ?? [],
                confidence: brief?.narrative?.confidence,
                modelID: brief?.narrative?.modelID
            ),
            lastRefreshAt: lastRefreshAt,
            errorMessage: errorMessage
        )
    }

    private static func sections(for brief: DailyBrief?) -> [IntelligenceBriefSection] {
        guard let brief else { return [] }
        var sections: [IntelligenceBriefSection] = []
        var facts = brief.facts.map {
            IntelligenceBriefItem(
                id: "fact:\($0.newsItemID)",
                text: $0.title,
                detail: $0.excerpt,
                citations: [$0.newsItemID]
            )
        }
        facts.append(contentsOf: (brief.narrative?.sourceReportedFacts ?? []).enumerated().map {
            IntelligenceBriefItem(
                id: "reported:\($0.offset)", text: $0.element.text,
                detail: nil, citations: $0.element.newsItemIDs
            )
        })
        if !facts.isEmpty {
            sections.append(IntelligenceBriefSection(
                kind: .sourceFacts,
                items: facts,
                accessibilityLabel: "已核验事实，共 \(facts.count) 条"
            ))
        }
        let opinions = (brief.narrative?.sourceOpinions ?? []).enumerated().map {
            IntelligenceBriefItem(
                id: "opinion:\($0.offset)", text: $0.element.text,
                detail: nil, citations: $0.element.newsItemIDs
            )
        }
        if !opinions.isEmpty {
            sections.append(IntelligenceBriefSection(
                kind: .sourceOpinions,
                items: opinions,
                accessibilityLabel: "来源观点，共 \(opinions.count) 条"
            ))
        }
        let inferences = (brief.narrative?.inferences ?? []).enumerated().map {
            IntelligenceBriefItem(
                id: "inference:\($0.offset)", text: $0.element.text,
                detail: $0.element.counterevidenceNewsItemIDs.isEmpty
                    ? nil : "包含反证：\($0.element.counterevidenceNewsItemIDs.count) 条",
                citations: $0.element.supportingNewsItemIDs
            )
        }
        if !inferences.isEmpty {
            sections.append(IntelligenceBriefSection(
                kind: .localInferences,
                items: inferences,
                accessibilityLabel: "本地模型推断，共 \(inferences.count) 条"
            ))
        }
        return sections
    }

    private static func availability(
        _ status: IntelligenceAvailability,
        errorMessage: String?
    ) -> IntelligenceAvailabilityPresentation {
        switch status {
        case .available:
            return .init(status: status, title: "持仓情报已就绪",
                         message: "资讯已按当前持仓与币种完成本地关联。", systemImage: "checkmark.circle")
        case .partial:
            return .init(status: status, title: "部分来源不可用",
                         message: errorMessage ?? "成功来源仍可使用，失败来源不会清除已有内容。",
                         systemImage: "exclamationmark.circle")
        case .stale:
            return .init(status: status, title: "关联需要更新",
                         message: "账本已变化，旧关系不会继续作为当前结论展示。", systemImage: "clock.badge.exclamationmark")
        case .unavailable:
            return .init(status: status, title: "持仓情报不可用",
                         message: errorMessage ?? "请检查本地缓存与网络后重试。", systemImage: "wifi.slash")
        case .unlicensed:
            return .init(status: status, title: "没有可用的授权来源",
                         message: "商业许可不明确的来源保持关闭。", systemImage: "lock")
        case .aiUnavailable:
            return .init(status: status, title: "本地模型不可用",
                         message: errorMessage ?? "事实简报仍可使用，并且不会切换到云端模型。", systemImage: "sparkles")
        }
    }

    private static func reason(for relationships: [NewsRelationship]) -> String {
        let labels = relationships.map { relationship -> String in
            let entityID = relationship.entityID ?? "unknown"
            let value = entityID.split(separator: ":", maxSplits: 1).last
                .map(String.init) ?? entityID
            switch relationship.kind {
            case .directHolding: return "直接关联持仓 \(value)"
            case .assetCategory: return "涉及你的\(categoryName(value))类资产"
            case .currency: return "涉及你持有或报告使用的 \(value)"
            case .macroTopic: return "涉及已启用主题“\(macroName(value))”"
            }
        }
        return Array(Set(labels)).sorted().joined(separator: "；")
    }

    private static func categoryName(_ value: String) -> String {
        switch value {
        case "cash": "现金"
        case "deposit": "存款"
        case "stock": "股票"
        case "fund": "基金"
        case "bond": "债券"
        case "wealthManagement": "理财"
        case "realEstate": "不动产"
        default: value
        }
    }

    private static func macroName(_ value: String) -> String {
        switch value {
        case "interestRates": "利率"
        case "inflation": "通胀"
        case "financialStability": "金融稳定"
        case "currencyPolicy": "货币政策"
        default: value
        }
    }

    private static func attribution(for sourceID: String, fallback: String) -> String {
        OfficialNewsSources.all.first { $0.sourceID == sourceID }?.attributionText
            ?? "来源：\(fallback)"
    }
}
