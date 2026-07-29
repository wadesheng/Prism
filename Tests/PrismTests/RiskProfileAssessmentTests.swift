import Foundation
import Testing
@testable import Prism

@Suite("RiskProfileAssessmentTests")
struct RiskProfileAssessmentTests {
    private let referenceDate = Date(
        timeIntervalSince1970: 1_700_000_000
    )

    @Test(
        "A new assessment has no preselected or default scores"
    )
    func noDefaults() {
        let draft = ScenarioRiskProfileDraft()

        #expect(!draft.isComplete)
        #expect(draft.capacity == nil)
        #expect(draft.willingness == nil)
        #expect(draft.horizon == nil)
        #expect(draft.liquidity == nil)
        #expect(draft.maximumDrawdown == nil)
        #expect(throws: Error.self) {
            try draft.build(effectiveAt: Date())
        }
    }

    @Test(
        "Scenario answers create an explicit versioned profile"
    )
    func scenarioMapping() throws {
        let effectiveAt = Date(
            timeIntervalSince1970:
                1_800_000_000
        )
        let draft = ScenarioRiskProfileDraft(
            capacity: .strong,
            willingness: .preserve,
            horizon: .long,
            liquidity: .medium,
            maximumDrawdown: 0.15
        )

        let profile = try draft.build(
            effectiveAt: effectiveAt
        )

        #expect(draft.isComplete)
        #expect(
            profile.questionnaireVersion
                == "prism-scenario-v2"
        )
        #expect(profile.effectiveAt == effectiveAt)
        #expect(profile.riskCapacityScore == 85)
        #expect(
            profile.riskWillingnessScore == 20
        )
        #expect(
            profile.investmentHorizonYears == 20
        )
        #expect(profile.liquidityNeedScore == 50)
        #expect(
            profile.maximumAcceptableDrawdown
                == 0.15
        )
    }

    @Test(
        "Each completed reassessment receives a new immutable identity"
    )
    func versionIdentity() throws {
        let draft = ScenarioRiskProfileDraft(
            capacity: .steady,
            willingness: .rebalance,
            horizon: .medium,
            liquidity: .low,
            maximumDrawdown: 0.2
        )

        let first = try draft.build(
            effectiveAt: Date(
                timeIntervalSince1970:
                    1_800_000_000
            )
        )
        let second = try draft.build(
            effectiveAt: Date(
                timeIntervalSince1970:
                    1_800_000_100
            )
        )

        #expect(first.id != second.id)
        #expect(
            first.questionnaireVersion
                == second.questionnaireVersion
        )
    }

    @Test(
        "Cancelling a completed draft does not save it or block local analysis"
    )
    @MainActor
    func cancellationIsEphemeral() async throws {
        let initial = try snapshot()
        let store = AppStore(
            repository:
                InMemoryLedgerRepository(
                    snapshot: initial
                )
        )
        await store.load()
        let cancelledDraft =
            ScenarioRiskProfileDraft(
                capacity: .steady,
                willingness: .rebalance,
                horizon: .medium,
                liquidity: .medium,
                maximumDrawdown: 0.2
            )

        #expect(cancelledDraft.isComplete)
        #expect(
            try riskAssessmentSource()
                .contains(
                    "Button(\"取消\") { dismiss() }"
                )
        )
        #expect(
            store.snapshot?
                .analysisInputState
                .riskProfileVersion == nil
        )

        let current = try #require(
            store.snapshot
        )
        let report = try AnalysisPipeline().run(
            ledger: current,
            referenceDate: referenceDate,
            staleAfterDays: 30,
            evidence: .empty
        )
        #expect(
            report.snapshot.portfolioInput
                .analysisInputState
                .riskProfileVersion == nil
        )
        let expectedNetWorth = try Money(
            210_000,
            currency: .cny
        )
        #expect(
            DashboardPresenter().present(
                current,
                referenceDate: referenceDate
            ).netWorth
                == .available(expectedNetWorth)
        )
    }

    @Test(
        "Completed and updated assessments replace the current profile with new immutable versions"
    )
    @MainActor
    func completedVersionUpdates() async throws {
        let store = AppStore(
            repository:
                InMemoryLedgerRepository(
                    snapshot: try snapshot()
                )
        )
        await store.load()
        let first = try ScenarioRiskProfileDraft(
            capacity: .limited,
            willingness: .preserve,
            horizon: .short,
            liquidity: .high,
            maximumDrawdown: 0.1
        ).build(effectiveAt: referenceDate)

        #expect(
            await store
                .setRiskProfileVersion(first)
        )
        #expect(
            store.snapshot?
                .analysisInputState
                .riskProfileVersion == first
        )

        let updated = try ScenarioRiskProfileDraft(
            capacity: .strong,
            willingness: .hold,
            horizon: .long,
            liquidity: .low,
            maximumDrawdown: 0.3
        ).build(
            effectiveAt:
                referenceDate
                .addingTimeInterval(60)
        )

        #expect(
            await store
                .setRiskProfileVersion(updated)
        )
        #expect(updated.id != first.id)
        #expect(
            store.snapshot?
                .analysisInputState
                .riskProfileVersion == updated
        )
        #expect(
            store.snapshot?
                .analysisInputState
                .riskProfileVersion?
                .questionnaireVersion
                == "prism-scenario-v2"
        )
    }

    @Test(
        "Legacy ledger JSON preserves an existing risk profile without forcing reassessment"
    )
    func legacyRiskProfileMigration() throws {
        let legacyProfile =
            try RiskProfileVersion(
                id: UUID(
                    uuidString:
                        "73000000-0000-0000-0000-000000000001"
                )!,
                questionnaireVersion:
                    "risk-v1",
                effectiveAt: referenceDate,
                riskCapacityScore: 62,
                riskWillingnessScore: 48,
                investmentHorizonYears: 12,
                liquidityNeedScore: 35,
                maximumAcceptableDrawdown:
                    0.25
            )
        let state = try AnalysisInputState(
            riskProfileVersion:
                legacyProfile
        )
        let encoded = try JSONEncoder()
            .encode(
                snapshot(
                    analysisInputState:
                        state
                )
            )
        var object = try #require(
            JSONSerialization.jsonObject(
                with: encoded
            ) as? [String: Any]
        )
        object.removeValue(
            forKey:
                "onboardingProgress"
        )
        object.removeValue(
            forKey:
                "financialReviewSessionHistory"
        )
        object.removeValue(
            forKey:
                "monthEndBaselineHistory"
        )

        let migrated = try JSONDecoder()
            .decode(
                LedgerSnapshot.self,
                from:
                    JSONSerialization.data(
                        withJSONObject:
                            object
                    )
            )

        #expect(
            migrated.analysisInputState
                .riskProfileVersion
                == legacyProfile
        )
        #expect(
            migrated.analysisInputState
                .riskProfileVersion?
                .questionnaireVersion
                == "risk-v1"
        )
    }

    private func snapshot(
        analysisInputState:
            AnalysisInputState = .empty
    ) throws -> LedgerSnapshot {
        let asset = try Asset(
            id: UUID(
                uuidString:
                    "73000000-0000-0000-0000-000000000011"
            )!,
            name: "本地应急储备",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let valuation = try Valuation(
            id: UUID(
                uuidString:
                    "73000000-0000-0000-0000-000000000012"
            )!,
            assetID: asset.id,
            value: Money(
                210_000,
                currency: .cny
            ),
            asOf: referenceDate,
            source: "风险画像验收",
            method: .manual
        )
        return try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [asset],
                valuations: [valuation]
            ),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate:
                        referenceDate
                ),
            reportingCurrency: .cny,
            analysisInputState:
                analysisInputState,
            revision: 1,
            updatedAt: referenceDate
        )
    }

    private func riskAssessmentSource()
        throws -> String
    {
        try String(
            contentsOf:
                repositoryRoot
                .appendingPathComponent(
                    "Sources/Prism/Features/Planning/RiskProfileAssessmentView.swift"
                ),
            encoding: .utf8
        )
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
