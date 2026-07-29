import Foundation
import Testing
@testable import Prism

private struct OnboardingFixedClock:
    AppClock
{
    let date: Date

    func now() -> Date {
        date
    }
}

private actor OnboardingFailOnceRepository:
    LedgerRepository
{
    private var snapshot: LedgerSnapshot
    private var remainingFailures = 1
    private var saveAttempts = 0
    private var saved: [LedgerSnapshot] = []

    init(snapshot: LedgerSnapshot) {
        self.snapshot = snapshot
    }

    func load() async throws
        -> LedgerSnapshot
    {
        snapshot
    }

    func save(
        _ proposed: LedgerSnapshot,
        expectedRevision: Int
    ) async throws {
        saveAttempts += 1
        guard snapshot.revision
                == expectedRevision else {
            throw LedgerRepositoryError
                .staleRevision(
                    current:
                        snapshot.revision,
                    attempted:
                        expectedRevision
                )
        }
        guard remainingFailures == 0 else {
            remainingFailures -= 1
            throw LedgerRepositoryError
                .saveFailed
        }
        snapshot = proposed
        saved.append(proposed)
    }

    func state() -> LedgerSnapshot {
        snapshot
    }

    func attempts() -> Int {
        saveAttempts
    }

    func saves() -> [LedgerSnapshot] {
        saved
    }
}

@Suite("OnboardingProgressTests")
struct OnboardingProgressTests {
    private let date = Date(
        timeIntervalSince1970: 1_800_000_000
    )

