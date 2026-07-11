import Foundation

public enum MarketDataRowStatus: String, Equatable, Sendable {
    case fresh
    case delayed
    case stale
    case unavailable
    case unlicensed
}

public enum MarketDataOverallStatus: String, Equatable, Sendable {
    case available
    case partial
    case stale
    case unavailable
    case unlicensed
}

public enum MarketDataRowID: Hashable, Sendable {
    case asset(UUID)
    case fx(CurrencyPair)
}

public struct MarketDataStatusRow: Identifiable, Equatable, Sendable {
    public let id: MarketDataRowID
    public let title: String
    public let relation: String
    public let status: MarketDataRowStatus
    public let providerID: String?
    public let sourceName: String?
    public let marketTime: Date?
    public let retrievedAt: Date?
    public let age: TimeInterval?
    public let isDelayed: Bool?
    public let delaySeconds: Int?
    public let licenseID: String?
    public let termsURL: URL?
    public let failure: ProviderError?
}

public struct MarketDataPresentation: Equatable, Sendable {
    public let overallStatus: MarketDataOverallStatus
    public let rows: [MarketDataStatusRow]
    public let summary: String
    public let generatedAt: Date?

    public static func make(
        snapshot: LedgerSnapshot,
        proposal: MarketRefreshProposal?,
        now: Date
    ) -> MarketDataPresentation {
        let proposal = proposal.flatMap {
            proposalIsCurrent($0, for: snapshot) ? $0 : nil
        }
        let quoteFailure = proposal?.issues.compactMap { issue -> ProviderError? in
            guard case .quoteProvider(let failure) = issue else { return nil }
            return failure
        }.first
        let fxFailure = proposal?.issues.compactMap { issue -> ProviderError? in
            guard case .fxProvider(let failure) = issue else { return nil }
            return failure
        }.first
        let valuationUpdates = Dictionary(
            uniqueKeysWithValues: (proposal?.valuationUpdates ?? []).map {
                ($0.assetID, $0)
            }
        )
        let quoteFallbacks = Dictionary(
            uniqueKeysWithValues: (proposal?.staleQuoteFallbacks ?? []).map {
                ($0.assetID, $0)
            }
        )

        var rows = snapshot.portfolio.activeAssets
            .filter { $0.instrumentIdentifier != nil }
            .sorted {
                let comparison = $0.name.localizedStandardCompare($1.name)
                return comparison == .orderedSame
                    ? $0.id.uuidString < $1.id.uuidString
                    : comparison == .orderedAscending
            }
            .map { asset -> MarketDataStatusRow in
                let relation = "\(asset.instrumentIdentifier!.canonical) · 持仓估值"
                if let update = valuationUpdates[asset.id],
                   update.instrument == asset.instrumentIdentifier,
                   update.quantity == asset.quantity {
                    if update.licenseValidThrough.map({ now >= $0 }) == true {
                        return emptyRow(
                            id: .asset(asset.id),
                            title: asset.name,
                            relation: relation,
                            status: .unlicensed,
                            failure: .licenseNotPermitted
                        )
                    }
                    return row(
                        id: .asset(asset.id),
                        title: asset.name,
                        relation: relation,
                        status: now > update.freshThrough
                            ? .stale
                            : update.quote.provenance.isDelayed ? .delayed : .fresh,
                        provenance: update.quote.provenance,
                        age: now.timeIntervalSince(update.quote.provenance.retrievedAt),
                        failure: nil
                    )
                }
                if let fallback = quoteFallbacks[asset.id] {
                    if fallback.licenseValidThrough.map({ now >= $0 }) == true {
                        return emptyRow(
                            id: .asset(asset.id),
                            title: asset.name,
                            relation: relation,
                            status: .unlicensed,
                            failure: .licenseNotPermitted
                        )
                    }
                    return row(
                        id: .asset(asset.id),
                        title: asset.name,
                        relation: relation,
                        status: .stale,
                        provenance: fallback.quote.provenance,
                        age: fallback.age,
                        failure: fallback.failure
                    )
                }
                let status: MarketDataRowStatus = quoteFailure == .licenseNotPermitted
                    ? .unlicensed
                    : .unavailable
                return emptyRow(
                    id: .asset(asset.id),
                    title: asset.name,
                    relation: relation,
                    status: status,
                    failure: quoteFailure
                )
            }

        let rateUpdates: [CurrencyPair: MarketFXRateUpdate] = Dictionary(
            uniqueKeysWithValues: (proposal?.fxRateUpdates ?? []).compactMap { update in
                guard let pair = try? CurrencyPair(
                    base: update.externalRate.base,
                    quote: update.externalRate.quote
                ) else { return nil }
                return (pair, update)
            }
        )
        let rateFallbacks = Dictionary(
            uniqueKeysWithValues: (proposal?.staleFXFallbacks ?? []).map {
                ($0.pair, $0)
            }
        )
        for pair in MarketRefreshService.requiredCurrencyPairs(in: snapshot) {
            let title = "\(pair.base.isoCode) → \(pair.quote.isoCode)"
            let relation = "\(pair.canonical) · 报告换算"
            if let update = rateUpdates[pair] {
                if update.licenseValidThrough.map({ now >= $0 }) == true {
                    rows.append(
                        emptyRow(
                            id: .fx(pair),
                            title: title,
                            relation: relation,
                            status: .unlicensed,
                            failure: .licenseNotPermitted
                        )
                    )
                } else {
                    rows.append(
                        row(
                            id: .fx(pair),
                            title: title,
                            relation: relation,
                            status: now > update.freshThrough
                                ? .stale
                                : update.externalRate.provenance.isDelayed
                                    ? .delayed
                                    : .fresh,
                            provenance: update.externalRate.provenance,
                            age: now.timeIntervalSince(
                                update.externalRate.provenance.retrievedAt
                            ),
                            failure: nil
                        )
                    )
                }
            } else if let fallback = rateFallbacks[pair] {
                if fallback.licenseValidThrough.map({ now >= $0 }) == true {
                    rows.append(
                        emptyRow(
                            id: .fx(pair),
                            title: title,
                            relation: relation,
                            status: .unlicensed,
                            failure: .licenseNotPermitted
                        )
                    )
                } else {
                    rows.append(
                        row(
                            id: .fx(pair),
                            title: title,
                            relation: relation,
                            status: .stale,
                            provenance: fallback.rate.provenance,
                            age: fallback.age,
                            failure: fallback.failure
                        )
                    )
                }
            } else {
                rows.append(
                    emptyRow(
                        id: .fx(pair),
                        title: title,
                        relation: relation,
                        status: fxFailure == .licenseNotPermitted
                            ? .unlicensed
                            : .unavailable,
                        failure: fxFailure
                    )
                )
            }
        }

        let overallStatus = overallStatus(for: rows.map(\.status))
        return MarketDataPresentation(
            overallStatus: overallStatus,
            rows: rows,
            summary: summary(for: rows.map(\.status)),
            generatedAt: proposal?.generatedAt
        )
    }

