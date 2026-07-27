import Foundation

final class AdvisorAnalysisEvidenceState: @unchecked Sendable {
    struct Selection: Sendable {
        let evidence: AnalysisEvidenceInput
        let referenceDate: Date
    }

    private let lock = NSLock()
    private var revision: Int?
    private var evidence = AnalysisEvidenceInput.empty
    private var referenceDate: Date?

    func replace(
        evidence: AnalysisEvidenceInput,
        ledgerRevision: Int,
        referenceDate: Date
    ) {
        lock.withLock {
            revision = ledgerRevision
            self.evidence = evidence
            self.referenceDate = referenceDate
        }
    }

    func selection(
        for ledger: LedgerSnapshot,
        generatedAt: Date
    ) -> Selection {
        lock.withLock {
            guard revision == ledger.revision,
                  let referenceDate,
                  referenceDate >= ledger.updatedAt,
                  referenceDate <= generatedAt else {
                return Selection(evidence: .empty, referenceDate: generatedAt)
            }
            return Selection(evidence: evidence, referenceDate: referenceDate)
        }
    }
}
