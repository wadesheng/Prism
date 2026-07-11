import CryptoKit
import Foundation

public enum ActionPlanProposalError: Error, Equatable, Sendable {
    case invalidReferenceDate
    case allocationPolicyMissing
    case rebalancingUnavailable
    case noOutOfRangeCategories
    case fingerprintFailed
}

public struct ActionPlanProposalTask: Identifiable, Equatable, Sendable {
    public var id: AssetCategory { categorySnapshot.category }
    public let categorySnapshot: ActionPlanCategorySnapshot
    public let priority: ActionPlanPriority

    public init(
        categorySnapshot: ActionPlanCategorySnapshot,
        priority: ActionPlanPriority
    ) {
        self.categorySnapshot = categorySnapshot
        self.priority = priority
    }
}

public struct ActionPlanProposal: Equatable, Sendable {
    public let fingerprint: String
    public let sourceLedgerRevision: Int
    public let reportingCurrency: Currency
    public let formulaVersion: String
    public let allocationPolicyID: UUID
    public let generatedAt: Date
    public let dataQuality: ActionPlanDataQualitySummary
    public let dataGaps: [ActionPlanDataGap]
    public let tasks: [ActionPlanProposalTask]
}

public struct ActionPlanProposalBuilder: Sendable {
    private let timeZone: TimeZone

    public init(timeZone: TimeZone) {
        self.timeZone = timeZone
    }

    public func build(
        ledger: LedgerSnapshot,
        referenceDate: Date
    ) throws -> ActionPlanProposal {
        guard BusinessDateValidator.isSupportedUTCInstant(referenceDate) else {
            throw ActionPlanProposalError.invalidReferenceDate
        }
        guard let policy = ledger.analysisInputState.allocationPolicy else {
            throw ActionPlanProposalError.allocationPolicyMissing
        }

        let report: DeterministicAnalysisReport
        do {
            report = try AnalysisPipeline().run(
                ledger: ledger,
                referenceDate: referenceDate,
                staleAfterDays: 7,
                evidence: .empty
            )
        } catch {
            throw ActionPlanProposalError.rebalancingUnavailable
        }
        guard case let .available(rebalancing) = report.portfolioAnalysis.rebalancing,
              case let .available(metrics) = rebalancing.outcome else {
            throw ActionPlanProposalError.rebalancingUnavailable
        }

        let tasks = try metrics.categories
            .filter { $0.status != .withinRange }
            .map { metric in
                ActionPlanProposalTask(
                    categorySnapshot: try ActionPlanCategorySnapshot(metric: metric),
                    priority: Self.priority(for: metric.weightDeviationFromTarget)
                )
            }
            .sorted(by: Self.taskPrecedes)
        guard !tasks.isEmpty else {
            throw ActionPlanProposalError.noOutOfRangeCategories
        }

        let quality = try Self.qualitySummary(report.snapshot.qualityIssues)
        var gaps: Set<ActionPlanDataGap> = [.executionEvidenceMissing]
        if report.snapshot.qualityIssues.contains(where: { $0.kind == .staleValuation }) {
            gaps.insert(.staleData)
        }
        if quality.criticalCount > 0 {
            gaps.insert(.criticalDataQuality)
        }
        let canonicalGaps = gaps.sorted { $0.rawValue < $1.rawValue }
        let fingerprint = try Self.fingerprint(
            revision: ledger.revision,
            currency: ledger.reportingCurrency,
            policyID: policy.id,
            formulaVersion: report.formulaVersion,
            tasks: tasks
        )
        _ = timeZone

        return ActionPlanProposal(
            fingerprint: fingerprint,
            sourceLedgerRevision: ledger.revision,
            reportingCurrency: ledger.reportingCurrency,
            formulaVersion: report.formulaVersion,
            allocationPolicyID: policy.id,
            generatedAt: referenceDate,
            dataQuality: quality,
            dataGaps: canonicalGaps,
            tasks: tasks
        )
    }

    private static func qualitySummary(
        _ issues: [DataQualityIssue]
    ) throws -> ActionPlanDataQualitySummary {
        try ActionPlanDataQualitySummary(
            criticalCount: issues.count { $0.severity == .critical },
            warningCount: issues.count { $0.severity == .warning },
            infoCount: issues.count { $0.severity == .info }
        )
    }

    private static func priority(for deviation: Decimal) -> ActionPlanPriority {
        let magnitude = deviation < .zero ? -deviation : deviation
        if magnitude >= Decimal(string: "0.15")! { return .critical }
        if magnitude >= Decimal(string: "0.10")! { return .high }
        if magnitude >= Decimal(string: "0.05")! { return .medium }
        return .low
    }

    private static func taskPrecedes(
        _ lhs: ActionPlanProposalTask,
        _ rhs: ActionPlanProposalTask
    ) -> Bool {
        let lhsRank = priorityRank(lhs.priority)
        let rhsRank = priorityRank(rhs.priority)
        if lhsRank != rhsRank { return lhsRank < rhsRank }
        return lhs.categorySnapshot.category.rawValue < rhs.categorySnapshot.category.rawValue
    }

    private static func priorityRank(_ priority: ActionPlanPriority) -> Int {
        switch priority {
        case .critical: 0
        case .high: 1
        case .medium: 2
        case .low: 3
        }
    }

    private struct FingerprintPayload: Codable {
        let sourceLedgerRevision: Int
        let reportingCurrency: Currency
        let allocationPolicyID: UUID
        let formulaVersion: String
        let tasks: [FingerprintTask]
    }

    private struct FingerprintTask: Codable {
        let snapshot: ActionPlanCategorySnapshot
        let priority: ActionPlanPriority
    }

    private static func fingerprint(
        revision: Int,
        currency: Currency,
        policyID: UUID,
        formulaVersion: String,
        tasks: [ActionPlanProposalTask]
    ) throws -> String {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(FingerprintPayload(
                sourceLedgerRevision: revision,
                reportingCurrency: currency,
                allocationPolicyID: policyID,
                formulaVersion: formulaVersion,
                tasks: tasks.map {
                    FingerprintTask(snapshot: $0.categorySnapshot, priority: $0.priority)
                }
            ))
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        } catch {
            throw ActionPlanProposalError.fingerprintFailed
        }
    }
}