    private static func proposalIsCurrent(
        _ proposal: MarketRefreshProposal,
        for snapshot: LedgerSnapshot
    ) -> Bool {
        let containsAppliedUpdates = !proposal.valuationUpdates.isEmpty
            || !proposal.fxRateUpdates.isEmpty
        if containsAppliedUpdates {
            guard proposal.ledgerRevision < Int.max else { return false }
            return snapshot.revision == proposal.ledgerRevision + 1
        }
        return snapshot.revision == proposal.ledgerRevision
    }

    private static func row(
        id: MarketDataRowID,
        title: String,
        relation: String,
        status: MarketDataRowStatus,
        provenance: ExternalDataProvenance,
        age: TimeInterval,
        failure: ProviderError?
    ) -> MarketDataStatusRow {
        MarketDataStatusRow(
            id: id,
            title: title,
            relation: relation,
            status: status,
            providerID: provenance.providerID,
            sourceName: provenance.sourceName,
            marketTime: provenance.marketTime,
            retrievedAt: provenance.retrievedAt,
            age: max(0, age),
            isDelayed: provenance.isDelayed,
            delaySeconds: provenance.delaySeconds,
            licenseID: provenance.licenseID,
            termsURL: provenance.termsURL,
            failure: failure
        )
    }

    private static func emptyRow(
        id: MarketDataRowID,
        title: String,
        relation: String,
        status: MarketDataRowStatus,
        failure: ProviderError?
    ) -> MarketDataStatusRow {
        MarketDataStatusRow(
            id: id,
            title: title,
            relation: relation,
            status: status,
            providerID: nil,
            sourceName: nil,
            marketTime: nil,
            retrievedAt: nil,
            age: nil,
            isDelayed: nil,
            delaySeconds: nil,
            licenseID: nil,
            termsURL: nil,
            failure: failure
        )
    }

    private static func overallStatus(
        for statuses: [MarketDataRowStatus]
    ) -> MarketDataOverallStatus {
        guard !statuses.isEmpty else { return .available }
        let available = statuses.filter { $0 == .fresh || $0 == .delayed }.count
        let stale = statuses.filter { $0 == .stale }.count
        let unavailable = statuses.filter { $0 == .unavailable }.count
        let unlicensed = statuses.filter { $0 == .unlicensed }.count
        if available == statuses.count { return .available }
        if stale == statuses.count { return .stale }
        if unlicensed == statuses.count { return .unlicensed }
        if unavailable == statuses.count { return .unavailable }
        return .partial
    }

    private static func summary(for statuses: [MarketDataRowStatus]) -> String {
        guard !statuses.isEmpty else { return "当前没有需要行情数据的资产或汇率对。" }
        let available = statuses.filter { $0 == .fresh || $0 == .delayed }.count
        let stale = statuses.filter { $0 == .stale }.count
        let unavailable = statuses.filter { $0 == .unavailable }.count
        let unlicensed = statuses.filter { $0 == .unlicensed }.count
        var parts: [String] = []
        if available > 0 { parts.append("\(available) 项可用") }
        if stale > 0 { parts.append("\(stale) 项使用过期缓存") }
        if unavailable > 0 { parts.append("\(unavailable) 项不可用") }
        if unlicensed > 0 { parts.append("\(unlicensed) 项缺少商业展示授权") }
        return parts.joined(separator: "，") + "。"
    }
}
