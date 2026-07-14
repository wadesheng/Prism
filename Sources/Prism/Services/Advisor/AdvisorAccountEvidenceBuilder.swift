import CryptoKit
import Foundation

enum AdvisorAccountEvidenceAvailability: String, Codable, Equatable, Sendable {
    case available
    case insufficientCoverage
    case noAccountData
}

struct AdvisorAccountEvidenceLabel: Codable, Equatable, Sendable {
    let evidenceID: String
    let kind: AdvisorAccountEvidenceLabelKind
    let accountName: String?
    let institutionName: String?
}

extension AdvisorReportLabelSnapshot {
    init(ledger: LedgerSnapshot, candidate: AdvisorReportCandidate) throws {
        let evidence = try AdvisorAccountEvidenceBuilder().build(ledger: ledger)
        let citedMetricIDs = candidate.citedMetricIDs
        let entries: [AdvisorReportLabelSnapshotEntry] = try evidence.labels.compactMap { label in
            guard citedMetricIDs.contains(label.evidenceID) else { return nil }
            return try AdvisorReportLabelSnapshotEntry(
                evidenceID: label.evidenceID,
                kind: label.kind,
                accountName: label.accountName,
                institutionName: label.institutionName
            )
        }
        let availability: AdvisorReportLabelAvailability = switch evidence.availability {
        case .available: .available
        case .insufficientCoverage: .insufficientCoverage
        case .noAccountData: .noAccountData
        }
        try self.init(availability: availability, entries: entries)
    }
}

private extension AdvisorReportCandidate {
    var citedMetricIDs: Set<String> {
        let statements = [conclusion]
            + support + counterevidence + advantages + risks + dataGaps
            + triggers + reviewConditions
        return Set(
            statements.flatMap(\.metricIDs)
                + scenarios.flatMap(\.metricIDs)
                + plans.flatMap(\.metricIDs)
        )
    }
}

struct AdvisorAccountEvidenceBundle: Equatable, Sendable {
    let metrics: [AdvisorMetric]
    let availability: AdvisorAccountEvidenceAvailability
    let labels: [AdvisorAccountEvidenceLabel]
}

struct AdvisorAccountEvidenceBuilder: Sendable {
    func build(ledger: LedgerSnapshot) throws -> AdvisorAccountEvidenceBundle {
        let engine = AccountInsightsEngine()
        let concentration = try engine.concentration(in: ledger)
        let distribution = try engine.distribution(in: ledger)
        let cashPositions = try engine.cashPositions(in: ledger)
        let activeAccounts = ledger.accounts.filter { !$0.isArchived }
        let activeInstitutions = ledger.institutions.filter { !$0.isArchived }
        let accountsByID = Dictionary(uniqueKeysWithValues: activeAccounts.map { ($0.id, $0) })
        let institutionsByID = Dictionary(
            uniqueKeysWithValues: activeInstitutions.map { ($0.id, $0) }
        )
        var metrics = try countMetrics(distribution: distribution)
        var labels: [AdvisorAccountEvidenceLabel] = []

        if let share = distribution.unassignedAssets.share {
            try metrics.append(ratio("account.unassignedAsset.share", share))
        }
        for value in distribution.accountTypes {
            guard let share = value.valueShare.share else { continue }
            try metrics.append(ratio(
                "account.type.\(value.accountType.rawValue).share",
                share
            ))
        }
        for value in distribution.purposes {
            guard let share = value.valueShare.share else { continue }
            try metrics.append(ratio(
                "account.purpose.\(value.purpose.rawValue).share",
                share
            ))
        }

        if let maximum = concentration.accounts.first,
           let share = maximum.valueShare.share,
           maximum.valueShare.value.amount > .zero,
           let account = accountsByID[maximum.accountID] {
            let evidenceID = opaqueID(kind: .account, sourceID: account.id)
            try metrics.append(ratio(evidenceID, share))
            labels.append(AdvisorAccountEvidenceLabel(
                evidenceID: evidenceID,
                kind: .account,
                accountName: account.name,
                institutionName: account.institutionID.flatMap { institutionsByID[$0]?.name }
            ))
        }
        if let maximum = concentration.institutions.first,
           let share = maximum.valueShare.share,
           maximum.valueShare.value.amount > .zero,
           let institution = institutionsByID[maximum.institutionID] {
            let evidenceID = opaqueID(kind: .institution, sourceID: institution.id)
            try metrics.append(ratio(evidenceID, share))
            labels.append(AdvisorAccountEvidenceLabel(
                evidenceID: evidenceID,
                kind: .institution,
                accountName: nil,
                institutionName: institution.name
            ))
        }

        try appendCoverageMetrics(concentration.coverage, to: &metrics)
        try appendCashAboveTargetMetrics(
            positions: cashPositions,
            ledger: ledger,
            to: &metrics
        )
        try metrics.append(count(
            "account.possibleDuplicatePair.count",
            possibleDuplicatePairCount(in: activeAccounts)
        ))

        let availability: AdvisorAccountEvidenceAvailability
        if activeAccounts.isEmpty {
            availability = .noAccountData
        } else if concentration.coverage.activeAssetCount == 0
                    || concentration.coverage.coveredValue.amount <= .zero
                    || !concentration.coverage.isComplete {
            availability = .insufficientCoverage
        } else {
            availability = .available
        }
        return AdvisorAccountEvidenceBundle(
            metrics: metrics.sorted { $0.id < $1.id },
            availability: availability,
            labels: labels.sorted { $0.evidenceID < $1.evidenceID }
        )
    }

