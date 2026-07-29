import Foundation
import Testing
@testable import Prism

private struct FinancialReviewFixedClock:
    AppClock {
    let value: Date
    func now() -> Date { value }
}

private actor FinancialReviewRepository:
    LedgerRepository {
    private var value: LedgerSnapshot

    init(_ value: LedgerSnapshot) {
        self.value = value
    }

    func load() async throws
        -> LedgerSnapshot {
        value
    }

    func save(
        _ snapshot: LedgerSnapshot,
        expectedRevision: Int
    ) async throws {
        guard value.revision
                == expectedRevision else {
            throw LedgerRepositoryError
                .staleRevision(
                    current: value.revision,
                    attempted:
                        expectedRevision
                )
        }
        value = snapshot
    }
}

@Suite("Financial review session")
struct FinancialReviewSessionTests {
    @Test("A period with no due facts can be recorded as an immediately completed review")
    func emptyCompletedScope() throws {
        let session =
            try FinancialReviewSession(
                period: try period(),
                initialAccountIDs: [],
                sourceLedgerRevision: 2,
                status: .completed,
                startedAt: instant
            )
        let progress = session.progress(
            reconciledAccountIDs: []
        )

        #expect(progress.totalCount == 0)
        #expect(progress.isComplete)
        #expect(
            throws:
                FinancialReviewSessionError
                .emptyScope
        ) {
            try FinancialReviewSession(
                period: try period(),
                initialAccountIDs: [],
                sourceLedgerRevision: 2,
                status: .inProgress,
                startedAt: instant
            )
        }
    }

    @Test("Starting a period with no due facts records one completed confirmation")
    @MainActor
    func storeCompletesEmptyScope() async throws {
        let initial = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: instant
                ),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: instant
        )
        let store = AppStore(
            repository:
                FinancialReviewRepository(
                    initial
                ),
            clock: FinancialReviewFixedClock(
                value: instant
            )
        )
        await store.load()
        let reviewPeriod = try period()

        #expect(
            await store.startFinancialReview(
                period: reviewPeriod,
                timeZone:
                    TimeZone(
                        secondsFromGMT: 0
                    )!
            )
        )
        let completed = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.last
        )
        #expect(completed.status == .completed)
        #expect(
            store.snapshot?
                .financialReviewProgress(
                    for: completed
                ).totalCount == 0
        )
        let revision =
            try #require(
                store.snapshot?.revision
            )
        #expect(
            await store.startFinancialReview(
                period: reviewPeriod,
                timeZone:
                    TimeZone(
                        secondsFromGMT: 0
                    )!
            )
        )
        #expect(
            store.snapshot?.revision
                == revision
        )
    }

    @Test("Store rejects a review period ending after today")
    @MainActor
    func storeRejectsFuturePeriod() async throws {
        let initial = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: instant
                ),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: instant
        )
        let store = AppStore(
            repository:
                FinancialReviewRepository(
                    initial
                ),
            clock: FinancialReviewFixedClock(
                value: instant
            )
        )
        await store.load()
        let future = try FinancialReviewPeriod(
            start: FinancialDate(
                year: 2026,
                month: 7,
                day: 1
            ),
            end: FinancialDate(
                year: 2026,
                month: 8,
                day: 2
            )
        )

        #expect(
            !(await store.startFinancialReview(
                period: future,
                timeZone:
                    TimeZone(
                        secondsFromGMT: 0
                    )!
            ))
        )
        #expect(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.isEmpty == true
        )
    }

    @Test("One period has at most one open session and pause resumes identity")
    func uniqueOpenSessionPerPeriod() throws {
        let accountID = UUID()
        let period = try period()
        let session = try FinancialReviewSession(
            id: UUID(),
            period: period,
            initialAccountIDs: [accountID],
            sourceLedgerRevision: 4,
            status: .inProgress,
            startedAt: instant,
            selectedAccountID: accountID
        )
        let paused = try session.pausing(
            at: instant.addingTimeInterval(60)
        )
        let resumed = try paused.resuming(
            at: instant.addingTimeInterval(120)
        )

        #expect(paused.status == .paused)
        #expect(resumed.status == .inProgress)
        #expect(resumed.id == session.id)
        #expect(resumed.selectedAccountID == accountID)
        #expect(throws: FinancialReviewSessionError.self) {
            try FinancialReviewSessionHistory(
                sessions: [session, resumed]
            )
        }
    }

    @Test("All open periods remain selectable in the reminder center")
    func allOpenPeriodsRemainVisible() throws {
        let first = try FinancialReviewSession(
            period: try period(),
            initialAccountIDs: [UUID()],
            sourceLedgerRevision: 4,
            status: .inProgress,
            startedAt: instant
        )
        let second = try FinancialReviewSession(
            period: FinancialReviewPeriod(
                start: FinancialDate(
                    year: 2026,
                    month: 6,
                    day: 1
                ),
                end: FinancialDate(
                    year: 2026,
                    month: 6,
                    day: 30
                )
            ),
            initialAccountIDs: [UUID()],
            sourceLedgerRevision: 5,
            status: .paused,
            startedAt:
                instant.addingTimeInterval(
                    60
                )
        )

        let displayed =
            FinancialReviewSessionPresentation
                .sessionsForDisplay(
                    [second, first]
                )

        #expect(displayed.map(\.id) == [
            second.id, first.id,
        ])
    }

    @Test("Progress comes only from new reconciliation evidence or explicit fact confirmation")
    func evidenceDerivedProgress() throws {
        let first = UUID()
        let second = UUID()
        let session = try FinancialReviewSession(
            period: try period(),
            initialAccountIDs: [first, second],
            sourceLedgerRevision: 10,
            status: .inProgress,
            startedAt: instant,
            selectedAccountID: first
        )
        let initial = session.progress(
            reconciledAccountIDs: []
        )
        #expect(initial.completedCount == 0)
        #expect(
            initial.remainingAccountIDs
                == [first, second].sorted {
                    $0.uuidString < $1.uuidString
                }
        )

        let confirmed = try session.confirmingFact(
            accountID: first,
            evidenceLedgerRevision: 11,
            confirmedAt: instant.addingTimeInterval(30)
        )
        let partial = confirmed.progress(
            reconciledAccountIDs: [second]
        )
        #expect(partial.completedCount == 2)
        #expect(partial.totalCount == 2)
        #expect(partial.isComplete)
        #expect(confirmed.confirmations.count == 1)
    }

    @Test("Mixed scope remains partial until account, asset, and liability evidence all exist")
    func mixedScopeEvidence() throws {
        let accountID = UUID()
        let assetID = UUID()
        let liabilityID = UUID()
        let session = try FinancialReviewSession(
            period: try period(),
            initialAccountIDs: [accountID],
            initialAssetIDs: [assetID],
            initialLiabilityIDs:
                [liabilityID],
            sourceLedgerRevision: 20,
            status: .inProgress,
            startedAt: instant
        )
        let accountDone =
            session.progress(
                reconciledAccountIDs:
                    [accountID]
            )
        #expect(
            accountDone.completedCount == 1
        )
        #expect(
            accountDone.remainingAssetIDs
                == [assetID]
        )
        #expect(
            accountDone
                .remainingLiabilityIDs
                == [liabilityID]
        )
        #expect(!accountDone.isComplete)

        let complete = session.progress(
            reconciledAccountIDs:
                [accountID],
            valuedAssetIDs: [assetID],
            observedLiabilityIDs:
                [liabilityID]
        )
        #expect(complete.completedCount == 3)
        #expect(complete.isComplete)
    }

    @Test("History round-trips and legacy ledgers migrate to an empty history")
    func persistenceAndMigration() throws {
        let fixture = try PreviewData.sampleSnapshot()
        let account = try Account(
            name: "工资卡",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility:
                .immediatelyAvailable
        )
        let session = try FinancialReviewSession(
            period: try period(),
            initialAccountIDs: [account.id],
            sourceLedgerRevision:
                fixture.revision,
            status: .paused,
            startedAt: instant
        )
        let history =
            try FinancialReviewSessionHistory(
                sessions: [session]
            )
        let snapshot = try LedgerSnapshot(
            portfolio: fixture.portfolio,
            exchangeRateBook:
                fixture.exchangeRateBook,
            reportingCurrency:
                fixture.reportingCurrency,
            analysisInputState:
                fixture.analysisInputState,
            financialReviewSessionHistory:
                history,
            institutions:
                fixture.institutions,
            accounts: [account],
            revision: fixture.revision,
            updatedAt: max(
                fixture.updatedAt,
                instant
            )
        )
        let encoded = try JSONEncoder().encode(
            snapshot
        )
        let restored = try JSONDecoder().decode(
            LedgerSnapshot.self,
            from: encoded
        )
        #expect(
            restored
                .financialReviewSessionHistory
                == history
        )

        var legacy = try #require(
            JSONSerialization.jsonObject(
                with: encoded
            ) as? [String: Any]
        )
        legacy.removeValue(
            forKey:
                "financialReviewSessionHistory"
        )
        let legacyData =
            try JSONSerialization.data(
                withJSONObject: legacy
            )
        let migrated = try JSONDecoder()
            .decode(
                LedgerSnapshot.self,
                from: legacyData
            )
        #expect(
            migrated
                .financialReviewSessionHistory
                == .empty
        )

        let backup = try PrismBackupService(
            iterations: 100_000
        ).seal(
            snapshot: snapshot,
            passphrase: "review-session",
            exportedAt: snapshot.updatedAt
        )
        #expect(
            try PrismBackupService(
                iterations: 100_000
            ).open(
                backup,
                passphrase: "review-session"
            ).snapshot
                .financialReviewSessionHistory
                == history
        )
        let readable =
            try ReadableLedgerExportService()
                .json(
                    snapshot: snapshot,
                    advisorReportHistory: [],
                    exportedAt:
                        snapshot.updatedAt
                )
        #expect(
            try ReadableLedgerExportService()
                .decodeJSON(readable)
                .snapshot
                .financialReviewSessionHistory
                == history
        )
        let csv =
            try ReadableLedgerExportService()
                .csv(snapshot: snapshot)
        let csvText = try #require(
            String(
                data: csv,
                encoding: .utf8
            )
        )
        #expect(
            !csvText.split(
                separator: "\n"
            ).contains {
                $0.hasPrefix(
                    "\"financialReviewSession\""
                )
            }
        )
    }

    @Test(
        "Session collections reject oversized payloads while legacy optional arrays still decode empty"
    )
    func boundedSessionCollections()
        throws
    {
        let accountID = UUID()
        let session = try
            FinancialReviewSession(
                period: try period(),
                initialAccountIDs:
                    [accountID],
                sourceLedgerRevision: 4,
                status: .inProgress,
                startedAt: instant
            )
        let encoded = try JSONEncoder()
            .encode(session)
        let original = try #require(
            JSONSerialization
                .jsonObject(
                    with: encoded
                ) as? [String: Any]
        )
        let limits: [(String, Int)] = [
            (
                "initialAccountIDs",
                FinancialReviewSession
                    .maximumAccountCount
            ),
            (
                "initialAssetIDs",
                FinancialReviewSession
                    .maximumAssetCount
            ),
            (
                "initialLiabilityIDs",
                FinancialReviewSession
                    .maximumLiabilityCount
            ),
            (
                "sourceValuationIDs",
                FinancialReviewSession
                    .maximumSourceValuationCount
            ),
            (
                "sourceLiabilityObservationIDs",
                FinancialReviewSession
                    .maximumSourceLiabilityObservationCount
            ),
            (
                "confirmations",
                FinancialReviewSession
                    .maximumConfirmationCount
            ),
        ]
        for (key, limit) in limits {
            var oversized = original
            let values: [Any]
            if key == "confirmations" {
                values = Array(
                    repeating: NSNull(),
                    count: limit + 1
                )
            } else {
                values = Array(
                    repeating:
                        UUID().uuidString,
                    count: limit + 1
                )
            }
            oversized[key] = values
            let data = try JSONSerialization
                .data(
                    withJSONObject:
                        oversized
                )
            #expect(
                throws: DecodingError.self
            ) {
                try JSONDecoder().decode(
                    FinancialReviewSession
                        .self,
                    from: data
                )
            }
        }

        #expect(
            throws:
                FinancialReviewSessionError
                    .collectionLimitExceeded
        ) {
            try FinancialReviewSession(
                period: try period(),
                initialAccountIDs:
                    Array(
                        repeating: accountID,
                        count:
                            FinancialReviewSession
                                .maximumAccountCount
                                + 1
                    ),
                sourceLedgerRevision: 4,
                status: .inProgress,
                startedAt: instant
            )
        }

        var legacy = original
        for key in [
            "initialAssetIDs",
            "initialLiabilityIDs",
            "sourceValuationIDs",
            "sourceLiabilityObservationIDs",
        ] {
            legacy.removeValue(
                forKey: key
            )
        }
        let legacyData = try JSONSerialization
            .data(withJSONObject: legacy)
        let restored = try JSONDecoder()
            .decode(
                FinancialReviewSession.self,
                from: legacyData
            )
        #expect(
            restored.initialAssetIDs.isEmpty
        )
        #expect(
            restored.initialLiabilityIDs
                .isEmpty
        )
        #expect(
            restored.sourceValuationIDs
                .isEmpty
        )
        #expect(
            restored
                .sourceLiabilityObservationIDs
                .isEmpty
        )
    }

    @Test("Ledger restore carries review sessions and interrupted onboarding")
    @MainActor
    func restoreCarriesReviewAndOnboarding()
        async throws
    {
        let account = try Account(
            name: "待恢复账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility:
                .immediatelyAvailable
        )
        let session =
            try FinancialReviewSession(
                period: try period(),
                initialAccountIDs:
                    [account.id],
                sourceLedgerRevision: 8,
                status: .paused,
                startedAt: instant
            )
        let progress = OnboardingProgress(
            step: 2,
            path: .importSnapshot
        )
        let imported = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: instant
                ),
            reportingCurrency: .cny,
            financialReviewSessionHistory:
                FinancialReviewSessionHistory(
                    sessions: [session]
                ),
            onboardingProgress: progress,
            accounts: [account],
            revision: 8,
            updatedAt: instant
        )
        let current = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: instant
                ),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: instant
        )
        let store = AppStore(
            repository:
                FinancialReviewRepository(
                    current
                ),
            clock: FinancialReviewFixedClock(
                value: instant
            )
        )
        await store.load()

        #expect(
            await store.restoreLedger(
                from: imported
            )
        )
        #expect(
            store.snapshot?
                .financialReviewSessionHistory
                == imported
                    .financialReviewSessionHistory
        )
        #expect(
            store.snapshot?
                .onboardingProgress
                == progress
        )
    }

    @Test("Ledger restore clears interrupted onboarding when the backup contains no progress")
    @MainActor
    func restoreClearsOnboardingProgress()
        async throws
    {
        let current = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: instant
                ),
            reportingCurrency: .cny,
            onboardingProgress:
                OnboardingProgress(
                    step: 3,
                    path: .manual
                ),
            revision: 4,
            updatedAt: instant
        )
        let imported = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: instant
                ),
            reportingCurrency: .cny,
            onboardingProgress: nil,
            revision: 12,
            updatedAt: instant
        )
        let store = AppStore(
            repository:
                FinancialReviewRepository(
                    current
                ),
            clock: FinancialReviewFixedClock(
                value: instant
            )
        )
        await store.load()

        #expect(
            await store.restoreLedger(
                from: imported
            )
        )
        #expect(
            store.snapshot?
                .onboardingProgress == nil
        )
    }

    @Test("A restored open review can accept new evidence after its revision is rebased")
    @MainActor
    func restoredOpenReviewCanCompleteAfterRevisionRebase()
        async throws
    {
        let account = try Account(
            name: "高版本来源账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility:
                .immediatelyAvailable
        )
        let session =
            try FinancialReviewSession(
                period: try period(),
                initialAccountIDs:
                    [account.id],
                sourceLedgerRevision: 100,
                status: .inProgress,
                startedAt: instant
            )
        let imported = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: instant
                ),
            reportingCurrency: .cny,
            financialReviewSessionHistory:
                FinancialReviewSessionHistory(
                    sessions: [session]
                ),
            accounts: [account],
            revision: 100,
            updatedAt: instant
        )
        let current = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: instant
                ),
            reportingCurrency: .cny,
            revision: 2,
            updatedAt: instant
        )
        let store = AppStore(
            repository:
                FinancialReviewRepository(
                    current
                ),
            clock: FinancialReviewFixedClock(
                value: instant
                    .addingTimeInterval(60)
            )
        )
        await store.load()

        #expect(
            await store.restoreLedger(
                from: imported
            )
        )
        #expect(
            await store
                .confirmFinancialReviewFact(
                    sessionID: session.id,
                    accountID: account.id
                )
        )
        #expect(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.first {
                    $0.id == session.id
                }?.status == .completed
        )
    }

    @Test(
        "In-progress and paused reviews prevent every scoped subject from being archived",
        arguments: [
            FinancialReviewSessionStatus
                .inProgress,
            FinancialReviewSessionStatus
                .paused,
        ]
    )
    @MainActor
    func openReviewPreventsScopedSubjectArchive(
        status: FinancialReviewSessionStatus
    ) async throws {
        let fixture =
            try openArchiveFixture(
                status: status
            )
        let store = AppStore(
            repository:
                FinancialReviewRepository(
                    fixture.snapshot
                ),
            clock: FinancialReviewFixedClock(
                value: instant
            )
        )
        await store.load()
        let originalRevision =
            fixture.snapshot.revision

        #expect(
            !(await store.archiveAccount(
                id: fixture.account.id
            ))
        )
        #expect(
            store.snapshot?.accounts.first?
                .isArchived == false
        )
        #expect(
            store.lastError
                == .financialReviewSubjectInOpenSession(
                    .account,
                    fixture.account.id
                )
        )

        await store.archiveAsset(
            id: fixture.asset.id
        )
        #expect(
            store.snapshot?.portfolio.assets
                .first?.isArchived == false
        )
        #expect(
            store.lastError
                == .financialReviewSubjectInOpenSession(
                    .asset,
                    fixture.asset.id
                )
        )

        await store.archiveLiability(
            id: fixture.liability.id
        )

        #expect(
            store.snapshot?.portfolio
                .liabilities.first?
                .isArchived == false
        )
        #expect(
            store.lastError
                == .financialReviewSubjectInOpenSession(
                    .liability,
                    fixture.liability.id
                )
        )
        #expect(
            store.lastError?
                .userFacingDescription
                .contains("先完成") == true
        )
        #expect(
            store.snapshot?.revision
                == originalRevision
        )
    }

    @Test("Every scoped subject can be archived after its review session is completed")
    @MainActor
    func completedReviewAllowsScopedSubjectArchive()
        async throws
    {
        let fixture =
            try completedArchiveFixture()
        let store = AppStore(
            repository:
                FinancialReviewRepository(
                    fixture.snapshot
                ),
            clock: FinancialReviewFixedClock(
                value: instant
                    .addingTimeInterval(60)
            )
        )
        await store.load()
        #expect(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.first?.status
                == .completed
        )

        #expect(
            await store.archiveAccount(
                id: fixture.account.id
            )
        )
        await store.archiveAsset(
            id: fixture.asset.id
        )
        await store.archiveLiability(
            id: fixture.liability.id
        )

        #expect(
            store.snapshot?.accounts.first?
                .isArchived == true
        )
        #expect(
            store.snapshot?.portfolio.assets
                .first?.isArchived == true
        )
        #expect(
            store.snapshot?.portfolio
                .liabilities.first?
                .isArchived == true
        )
        #expect(store.lastError == nil)
    }

    @Test("Store starts once, persists selection, and completes only after evidence")
    @MainActor
    func storeLifecycle() async throws {
        let first = try Account(
            name: "工资卡",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility:
                .immediatelyAvailable
        )
        let second = try Account(
            name: "证券账户",
            type: .securities,
            baseCurrency: .cny,
            purpose: .investment,
            accessibility: .conditional
        )
        let initial = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: instant
                ),
            reportingCurrency: .cny,
            institutions: [],
            accounts: [first, second],
            revision: 0,
            updatedAt:
                instant.addingTimeInterval(
                    -60
                )
        )
        let repository =
            FinancialReviewRepository(initial)
        let store = AppStore(
            repository: repository,
            clock: FinancialReviewFixedClock(
                value: instant
            )
        )
        await store.load()
        let reviewPeriod = try period()

        #expect(
            await store.startFinancialReview(
                period: reviewPeriod,
                timeZone:
                    try #require(
                        TimeZone(
                            identifier: "UTC"
                        )
                    )
            )
        )
        let started = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: reviewPeriod
                )
        )
        let revisionAfterStart =
            try #require(
                store.snapshot?.revision
            )
        #expect(
            await store.startFinancialReview(
                period: reviewPeriod
            )
        )
        #expect(
            store.snapshot?.revision
                == revisionAfterStart
        )
        #expect(
            started.initialAccountIDs
                == [first.id, second.id]
                    .sorted {
                        $0.uuidString
                            < $1.uuidString
                    }
        )

        #expect(
            await store.pauseFinancialReview(
                sessionID: started.id
            )
        )
        #expect(
            !(await store
                .confirmFinancialReviewFact(
                    sessionID: started.id,
                    accountID: first.id
                ))
        )
        #expect(
            await store.resumeFinancialReview(
                sessionID: started.id
            )
        )
        #expect(
            await store
                .selectFinancialReviewAccount(
                    sessionID: started.id,
                    accountID: second.id
                )
        )
        #expect(
            await store
                .confirmFinancialReviewFact(
                    sessionID: started.id,
                    accountID: first.id
                )
        )
        let partial = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: reviewPeriod
                )
        )
        #expect(
            partial.selectedAccountID
                == second.id
        )
        #expect(
            store.snapshot?
                .financialReviewProgress(
                    for: partial
                ).completedCount == 1
        )

        let restoredStore = AppStore(
            repository: repository,
            clock: FinancialReviewFixedClock(
                value: instant
            )
        )
        await restoredStore.load()
        let restored = try #require(
            restoredStore.snapshot?
                .financialReviewSessionHistory
                .openSession(
                    for: reviewPeriod
                )
        )
        #expect(
            restored.id == started.id
        )
        #expect(
            restored.selectedAccountID
                == second.id
        )
        #expect(
            await restoredStore
                .confirmFinancialReviewFact(
                    sessionID: restored.id,
                    accountID: second.id
                )
        )
        let completed = try #require(
            restoredStore.snapshot?
                .financialReviewSessionHistory
                .sessions.first {
                    $0.id == started.id
                }
        )
        #expect(completed.status == .completed)
        #expect(
            completed.selectedAccountID == nil
        )
    }

    private var instant: Date {
        Date(
            timeIntervalSince1970:
                1_785_542_400
        )
    }

    private func period()
        throws -> FinancialReviewPeriod
    {
        try FinancialReviewPeriod(
            start: FinancialDate(
                year: 2026,
                month: 7,
                day: 1
            ),
            end: FinancialDate(
                year: 2026,
                month: 7,
                day: 31
            )
        )
    }

    private func openArchiveFixture(
        status: FinancialReviewSessionStatus
    ) throws -> (
        snapshot: LedgerSnapshot,
        account: Account,
        asset: Asset,
        liability: Liability
    ) {
        let account = try Account(
            name: "复核中的账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility:
                .immediatelyAvailable
        )
        let asset = try Asset(
            name: "复核中的未归属资产",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let liability = try Liability(
            name: "复核中的住房贷款",
            kind: .mortgage,
            balance: Money(
                280_000,
                currency: .cny
            ),
            annualInterestRate: 0.03
        )
        let sourceObservation =
            try LiabilityBalanceObservation(
                liabilityID: liability.id,
                asOf: FinancialDate(
                    year: 2026,
                    month: 7,
                    day: 1
                ),
                balance: liability.balance,
                sourceType: .creation,
                sourceLabel: nil,
                createdAt:
                    instant.addingTimeInterval(
                        -120
                    )
            )
        let session =
            try FinancialReviewSession(
                period: try period(),
                initialAccountIDs:
                    [account.id],
                initialAssetIDs: [asset.id],
                initialLiabilityIDs:
                    [liability.id],
                sourceLiabilityObservationIDs:
                    [sourceObservation.id],
                sourceLedgerRevision: 1,
                status: status,
                startedAt:
                    instant.addingTimeInterval(
                        -60
                    )
            )
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [asset],
                liabilities: [liability]
            ),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: instant
                ),
            reportingCurrency: .cny,
            liabilityBalanceHistory:
                LiabilityBalanceHistory(
                    observations:
                        [sourceObservation]
                ),
            financialReviewSessionHistory:
                FinancialReviewSessionHistory(
                    sessions: [session]
                ),
            accounts: [account],
            revision: 1,
            updatedAt: instant
        )
        return (
            snapshot,
            account,
            asset,
            liability
        )
    }

    private func completedArchiveFixture()
        throws -> (
            snapshot: LedgerSnapshot,
            account: Account,
            asset: Asset,
            liability: Liability
        )
    {
        let open = try openArchiveFixture(
            status: .inProgress
        )
        let sourceObservation =
            try #require(
                open.snapshot
                    .liabilityBalanceHistory
                    .observations.first
            )
        let latestObservation =
            try LiabilityBalanceObservation(
                liabilityID:
                    open.liability.id,
                asOf: FinancialDate(
                    year: 2026,
                    month: 7,
                    day: 31
                ),
                balance: open.liability.balance,
                sourceType: .editorUpdate,
                sourceLabel: nil,
                createdAt: instant
            )
        var session = try #require(
            open.snapshot
                .financialReviewSessionHistory
                .sessions.first
        )
        session = try session.confirmingFact(
            accountID: open.account.id,
            evidenceLedgerRevision: 2,
            confirmedAt:
                instant.addingTimeInterval(-30)
        )
        session =
            try session.confirmingAssetFact(
                assetID: open.asset.id,
                evidenceLedgerRevision: 3,
                confirmedAt: instant
            )
        let snapshot = try LedgerSnapshot(
            portfolio: open.snapshot.portfolio,
            exchangeRateBook:
                open.snapshot.exchangeRateBook,
            reportingCurrency: .cny,
            liabilityBalanceHistory:
                LiabilityBalanceHistory(
                    observations: [
                        sourceObservation,
                        latestObservation,
                    ]
                ),
            financialReviewSessionHistory:
                FinancialReviewSessionHistory(
                    sessions: [session]
                ),
            accounts: [open.account],
            revision: 3,
            updatedAt: instant
        )
        return (
            snapshot,
            open.account,
            open.asset,
            open.liability
        )
    }
}
