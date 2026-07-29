import Observation

@MainActor
@Observable
final class AnalysisEvidenceSession {
    private(set) var evidence = AnalysisEvidenceInput.empty
    private(set) var revision = 0

    func replaceEvidence(
        _ evidence: AnalysisEvidenceInput
    ) {
        guard self.evidence != evidence else { return }
        self.evidence = evidence
        revision += 1
    }

    func applyStressInput(
        _ input: StressTestInput
    ) throws {
        replaceEvidence(try AnalysisEvidenceInput(
            timeWeightedPeriods: evidence.timeWeightedPeriods,
            moneyWeightedCashFlows:
                evidence.moneyWeightedCashFlows,
            volatility: evidence.volatility,
            drawdown: evidence.drawdown,
            riskContribution: evidence.riskContribution,
            stressTest: input
        ))
    }

    func clear() {
        replaceEvidence(.empty)
    }
}