    private func countMetrics(
        distribution: AccountDistributionReport
    ) throws -> [AdvisorMetric] {
        try [
            count("account.active.count", distribution.activeAccountCount),
            count("institution.active.count", distribution.activeInstitutionCount),
            count("account.empty.count", distribution.emptyAccountIDs.count),
        ]
    }

    private func appendCoverageMetrics(
        _ coverage: AccountInsightCoverage,
        to metrics: inout [AdvisorMetric]
    ) throws {
        try metrics.append(count(
            "account.gap.missingValuation.count",
            coverage.missingValuationAssetIDs.count
        ))
        try metrics.append(count(
            "account.gap.missingExchangeRate.count",
            coverage.missingExchangeRateAssetIDs.count
        ))
        guard coverage.activeAssetCount > 0 else { return }
        let valuedCount = coverage.activeAssetCount - coverage.missingValuationAssetIDs.count
        try metrics.append(ratio(
            "account.coverage.valuation.share",
            Decimal(valuedCount) / Decimal(coverage.activeAssetCount)
        ))
        guard valuedCount > 0 else { return }
        try metrics.append(ratio(
            "account.coverage.exchangeRate.share",
            Decimal(coverage.includedAssetIDs.count) / Decimal(valuedCount)
        ))
    }

    private func appendCashAboveTargetMetrics(
        positions: [AccountCashPosition],
        ledger: LedgerSnapshot,
        to metrics: inout [AdvisorMetric]
    ) throws {
        let amounts = positions.compactMap { position -> Money? in
            guard case .aboveTarget(let amount) = position.assessment else { return nil }
            return amount
        }
        try metrics.append(count("account.cashAboveTarget.count", amounts.count))
        var converted: [Money] = []
        var missingRateCount = 0
        for amount in amounts {
            do {
                converted.append(try ledger.exchangeRateBook.convert(
                    amount,
                    to: ledger.reportingCurrency
                ))
            } catch ExchangeRateBookError.missingRate {
                missingRateCount += 1
            }
        }
        try metrics.append(count(
            "account.gap.cashAboveTargetExchangeRate.count",
            missingRateCount
        ))
        guard missingRateCount == 0 else { return }
        let total = try converted.reduce(Money.zero(currency: ledger.reportingCurrency)) {
            try $0.adding($1)
        }
        try metrics.append(money("account.cashAboveTarget.amount", total))
    }

    private func possibleDuplicatePairCount(in accounts: [Account]) -> Int {
        var count = 0
        for leftIndex in accounts.indices {
            for rightIndex in accounts.indices where rightIndex > leftIndex {
                let left = accounts[leftIndex]
                let right = accounts[rightIndex]
                if left.institutionID == right.institutionID,
                   left.type == right.type,
                   left.baseCurrency == right.baseCurrency,
                   left.purpose == right.purpose,
                   ledgerNameComparisonKey(left.name) == ledgerNameComparisonKey(right.name) {
                    count += 1
                }
            }
        }
        return count
    }

    private func opaqueID(
        kind: AdvisorAccountEvidenceLabelKind,
        sourceID: UUID
    ) -> String {
        let digest = SHA256.hash(data: Data(
            "prism-advisor-account-evidence-v1|\(kind.rawValue)|\(sourceID.uuidString.lowercased())".utf8
        )).map { String(format: "%02x", $0) }.joined()
        return "\(kind.rawValue).maximum.evidence:\(digest)"
    }

    private func money(_ id: String, _ value: Money) throws -> AdvisorMetric {
        try AdvisorMetric(id: id, value: decimal(value.amount), unit: .money)
    }

    private func ratio(_ id: String, _ value: Decimal) throws -> AdvisorMetric {
        try AdvisorMetric(id: id, value: decimal(value), unit: .ratio)
    }

    private func count(_ id: String, _ value: Int) throws -> AdvisorMetric {
        try AdvisorMetric(id: id, value: String(value), unit: .count)
    }

    private func decimal(_ value: Decimal) -> String {
        var value = value
        return NSDecimalString(&value, Locale(identifier: "en_US_POSIX"))
    }
}
