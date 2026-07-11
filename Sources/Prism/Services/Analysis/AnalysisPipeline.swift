import Foundation

public struct AnalysisPipeline: Sendable {
    public init() {}

    public func makeSnapshot(
        ledger: LedgerSnapshot,
        referenceDate: Date,
        staleAfterDays: Int,
        evidence: AnalysisEvidenceInput
    ) throws -> AnalysisSnapshot {
        try AnalysisSnapshot(
            ledger: ledger,
            referenceDate: referenceDate,
            staleAfterDays: staleAfterDays,
            evidence: evidence
        )
    }

    public func analyze(_ snapshot: AnalysisSnapshot) -> DeterministicAnalysisReport {
        DeterministicAnalysisReport(snapshot: snapshot)
    }

    public func run(
        ledger: LedgerSnapshot,
        referenceDate: Date,
        staleAfterDays: Int,
        evidence: AnalysisEvidenceInput
    ) throws -> DeterministicAnalysisReport {
        analyze(
            try makeSnapshot(
                ledger: ledger,
                referenceDate: referenceDate,
                staleAfterDays: staleAfterDays,
                evidence: evidence
            )
        )
    }
}