    @Test(
        "Manual asset entry creates an unassigned asset and matching valuation"
    )
    func assetEntry() throws {
        var draft = OnboardingManualDraft()
        draft.name = "工资卡余额"
        draft.amount = "210,000.25"
        draft.currency = .cny
        draft.assetCategory = .cash
        draft.valuationDate = date

        let entry = try draft.buildAssetEntry()
        let expectedValue = try Money(
            210_000.25,
            currency: .cny
        )

        #expect(entry.asset.accountID == nil)
        #expect(entry.asset.name == "工资卡余额")
        #expect(
            entry.valuation.assetID
                == entry.asset.id
        )
        #expect(
            entry.valuation.value
                == expectedValue
        )
        #expect(entry.valuation.asOf == date)
    }

    @Test(
        "Manual liability entry requires no account and never guesses interest"
    )
    func liabilityEntry() throws {
        var draft = OnboardingManualDraft()
        draft.entryKind = .liability
        draft.name = "信用卡待还"
        draft.amount = "3800"
        draft.currency = .cny
        draft.liabilityKind = .creditCard

        let liability =
            try draft.buildLiability()

        #expect(liability.name == "信用卡待还")
        #expect(liability.balance.amount == 3_800)
        #expect(
            liability.annualInterestRate == .zero
        )
    }

    @Test(
        "Invalid manual input retains the draft and yields an actionable error"
    )
    func invalidEntry() {
        var draft = OnboardingManualDraft()
        draft.name = "现金"
        draft.amount = "-1"
        let original = draft

        #expect(
            throws:
                OnboardingManualDraftError
                    .invalidAmount
        ) {
            try draft.buildAssetEntry()
        }
        #expect(draft == original)
    }

    @Test(
        "Encrypted-ledger payload round trips the exact onboarding step and draft"
    )
    func snapshotRoundTrip() throws {
        var manual = OnboardingManualDraft()
        manual.name = "中断后保留"
        manual.amount = "12345"
        manual.currency = .usd
        let progress = OnboardingProgress(
            step: 2,
            reportingCurrency: .hkd,
            path: .manual,
            manualDraft: manual
        )
        let snapshot = try makeSnapshot(
            progress: progress,
            revision: 7
        )

        let data = try JSONEncoder()
            .encode(snapshot)
        let restored = try JSONDecoder()
            .decode(
                LedgerSnapshot.self,
                from: data
            )

        #expect(
            restored.onboardingProgress
                == progress
        )
        #expect(restored.revision == 7)
    }

    @Test(
        "Older snapshots without onboarding state remain compatible"
    )
    func legacySnapshot() throws {
        let snapshot = try makeSnapshot(
            progress: nil,
            revision: 2
        )
        let encoded = try JSONEncoder()
            .encode(snapshot)
        var object = try #require(
            JSONSerialization.jsonObject(
                with: encoded
            ) as? [String: Any]
        )
        object.removeValue(
            forKey: "onboardingProgress"
        )
        let legacy = try JSONSerialization
            .data(withJSONObject: object)

        let restored = try JSONDecoder()
            .decode(
                LedgerSnapshot.self,
                from: legacy
            )

        #expect(
            restored.onboardingProgress == nil
        )
    }

    @Test(
        "Progress can resume and completion clears it without creating risk data"
    )
    @MainActor
    func storeLifecycle() async throws {
        let initial = try makeSnapshot(
            progress: nil,
            revision: 0
        )
        let repository =
            InMemoryLedgerRepository(
                snapshot: initial
            )
        let store = AppStore(
            repository: repository
        )
        await store.load()
        var manual = OnboardingManualDraft()
        manual.name = "未完成输入"
        manual.amount = "8800"
        let progress = OnboardingProgress(
            step: 2,
            path: .manual,
            manualDraft: manual
        )

        #expect(
            await store.setOnboardingProgress(
                progress
            )
        )
        #expect(
            store.snapshot?
                .onboardingProgress == progress
        )
        #expect(
            await store.completeOnboarding(
                reportingCurrency: .usd
            )
        )
        #expect(
            store.snapshot?
                .onboardingProgress == nil
        )
        #expect(
            store.snapshot?
                .analysisInputState
                .riskProfileVersion == nil
        )
    }

    @Test(
        "Manual asset and step three fail atomically, then the same durable draft retries after reopen without duplicates"
    )
    @MainActor
    func manualAssetAtomicRetryAfterReopen()
        async throws
    {
        var draft = OnboardingManualDraft()
        draft.name = "应急现金"
        draft.amount = "210000"
        draft.currency = .cny
        draft.assetCategory = .cash
        draft.valuationDate = date
        let entryProgress =
            OnboardingProgress(
                step: 2,
                reportingCurrency: .cny,
                path: .manual,
                manualDraft: draft
            )
        var completedProgress =
            entryProgress
        completedProgress.step = 3
        let original = try makeSnapshot(
            progress: entryProgress,
            revision: 4
        )
        let repository =
            OnboardingFailOnceRepository(
                snapshot: original
            )
        let firstSession = AppStore(
            repository: repository,
            clock: OnboardingFixedClock(
                date: date
            )
        )
        await firstSession.load()
        let firstEntry =
            try draft.buildAssetEntry()

        #expect(
            await firstSession
                .addOnboardingAsset(
                    firstEntry.asset,
                    initialValuation:
                        firstEntry.valuation,
                    advancingTo:
                        completedProgress
                ) == false
        )
        #expect(
            firstSession.lastError
                == .repository(.saveFailed)
        )
        #expect(firstSession.snapshot == original)
        #expect(
            await repository.state()
                == original
        )

        let reopened = AppStore(
            repository: repository,
            clock: OnboardingFixedClock(
                date: date
            )
        )
        await reopened.load()
        let resumedDraft = try #require(
            reopened.snapshot?
                .onboardingProgress?
                .manualDraft
        )
        #expect(resumedDraft == draft)
        let retryEntry =
            try resumedDraft.buildAssetEntry()

        #expect(
            await reopened
                .addOnboardingAsset(
                    retryEntry.asset,
                    initialValuation:
                        retryEntry.valuation,
                    advancingTo:
                        completedProgress
                )
        )
        #expect(
            reopened.snapshot?
                .portfolio.assets
                == [retryEntry.asset]
        )
        #expect(
            reopened.snapshot?
                .portfolio.valuations
                == [retryEntry.valuation]
        )
        #expect(
            reopened.snapshot?
                .onboardingProgress
                == completedProgress
        )
        #expect(
            reopened.snapshot?
                .reportingCurrency == .cny
        )
        #expect(
            reopened.snapshot?.revision == 5
        )
        #expect(
            await repository.attempts() == 2
        )
        #expect(
            await repository.saves().count
                == 1
        )
    }

    @Test(
        "Manual liability, its balance observation, and step three use one atomic save"
    )
    @MainActor
    func manualLiabilityIsAtomic()
        async throws
    {
        var draft = OnboardingManualDraft()
        draft.entryKind = .liability
        draft.name = "信用卡待还"
        draft.amount = "3800"
        draft.currency = .cny
        draft.liabilityKind = .creditCard
        let entryProgress =
            OnboardingProgress(
                step: 2,
                reportingCurrency: .cny,
                path: .manual,
                manualDraft: draft
            )
        var completedProgress =
            entryProgress
        completedProgress.step = 3
        let original = try makeSnapshot(
            progress: entryProgress,
            revision: 8
        )
        let repository =
            InMemoryLedgerRepository(
                snapshot: original
            )
        let store = AppStore(
            repository: repository,
            clock: OnboardingFixedClock(
                date: date
            )
        )
        await store.load()
        let liability =
            try draft.buildLiability()

        #expect(
            await store
                .addOnboardingLiability(
                    liability,
                    advancingTo:
                        completedProgress
                )
        )
        #expect(
            store.snapshot?
                .portfolio.liabilities
                == [liability]
        )
        #expect(
            store.snapshot?
                .liabilityBalanceHistory
                .observations.count == 1
        )
        #expect(
            store.snapshot?
                .liabilityBalanceHistory
                .observations.first?
                .liabilityID == liability.id
        )
        #expect(
            store.snapshot?
                .onboardingProgress
                == completedProgress
        )
        #expect(store.snapshot?.revision == 9)
    }

    @Test(
        "Reporting currency and step two fail atomically, then retry from the same reopened checkpoint"
    )
    @MainActor
    func reportingCurrencyAtomicRetryAfterReopen()
        async throws
    {
        let originalProgress =
            OnboardingProgress(
                step: 1,
                reportingCurrency: .cny,
                path: .manual
            )
        var nextProgress =
            originalProgress
        nextProgress.step = 2
        nextProgress.reportingCurrency = .usd
        let original = try makeSnapshot(
            progress: originalProgress,
            revision: 12
        )
        let repository =
            OnboardingFailOnceRepository(
                snapshot: original
            )
        let firstSession = AppStore(
            repository: repository,
            clock: OnboardingFixedClock(
                date: date
            )
        )
        await firstSession.load()

        #expect(
            await firstSession
                .applyOnboardingReportingCurrency(
                    .usd,
                    advancingTo:
                        nextProgress
                ) == false
        )
        #expect(firstSession.snapshot == original)
        #expect(
            await repository.state()
                == original
        )

        let reopened = AppStore(
            repository: repository,
            clock: OnboardingFixedClock(
                date: date
            )
        )
        await reopened.load()
        #expect(reopened.snapshot == original)

        #expect(
            await reopened
                .applyOnboardingReportingCurrency(
                    .usd,
                    advancingTo:
                        nextProgress
                )
        )
        #expect(
            reopened.snapshot?
                .reportingCurrency == .usd
        )
        #expect(
            reopened.snapshot?
                .onboardingProgress
                == nextProgress
        )
        #expect(
            reopened.snapshot?
                .portfolio == original.portfolio
        )
        #expect(
            reopened.snapshot?.revision == 13
        )
        #expect(
            await repository.attempts() == 2
        )
        #expect(
            await repository.saves().count
                == 1
        )
    }

    @Test(
        "Cancelling snapshot import keeps step two durable and reopening resumes the import path"
    )
    @MainActor
    func cancelledImportReopensAtImportStep()
        async throws
    {
        let initial = try makeSnapshot(
            progress: nil,
            revision: 0
        )
        let repository =
            InMemoryLedgerRepository(
                snapshot: initial
            )
        let firstSession = AppStore(
            repository: repository
        )
        await firstSession.load()
        let importStep = OnboardingProgress(
            step: 2,
            reportingCurrency: .cny,
            path: .importSnapshot
        )

        #expect(
            await firstSession
                .setOnboardingProgress(
                    importStep
                )
        )
        let revisionBeforeCancellation =
            try #require(
                firstSession.snapshot
            ).revision

        #expect(
            AssetImportView
                .dismissalDecision(
                    isWorking: false
                ) == .allow
        )
        let dismissalMessage =
            OnboardingView
                .importDismissalMessage(
                    for: importStep
                )
        #expect(
            dismissalMessage
                == "导入已关闭，首次设置仍停留在导入步骤；已保存的财务数据不会丢失，可重新打开继续。"
        )

        let reopened = AppStore(
            repository: repository
        )
        await reopened.load()

        #expect(
            reopened.snapshot?
                .onboardingProgress
                == importStep
        )
        #expect(
            reopened.snapshot?
                .importHistory.batches
                .isEmpty == true
        )
        #expect(
            reopened.snapshot?
                .revision
                == revisionBeforeCancellation
        )
    }

    @Test(
        "Import dismissal only reports recovery while the import step is incomplete"
    )
    @MainActor
    func importDismissalRecoveryMessage() {
        #expect(
            OnboardingView
                .importDismissalMessage(
                    for:
                        OnboardingProgress(
                            step: 2,
                            path:
                                .importSnapshot
                        )
                )
                == "导入已关闭，首次设置仍停留在导入步骤；已保存的财务数据不会丢失，可重新打开继续。"
        )
        #expect(
            OnboardingView
                .importDismissalMessage(
                    for:
                        OnboardingProgress(
                            step: 3,
                            path:
                                .importSnapshot
                        )
                ) == nil
        )
        #expect(
            OnboardingView
                .importDismissalMessage(
                    for:
                        OnboardingProgress(
                            step: 2,
                            path: .manual
                        )
                ) == nil
        )
    }

    @Test(
        "Draft persistence failure remains actionable until the same or newer draft is saved"
    )
    func draftPersistenceRecoveryState() {
        var draft = OnboardingProgress(
            step: 2,
            path: .manual
        )
        draft.manualDraft.name =
            "窗口内仍保留"
        var state =
            OnboardingDraftPersistenceState()

        state.recordFailure(for: draft)

        #expect(
            state.unsavedProgress == draft
        )
        #expect(
            state.message
                == "当前窗口内的草稿仍然保留，但尚未持久化到本地账本。请点击“重试保存”；保存成功前关闭此窗口可能丢失这些更改。"
        )

        var newerDraft = draft
        newerDraft.manualDraft.amount =
            "210000"
        state.recordSuccess(
            saved: newerDraft
        )

        #expect(
            state.unsavedProgress == nil
        )
        #expect(state.message == nil)
    }

    private func makeSnapshot(
        progress: OnboardingProgress?,
        revision: Int
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: date
            ),
            reportingCurrency: .cny,
            onboardingProgress: progress,
            revision: revision,
            updatedAt: date
        )
    }
}
