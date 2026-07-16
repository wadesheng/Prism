import Foundation

enum IntelligenceBriefSectionKind: String, Equatable, Sendable {
    case sourceFacts

    var title: String {
        "来源事实"
    }

    var systemImage: String {
        "checkmark.seal"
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
    let licenseID: String
    let permittedUse: ExternalDataUse
    let reason: String
    let relationships: [IntelligenceRelationshipPresentation]
}

struct IntelligenceRelationshipPresentation: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let strengthLabel: String
    let anonymousExposure: String
    let evidenceSummary: String
    let ruleReference: String

    static func make(_ relationship: NewsRelationship) -> Self {
        Self(
            id: relationship.id,
            title: IntelligenceRelationshipLabels.title(for: relationship.kind),
            strengthLabel: IntelligenceRelationshipLabels.strength(
                relationship.strength
            ),
            anonymousExposure: IntelligenceRelationshipLabels.anonymousExposure(
                for: relationship
            ),
            evidenceSummary: IntelligenceRelationshipLabels.evidenceSummary(
                for: relationship
            ),
            ruleReference: "本地规则 \(relationship.ruleID) · v\(relationship.ruleVersion)"
        )
    }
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

struct IntelligencePresentation: Equatable, Sendable {
    let availability: IntelligenceAvailabilityPresentation
    let metrics: IntelligenceSummaryMetrics
    let briefSections: [IntelligenceBriefSection]
    let eventCards: [IntelligenceEventCard]
    let failedSources: [IntelligenceFailedSource]
    let lastRefreshAt: Date?
    let errorMessage: String?
    let hasCompletedCoverageCheck: Bool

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
                licenseID: item.licenseID,
                permittedUse: item.permittedUse,
                reason: reason(for: relations),
                relationships: relations
                    .sorted { $0.id < $1.id }
                    .map(IntelligenceRelationshipPresentation.make)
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
            lastRefreshAt: lastRefreshAt,
            errorMessage: errorMessage,
            hasCompletedCoverageCheck: snapshot != nil
        )
    }

    private static func sections(for brief: DailyBrief?) -> [IntelligenceBriefSection] {
        guard let brief else { return [] }
        let facts = brief.facts.map {
            IntelligenceBriefItem(
                id: "fact:\($0.newsItemID)",
                text: $0.title,
                detail: $0.excerpt,
                citations: [$0.newsItemID]
            )
        }
        if facts.isEmpty { return [] }
        return [IntelligenceBriefSection(
                kind: .sourceFacts,
                items: facts,
                accessibilityLabel: "来源事实，共 \(facts.count) 条"
            )]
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
        }
    }

    private static func reason(for relationships: [NewsRelationship]) -> String {
        let labels = relationships.map { relationship -> String in
            let entityID = relationship.entityID ?? "unknown"
            let value = entityID.split(separator: ":", maxSplits: 1).last
                .map(String.init) ?? entityID
            switch relationship.kind {
            case .directHolding: return "与一项当前持仓直接关联"
            case .assetCategory:
                return "涉及你的\(IntelligenceRelationshipLabels.categoryName(value))类资产"
            case .currency: return "涉及你持有或报告使用的 \(value)"
            case .macroTopic:
                return "涉及已启用主题“\(IntelligenceRelationshipLabels.macroName(value))”"
            }
        }
        return Array(Set(labels)).sorted().joined(separator: "；")
    }

    private static func attribution(for sourceID: String, fallback: String) -> String {
        OfficialNewsSources.all.first { $0.sourceID == sourceID }?.attributionText
            ?? "来源：\(fallback)"
    }
}

private enum IntelligenceRelationshipLabels {
    static func title(for kind: NewsRelationshipKind) -> String {
        switch kind {
        case .directHolding: "直接持仓"
        case .assetCategory: "资产类别"
        case .currency: "币种暴露"
        case .macroTopic: "宏观主题"
        }
    }

    static func strength(_ strength: NewsRelationshipStrength) -> String {
        switch strength {
        case .strong: "强关系"
        case .moderate: "中等关系"
        case .contextual: "背景关系"
        }
    }

    static func anonymousExposure(for relationship: NewsRelationship) -> String {
        let value = entityValue(relationship.entityID)
        switch relationship.kind {
        case .directHolding:
            return "一项当前持仓（匿名）"
        case .assetCategory:
            return "资产类别：\(categoryName(value))"
        case .currency:
            return "币种：\(value)"
        case .macroTopic:
            return "宏观主题：\(macroName(value))"
        }
    }

    static func evidenceSummary(for relationship: NewsRelationship) -> String {
        switch relationship.ruleID {
        case "direct.provider-id":
            return "来源资产标识与本地确认的供应商标识一致。"
        case "direct.confirmed-alias":
            return "来源名称与本地确认别名精确一致。"
        case "category.official-classification":
            return "Prism 根据官方来源目录在本地归类，并与当前持仓类别规则匹配。"
        case "currency.official-source":
            return "Prism 根据官方来源目录在本地归类币种，并与当前持有或报告币种规则匹配。"
        case "macro.enabled-topic":
            return "Prism 根据官方来源目录在本地归类主题；该主题已启用，并与当前资产类别或币种规则相关。"
        default:
            return fallbackEvidenceSummary(for: relationship.kind)
        }
    }

    static func categoryName(_ value: String) -> String {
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

    static func macroName(_ value: String) -> String {
        switch value {
        case "interestRates": "利率"
        case "inflation": "通胀"
        case "financialStability": "金融稳定"
        case "currencyPolicy": "货币政策"
        default: value
        }
    }

    private static func entityValue(_ entityID: String?) -> String {
        guard let entityID else { return "未命名暴露" }
        return entityID.split(separator: ":", maxSplits: 1).last
            .map(String.init) ?? "未命名暴露"
    }

    private static func fallbackEvidenceSummary(
        for kind: NewsRelationshipKind
    ) -> String {
        switch kind {
        case .directHolding:
            return "来源标识与一项当前持仓的本地确认标识一致。"
        case .assetCategory:
            return "来源分类与当前持仓的资产类别规则匹配。"
        case .currency:
            return "来源币种与当前持有或报告使用的币种匹配。"
        case .macroTopic:
            return "来源主题与当前资产类别或币种启用的宏观规则匹配。"
        }
    }
}
