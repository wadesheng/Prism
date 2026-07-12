import Foundation

enum AdvisorProposalResolver {
    struct Prepared: Sendable {
        let proposal: ActionPlanProposal?
        let taskIDs: Set<String>
    }

    static func prepare(
        ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone,
        build: (LedgerSnapshot, Date, TimeZone) throws -> ActionPlanProposal = {
            try ActionPlanProposalBuilder(timeZone: $2).build(
                ledger: $0,
                referenceDate: $1
            )
        }
    ) -> Prepared {
        guard let proposal = try? build(ledger, generatedAt, timeZone),
              proposal.sourceLedgerRevision == ledger.revision else {
            return Prepared(proposal: nil, taskIDs: [])
        }
        return Prepared(
            proposal: proposal,
            taskIDs: Set(proposal.tasks.map {
                "proposal:\(proposal.fingerprint):\($0.categorySnapshot.category.rawValue)"
            })
        )
    }

    static func resolve(
        proposalTaskID: String,
        ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone
    ) -> ActionPlanProposal? {
        resolve(
            proposalTaskID: proposalTaskID,
            prepared: prepare(
                ledger: ledger,
                generatedAt: generatedAt,
                timeZone: timeZone
            )
        )
    }

    static func resolve(
        proposalTaskID: String,
        prepared: Prepared
    ) -> ActionPlanProposal? {
        guard prepared.taskIDs.contains(proposalTaskID) else { return nil }
        return prepared.proposal
    }
}
