import Foundation
import Observation

public enum AppStoreError: Error, Equatable, Sendable {
    case noSnapshot
    case busy
    case duplicateAsset(UUID)
    case missingAsset(UUID)
    case stockAssociationRequired
    case invalidStockQuantity
    case duplicateActiveStockPosition(
        InstrumentIdentifier,
        UUID?
    )
    case stockAssociationImmutable
    case duplicateInstitution(UUID)
    case duplicateInstitutionName
    case missingInstitution(UUID)
    case inactiveInstitution(UUID)
    case institutionLifecycleRequiresDedicatedAction(UUID)
    case archivedInstitutionImmutable(UUID)
    case institutionHasAccountHistory(UUID)
    case duplicateAccount(UUID)
    case duplicateAccountName
    case missingAccount(UUID)
    case inactiveAccount(UUID)
    case accountLifecycleRequiresDedicatedAction(UUID)
    case archivedAccountImmutable(UUID)
    case accountHasAssetHistory(UUID)
    case accountHasTransferHistory(UUID)
    case accountHasActiveAssets(accountID: UUID, count: Int)
    case institutionLimitReached
    case accountLimitReached
    case duplicateTransfer(UUID)
    case missingTransfer(UUID)
    case voidedTransfer(UUID)
    case futureTransferDate
    case transferLimitReached
    case duplicateLiability(UUID)
    case missingLiability(UUID)
    case inactiveLiability(UUID)
    case liabilityObservationCurrencyMismatch(
        expected: Currency,
        actual: Currency
    )
    case liabilityObservationDateConflict(
        liabilityID: UUID,
        asOf: FinancialDate
    )
    case futureLiabilityObservationDate
    case staleLiabilityReconciliationPreview
    case duplicateLiabilityReconciliationRecord(UUID)
    case invalidPortfolio
    case invalidSnapshot
    case valuationAssetMismatch
    case valuationDateConflict(assetID: UUID, asOf: Date)
    case assetCurrencyChangeRequiresMigration
    case duplicatePositionTransaction(UUID)
    case missingPositionTransaction(UUID)
    case voidedPositionTransaction(UUID)
    case missingAssetForPositionTransaction(UUID)
    case duplicateFinancialGoal(UUID)
    case missingFinancialGoal(UUID)
    case duplicateGoalFundingPlan(UUID)
    case missingGoalFundingPlan(UUID)
    case goalFundingPlanMismatch(goalID: UUID, planGoalID: UUID)
    case goalCurrencyChangeRequiresMigration
    case riskProfileVersionIdentityConflict(UUID)
    case invalidAnalysisInput
    case marketDataRevisionMismatch(expected: Int, actual: Int)
    case invalidMarketDataProposal
    case invalidManualExchangeRate
    case duplicateImportBatch(UUID)
    case duplicateImportFile(String)
    case missingImportBatch(UUID)
    case importBatchAlreadyReverted(UUID)
    case importBatchChanged(UUID)
    case importBatchHasDependencies(UUID)
    case invalidImportProposal
    case invalidPeriodicReport
    case invalidActionPlan
    case invalidReconciliation
    case ambiguousCashAssets(accountID: UUID, currency: Currency)
    case cashAssetNameRequired
    case unsupportedCashReconciliationAccountType(AccountType)
    case futureReconciliationDate
    case staleReconciliationPreview(expected: Int, actual: Int)
    case duplicateReconciliationRecord(UUID)
    case missingReconciliationMappingTemplate(UUID)
    case reconciliationMappingTemplateInUse(UUID)
    case missingReconciliationMappingTemplateVersion(UUID)
    case duplicateReconciliationSnapshot(String)
    case staleSecuritiesReconciliationPreview(
        expected: Int,
        actual: Int
    )
    case invalidSecuritiesReconciliationAccount(UUID)
    case duplicateSecuritiesReconciliationRecord(UUID)
    case duplicateSecuritiesReconciliationFile(String)
    case invalidSecuritiesReconciliationProposal
    case staleReconciliationDraft(expected: Int, actual: Int)
    case invalidReconciliationDraft
    case missingReconciliationWorkflowRecord(UUID)
    case invalidReconciliationCorrection(UUID)
    case reconciliationUndoHasDependencies(UUID)
    case reconciliationUndoFactsChanged(UUID)
    case missingMonthEndBaseline(UUID)
    case missingExpectedCashEvent(UUID)
    case expectedCashEventNotFuture
    case expectedCashEventTooFar
    case invalidExpectedCashEvent
    case missingExpectedCashOccurrence(UUID)
    case invalidExpectedCashOccurrence
    case invalidCashSafetyForecast
    case missingLongTermScenario(UUID)
    case invalidLongTermWealth
    case noAccountsDueForFinancialReview
    case missingFinancialReviewSession(UUID)
    case invalidFinancialReviewSession
    case staleFinancialReview(
        expected: Int,
        actual: Int
    )
    case financialReviewNotComplete(UUID)
    case financialReviewPeriodMismatch
    case financialReviewReportingCurrencyMismatch(
        expected: Currency,
        actual: Currency
    )
    case financialReviewConfirmationBlocked(
        FinancialReviewSubjectKind,
        UUID,
        FinancialReviewConfirmationBlocker
    )
    case financialReviewSubjectInOpenSession(
        FinancialReviewSubjectKind,
        UUID
    )
    case monthEndBaselineCoverageIncomplete
    case invalidReviewCadenceSubject(
        ReviewSubjectKind,
        UUID
    )
    case staleActionPlanProposal
    case missingActionPlan(UUID)
    case missingActionPlanTask(UUID)
    case revisionOverflow
    case repository(LedgerRepositoryError)
    case repositoryFailure
}

public enum LoadState: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed(AppStoreError)
}

enum AppStoreOperation: Equatable, Sendable {
    case none
    case loading
    case mutating
    case backingUp
    case closed
}

public enum FinancialGoalSaveMode: Sendable {
    case add
    case update
}

@MainActor
@Observable
public final class AppStore {
    public private(set) var snapshot: LedgerSnapshot?
    public private(set) var loadState: LoadState = .idle
    public private(set) var lastError: AppStoreError?

    @ObservationIgnored private let repository: any LedgerRepository
    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored internal private(set) var operation: AppStoreOperation = .none

    internal var isMutating: Bool { operation == .mutating }

    public init(repository: any LedgerRepository, clock: any AppClock = SystemAppClock()) {
        self.repository = repository
        self.clock = clock
    }

    public func load() async {
        guard operation == .none else {
            recordBusy()
            return
        }
        operation = .loading
        defer { operation = .none }
        loadState = .loading
        do {
            snapshot = try await repository.load()
            loadState = .loaded
            lastError = nil
        } catch {
            fail(mapRepositoryError(error, fallback: .loadFailed))
        }
    }

    func withBackupSnapshot<T: Sendable>(
        _ capture: @MainActor (LedgerSnapshot) async throws -> T
    ) async throws -> T {
        guard operation == .none else {
            recordBusy()
            throw AppStoreError.busy
        }
        guard let snapshot else {
            fail(.noSnapshot)
            throw AppStoreError.noSnapshot
        }
        operation = .backingUp
        defer { operation = .none }
        return try await capture(snapshot)
    }

    func close() async {
        guard operation != .closed else { return }
        while operation != .none {
            await Task.yield()
        }
        operation = .closed
        await repository.close()
        snapshot = nil
        loadState = .idle
    }

    @discardableResult
    public func generatePeriodicReport(
        kind: PeriodicReportKind,
        at generatedAt: Date = Date(),
        timeZone: TimeZone = .current,
        monthEndBaselineID:
            UUID? = nil
    ) async -> Bool {
        await mutate { current in
            let monthEndBaseline:
                MonthEndFinancialBaseline?
            if let monthEndBaselineID {
                guard kind == .monthly,
                      let target =
                        current
                            .monthEndBaselineHistory
                            .baselines.first(
                                where: {
                                    $0.id
                                        == monthEndBaselineID
                                }
                            ),
                      !current
                        .monthEndBaselineHistory
                        .isSuperseded(
                            monthEndBaselineID
                        ) else {
                    throw AppStoreError
                        .missingMonthEndBaseline(
                            monthEndBaselineID
                        )
                }
                guard target.reportingCurrency
                        == current
                            .reportingCurrency,
                      target.createdAt
                        <= generatedAt else {
                    throw AppStoreError
                        .invalidPeriodicReport
                }
                monthEndBaseline = target
            } else {
                monthEndBaseline =
                    kind == .monthly
                    ? current
                        .monthEndBaselineHistory
                        .baselines.reversed()
                        .first {
                            $0.reportingCurrency
                                == current
                                    .reportingCurrency
                                && $0.createdAt
                                    <= generatedAt
                                && !current
                                    .monthEndBaselineHistory
                                    .isSuperseded(
                                        $0.id
                                    )
                        }
                    : nil
            }
            let generator =
                PeriodicReportGenerator(
                    timeZone: timeZone
                )
            let targetPeriod =
                try monthEndBaseline.map {
                    try PeriodicReportPeriod(
                        start: FinancialDate(
                            year:
                                $0.cutoff.year,
                            month:
                                $0.cutoff.month,
                            day: 1
                        ),
                        end: $0.cutoff
                    )
                } ?? generator.period(
                    kind: kind,
                    generatedAt: generatedAt
                )
            let baselineCandidates =
                current.reportHistory.reports
                    .filter { candidate in
                        candidate.kind == kind
                            && candidate
                                .reportingCurrency
                                == current
                                    .reportingCurrency
                            && candidate.generatedAt
                                < generatedAt
                            && financialReviewDatePrecedes(
                                candidate
                                    .period.end,
                                targetPeriod.start
                            )
                    }
            let baseline =
                baselineCandidates.max {
                    if $0.period.end
                        != $1.period.end {
                        return financialReviewDatePrecedes(
                            $0.period.end,
                            $1.period.end
                        )
                    }
                    return $0.generatedAt
                        < $1.generatedAt
                }
            let report = try generator.generate(
                kind: kind,
                ledger: current,
                generatedAt: generatedAt,
                baseline: baseline,
                monthEndBaseline: monthEndBaseline
            )
            if current.reportHistory.reports
                .contains(where: {
                    $0.kind == report.kind
                        && $0.reportingCurrency
                            == report
                                .reportingCurrency
                        && $0.period
                            == report.period
                        && $0.snapshot
                            == report.snapshot
                        && $0.cashSafetyFact
                            == report
                                .cashSafetyFact
                        && $0.longTermFact
                            == report
                                .longTermFact
                        && $0.monthEndBaselineID
                            == report
                                .monthEndBaselineID
                        && $0.intrinsicDataGaps
                            == report
                                .intrinsicDataGaps
                }) {
                return current
            }
            return try self.replacingSnapshot(
                in: current,
                reportHistory: current.reportHistory.appending(report)
            )
        }
    }

    @discardableResult
    public func freezeMonthEndBaseline(
        cutoff: FinancialDate,
        reportingCurrency: Currency,
        correcting baselineID: UUID? = nil,
        reviewSessionID: UUID,
        timeZone _: TimeZone = .current,
        at createdAt: Date = Date()
    ) async -> Bool {
        await mutate { current in
            guard reportingCurrency
                    == current.reportingCurrency else {
                throw AppStoreError
                    .financialReviewReportingCurrencyMismatch(
                        expected:
                            current.reportingCurrency,
                        actual:
                            reportingCurrency
                    )
            }
            guard let reviewSession =
                    current
                        .financialReviewSessionHistory
                        .sessions.first(
                            where: {
                                $0.id
                                    == reviewSessionID
                            }
                        ) else {
                throw AppStoreError
                    .missingFinancialReviewSession(
                        reviewSessionID
                    )
            }
            let reviewTimeZone =
                reviewSession.businessTimeZone
            guard let today =
                    FinancialDate.businessDate(
                        from: self.clock.now(),
                        timeZone:
                            reviewTimeZone
                    ),
                  today.isAfter(cutoff) else {
                throw AppStoreError
                    .invalidFinancialReviewSession
            }
            guard reviewSession.status
                    == .completed else {
                throw AppStoreError
                    .financialReviewNotComplete(
                        reviewSessionID
                    )
            }
            guard reviewSession
                    .completionLedgerRevision
                    == current.revision else {
                throw AppStoreError
                    .staleFinancialReview(
                        expected:
                            reviewSession
                                .completionLedgerRevision
                                ?? reviewSession
                                    .sourceLedgerRevision,
                        actual:
                            current.revision
                    )
            }
            guard reviewSession.period.end
                    == cutoff else {
                throw AppStoreError
                    .financialReviewPeriodMismatch
            }
            let original: MonthEndFinancialBaseline?
            if let baselineID {
                guard let found = current
                    .monthEndBaselineHistory.baselines.first(
                        where: { $0.id == baselineID }
                    ),
                    !current.monthEndBaselineHistory
                        .isSuperseded(baselineID) else {
                    throw AppStoreError
                        .missingMonthEndBaseline(baselineID)
                }
                original = found
            } else {
                original = nil
            }
            let baseline = try MonthEndBaselineBuilder()
                .build(
                    ledger: current,
                    cutoff: cutoff,
                    reportingCurrency: reportingCurrency,
                    createdAt: createdAt,
                    timeZone:
                        reviewTimeZone,
                    reviewSession:
                        reviewSession,
                    correcting: original
                )
            if baseline.status != .complete {
                throw AppStoreError
                    .monthEndBaselineCoverageIncomplete
            }
            return try self.replacingSnapshot(
                in: current,
                monthEndBaselineHistory:
                    current.monthEndBaselineHistory
                        .appending(baseline)
            )
        }
    }

    @discardableResult
    public func addExpectedCashEvent(
        name: String,
        direction: ExpectedCashEventDirection,
        amount: ExpectedCashAmountRange,
        occurrenceDate: FinancialDate,
        necessity: ExpectedCashEventNecessity,
        recurrence:
            ExpectedCashRecurrenceRule? = nil,
        accountID: UUID? = nil,
        timeZone: TimeZone = .current,
        at createdAt: Date = Date()
    ) async -> Bool {
        await saveExpectedCashEvent(
            eventID: nil,
            name: name,
            direction: direction,
            amount: amount,
            occurrenceDate: occurrenceDate,
            necessity: necessity,
            recurrence: recurrence,
            accountID: accountID,
            timeZone: timeZone,
            at: createdAt
        )
    }

    @discardableResult
    public func updateExpectedCashEvent(
        eventID: UUID,
        name: String,
        direction: ExpectedCashEventDirection,
        amount: ExpectedCashAmountRange,
        occurrenceDate: FinancialDate,
        necessity: ExpectedCashEventNecessity,
        recurrence:
            ExpectedCashRecurrenceRule? = nil,
        accountID: UUID? = nil,
        timeZone: TimeZone = .current,
        at createdAt: Date = Date()
    ) async -> Bool {
        await saveExpectedCashEvent(
            eventID: eventID,
            name: name,
            direction: direction,
            amount: amount,
            occurrenceDate: occurrenceDate,
            necessity: necessity,
            recurrence: recurrence,
            accountID: accountID,
            timeZone: timeZone,
            at: createdAt
        )
    }

    @discardableResult
    public func generateCashSafetyForecast(
        analysisDate: FinancialDate,
        reportingCurrency: Currency,
        timeZone: TimeZone = .current,
        at createdAt: Date = Date()
    ) async -> Bool {
        await mutate { current in
            let refreshed =
                try current.expectedCashOccurrenceHistory
                    .refreshing(
                        eventHistory:
                            current.expectedCashEventHistory,
                        analysisDate: analysisDate,
                        horizonDays:
                            CashSafetyForecast.horizonDays,
                        createdAt: createdAt
                    )
            let forecast = try CashSafetyForecastEngine()
                .forecast(
                    ledger: current,
                    analysisDate: analysisDate,
                    reportingCurrency: reportingCurrency,
                    createdAt: createdAt,
                    timeZone: timeZone,
                    occurrenceHistory: refreshed
                )
            return try self.replacingSnapshot(
                in: current,
                expectedCashOccurrenceHistory:
                    refreshed,
                cashSafetyForecastHistory:
                    current.cashSafetyForecastHistory
                        .appending(forecast)
            )
        }
    }

    private func saveExpectedCashEvent(
        eventID: UUID?,
        name: String,
        direction: ExpectedCashEventDirection,
        amount: ExpectedCashAmountRange,
        occurrenceDate: FinancialDate,
        necessity: ExpectedCashEventNecessity,
        recurrence: ExpectedCashRecurrenceRule?,
        accountID: UUID?,
        timeZone: TimeZone,
        at createdAt: Date
    ) async -> Bool {
        await mutate { current in
            guard let createdDate =
                    try? self.liabilityObservationDate(
                        at: createdAt,
                        timeZone: timeZone
                    ),
                  occurrenceDate.isAfter(createdDate) else {
                throw AppStoreError
                    .expectedCashEventNotFuture
            }
            let latestAllowed =
                self.cashPlanningDate(
                    addingDays: 1_830,
                    to: createdDate
                )
            guard let latestAllowed,
                  !occurrenceDate.isAfter(
                      latestAllowed
                  ) else {
                throw AppStoreError
                    .expectedCashEventTooFar
            }
            let stableEventID: UUID
            let version: Int
            if let eventID {
                guard let previous = current
                    .expectedCashEventHistory.latest.first(
                        where: {
                            $0.eventID == eventID
                        }
                    ) else {
                    throw AppStoreError
                        .missingExpectedCashEvent(eventID)
                }
                guard previous.occurrenceDate.isAfter(
                    createdDate
                ) else {
                    throw AppStoreError
                        .expectedCashEventNotFuture
                }
                stableEventID = eventID
                version = current
                    .expectedCashEventHistory.nextVersion(
                        eventID: eventID
                    )
            } else {
                stableEventID = UUID()
                version = 1
            }
            if let accountID {
                guard let account = current.accounts.first(
                    where: { $0.id == accountID }
                ) else {
                    throw AppStoreError
                        .missingAccount(accountID)
                }
                guard !account.isArchived else {
                    throw AppStoreError
                        .inactiveAccount(accountID)
                }
            }
            let value = try ExpectedCashEventVersion(
                eventID: stableEventID,
                version: version,
                name: name,
                direction: direction,
                amount: amount,
                occurrenceDate: occurrenceDate,
                necessity: necessity,
                recurrence: recurrence,
                accountID: accountID,
                createdAt: createdAt
            )
            let eventHistory = try current
                .expectedCashEventHistory.appending(value)
            let occurrenceHistory = try current
                .expectedCashOccurrenceHistory
                .refreshing(
                    eventHistory: eventHistory,
                    analysisDate: createdDate,
                    horizonDays:
                        CashSafetyForecast.horizonDays,
                    createdAt: createdAt
                )
            return try self.replacingSnapshot(
                in: current,
                expectedCashEventHistory:
                    eventHistory,
                expectedCashOccurrenceHistory:
                    occurrenceHistory
            )
        }
    }

    @discardableResult
    public func resolveExpectedCashOccurrence(
        occurrenceID: UUID,
        as status: ExpectedCashOccurrenceStatus,
        rescheduledTo newDate: FinancialDate? = nil,
        timeZone: TimeZone = .current,
        at occurredAt: Date = Date()
    ) async -> Bool {
        await mutate { current in
            guard current.expectedCashOccurrenceHistory
                .occurrences.contains(where: {
                    $0.id == occurrenceID
                }) else {
                throw AppStoreError
                    .missingExpectedCashOccurrence(
                        occurrenceID
                    )
            }
            let resolved = try current
                .expectedCashOccurrenceHistory.resolving(
                    occurrenceID: occurrenceID,
                    as: status,
                    rescheduledTo: newDate,
                    eventHistory:
                        current.expectedCashEventHistory,
                    at: occurredAt
                )
            let today =
                try self.liabilityObservationDate(
                    at: occurredAt,
                    timeZone: timeZone
                )
            let refreshed = try resolved.refreshing(
                eventHistory:
                    current.expectedCashEventHistory,
                analysisDate: today,
                horizonDays:
                    CashSafetyForecast.horizonDays,
                createdAt: occurredAt
            )
            return try self.replacingSnapshot(
                in: current,
                expectedCashOccurrenceHistory:
                    refreshed
            )
        }
    }

    @discardableResult
    public func freezeLongTermScenario(
        name: String,
        kind: LongTermScenarioKind,
        baselineID: UUID,
        assumptions: LongTermScenarioAssumptions,
        parentVersionID: UUID? = nil,
        changedFields:
            [LongTermScenarioChangeField] = [],
        at createdAt: Date = Date()
    ) async -> Bool {
        await mutate { current in
            guard let baseline = current
                .monthEndBaselineHistory.baselines.first(
                    where: { $0.id == baselineID }
                ) else {
                throw AppStoreError
                    .missingMonthEndBaseline(baselineID)
            }
            guard baseline.status == .complete else {
                throw AppStoreError
                    .monthEndBaselineCoverageIncomplete
            }
            let familyID: UUID
            let version: Int
            if let parentVersionID {
                guard let parent = current
                    .longTermWealthHistory.scenarios.first(
                        where: {
                            $0.id == parentVersionID
                        }
                    ) else {
                    throw AppStoreError
                        .missingLongTermScenario(
                            parentVersionID
                        )
                }
                familyID = parent.familyID
                version = parent.version + 1
            } else {
                familyID = UUID()
                version = 1
            }
            let scenario =
                try LongTermScenarioVersion(
                    familyID: familyID,
                    version: version,
                    parentVersionID:
                        parentVersionID,
                    name: name,
                    kind: kind,
                    baseline: baseline,
                    sourceLedgerRevision:
                        current.revision,
                    riskProfileVersionID:
                        current
                            .analysisInputState
                            .riskProfileVersion?
                            .id,
                    assumptions: assumptions,
                    changedFields: changedFields,
                    createdAt: createdAt
                )
            return try self.replacingSnapshot(
                in: current,
                longTermWealthHistory:
                    current.longTermWealthHistory
                        .appending(scenario: scenario)
            )
        }
    }

    @discardableResult
    public func generateLongTermProjection(
        scenarioVersionID: UUID,
        baselineID: UUID? = nil,
        at generatedAt: Date = Date()
    ) async -> Bool {
        await mutate { current in
            guard let scenario = current
                .longTermWealthHistory.scenarios.first(
                    where: {
                        $0.id == scenarioVersionID
                    }
                ) else {
                throw AppStoreError
                    .missingLongTermScenario(
                        scenarioVersionID
                    )
            }
            let resolvedBaselineID =
                baselineID ?? scenario.baselineID
            guard let baseline = current
                .monthEndBaselineHistory.baselines.first(
                    where: {
                        $0.id == resolvedBaselineID
                    }
                ) else {
                throw AppStoreError
                    .missingMonthEndBaseline(
                        resolvedBaselineID
                    )
            }
            guard baseline.status == .complete else {
                throw AppStoreError
                    .monthEndBaselineCoverageIncomplete
            }
            let projection =
                try LongTermProjectionEngine().project(
                    scenario: scenario,
                    baseline: baseline,
                    sourceLedgerRevision:
                        current.revision,
                    generatedAt: generatedAt
                )
            return try self.replacingSnapshot(
                in: current,
                longTermWealthHistory:
                    current.longTermWealthHistory
                        .appending(
                            projection: projection
                        )
            )
        }
    }

    @discardableResult
    public func archiveLongTermScenarioFamily(
        _ familyID: UUID
    ) async -> Bool {
        await mutate { current in
            try self.replacingSnapshot(
                in: current,
                longTermWealthHistory:
                    current.longTermWealthHistory
                        .archiving(
                            familyID: familyID
                        )
            )
        }
    }

    @discardableResult
    public func selectPrimaryLongTermScenario(
        _ scenarioVersionID: UUID
    ) async -> Bool {
        await mutate { current in
            try self.replacingSnapshot(
                in: current,
                longTermWealthHistory:
                    current.longTermWealthHistory
                        .selectingPrimary(
                            scenarioVersionID:
                                scenarioVersionID
                        )
            )
        }
    }

    @discardableResult
    public func solveLongTermFundingCoverage(
        scenarioVersionID: UUID,
        baselineID: UUID? = nil,
        maximumMonthlyContribution: Money,
        tolerance: Money,
        at generatedAt: Date = Date()
    ) async -> Bool {
        await mutate { current in
            guard let scenario = current
                .longTermWealthHistory.scenarios.first(
                    where: { $0.id == scenarioVersionID }
                ) else {
                throw AppStoreError.missingLongTermScenario(
                    scenarioVersionID
                )
            }
            guard !current.longTermWealthHistory
                .archivedFamilyIDs.contains(
                    scenario.familyID
                ) else {
                throw AppStoreError.invalidLongTermWealth
            }
            let resolvedBaselineID =
                baselineID ?? scenario.baselineID
            guard let baseline = current
                .monthEndBaselineHistory.baselines.first(
                    where: {
                        $0.id == resolvedBaselineID
                    }
                ) else {
                throw AppStoreError.missingMonthEndBaseline(
                    resolvedBaselineID
                )
            }
            guard baseline.status == .complete else {
                throw AppStoreError
                    .monthEndBaselineCoverageIncomplete
            }
            let solved =
                try LongTermFundingCoverageSolver()
                    .solve(
                        scenario: scenario,
                        baseline: baseline,
                        sourceLedgerRevision:
                            current.revision,
                        generatedAt: generatedAt,
                        maximumMonthlyContribution:
                            maximumMonthlyContribution,
                        tolerance: tolerance
                    )
            return try self.replacingSnapshot(
                in: current,
                longTermWealthHistory:
                    current.longTermWealthHistory
                        .appending(
                            projection:
                                solved.projection,
                            coverage: solved.coverage
                        )
            )
        }
    }

    @discardableResult
    public func deleteLongTermProjection(
        _ projectionID: UUID
    ) async -> Bool {
        await mutate { current in
            let references = Set(
                current.reportHistory.reports
                    .compactMap {
                        $0.longTermFact?
                            .projectionID
                    }
            )
            return try self.replacingSnapshot(
                in: current,
                longTermWealthHistory:
                    current.longTermWealthHistory
                        .deletingProjection(
                            id: projectionID,
                            referencedProjectionIDs:
                                references
                        )
            )
        }
    }

    @discardableResult
    public func deleteLongTermScenario(
        _ scenarioVersionID: UUID
    ) async -> Bool {
        await mutate { current in
            let references = Set(
                current.reportHistory.reports
                    .compactMap {
                        $0.longTermFact?
                            .scenarioVersionID
                    }
            )
            return try self.replacingSnapshot(
                in: current,
                longTermWealthHistory:
                    current.longTermWealthHistory
                        .deletingScenario(
                            id: scenarioVersionID,
                            referencedScenarioIDs:
                                references
                        )
            )
        }
    }

    @discardableResult
    public func restoreLedger(from imported: LedgerSnapshot) async -> Bool {
        await mutate { current in
            let (restoredRevision, overflow) = current.revision.addingReportingOverflow(1)
            guard !overflow else { throw AppStoreError.revisionOverflow }
            return try self.replacingSnapshot(
                in: current,
                portfolio: imported.portfolio,
                exchangeRateBook: imported.exchangeRateBook,
                reportingCurrency: imported.reportingCurrency,
                analysisInputState: imported.analysisInputState,
                importHistory: imported.importHistory,
                reportHistory: imported.reportHistory,
                actionPlanHistory: imported.actionPlanHistory.markingRestored(
                    at: restoredRevision
                ),
                reconciliationHistory: imported.reconciliationHistory,
                reconciliationMappingTemplateHistory:
                    imported.reconciliationMappingTemplateHistory,
                liabilityBalanceHistory: imported.liabilityBalanceHistory,
                securitiesReconciliationHistory:
                    imported.securitiesReconciliationHistory,
                reviewCadenceHistory: imported.reviewCadenceHistory,
                positionReconciliationAdjustmentHistory:
                    imported.positionReconciliationAdjustmentHistory,
                reconciliationWorkflowHistory:
                    imported.reconciliationWorkflowHistory,
                monthEndBaselineHistory:
                    imported.monthEndBaselineHistory,
                expectedCashEventHistory:
                    imported.expectedCashEventHistory,
                expectedCashOccurrenceHistory:
                    imported.expectedCashOccurrenceHistory,
                cashSafetyForecastHistory:
                    imported.cashSafetyForecastHistory,
                longTermWealthHistory:
                    imported.longTermWealthHistory,
                financialReviewSessionHistory:
                    imported
                        .financialReviewSessionHistory,
                onboardingProgress:
                    .some(
                        imported
                            .onboardingProgress
                    ),
                institutions: imported.institutions,
                accounts: imported.accounts,
                transfers: imported.transfers,
                referencedInstitutionIDs: imported.referencedInstitutionIDs,
                referencedAccountIDs: imported.referencedAccountIDs,
                restoredHistorySourceRevisionCeiling: max(
                    imported.revision,
                    imported.restoredHistorySourceRevisionCeiling
                        ?? imported.revision
                ),
                restoredHistorySourceUpdatedAt: max(
                    imported.updatedAt,
                    imported.restoredHistorySourceUpdatedAt
                        ?? imported.updatedAt
                )
            )
        }
    }

    @discardableResult
    public func confirmActionPlan(
        proposalFingerprint: String,
        title: String,
        targetDate: FinancialDate,
        reviewDate: FinancialDate,
        at confirmedAt: Date,
        timeZone: TimeZone
    ) async -> Bool {
        await mutate { current in
            if current.actionPlanHistory.plans.contains(where: {
                $0.proposalFingerprint == proposalFingerprint
            }) {
                return current
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            guard let confirmed = BusinessDateValidator.supportedComponents(
                for: confirmedAt,
                calendar: calendar
            ) else {
                throw AppStoreError.invalidActionPlan
            }
            let confirmedKey = confirmed.year * 10_000 + confirmed.month * 100 + confirmed.day
            let reviewKey = reviewDate.year * 10_000 + reviewDate.month * 100 + reviewDate.day
            let targetKey = targetDate.year * 10_000 + targetDate.month * 100 + targetDate.day
            guard confirmedKey <= reviewKey,
                  reviewKey <= targetKey else {
                throw AppStoreError.invalidActionPlan
            }
            let proposal = try ActionPlanProposalBuilder(timeZone: timeZone).build(
                ledger: current,
                referenceDate: confirmedAt
            )
            if current.actionPlanHistory.plans.contains(where: { plan in
                plan.reportingCurrency == proposal.reportingCurrency &&
                    plan.formulaVersion == proposal.formulaVersion &&
                    plan.allocationPolicyID == proposal.allocationPolicyID &&
                    plan.tasks.map { ($0.categorySnapshot, $0.priority) }
                        .elementsEqual(
                            proposal.tasks.map { ($0.categorySnapshot, $0.priority) },
                            by: { lhs, rhs in lhs.0 == rhs.0 && lhs.1 == rhs.1 }
                        )
            }) {
                return current
            }
            guard proposal.fingerprint == proposalFingerprint else {
                throw AppStoreError.staleActionPlanProposal
            }
            let tasks = try proposal.tasks.map { proposed in
                try ActionPlanTask(
                    id: UUID(),
                    categorySnapshot: proposed.categorySnapshot,
                    priority: proposed.priority,
                    status: .pending,
                    statusUpdatedAt: confirmedAt,
                    targetDate: targetDate,
                    reviewDate: reviewDate
                )
            }
            let plan = try ActionPlan(
                id: UUID(),
                title: title,
                createdAt: confirmedAt,
                targetDate: targetDate,
                reviewDate: reviewDate,
                sourceLedgerRevision: proposal.sourceLedgerRevision,
                reportingCurrency: proposal.reportingCurrency,
                formulaVersion: proposal.formulaVersion,
                allocationPolicyID: proposal.allocationPolicyID,
                proposalFingerprint: proposal.fingerprint,
                dataQuality: proposal.dataQuality,
                dataGaps: proposal.dataGaps,
                tasks: tasks,
                reviews: [],
                archivedAt: nil
            )
            return try self.replacingSnapshot(
                in: current,
                actionPlanHistory: current.actionPlanHistory.appending(plan)
            )
        }
    }

    @discardableResult
    public func updateActionPlanTaskStatus(
        planID: UUID,
        taskID: UUID,
        status: ActionPlanTaskStatus,
        at changedAt: Date
    ) async -> Bool {
        await mutate { current in
            guard let plan = current.actionPlanHistory.plans.first(where: { $0.id == planID }) else {
                throw AppStoreError.missingActionPlan(planID)
            }
            guard plan.tasks.contains(where: { $0.id == taskID }) else {
                throw AppStoreError.missingActionPlanTask(taskID)
            }
            let updated = try plan.updatingTaskStatus(
                taskID: taskID,
                status: status,
                at: changedAt
            )
            return try self.replacingSnapshot(
                in: current,
                actionPlanHistory: current.actionPlanHistory.replacing(updated)
            )
        }
    }

    @discardableResult
    public func recordActionPlanReview(
        planID: UUID,
        at reviewedAt: Date,
        timeZone: TimeZone
    ) async -> Bool {
        await mutate { current in
            guard let plan = current.actionPlanHistory.plans.first(where: { $0.id == planID }) else {
                throw AppStoreError.missingActionPlan(planID)
            }
            let review = try ActionPlanReviewBuilder(timeZone: timeZone).build(
                plan: plan,
                ledger: current,
                reviewedAt: reviewedAt
            )
            let updated = try plan.appendingReview(review)
            return try self.replacingSnapshot(
                in: current,
                actionPlanHistory: current.actionPlanHistory.replacing(updated)
            )
        }
    }

    @discardableResult
    public func archiveActionPlan(id: UUID, at archivedAt: Date) async -> Bool {
        await mutate { current in
            guard let plan = current.actionPlanHistory.plans.first(where: { $0.id == id }) else {
                throw AppStoreError.missingActionPlan(id)
            }
            guard plan.archivedAt == nil else { return current }
            let updated = try plan.archiving(at: archivedAt)
            return try self.replacingSnapshot(
                in: current,
                actionPlanHistory: current.actionPlanHistory.replacing(updated)
            )
        }
    }

    public func addAsset(_ asset: Asset) async {
        await mutate { current in
            try self.requireAssignableAccount(for: asset, in: current)
            try self.requireValidStockPosition(
                asset,
                in: current
            )
            guard !current.portfolio.assets.contains(where: { $0.id == asset.id }) else {
                throw AppStoreError.duplicateAsset(asset.id)
            }
            return try self.replacingPortfolio(
                in: current,
                assets: current.portfolio.assets + [asset]
            )
        }
    }

    @discardableResult
    public func addInstitution(_ institution: Institution) async -> Bool {
        await mutate { current in
            guard !institution.isArchived else {
                throw AppStoreError.institutionLifecycleRequiresDedicatedAction(institution.id)
            }
            guard current.institutions.count < LedgerSnapshot.maximumInstitutionCount else {
                throw AppStoreError.institutionLimitReached
            }
            guard !current.institutions.contains(where: { $0.id == institution.id }) else {
                throw AppStoreError.duplicateInstitution(institution.id)
            }
            guard institution.isArchived || !current.institutions.contains(where: {
                !$0.isArchived
                    && ledgerNameComparisonKey($0.name)
                        == ledgerNameComparisonKey(institution.name)
            }) else {
                throw AppStoreError.duplicateInstitutionName
            }
            return try self.replacingSnapshot(
                in: current,
                institutions: current.institutions + [institution]
            )
        }
    }

    @discardableResult
    public func updateInstitution(_ institution: Institution) async -> Bool {
        await mutate { current in
            guard let index = current.institutions.firstIndex(where: {
                $0.id == institution.id
            }) else {
                throw AppStoreError.missingInstitution(institution.id)
            }
            let original = current.institutions[index]
            guard !original.isArchived else {
                throw AppStoreError.archivedInstitutionImmutable(institution.id)
            }
            guard institution.isArchived == original.isArchived else {
                throw AppStoreError.institutionLifecycleRequiresDedicatedAction(institution.id)
            }
            var institutions = current.institutions
            guard institution.isArchived || !institutions.contains(where: {
                $0.id != institution.id
                    && !$0.isArchived
                    && ledgerNameComparisonKey($0.name)
                        == ledgerNameComparisonKey(institution.name)
            }) else {
                throw AppStoreError.duplicateInstitutionName
            }
            institutions[index] = institution
            return try self.replacingSnapshot(in: current, institutions: institutions)
        }
    }

    @discardableResult
    public func archiveInstitution(id: UUID) async -> Bool {
        await mutate { current in
            guard let index = current.institutions.firstIndex(where: { $0.id == id }) else {
                throw AppStoreError.missingInstitution(id)
            }
            guard !current.institutions[index].isArchived else { return current }
            var institutions = current.institutions
            institutions[index] = try institutions[index].archiving()
            return try self.replacingSnapshot(in: current, institutions: institutions)
        }
    }

    @discardableResult
    public func deleteInstitution(id: UUID) async -> Bool {
        await mutate { current in
            guard current.institutions.contains(where: { $0.id == id }) else {
                throw AppStoreError.missingInstitution(id)
            }
            guard !current.referencedInstitutionIDs.contains(id) else {
                throw AppStoreError.institutionHasAccountHistory(id)
            }
            return try self.replacingSnapshot(
                in: current,
                institutions: current.institutions.filter { $0.id != id }
            )
        }
    }

    @discardableResult
    public func addAccount(_ account: Account) async -> Bool {
        await mutate { current in
            guard !account.isArchived else {
                throw AppStoreError.accountLifecycleRequiresDedicatedAction(account.id)
            }
            guard current.accounts.count < LedgerSnapshot.maximumAccountCount else {
                throw AppStoreError.accountLimitReached
            }
            guard !current.accounts.contains(where: { $0.id == account.id }) else {
                throw AppStoreError.duplicateAccount(account.id)
            }
            if let institutionID = account.institutionID {
                guard let institution = current.institutions.first(where: {
                    $0.id == institutionID
                }) else {
                    throw AppStoreError.missingInstitution(institutionID)
                }
                guard !institution.isArchived else {
                    throw AppStoreError.inactiveInstitution(institutionID)
                }
            }
            guard account.isArchived || !current.accounts.contains(where: {
                !$0.isArchived
                    && ledgerNameComparisonKey($0.name)
                        == ledgerNameComparisonKey(account.name)
            }) else {
                throw AppStoreError.duplicateAccountName
            }
            return try self.replacingSnapshot(
                in: current,
                accounts: current.accounts + [account]
            )
        }
    }

    @discardableResult
    public func updateAccount(_ account: Account) async -> Bool {
        await mutate { current in
            guard let index = current.accounts.firstIndex(where: {
                $0.id == account.id
            }) else {
                throw AppStoreError.missingAccount(account.id)
            }
            let original = current.accounts[index]
            guard !original.isArchived else {
                throw AppStoreError.archivedAccountImmutable(account.id)
            }
            guard account.isArchived == original.isArchived else {
                throw AppStoreError.accountLifecycleRequiresDedicatedAction(account.id)
            }
            if account.institutionID != original.institutionID,
               let institutionID = account.institutionID {
                guard let institution = current.institutions.first(where: {
                    $0.id == institutionID
                }) else {
                    throw AppStoreError.missingInstitution(institutionID)
                }
                guard !institution.isArchived else {
                    throw AppStoreError.inactiveInstitution(institutionID)
                }
            }
            var accounts = current.accounts
            guard account.isArchived || !accounts.contains(where: {
                $0.id != account.id
                    && !$0.isArchived
                    && ledgerNameComparisonKey($0.name)
                        == ledgerNameComparisonKey(account.name)
            }) else {
                throw AppStoreError.duplicateAccountName
            }
            accounts[index] = account
            return try self.replacingSnapshot(in: current, accounts: accounts)
        }
    }

    @discardableResult
    public func archiveAccount(id: UUID) async -> Bool {
        await mutate { current in
            guard let index = current.accounts.firstIndex(where: { $0.id == id }) else {
                throw AppStoreError.missingAccount(id)
            }
            guard !current.accounts[index].isArchived else { return current }
            try self.requireOutsideOpenFinancialReview(
                subjectKind: .account,
                subjectID: id,
                in: current
            )
            let activeAssetCount = current.portfolio.activeAssets.count {
                $0.accountID == id
            }
            guard activeAssetCount == 0 else {
                throw AppStoreError.accountHasActiveAssets(
                    accountID: id,
                    count: activeAssetCount
                )
            }
            var accounts = current.accounts
            accounts[index] = try accounts[index].archiving()
            return try self.replacingSnapshot(in: current, accounts: accounts)
        }
    }

    @discardableResult
    public func deleteAccount(id: UUID) async -> Bool {
        await mutate { current in
            guard current.accounts.contains(where: { $0.id == id }) else {
                throw AppStoreError.missingAccount(id)
            }
            guard !current.transfers.contains(where: {
                $0.sourceAccountID == id || $0.destinationAccountID == id
            }) else {
                throw AppStoreError.accountHasTransferHistory(id)
            }
            guard !current.referencedAccountIDs.contains(id) else {
                throw AppStoreError.accountHasAssetHistory(id)
            }
            return try self.replacingSnapshot(
                in: current,
                reviewCadenceHistory:
                    current.reviewCadenceHistory.removing(
                        subjectKind: .account,
                        subjectID: id
                    ),
                accounts: current.accounts.filter { $0.id != id }
            )
        }
    }

    @discardableResult
    public func setReviewCadence(
        _ cadence: ReviewCadence,
        subjectKind: ReviewSubjectKind,
        subjectID: UUID
    ) async -> Bool {
        await mutate { current in
            let isValidSubject: Bool
            switch subjectKind {
            case .account:
                isValidSubject = current.accounts.contains {
                    $0.id == subjectID && !$0.isArchived
                }
            case .liability:
                isValidSubject = current.portfolio.activeLiabilities
                    .contains { $0.id == subjectID }
            case .unassignedAsset:
                isValidSubject = current.portfolio.activeAssets
                    .contains {
                        $0.id == subjectID && $0.accountID == nil
                    }
            }
            guard isValidSubject else {
                throw AppStoreError.invalidReviewCadenceSubject(
                    subjectKind,
                    subjectID
                )
            }
            let latest = current.reviewCadenceHistory.latest(
                subjectKind: subjectKind,
                subjectID: subjectID
            )
            guard latest?.cadence != cadence else {
                return current
            }
            let setting = try ReviewCadenceSetting(
                subjectID: subjectID,
                subjectKind: subjectKind,
                version: (latest?.version ?? 0) + 1,
                cadence: cadence,
                configuredAt: self.clock.now()
            )
            return try self.replacingSnapshot(
                in: current,
                reviewCadenceHistory:
                    current.reviewCadenceHistory.appending(setting)
            )
        }
    }

    @discardableResult
    public func startFinancialReview(
        period: FinancialReviewPeriod,
        timeZone: TimeZone = .current
    ) async -> Bool {
        await mutate { current in
            if current.financialReviewSessionHistory
                .openSession(for: period) != nil {
                return current
            }
            if current
                .financialReviewSessionHistory
                .sessions.reversed()
                .contains(where: {
                    $0.period == period
                        && $0.status
                            == .completed
                        && $0
                            .completionLedgerRevision
                            == current.revision
                }) {
                return current
            }
            var calendar =
                Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            guard let referenceDate =
                    BusinessDateValidator.startOfDay(
                        year: period.end.year,
                        month: period.end.month,
                        day: period.end.day,
                        calendar: calendar
                    ) else {
                throw AppStoreError
                    .invalidFinancialReviewSession
            }
            guard let today =
                    FinancialDate.businessDate(
                        from: self.clock.now(),
                        timeZone: timeZone
                    ),
                  today.isAfter(period.end) else {
                throw AppStoreError
                    .invalidFinancialReviewSession
            }
            let dueFacts =
                ReviewCadenceEvaluator()
                    .dueReviews(
                        ledger: current,
                        referenceDate: referenceDate,
                        timeZone: timeZone
                    )
                    .filter {
                        !$0.dueDate.isAfter(
                            period.end
                        )
                    }
            let dueAccountIDs = dueFacts
                .filter {
                    $0.subjectKind == .account
                }.map(\.subjectID)
            let dueAssetIDs = dueFacts
                .filter {
                    $0.subjectKind
                        == .unassignedAsset
                }.map(\.subjectID)
            let dueLiabilityIDs = dueFacts
                .filter {
                    $0.subjectKind == .liability
                }.map(\.subjectID)
            let now = max(
                self.clock.now(),
                current.updatedAt
            )
            let (
                completionLedgerRevision,
                revisionOverflow
            ) = current.revision
                .addingReportingOverflow(1)
            guard !revisionOverflow else {
                throw AppStoreError
                    .revisionOverflow
            }
            let session =
                try FinancialReviewSession(
                    period: period,
                    initialAccountIDs:
                        dueAccountIDs,
                    initialAssetIDs:
                        dueAssetIDs,
                    initialLiabilityIDs:
                        dueLiabilityIDs,
                    sourceValuationIDs:
                        current.portfolio
                            .valuations.map(\.id),
                    sourceLiabilityObservationIDs:
                        current
                            .liabilityBalanceHistory
                            .observations.map(\.id),
                    sourceLedgerRevision:
                        current.revision,
                    completionLedgerRevision:
                        dueFacts.isEmpty
                            ? completionLedgerRevision
                            : nil,
                    timeZoneIdentifier:
                        timeZone.identifier,
                    status: dueFacts.isEmpty
                        ? .completed
                        : .inProgress,
                    startedAt: now,
                    selectedAccountID:
                        dueAccountIDs.first
                )
            return try self.replacingSnapshot(
                in: current,
                financialReviewSessionHistory:
                    current
                        .financialReviewSessionHistory
                        .replacing(session)
            )
        }
    }

    @discardableResult
    public func pauseFinancialReview(
        sessionID: UUID
    ) async -> Bool {
        await updateFinancialReviewSession(
            id: sessionID
        ) { session, now, _ in
            try session.pausing(at: now)
        }
    }

    @discardableResult
    public func resumeFinancialReview(
        sessionID: UUID
    ) async -> Bool {
        await updateFinancialReviewSession(
            id: sessionID
        ) { session, now, _ in
            try session.resuming(at: now)
        }
    }

    @discardableResult
    public func selectFinancialReviewAccount(
        sessionID: UUID,
        accountID: UUID
    ) async -> Bool {
        await updateFinancialReviewSession(
            id: sessionID
        ) { session, now, _ in
            try session.selecting(
                accountID: accountID,
                at: now
            )
        }
    }

    @discardableResult
    public func confirmFinancialReviewFact(
        sessionID: UUID,
        accountID: UUID,
        timeZone _: TimeZone = .current
    ) async -> Bool {
        await updateFinancialReviewSession(
            id: sessionID
        ) { session, now, current in
            guard session.initialAccountIDs
                    .contains(accountID),
                  current.accounts.contains(
                      where: {
                          $0.id == accountID
                              && !$0.isArchived
                      }
                  ) else {
                throw AppStoreError
                    .invalidFinancialReviewSession
            }
            try self
                .validateFinancialReviewConfirmation(
                    subject:
                        FinancialReviewSubject(
                            kind: .account,
                            id: accountID
                        ),
                    session: session,
                    snapshot: current,
                    availableAt: now,
                    timeZone:
                        session
                            .businessTimeZone
                )
            let evidenceRevision =
                try self
                    .financialReviewEvidenceRevision(
                        for: session,
                        in: current
                    )
            return try session.confirmingFact(
                accountID: accountID,
                evidenceLedgerRevision:
                    evidenceRevision,
                confirmedAt: now
            )
        }
    }

    @discardableResult
    public func confirmFinancialReviewAssetFact(
        sessionID: UUID,
        assetID: UUID,
        timeZone _: TimeZone = .current
    ) async -> Bool {
        await updateFinancialReviewSession(
            id: sessionID
        ) { session, now, current in
            guard session.initialAssetIDs
                    .contains(assetID),
                  current.portfolio.activeAssets
                    .contains(where: {
                        $0.id == assetID
                            && $0.accountID == nil
                    }) else {
                throw AppStoreError
                    .invalidFinancialReviewSession
            }
            try self
                .validateFinancialReviewConfirmation(
                    subject:
                        FinancialReviewSubject(
                            kind: .asset,
                            id: assetID
                        ),
                    session: session,
                    snapshot: current,
                    availableAt: now,
                    timeZone:
                        session
                            .businessTimeZone
                )
            let evidenceRevision =
                try self
                    .financialReviewEvidenceRevision(
                        for: session,
                        in: current
                    )
            return try session
                .confirmingAssetFact(
                    assetID: assetID,
                    evidenceLedgerRevision:
                        evidenceRevision,
                    confirmedAt: now
                )
        }
    }

    @discardableResult
    public func saveReconciliationDraft(
        _ draft: ReconciliationDraft
    ) async -> Bool {
        await mutate { current in
            guard draft.sourceLedgerRevision
                    == current.revision else {
                throw AppStoreError.staleReconciliationDraft(
                    expected: draft.sourceLedgerRevision,
                    actual: current.revision
                )
            }
            let targetIsValid: Bool
            switch draft.targetKind {
            case .cashAccount:
                targetIsValid = current.accounts.contains {
                    $0.id == draft.targetID
                        && !$0.isArchived
                        && $0.type
                            .supportsManualCashReconciliation
                }
            case .securitiesAccount:
                targetIsValid = current.accounts.contains {
                    $0.id == draft.targetID
                        && !$0.isArchived
                        && $0.type == .securities
                }
            case .liability:
                targetIsValid = current.portfolio
                    .activeLiabilities.contains {
                        $0.id == draft.targetID
                    }
            }
            guard targetIsValid,
                  draft.updatedAt <= self.clock.now() else {
                throw AppStoreError.invalidReconciliationDraft
            }
            return try self.replacingSnapshot(
                in: current,
                reconciliationWorkflowHistory:
                    current.reconciliationWorkflowHistory
                        .saving(draft)
            )
        }
    }

    @discardableResult
    public func undoReconciliation(
        recordID: UUID
    ) async -> Bool {
        await mutate { current in
            guard let record = current.reconciliationHistory
                .records.first(where: { $0.id == recordID }) else {
                if current.securitiesReconciliationHistory.records
                    .contains(where: { $0.id == recordID }) {
                    return try self
                        .undoSecuritiesReconciliation(
                            recordID: recordID,
                            in: current
                        )
                }
                if current.liabilityBalanceHistory
                    .reconciliationRecords.contains(
                        where: { $0.id == recordID }
                    ) {
                    return try self
                        .undoLiabilityReconciliation(
                            recordID: recordID,
                            in: current
                        )
                }
                throw AppStoreError
                    .missingReconciliationWorkflowRecord(recordID)
            }
            let effectiveStatus =
                current.reconciliationWorkflowHistory.status(
                    for: recordID
                ) ?? record.status
            guard effectiveStatus == .partial
                    || effectiveStatus == .reconciled else {
                throw AppStoreError
                    .reconciliationUndoHasDependencies(recordID)
            }
            let hasLaterReconciliation =
                current.reconciliationHistory.records.contains {
                    $0.id != record.id
                        && $0.accountID == record.accountID
                        && $0.resultLedgerRevision
                            > record.resultLedgerRevision
                }
                || current.securitiesReconciliationHistory.records
                    .contains {
                        $0.accountID == record.accountID
                            && $0.resultLedgerRevision
                                > record.resultLedgerRevision
                    }
            let hasReportDependency =
                current.reportHistory.reports.contains {
                    $0.sourceLedgerRevision
                        >= record.resultLedgerRevision
                }
            let hasPlanDependency =
                current.actionPlanHistory.plans.contains {
                    $0.sourceLedgerRevision
                        >= record.resultLedgerRevision
                }
            let hasBaselineDependency =
                current.monthEndBaselineHistory.baselines
                    .contains {
                        $0.sourceLedgerRevision
                            >= record.resultLedgerRevision
                    }
            guard !hasLaterReconciliation,
                  !hasReportDependency,
                  !hasPlanDependency,
                  !hasBaselineDependency else {
                throw AppStoreError
                    .reconciliationUndoHasDependencies(recordID)
            }
            let change = record.confirmedChange
            guard current.portfolio.valuations.contains(
                change.valuation
            ) else {
                throw AppStoreError
                    .reconciliationUndoFactsChanged(recordID)
            }
            var assets = current.portfolio.assets
            if change.createsAsset {
                guard let asset = assets.first(where: {
                    $0.id == change.asset.id
                }),
                asset == change.asset,
                current.portfolio.valuations.filter({
                    $0.assetID == asset.id
                }) == [change.valuation],
                !current.analysisInputState.transactions.contains(
                    where: { $0.assetID == asset.id }
                ) else {
                    throw AppStoreError
                        .reconciliationUndoFactsChanged(recordID)
                }
                assets.removeAll { $0.id == asset.id }
            } else {
                guard assets.contains(change.asset) else {
                    throw AppStoreError
                        .reconciliationUndoFactsChanged(recordID)
                }
            }
            let valuations = current.portfolio.valuations.filter {
                $0.id != change.valuation.id
            }
            let portfolio = try Portfolio(
                assets: assets,
                liabilities: current.portfolio.liabilities,
                valuations: valuations
            )
            let (resultRevision, overflow) = current.revision
                .addingReportingOverflow(1)
            guard !overflow else {
                throw AppStoreError.revisionOverflow
            }
            let workflow = try current
                .reconciliationWorkflowHistory.markingUndone(
                    recordID: record.id,
                    sourceLedgerRevision: current.revision,
                    resultLedgerRevision: resultRevision,
                    occurredAt: self.clock.now()
                )
            return try self.replacingSnapshot(
                in: current,
                portfolio: portfolio,
                reconciliationWorkflowHistory: workflow
            )
        }
    }

    private func workflowAfterConfirmation(
        _ confirmation:
            ReconciliationWorkflowEvent,
        correcting originalRecordID: UUID?,
        in current: LedgerSnapshot
    ) throws -> ReconciliationWorkflowHistory {
        guard confirmation.correctsRecordID
                == originalRecordID else {
            throw AppStoreError.invalidReconciliationCorrection(
                originalRecordID ?? confirmation.recordID
            )
        }
        var workflow =
            current.reconciliationWorkflowHistory
        if let originalRecordID {
            guard originalRecordID != confirmation.recordID,
                  let original = workflow.latestEvent(
                      for: originalRecordID
                  ),
                  original.targetKind == confirmation.targetKind,
                  original.targetID == confirmation.targetID,
                  original.status == .partial
                    || original.status == .reconciled else {
                throw AppStoreError
                    .invalidReconciliationCorrection(
                        originalRecordID
                    )
            }
        }
        workflow = try workflow.appending(
            confirmation,
            removingDraftID: confirmation.recordID
        )
        if let originalRecordID {
            workflow = try workflow.markingSuperseded(
                recordID: originalRecordID,
                replacementRecordID: confirmation.recordID,
                sourceLedgerRevision:
                    confirmation.sourceLedgerRevision,
                resultLedgerRevision:
                    confirmation.resultLedgerRevision,
                occurredAt: confirmation.occurredAt
            )
        }
        return workflow
    }

    private func undoSecuritiesReconciliation(
        recordID: UUID,
        in current: LedgerSnapshot
    ) throws -> LedgerSnapshot {
        guard let record = current.securitiesReconciliationHistory
            .records.first(where: { $0.id == recordID }) else {
            throw AppStoreError
                .missingReconciliationWorkflowRecord(recordID)
        }
        let effectiveStatus =
            current.reconciliationWorkflowHistory.status(
                for: record.id
            ) ?? record.status
        guard effectiveStatus == .partial
                || effectiveStatus == .reconciled else {
            throw AppStoreError
                .reconciliationUndoHasDependencies(recordID)
        }
        let hasLaterReconciliation =
            current.securitiesReconciliationHistory.records.contains {
                $0.id != record.id
                    && $0.accountID == record.accountID
                    && $0.resultLedgerRevision
                        > record.resultLedgerRevision
            }
            || current.reconciliationHistory.records.contains {
                $0.accountID == record.accountID
                    && $0.resultLedgerRevision
                        > record.resultLedgerRevision
            }
        let hasReportDependency =
            current.reportHistory.reports.contains {
                $0.sourceLedgerRevision
                    >= record.resultLedgerRevision
            }
        let hasPlanDependency =
            current.actionPlanHistory.plans.contains {
                $0.sourceLedgerRevision
                    >= record.resultLedgerRevision
            }
        let hasBaselineDependency =
            current.monthEndBaselineHistory.baselines.contains {
                $0.sourceLedgerRevision
                    >= record.resultLedgerRevision
            }
        guard !hasLaterReconciliation,
              !hasReportDependency,
              !hasPlanDependency,
              !hasBaselineDependency else {
            throw AppStoreError
                .reconciliationUndoHasDependencies(recordID)
        }

        let valuationIDs = Set(
            record.decisions.compactMap(\.valuationID)
        )
        guard !valuationIDs.isEmpty
                ? Set(record.createdValuationSnapshots.map(\.id))
                    == valuationIDs
                : record.createdValuationSnapshots.isEmpty,
              record.createdValuationSnapshots.allSatisfy({
                  current.portfolio.valuations.contains($0)
              }) else {
            throw AppStoreError
                .reconciliationUndoFactsChanged(recordID)
        }
        let createdAssetIDs = Set(
            record.decisions.compactMap {
                $0.outcome == .created ? $0.assetID : nil
            }
        )
        guard createdAssetIDs.isEmpty
                ? record.createdAssetSnapshots.isEmpty
                : Set(record.createdAssetSnapshots.map(\.id))
                    == createdAssetIDs else {
            throw AppStoreError
                .reconciliationUndoFactsChanged(recordID)
        }
        for assetSnapshot in record.createdAssetSnapshots {
            guard current.portfolio.assets.contains(assetSnapshot),
                  current.portfolio.valuations.filter({
                      $0.assetID == assetSnapshot.id
                  }).allSatisfy({
                      valuationIDs.contains($0.id)
                  }),
                  !current.analysisInputState.transactions.contains(
                      where: { $0.assetID == assetSnapshot.id }
                  ) else {
                throw AppStoreError
                    .reconciliationUndoFactsChanged(recordID)
            }
        }

        let positionAdjustments = current
            .positionReconciliationAdjustmentHistory
            .positionAdjustments.filter {
                $0.reconciliationRecordID == record.id
            }
        let costAdjustments = current
            .positionReconciliationAdjustmentHistory
            .costBasisAdjustments.filter {
                $0.reconciliationRecordID == record.id
            }
        let positionByAssetID = Dictionary(
            uniqueKeysWithValues:
                positionAdjustments.map { ($0.assetID, $0) }
        )
        let costByAssetID = Dictionary(
            uniqueKeysWithValues:
                costAdjustments.map { ($0.assetID, $0) }
        )
        var assets: [Asset] = []
        for asset in current.portfolio.assets {
            if createdAssetIDs.contains(asset.id) {
                continue
            }
            let position = positionByAssetID[asset.id]
            let cost = costByAssetID[asset.id]
            if let position,
               asset.quantity != position.afterQuantity {
                throw AppStoreError
                    .reconciliationUndoFactsChanged(recordID)
            }
            if let cost,
               asset.costBasis != cost.afterCostBasis {
                throw AppStoreError
                    .reconciliationUndoFactsChanged(recordID)
            }
            if position != nil || cost != nil {
                let restoredQuantity: Decimal?
                if let position {
                    restoredQuantity = position.beforeQuantity
                } else {
                    restoredQuantity = asset.quantity
                }
                let restoredCostBasis: Money?
                if let cost {
                    restoredCostBasis = cost.beforeCostBasis
                } else {
                    restoredCostBasis = asset.costBasis
                }
                assets.append(
                    try Asset(
                        id: asset.id,
                        name: asset.name,
                        category: asset.category,
                        market: asset.market,
                        currency: asset.currency,
                        liquidity: asset.liquidity,
                        instrumentIdentifier:
                            asset.instrumentIdentifier,
                        quantity: restoredQuantity,
                        costBasis: restoredCostBasis,
                        maturityDate: asset.maturityDate,
                        renewalDate: asset.renewalDate,
                        accountID: asset.accountID,
                        isArchived: asset.isArchived
                    )
                )
            } else {
                assets.append(asset)
            }
        }
        let portfolio = try Portfolio(
            assets: assets,
            liabilities: current.portfolio.liabilities,
            valuations: current.portfolio.valuations.filter {
                !valuationIDs.contains($0.id)
            }
        )
        let (resultRevision, overflow) = current.revision
            .addingReportingOverflow(1)
        guard !overflow else {
            throw AppStoreError.revisionOverflow
        }
        let workflow = try current
            .reconciliationWorkflowHistory.markingUndone(
                recordID: record.id,
                sourceLedgerRevision: current.revision,
                resultLedgerRevision: resultRevision,
                occurredAt: self.clock.now()
            )
        return try self.replacingSnapshot(
            in: current,
            portfolio: portfolio,
            reconciliationWorkflowHistory: workflow
        )
    }

    private func undoLiabilityReconciliation(
        recordID: UUID,
        in current: LedgerSnapshot
    ) throws -> LedgerSnapshot {
        guard let record = current.liabilityBalanceHistory
            .reconciliationRecords.first(where: {
                $0.id == recordID
            }) else {
            throw AppStoreError
                .missingReconciliationWorkflowRecord(recordID)
        }
        let effectiveStatus =
            current.reconciliationWorkflowHistory.status(
                for: record.id
            ) ?? .reconciled
        guard effectiveStatus == .reconciled else {
            throw AppStoreError
                .reconciliationUndoHasDependencies(recordID)
        }
        let hasLaterReconciliation = current
            .liabilityBalanceHistory.reconciliationRecords.contains {
                $0.id != record.id
                    && $0.liabilityID == record.liabilityID
                    && $0.resultLedgerRevision
                        > record.resultLedgerRevision
            }
        let hasReportDependency =
            current.reportHistory.reports.contains {
                $0.sourceLedgerRevision
                    >= record.resultLedgerRevision
            }
        let hasPlanDependency =
            current.actionPlanHistory.plans.contains {
                $0.sourceLedgerRevision
                    >= record.resultLedgerRevision
            }
        let hasBaselineDependency =
            current.monthEndBaselineHistory.baselines.contains {
                $0.sourceLedgerRevision
                    >= record.resultLedgerRevision
            }
        guard !hasLaterReconciliation,
              !hasReportDependency,
              !hasPlanDependency,
              !hasBaselineDependency,
              let liabilityIndex = current.portfolio.liabilities
                .firstIndex(where: {
                    $0.id == record.liabilityID
                }),
              let observation = current.liabilityBalanceHistory
                .observations.first(where: {
                    $0.id == record.observationID
                }),
              current.liabilityBalanceHistory.effectiveObservation(
                  for: record.liabilityID,
                  workflowHistory:
                      current.reconciliationWorkflowHistory
              )?.id == observation.id,
              current.portfolio.liabilities[liabilityIndex]
                .balance == observation.balance else {
            throw AppStoreError
                .reconciliationUndoFactsChanged(recordID)
        }
        let previousBalance = record.previousObservationID.flatMap {
            previousID in
            current.liabilityBalanceHistory.observations
                .first(where: { $0.id == previousID })?.balance
        } ?? Money.zero(currency: observation.balance.currency)
        let liability = current.portfolio.liabilities[
            liabilityIndex
        ]
        var liabilities = current.portfolio.liabilities
        liabilities[liabilityIndex] = try Liability(
            id: liability.id,
            name: liability.name,
            kind: liability.kind,
            balance: previousBalance,
            annualInterestRate: liability.annualInterestRate,
            monthlyPayment: liability.monthlyPayment,
            dueDate: liability.dueDate,
            isArchived: liability.isArchived
        )
        let portfolio = try Portfolio(
            assets: current.portfolio.assets,
            liabilities: liabilities,
            valuations: current.portfolio.valuations
        )
        let (resultRevision, overflow) = current.revision
            .addingReportingOverflow(1)
        guard !overflow else {
            throw AppStoreError.revisionOverflow
        }
        let workflow = try current
            .reconciliationWorkflowHistory.markingUndone(
                recordID: record.id,
                sourceLedgerRevision: current.revision,
                resultLedgerRevision: resultRevision,
                occurredAt: self.clock.now()
            )
        return try self.replacingSnapshot(
            in: current,
            portfolio: portfolio,
            reconciliationWorkflowHistory: workflow
        )
    }

    @discardableResult
    public func addTransfer(
        _ transfer: Transfer,
        timeZone: TimeZone = .current
    ) async -> Bool {
        await mutate { current in
            guard !transfer.isVoided else {
                throw AppStoreError.voidedTransfer(transfer.id)
            }
            guard current.transfers.count < LedgerSnapshot.maximumTransferCount else {
                throw AppStoreError.transferLimitReached
            }
            guard !current.transfers.contains(where: { $0.id == transfer.id }) else {
                throw AppStoreError.duplicateTransfer(transfer.id)
            }
            for accountID in [
                transfer.sourceAccountID,
                transfer.destinationAccountID
            ] {
                guard let account = current.accounts.first(where: {
                    $0.id == accountID
                }) else {
                    throw AppStoreError.missingAccount(accountID)
                }
                guard !account.isArchived else {
                    throw AppStoreError.inactiveAccount(accountID)
                }
            }
            guard try self.isTransferDateAllowed(
                transfer.date,
                timeZone: timeZone
            ) else {
                throw AppStoreError.futureTransferDate
            }
            return try self.replacingSnapshot(
                in: current,
                transfers: current.transfers + [transfer]
            )
        }
    }

    @discardableResult
    public func voidTransfer(id: UUID) async -> Bool {
        await mutate { current in
            guard let index = current.transfers.firstIndex(where: { $0.id == id }) else {
                throw AppStoreError.missingTransfer(id)
            }
            guard !current.transfers[index].isVoided else {
                throw AppStoreError.voidedTransfer(id)
            }
            var transfers = current.transfers
            transfers[index] = try transfers[index].voiding()
            return try self.replacingSnapshot(in: current, transfers: transfers)
        }
    }

    public func addAsset(
        _ asset: Asset,
        initialValuation: Valuation,
        reviewCadence: ReviewCadence? = nil
    ) async {
        await mutate { current in
            try self.snapshotAddingAsset(
                asset,
                initialValuation:
                    initialValuation,
                reviewCadence:
                    reviewCadence,
                in: current,
                advancingOnboardingTo: nil
            )
        }
    }

    @discardableResult
    public func addOnboardingAsset(
        _ asset: Asset,
        initialValuation: Valuation,
        reviewCadence: ReviewCadence? = nil,
        advancingTo progress:
            OnboardingProgress
    ) async -> Bool {
        await mutate { current in
            try self.snapshotAddingAsset(
                asset,
                initialValuation:
                    initialValuation,
                reviewCadence:
                    reviewCadence,
                in: current,
                advancingOnboardingTo:
                    progress
            )
        }
    }

    public func previewManualCashReconciliation(
        _ input: ManualCashReconciliationInput,
        timeZone: TimeZone = .current
    ) throws -> ManualCashReconciliationPreview {
        guard let current = snapshot else {
            throw AppStoreError.noSnapshot
        }
        guard operation == .none else {
            throw AppStoreError.busy
        }
        guard let account = current.accounts.first(where: { $0.id == input.accountID }) else {
            throw AppStoreError.missingAccount(input.accountID)
        }
        guard !account.isArchived else {
            throw AppStoreError.inactiveAccount(input.accountID)
        }
        guard account.type.supportsManualCashReconciliation else {
            throw AppStoreError.unsupportedCashReconciliationAccountType(account.type)
        }
        guard let todayDate =
                FinancialDate.businessDate(
                    from: clock.now(),
                    timeZone: timeZone
                ) else {
            throw AppStoreError.invalidSnapshot
        }
        guard !input.asOf.isAfter(todayDate) else {
            throw AppStoreError.futureReconciliationDate
        }

        let matchingAssets = current.portfolio.activeAssets.filter {
            $0.accountID == account.id
                && $0.category == .cash
                && $0.currency == input.balance.currency
        }
        guard matchingAssets.count <= 1 else {
            throw AppStoreError.ambiguousCashAssets(
                accountID: account.id,
                currency: input.balance.currency
            )
        }

        let recordID = UUID()
        let snapshot = try ReconciliationSnapshot(
            accountID: account.id,
            asOf: input.asOf,
            balance: input.balance,
            sourceType: .manualCash
        )
        let asset: Asset
        let createsAsset: Bool
        let previousValuation: Valuation?
        if let existing = matchingAssets.first {
            asset = existing
            createsAsset = false
            previousValuation = current.portfolio.latestValuation(for: existing.id)
            guard !current.portfolio.valuations.contains(where: {
                $0.assetID == existing.id && $0.asOf == input.asOf.utcStartDate
            }) else {
                throw AppStoreError.valuationDateConflict(
                    assetID: existing.id,
                    asOf: input.asOf.utcStartDate
                )
            }
        } else {
            guard let requestedName = input.newCashAssetName else {
                throw AppStoreError.cashAssetNameRequired
            }
            let name = normalizedLedgerName(requestedName)
            guard !name.isEmpty else {
                throw AppStoreError.cashAssetNameRequired
            }
            asset = try Asset(
                name: name,
                category: .cash,
                market: .notApplicable,
                currency: input.balance.currency,
                liquidity: .high,
                accountID: account.id
            )
            createsAsset = true
            previousValuation = nil
        }
        let valuation = try Valuation(
            assetID: asset.id,
            value: input.balance,
            asOf: input.asOf.utcStartDate,
            source: "手工对账",
            method: .manual,
            note: "Reconciliation \(recordID.uuidString)"
        )
        let previousBalance = previousValuation?.value
        let difference = try input.balance.subtracting(
            previousBalance ?? Money.zero(currency: input.balance.currency)
        )
        let change = try ReconciliationCandidateChange(
            asset: asset,
            valuation: valuation,
            createsAsset: createsAsset,
            previousBalance: previousBalance,
            previousEvidenceDate: previousValuation?.asOf,
            balanceDifference: difference,
            reconciliationDate: input.asOf
        )
        return try ManualCashReconciliationPreview(
            recordID: recordID,
            sourceLedgerRevision: current.revision,
            snapshot: snapshot,
            change: change
        )
    }

    public func previewCSVReconciliation(
        row: CashReconciliationCSVValidRow,
        fileFingerprint: String,
        mappingTemplateVersionID: UUID?,
        sourceLabel: String?,
        newCashAssetName: String? = nil
    ) throws -> ManualCashReconciliationPreview {
        guard let current = snapshot else {
            throw AppStoreError.noSnapshot
        }
        if let mappingTemplateVersionID,
           !current.reconciliationMappingTemplateHistory.versions.contains(where: {
               $0.id == mappingTemplateVersionID
           }) {
            throw AppStoreError.missingReconciliationMappingTemplateVersion(
                mappingTemplateVersionID
            )
        }
        guard current.reconciliationHistory.records.allSatisfy({
            $0.importAudit?.normalizedSnapshotFingerprint
                != row.normalizedSnapshotFingerprint
        }) else {
            throw AppStoreError.duplicateReconciliationSnapshot(
                row.normalizedSnapshotFingerprint
            )
        }
        let audit = try ReconciliationImportAudit(
            fileFingerprint: fileFingerprint,
            normalizedSnapshotFingerprint: row.normalizedSnapshotFingerprint,
            mappingTemplateVersionID: mappingTemplateVersionID,
            sourceLabel: sourceLabel,
            sourceValue: row.sourceValue
        )
        let input = try ManualCashReconciliationInput(
            accountID: row.input.accountID,
            asOf: row.input.asOf,
            balance: row.input.balance,
            newCashAssetName: newCashAssetName
        )
        let manualPreview = try previewManualCashReconciliation(input)
        let csvSnapshot = try ReconciliationSnapshot(
            id: manualPreview.snapshot.id,
            accountID: manualPreview.snapshot.accountID,
            asOf: manualPreview.snapshot.asOf,
            balance: manualPreview.snapshot.balance,
            sourceType: .csvCash
        )
        return try ManualCashReconciliationPreview(
            recordID: manualPreview.recordID,
            sourceLedgerRevision: manualPreview.sourceLedgerRevision,
            snapshot: csvSnapshot,
            change: manualPreview.change,
            importAudit: audit
        )
    }

    @discardableResult
    public func confirmManualCashReconciliation(
        _ preview: ManualCashReconciliationPreview,
        correcting originalRecordID: UUID? = nil
    ) async -> Bool {
        await mutate { current in
            guard current.revision == preview.sourceLedgerRevision else {
                throw AppStoreError.staleReconciliationPreview(
                    expected: preview.sourceLedgerRevision,
                    actual: current.revision
                )
            }
            guard !current.reconciliationHistory.records.contains(where: {
                $0.id == preview.recordID
            }) else {
                throw AppStoreError.duplicateReconciliationRecord(preview.recordID)
            }
            guard let account = current.accounts.first(where: {
                $0.id == preview.snapshot.accountID
            }) else {
                throw AppStoreError.missingAccount(preview.snapshot.accountID)
            }
            guard !account.isArchived else {
                throw AppStoreError.inactiveAccount(account.id)
            }

            var assets = current.portfolio.assets
            if preview.change.createsAsset {
                guard !assets.contains(where: { $0.id == preview.change.asset.id }) else {
                    throw AppStoreError.duplicateAsset(preview.change.asset.id)
                }
                assets.append(preview.change.asset)
            } else {
                guard assets.contains(preview.change.asset) else {
                    throw AppStoreError.invalidReconciliation
                }
            }
            guard !current.portfolio.valuations.contains(where: {
                $0.id == preview.change.valuation.id
                    || ($0.assetID == preview.change.valuation.assetID
                        && $0.asOf == preview.change.valuation.asOf)
            }) else {
                throw AppStoreError.valuationDateConflict(
                    assetID: preview.change.valuation.assetID,
                    asOf: preview.change.valuation.asOf
                )
            }
            let portfolio = try Portfolio(
                assets: assets,
                liabilities: current.portfolio.liabilities,
                valuations: current.portfolio.valuations + [preview.change.valuation]
            )
            let (resultRevision, overflow) = current.revision.addingReportingOverflow(1)
            guard !overflow else {
                throw AppStoreError.revisionOverflow
            }
            let record = try ReconciliationRecord(
                id: preview.recordID,
                accountID: account.id,
                status: .reconciled,
                snapshot: preview.snapshot,
                confirmedChange: preview.change,
                sourceLedgerRevision: current.revision,
                resultLedgerRevision: resultRevision,
                createdAt: self.clock.now(),
                importAudit: preview.importAudit
            )
            let history = try ReconciliationHistory(
                records: current.reconciliationHistory.records + [record]
            )
            let workflow = try self
                .workflowAfterConfirmation(
                    ReconciliationWorkflowEvent(
                        recordID: record.id,
                        targetKind: .cashAccount,
                        targetID: account.id,
                        sequence: 1,
                        status: .reconciled,
                        blockingScopes: [],
                        sourceLedgerRevision:
                            record.sourceLedgerRevision,
                        resultLedgerRevision:
                            record.resultLedgerRevision,
                        occurredAt: record.createdAt,
                        correctsRecordID: originalRecordID
                    ),
                    correcting: originalRecordID,
                    in: current
                )
            return try self.replacingSnapshot(
                in: current,
                portfolio: portfolio,
                reconciliationHistory: history,
                reconciliationWorkflowHistory: workflow
            )
        }
    }

    public func previewLiabilityReconciliation(
        _ input: LiabilityReconciliationInput,
        timeZone: TimeZone = .current
    ) throws -> LiabilityReconciliationPreview {
        guard let current = snapshot else {
            throw AppStoreError.noSnapshot
        }
        guard let liability = current.portfolio.liabilities.first(where: {
            $0.id == input.liabilityID
        }) else {
            throw AppStoreError.missingLiability(input.liabilityID)
        }
        guard !liability.isArchived else {
            throw AppStoreError.inactiveLiability(liability.id)
        }
        guard liability.balance.currency == input.balance.currency else {
            throw AppStoreError.liabilityObservationCurrencyMismatch(
                expected: liability.balance.currency,
                actual: input.balance.currency
            )
        }
        let today = try liabilityObservationDate(
            at: clock.now(),
            timeZone: timeZone
        )
        guard !input.asOf.isAfter(today) else {
            throw AppStoreError.futureLiabilityObservationDate
        }
        guard !current.liabilityBalanceHistory.observations.contains(where: {
            $0.liabilityID == liability.id && $0.asOf == input.asOf
        }) else {
            throw AppStoreError.liabilityObservationDateConflict(
                liabilityID: liability.id,
                asOf: input.asOf
            )
        }
        let previous = current.liabilityBalanceHistory
            .effectiveObservation(
                for: liability.id,
                workflowHistory:
                    current.reconciliationWorkflowHistory
            )
        let observation = try LiabilityBalanceObservation(
            liabilityID: liability.id,
            asOf: input.asOf,
            balance: input.balance,
            sourceType: .manualReconciliation,
            sourceLabel: input.sourceLabel,
            createdAt: clock.now()
        )
        let difference = try input.balance.subtracting(
            previous?.balance ?? Money.zero(currency: input.balance.currency)
        )
        return LiabilityReconciliationPreview(
            recordID: UUID(),
            sourceLedgerRevision: current.revision,
            liability: liability,
            previousObservation: previous,
            observation: observation,
            balanceDifference: difference
        )
    }

    @discardableResult
    public func confirmLiabilityReconciliation(
        _ preview: LiabilityReconciliationPreview,
        correcting originalRecordID: UUID? = nil
    ) async -> Bool {
        await mutate { current in
            guard current.revision == preview.sourceLedgerRevision else {
                throw AppStoreError.staleLiabilityReconciliationPreview
            }
            guard !current.liabilityBalanceHistory.reconciliationRecords
                .contains(where: { $0.id == preview.recordID }) else {
                throw AppStoreError.duplicateLiabilityReconciliationRecord(
                    preview.recordID
                )
            }
            guard let index = current.portfolio.liabilities.firstIndex(
                where: { $0.id == preview.liability.id }
            ) else {
                throw AppStoreError.missingLiability(preview.liability.id)
            }
            let liability = current.portfolio.liabilities[index]
            guard !liability.isArchived else {
                throw AppStoreError.inactiveLiability(liability.id)
            }
            guard liability == preview.liability,
                  preview.observation.liabilityID == liability.id,
                  preview.observation.sourceType == .manualReconciliation,
                  preview.observation.balance.currency
                    == liability.balance.currency,
                  current.liabilityBalanceHistory.effectiveObservation(
                      for: liability.id,
                      workflowHistory:
                          current.reconciliationWorkflowHistory
                  ) == preview.previousObservation,
                  !current.liabilityBalanceHistory.observations.contains(
                      where: {
                          $0.id == preview.observation.id
                              || ($0.liabilityID == liability.id
                                  && $0.asOf == preview.observation.asOf)
                      }
                  ),
                  let expectedDifference = try? preview.observation.balance
                    .subtracting(
                        preview.previousObservation?.balance
                            ?? Money.zero(
                                currency: preview.observation.balance.currency
                            )
                    ),
                  expectedDifference == preview.balanceDifference else {
                throw AppStoreError.invalidReconciliation
            }
            let (resultRevision, overflow) = current.revision
                .addingReportingOverflow(1)
            guard !overflow else {
                throw AppStoreError.revisionOverflow
            }
            let record = try LiabilityReconciliationRecord(
                id: preview.recordID,
                liabilityID: liability.id,
                observationID: preview.observation.id,
                previousObservationID: preview.previousObservation?.id,
                balanceDifference: preview.balanceDifference,
                sourceLedgerRevision: current.revision,
                resultLedgerRevision: resultRevision,
                createdAt: self.clock.now()
            )
            let history = try LiabilityBalanceHistory(
                observations:
                    current.liabilityBalanceHistory.observations
                        + [preview.observation],
                reconciliationRecords:
                    current.liabilityBalanceHistory.reconciliationRecords
                        + [record]
            )
            var liabilities = current.portfolio.liabilities
            if history.effectiveObservation(
                for: liability.id,
                workflowHistory:
                    current.reconciliationWorkflowHistory
            )?.id
                == preview.observation.id {
                liabilities[index] = try Liability(
                    id: liability.id,
                    name: liability.name,
                    kind: liability.kind,
                    balance: preview.observation.balance,
                    annualInterestRate: liability.annualInterestRate,
                    monthlyPayment: liability.monthlyPayment,
                    dueDate: liability.dueDate,
                    isArchived: liability.isArchived
                )
            }
            let portfolio = try Portfolio(
                assets: current.portfolio.assets,
                liabilities: liabilities,
                valuations: current.portfolio.valuations
            )
            let workflow = try self
                .workflowAfterConfirmation(
                    ReconciliationWorkflowEvent(
                        recordID: record.id,
                        targetKind: .liability,
                        targetID: liability.id,
                        sequence: 1,
                        status: .reconciled,
                        blockingScopes: [],
                        sourceLedgerRevision:
                            record.sourceLedgerRevision,
                        resultLedgerRevision:
                            record.resultLedgerRevision,
                        occurredAt: record.createdAt,
                        correctsRecordID: originalRecordID
                    ),
                    correcting: originalRecordID,
                    in: current
                )
            return try self.replacingSnapshot(
                in: current,
                portfolio: portfolio,
                liabilityBalanceHistory: history,
                reconciliationWorkflowHistory: workflow
            )
        }
    }

    @discardableResult
    public func saveReconciliationMappingTemplate(
        _ version: ReconciliationMappingTemplateVersion
    ) async -> Bool {
        await mutate { current in
            let history = try ReconciliationMappingTemplateHistory(
                versions: current.reconciliationMappingTemplateHistory.versions
                    + [version]
            )
            return try self.replacingSnapshot(
                in: current,
                reconciliationMappingTemplateHistory: history
            )
        }
    }

    @discardableResult
    public func deleteReconciliationMappingTemplate(
        templateID: UUID
    ) async -> Bool {
        await mutate { current in
            let versions = current.reconciliationMappingTemplateHistory.versions.filter {
                $0.templateID == templateID
            }
            guard !versions.isEmpty else {
                throw AppStoreError.missingReconciliationMappingTemplate(templateID)
            }
            let versionIDs = Set(versions.map(\.id))
            guard current.reconciliationHistory.records.allSatisfy({
                guard let importedVersionID = $0.importAudit?.mappingTemplateVersionID else {
                    return true
                }
                return !versionIDs.contains(importedVersionID)
            }) else {
                throw AppStoreError.reconciliationMappingTemplateInUse(templateID)
            }
            let history = try ReconciliationMappingTemplateHistory(
                versions: current.reconciliationMappingTemplateHistory.versions.filter {
                    $0.templateID != templateID
                }
            )
            return try self.replacingSnapshot(
                in: current,
                reconciliationMappingTemplateHistory: history
            )
        }
    }

    @discardableResult
    public func applyAssetImport(
        _ proposal: AssetImportProposal,
        advancingOnboardingTo
            onboardingProgress:
                OnboardingProgress? = nil
    ) async -> Bool {
        await mutate { current in
            let batch = proposal.batch
            guard !current.importHistory.batches.contains(where: {
                !$0.isReverted && $0.fileFingerprint == batch.fileFingerprint
            }) else {
                throw AppStoreError.duplicateImportFile(batch.fileFingerprint)
            }
            guard !current.importHistory.batches.contains(where: { $0.id == batch.id }) else {
                throw AppStoreError.duplicateImportBatch(batch.id)
            }

            let activeIdentities = Set(current.importHistory.batches.lazy
                .filter { !$0.isReverted }
                .flatMap(\.acceptedRows)
                .compactMap(\.identityFingerprint))
            for row in batch.acceptedRows {
                guard row.asset.category
                        != .stock else {
                    throw AppStoreError
                        .invalidImportProposal
                }
                try self.requireAssignableAccount(for: row.asset, in: current)
                guard !current.portfolio.assets.contains(where: { $0.id == row.asset.id }),
                      !current.portfolio.valuations.contains(where: {
                          $0.id == row.valuation.id
                            || ($0.assetID == row.valuation.assetID
                                && $0.asOf == row.valuation.asOf)
                      }),
                      row.identityFingerprint.map({ !activeIdentities.contains($0) }) ?? true
                else {
                    throw AppStoreError.invalidImportProposal
                }
            }

            do {
                let portfolio = try Portfolio(
                    assets: current.portfolio.assets + batch.acceptedRows.map(\.asset),
                    liabilities: current.portfolio.liabilities,
                    valuations: current.portfolio.valuations
                        + batch.acceptedRows.map(\.valuation)
                )
                let history = try ImportHistory(
                    batches: current.importHistory.batches + [batch]
                )
                return try self.replacingSnapshot(
                    in: current,
                    portfolio: portfolio,
                    importHistory: history,
                    onboardingProgress:
                        onboardingProgress.map {
                            Optional.some($0)
                        }
                )
            } catch is ImportHistoryError {
                throw AppStoreError.invalidImportProposal
            }
        }
    }

    @discardableResult
    public func revertAssetImport(batchID: UUID) async -> Bool {
        await mutate { current in
            guard let batchIndex = current.importHistory.batches.firstIndex(where: {
                $0.id == batchID
            }) else {
                throw AppStoreError.missingImportBatch(batchID)
            }
            let batch = current.importHistory.batches[batchIndex]
            guard !batch.isReverted else {
                throw AppStoreError.importBatchAlreadyReverted(batchID)
            }

            let importedAssetIDs = Set(batch.acceptedRows.map(\.asset.id))
            let importedValuationIDs = Set(batch.acceptedRows.map(\.valuation.id))
            for row in batch.acceptedRows {
                guard current.portfolio.assets.contains(row.asset),
                      current.portfolio.valuations.contains(row.valuation) else {
                    throw AppStoreError.importBatchChanged(batchID)
                }
            }
            let hasAdditionalValuations = current.portfolio.valuations.contains {
                importedAssetIDs.contains($0.assetID) && !importedValuationIDs.contains($0.id)
            }
            let hasTransactions = current.analysisInputState.transactions.contains {
                importedAssetIDs.contains($0.assetID)
            }
            let hasHistoryCoverage = !importedAssetIDs.isDisjoint(
                with: current.analysisInputState.completeTransactionHistoryAssetIDs
            )
            guard !hasAdditionalValuations, !hasTransactions, !hasHistoryCoverage else {
                throw AppStoreError.importBatchHasDependencies(batchID)
            }

            var batches = current.importHistory.batches
            batches[batchIndex] = try batch.reverting(at: self.clock.now())
            do {
                let portfolio = try Portfolio(
                    assets: current.portfolio.assets.filter {
                        !importedAssetIDs.contains($0.id)
                    },
                    liabilities: current.portfolio.liabilities,
                    valuations: current.portfolio.valuations.filter {
                        !importedValuationIDs.contains($0.id)
                    }
                )
                return try self.replacingSnapshot(
                    in: current,
                    portfolio: portfolio,
                    importHistory: ImportHistory(batches: batches)
                )
            } catch is ImportHistoryError {
                throw AppStoreError.invalidImportProposal
            }
        }
    }

    @discardableResult
    public func confirmSecuritiesReconciliation(
        _ proposal: SecuritiesReconciliationProposal,
        correcting originalRecordID: UUID? = nil
    ) async -> Bool {
        await mutate { current in
            guard current.revision == proposal.sourceLedgerRevision else {
                throw AppStoreError
                    .staleSecuritiesReconciliationPreview(
                        expected: proposal.sourceLedgerRevision,
                        actual: current.revision
                    )
            }
            guard let account = current.accounts.first(where: {
                $0.id == proposal.accountID
            }),
            !account.isArchived,
            account.type == .securities else {
                throw AppStoreError
                    .invalidSecuritiesReconciliationAccount(
                        proposal.accountID
                    )
            }
            guard !current.securitiesReconciliationHistory.records
                .contains(where: { $0.id == proposal.recordID }) else {
                throw AppStoreError
                    .duplicateSecuritiesReconciliationRecord(
                        proposal.recordID
                    )
            }
            guard !current.securitiesReconciliationHistory.records
                .contains(where: {
                    $0.fileFingerprint == proposal.fileFingerprint
                }) else {
                throw AppStoreError
                    .duplicateSecuritiesReconciliationFile(
                        proposal.fileFingerprint
                    )
            }
            let existingAssetIDs = Set(
                current.portfolio.assets.map(\.id)
            )
            let newAssetIDs = Set(proposal.newAssets.map(\.id))
            let newAssetsBelongToAccount =
                proposal.newAssets.allSatisfy({
                    !$0.isArchived
                        && $0.accountID == account.id
                        && $0.category != .stock
                })
            guard newAssetIDs.count == proposal.newAssets.count,
                  newAssetIDs.isDisjoint(with: existingAssetIDs),
                  newAssetsBelongToAccount else {
                throw AppStoreError
                    .invalidSecuritiesReconciliationProposal
            }
            let resultingAssets =
                current.portfolio.assets + proposal.newAssets
            let resultingAssetIDs = Set(resultingAssets.map(\.id))
            let existingValuationIDs = Set(
                current.portfolio.valuations.map(\.id)
            )
            let newValuationIDs = Set(proposal.valuations.map(\.id))
            let valuationsBelongToAssets =
                proposal.valuations.allSatisfy({
                    resultingAssetIDs.contains($0.assetID)
                })
            guard newValuationIDs.count == proposal.valuations.count,
                  newValuationIDs.isDisjoint(
                    with: existingValuationIDs
                  ),
                  valuationsBelongToAssets else {
                throw AppStoreError
                    .invalidSecuritiesReconciliationProposal
            }
            let decisionValuationIDs = Set(
                proposal.decisions.compactMap(\.valuationID)
            )
            guard decisionValuationIDs == newValuationIDs,
                  proposal.decisions.count <= 10_000,
                  !proposal.decisions.isEmpty else {
                throw AppStoreError
                    .invalidSecuritiesReconciliationProposal
            }
            let resultRevision = current.revision + 1
            let confirmationTime = self.clock.now()
            let record = try SecuritiesReconciliationRecord(
                id: proposal.recordID,
                accountID: proposal.accountID,
                status: proposal.unresolvedRowCount == 0
                    && proposal.invalidRowCount == 0
                    ? .reconciled
                    : .partial,
                fileFingerprint: proposal.fileFingerprint,
                sourceLabel: proposal.sourceLabel,
                decisions: proposal.decisions,
                createdAssetSnapshots: proposal.newAssets,
                createdValuationSnapshots: proposal.valuations,
                invalidRowCount: proposal.invalidRowCount,
                cashRowCount: proposal.cashRowCount,
                unresolvedRowCount: proposal.unresolvedRowCount,
                sourceLedgerRevision: proposal.sourceLedgerRevision,
                resultLedgerRevision: resultRevision,
                createdAt: confirmationTime
            )
            do {
                let currentAssetsByID = Dictionary(
                    uniqueKeysWithValues:
                        current.portfolio.assets.map { ($0.id, $0) }
                )
                guard Set(proposal.positionAdjustments.map(\.assetID))
                        .count
                        == proposal.positionAdjustments.count,
                      Set(proposal.costBasisAdjustments.map(\.assetID))
                        .count
                        == proposal.costBasisAdjustments.count else {
                    throw AppStoreError
                        .invalidSecuritiesReconciliationProposal
                }
                var positionAdjustments:
                    [PositionReconciliationAdjustment] = []
                var costAdjustments:
                    [CostBasisReconciliationAdjustment] = []
                var quantityByAssetID: [UUID: Decimal] = [:]
                var costByAssetID: [UUID: Money] = [:]
                for candidate in proposal.positionAdjustments {
                    guard let asset = currentAssetsByID[
                        candidate.assetID
                    ],
                    asset.accountID == account.id,
                    asset.quantity == candidate.beforeQuantity,
                    candidate.afterQuantity >= .zero,
                    asset.category != .stock
                        || candidate.afterQuantity
                            > .zero
                            && Self.isInteger(
                                candidate
                                    .afterQuantity
                            ),
                    proposal.decisions.contains(where: {
                        $0.assetID == candidate.assetID
                            && $0.snapshot.asOf == candidate.asOf
                            && $0.snapshot.quantity
                                == candidate.afterQuantity
                            && $0.quantityDifference
                                == candidate.difference
                    }) else {
                        throw AppStoreError
                            .invalidSecuritiesReconciliationProposal
                    }
                    quantityByAssetID[asset.id] =
                        candidate.afterQuantity
                    positionAdjustments.append(
                        try PositionReconciliationAdjustment(
                            assetID: asset.id,
                            reconciliationRecordID: record.id,
                            beforeQuantity:
                                candidate.beforeQuantity,
                            afterQuantity:
                                candidate.afterQuantity,
                            difference: candidate.difference,
                            asOf: candidate.asOf,
                            source: proposal.sourceLabel,
                            createdAt: confirmationTime
                        )
                    )
                }
                for candidate in proposal.costBasisAdjustments {
                    guard let asset = currentAssetsByID[
                        candidate.assetID
                    ],
                    asset.accountID == account.id,
                    asset.costBasis == candidate.beforeCostBasis,
                    candidate.afterCostBasis.currency
                        == asset.currency,
                    proposal.decisions.contains(where: {
                        $0.assetID == candidate.assetID
                            && $0.snapshot.asOf == candidate.asOf
                    }) else {
                        throw AppStoreError
                            .invalidSecuritiesReconciliationProposal
                    }
                    costByAssetID[asset.id] =
                        candidate.afterCostBasis
                    costAdjustments.append(
                        try CostBasisReconciliationAdjustment(
                            assetID: asset.id,
                            reconciliationRecordID: record.id,
                            beforeCostBasis:
                                candidate.beforeCostBasis,
                            afterCostBasis:
                                candidate.afterCostBasis,
                            difference: candidate.difference,
                            kind: candidate.kind,
                            statedUnitCost:
                                candidate.statedUnitCost,
                            asOf: candidate.asOf,
                            source: proposal.sourceLabel,
                            createdAt: confirmationTime
                        )
                    )
                }
                let adjustedAssets = try resultingAssets.map {
                    asset -> Asset in
                    guard quantityByAssetID[asset.id] != nil
                            || costByAssetID[asset.id] != nil else {
                        return asset
                    }
                    return try Asset(
                        id: asset.id,
                        name: asset.name,
                        category: asset.category,
                        market: asset.market,
                        currency: asset.currency,
                        liquidity: asset.liquidity,
                        instrumentIdentifier:
                            asset.instrumentIdentifier,
                        quantity:
                            quantityByAssetID[asset.id]
                                ?? asset.quantity,
                        costBasis:
                            costByAssetID[asset.id]
                                ?? asset.costBasis,
                        maturityDate: asset.maturityDate,
                        renewalDate: asset.renewalDate,
                        accountID: asset.accountID,
                        isArchived: asset.isArchived
                    )
                }
                for asset in adjustedAssets
                where asset.category == .stock {
                    let original =
                        current.portfolio.assets
                            .first {
                                $0.id == asset.id
                            }
                    try self
                        .requireValidStockPosition(
                            asset,
                            replacing:
                                original,
                            in: current
                        )
                }
                let portfolio = try Portfolio(
                    assets: adjustedAssets,
                    liabilities: current.portfolio.liabilities,
                    valuations: current.portfolio.valuations
                        + proposal.valuations
                )
                let history = try current
                    .securitiesReconciliationHistory.appending(record)
                let adjustmentHistory = try current
                    .positionReconciliationAdjustmentHistory
                    .appending(
                        positions: positionAdjustments,
                        costs: costAdjustments
                    )
                var blockedScopes:
                    [ReconciliationBlockedScope] = []
                let unresolvedByCurrency = Dictionary(
                    grouping: record.decisions.filter {
                        $0.outcome == .unresolved
                    },
                    by: { $0.snapshot.currency }
                )
                for (currency, decisions) in
                    unresolvedByCurrency.sorted(by: {
                        $0.key.rawValue < $1.key.rawValue
                    }) {
                    let total = decisions.reduce(
                        Decimal.zero
                    ) {
                        $0 + $1.snapshot.currentValue.amount
                    }
                    blockedScopes.append(
                        try ReconciliationBlockedScope(
                            kind: .ambiguousMatch,
                            itemCount: decisions.count,
                            value: try Money(
                                total,
                                currency: currency
                            )
                        )
                    )
                }
                if record.invalidRowCount > 0 {
                    blockedScopes.append(
                        try ReconciliationBlockedScope(
                            kind: .invalidValue,
                            itemCount: record.invalidRowCount,
                            value: nil
                        )
                    )
                }
                let coveredAssetIDs = Set(
                    record.decisions.compactMap(\.assetID)
                )
                let missingPositionAssets = current
                    .portfolio.activeAssets.filter {
                        $0.accountID == account.id
                            && !coveredAssetIDs.contains($0.id)
                    }
                for (currency, assets) in Dictionary(
                    grouping: missingPositionAssets,
                    by: \.currency
                ).sorted(by: {
                    $0.key.rawValue < $1.key.rawValue
                }) {
                    let latestValues = assets.compactMap {
                        asset -> Money? in
                        current.portfolio.valuations
                            .filter { $0.assetID == asset.id }
                            .max(by: { $0.asOf < $1.asOf })?
                            .value
                    }
                    let value = latestValues.count
                        == assets.count
                        ? try Money(
                            latestValues.reduce(
                                Decimal.zero
                            ) { $0 + $1.amount },
                            currency: currency
                        )
                        : nil
                    blockedScopes.append(
                        try ReconciliationBlockedScope(
                            kind: .unresolvedDifference,
                            itemCount: assets.count,
                            value: value
                        )
                    )
                }
                let missingRateByCurrency = Dictionary(
                    grouping: record.decisions.filter {
                        decision in
                        guard decision.snapshot.currency
                                != current.reportingCurrency else {
                            return false
                        }
                        return (try? current.exchangeRateBook
                            .convert(
                                decision.snapshot.currentValue,
                                to: current.reportingCurrency
                            )) == nil
                    },
                    by: { $0.snapshot.currency }
                )
                for (currency, decisions) in
                    missingRateByCurrency.sorted(by: {
                        $0.key.rawValue < $1.key.rawValue
                    }) {
                    blockedScopes.append(
                        try ReconciliationBlockedScope(
                            kind: .missingExchangeRate,
                            itemCount: decisions.count,
                            value: try Money(
                                decisions.reduce(
                                    Decimal.zero
                                ) {
                                    $0
                                        + $1.snapshot
                                            .currentValue.amount
                                },
                                currency: currency
                            )
                        )
                    )
                }
                let workflowStatus:
                    ReconciliationStatus =
                    blockedScopes.isEmpty
                        ? .reconciled
                        : .partial
                let workflow = try self
                    .workflowAfterConfirmation(
                        ReconciliationWorkflowEvent(
                            recordID: record.id,
                            targetKind: .securitiesAccount,
                            targetID: account.id,
                            sequence: 1,
                            status: workflowStatus,
                            blockingScopes: blockedScopes,
                            sourceLedgerRevision:
                                record.sourceLedgerRevision,
                            resultLedgerRevision:
                                record.resultLedgerRevision,
                            occurredAt: record.createdAt,
                            correctsRecordID: originalRecordID
                        ),
                        correcting: originalRecordID,
                        in: current
                    )
                return try self.replacingSnapshot(
                    in: current,
                    portfolio: portfolio,
                    securitiesReconciliationHistory: history,
                    positionReconciliationAdjustmentHistory:
                        adjustmentHistory,
                    reconciliationWorkflowHistory: workflow
                )
            } catch is SecuritiesReconciliationHistoryError {
                throw AppStoreError
                    .invalidSecuritiesReconciliationProposal
            }
        }
    }

    public func updateAsset(_ asset: Asset) async {
        await mutate { current in
            guard let index = current.portfolio.assets.firstIndex(where: { $0.id == asset.id }) else {
                throw AppStoreError.missingAsset(asset.id)
            }
            let original = current.portfolio.assets[index]
            try self.requireValidStockPosition(
                asset,
                replacing: original,
                in: current
            )
            try self.requireAssignableAccount(
                for: asset,
                preserving: original.accountID,
                in: current
            )
            if original.currency != asset.currency,
               current.portfolio.valuations.contains(where: { $0.assetID == asset.id })
                || current.analysisInputState.transactions.contains(where: {
                    $0.assetID == asset.id
                }) {
                throw AppStoreError.assetCurrencyChangeRequiresMigration
            }
            var assets = current.portfolio.assets
            assets[index] = asset
            return try self.replacingPortfolio(in: current, assets: assets)
        }
    }

    public func updateAsset(
        _ asset: Asset,
        valuation: Valuation,
        reviewCadence: ReviewCadence? = nil
    ) async {
        await mutate { current in
            guard valuation.assetID == asset.id,
                  valuation.value.currency == asset.currency else {
                throw AppStoreError.valuationAssetMismatch
            }
            guard let index = current.portfolio.assets.firstIndex(where: { $0.id == asset.id }) else {
                throw AppStoreError.missingAsset(asset.id)
            }
            if let existingValuation = current.portfolio.valuations.first(where: {
                $0.id == valuation.id
            }), existingValuation.assetID != asset.id {
                throw AppStoreError.valuationAssetMismatch
            }
            let original = current.portfolio.assets[index]
            try self.requireValidStockPosition(
                asset,
                replacing: original,
                in: current
            )
            try self.requireAssignableAccount(
                for: asset,
                preserving: original.accountID,
                in: current
            )
            if original.currency != asset.currency,
               current.portfolio.valuations.contains(where: { $0.assetID == asset.id })
                || current.analysisInputState.transactions.contains(where: {
                    $0.assetID == asset.id
                }) {
                throw AppStoreError.assetCurrencyChangeRequiresMigration
            }
            var assets = current.portfolio.assets
            assets[index] = asset
            if current.portfolio.valuations.contains(where: {
                $0.id != valuation.id
                    && $0.assetID == valuation.assetID
                    && $0.asOf == valuation.asOf
            }) {
                throw AppStoreError.valuationDateConflict(
                    assetID: valuation.assetID,
                    asOf: valuation.asOf
                )
            }
            let valuations = current.portfolio.valuations.filter {
                $0.id != valuation.id
            } + [valuation]
            let portfolio = try Portfolio(
                assets: assets,
                liabilities:
                    current.portfolio.liabilities,
                valuations: valuations
            )
            return try self.replacingSnapshot(
                in: current,
                portfolio: portfolio,
                reviewCadenceHistory:
                    try self
                        .reviewCadenceHistory(
                            in: current,
                            asset: asset,
                            cadence:
                                reviewCadence
                        )
            )
        }
    }

    public func archiveAsset(id: UUID) async {
        await mutate { current in
            guard let index = current.portfolio.assets.firstIndex(where: { $0.id == id }) else {
                throw AppStoreError.missingAsset(id)
            }
            let asset = current.portfolio.assets[index]
            try self.requireOutsideOpenFinancialReview(
                subjectKind: .asset,
                subjectID: id,
                in: current
            )
            var assets = current.portfolio.assets
            assets[index] = try Asset(
                id: asset.id,
                name: asset.name,
                category: asset.category,
                market: asset.market,
                currency: asset.currency,
                liquidity: asset.liquidity,
                instrumentIdentifier: asset.instrumentIdentifier,
                quantity: asset.quantity,
                costBasis: asset.costBasis,
                maturityDate: asset.maturityDate,
                renewalDate: asset.renewalDate,
                accountID: asset.accountID,
                isArchived: true
            )
            return try self.replacingPortfolio(in: current, assets: assets)
        }
    }

    public func addLiability(
        _ liability: Liability,
        timeZone: TimeZone = .current
    ) async {
        await mutate { current in
            try self.snapshotAddingLiability(
                liability,
                in: current,
                timeZone: timeZone,
                advancingOnboardingTo: nil
            )
        }
    }

    @discardableResult
    public func addOnboardingLiability(
        _ liability: Liability,
        timeZone: TimeZone = .current,
        advancingTo progress:
            OnboardingProgress
    ) async -> Bool {
        await mutate { current in
            try self.snapshotAddingLiability(
                liability,
                in: current,
                timeZone: timeZone,
                advancingOnboardingTo:
                    progress
            )
        }
    }

    public func updateLiability(
        _ liability: Liability,
        timeZone: TimeZone = .current
    ) async {
        await mutate { current in
            guard let index = current.portfolio.liabilities.firstIndex(where: { $0.id == liability.id }) else {
                throw AppStoreError.missingLiability(liability.id)
            }
            let original = current.portfolio.liabilities[index]
            guard original.balance.currency == liability.balance.currency else {
                throw AppStoreError.liabilityObservationCurrencyMismatch(
                    expected: original.balance.currency,
                    actual: liability.balance.currency
                )
            }
            var history = current.liabilityBalanceHistory
            if original.balance != liability.balance {
                let now = self.clock.now()
                let asOf = try self
                    .liabilityObservationDate(
                        at: now,
                        timeZone: timeZone
                    )
                let observation = try LiabilityBalanceObservation(
                    liabilityID: liability.id,
                    asOf: asOf,
                    balance: liability.balance,
                    sourceType: .editorUpdate,
                    sourceLabel: nil,
                    createdAt: now
                )
                history = try LiabilityBalanceHistory(
                    observations: history.observations + [observation],
                    reconciliationRecords: history.reconciliationRecords
                )
            }
            var liabilities = current.portfolio.liabilities
            liabilities[index] = liability
            return try self.replacingPortfolio(
                in: current,
                liabilities: liabilities,
                liabilityBalanceHistory: history
            )
        }
    }

    public func archiveLiability(id: UUID) async {
        await mutate { current in
            guard let index = current.portfolio.liabilities.firstIndex(where: { $0.id == id }) else {
                throw AppStoreError.missingLiability(id)
            }
            let liability = current.portfolio.liabilities[index]
            try self.requireOutsideOpenFinancialReview(
                subjectKind: .liability,
                subjectID: id,
                in: current
            )
            var liabilities = current.portfolio.liabilities
            liabilities[index] = try Liability(
                id: liability.id,
                name: liability.name,
                kind: liability.kind,
                balance: liability.balance,
                annualInterestRate: liability.annualInterestRate,
                monthlyPayment: liability.monthlyPayment,
                dueDate: liability.dueDate,
                isArchived: true
            )
            return try self.replacingPortfolio(in: current, liabilities: liabilities)
        }
    }

    @discardableResult
    public func addPositionTransaction(_ transaction: PositionTransaction) async -> Bool {
        await mutate { current in
            guard current.portfolio.assets.contains(where: {
                $0.id == transaction.assetID
            }) else {
                throw AppStoreError.missingAssetForPositionTransaction(
                    transaction.assetID
                )
            }
            guard !current.analysisInputState.transactions.contains(where: {
                $0.id == transaction.id
            }) else {
                throw AppStoreError.duplicatePositionTransaction(transaction.id)
            }
            let state = try current.analysisInputState.replacingTransactions(
                current.analysisInputState.transactions + [transaction]
            )
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func updatePositionTransaction(_ transaction: PositionTransaction) async -> Bool {
        await mutate { current in
            guard current.portfolio.assets.contains(where: {
                $0.id == transaction.assetID
            }) else {
                throw AppStoreError.missingAssetForPositionTransaction(
                    transaction.assetID
                )
            }
            guard let index = current.analysisInputState.transactions.firstIndex(where: {
                $0.id == transaction.id
            }) else {
                throw AppStoreError.missingPositionTransaction(transaction.id)
            }
            guard !current.analysisInputState.voidedTransactionIDs.contains(
                transaction.id
            ) else {
                throw AppStoreError.voidedPositionTransaction(transaction.id)
            }
            var transactions = current.analysisInputState.transactions
            transactions[index] = transaction
            let state = try current.analysisInputState.replacingTransactions(transactions)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func voidPositionTransaction(id: UUID) async -> Bool {
        await mutate { current in
            guard current.analysisInputState.transactions.contains(where: {
                $0.id == id
            }) else {
                throw AppStoreError.missingPositionTransaction(id)
            }
            guard !current.analysisInputState.voidedTransactionIDs.contains(id) else {
                throw AppStoreError.voidedPositionTransaction(id)
            }
            let state = try current.analysisInputState.replacingVoidedTransactionIDs(
                current.analysisInputState.voidedTransactionIDs + [id]
            )
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func setPositionHistoryCoverage(
        _ coverage: PositionHistoryCoverage,
        for assetID: UUID
    ) async -> Bool {
        await mutate { current in
            guard current.portfolio.assets.contains(where: { $0.id == assetID }) else {
                throw AppStoreError.missingAsset(assetID)
            }
            var completeIDs = current.analysisInputState
                .completeTransactionHistoryAssetIDs
                .filter { $0 != assetID }
            if coverage == .completeFromInception {
                completeIDs.append(assetID)
            }
            let state = try current.analysisInputState
                .replacingCompleteTransactionHistoryAssetIDs(completeIDs)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func setCashFlowProfile(_ profile: CashFlowProfile?) async -> Bool {
        await mutate { current in
            let state = try current.analysisInputState.replacingCashFlowProfile(profile)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func addFinancialGoal(_ goal: FinancialGoal) async -> Bool {
        await mutate { current in
            guard !current.analysisInputState.goals.contains(where: {
                $0.id == goal.id
            }) else {
                throw AppStoreError.duplicateFinancialGoal(goal.id)
            }
            let state = try current.analysisInputState.replacingGoals(
                current.analysisInputState.goals + [goal]
            )
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func updateFinancialGoal(_ goal: FinancialGoal) async -> Bool {
        await mutate { current in
            guard let index = current.analysisInputState.goals.firstIndex(where: {
                $0.id == goal.id
            }) else {
                throw AppStoreError.missingFinancialGoal(goal.id)
            }
            let original = current.analysisInputState.goals[index]
            if original.targetAmount.currency != goal.targetAmount.currency,
               current.analysisInputState.goalFundingPlans.contains(where: {
                   $0.goalID == goal.id
               }) {
                throw AppStoreError.goalCurrencyChangeRequiresMigration
            }
            var goals = current.analysisInputState.goals
            goals[index] = goal
            let state = try current.analysisInputState.replacingGoals(goals)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func saveFinancialGoal(
        _ goal: FinancialGoal,
        fundingPlan: GoalFundingPlan?,
        mode: FinancialGoalSaveMode
    ) async -> Bool {
        await mutate { current in
            if let fundingPlan, fundingPlan.goalID != goal.id {
                throw AppStoreError.goalFundingPlanMismatch(
                    goalID: goal.id,
                    planGoalID: fundingPlan.goalID
                )
            }
            var goals = current.analysisInputState.goals
            switch mode {
            case .add:
                guard !goals.contains(where: { $0.id == goal.id }) else {
                    throw AppStoreError.duplicateFinancialGoal(goal.id)
                }
                goals.append(goal)
            case .update:
                guard let index = goals.firstIndex(where: { $0.id == goal.id }) else {
                    throw AppStoreError.missingFinancialGoal(goal.id)
                }
                let original = goals[index]
                if original.targetAmount.currency != goal.targetAmount.currency,
                   current.analysisInputState.goalFundingPlans.contains(where: {
                       $0.goalID == goal.id
                   }) {
                    throw AppStoreError.goalCurrencyChangeRequiresMigration
                }
                goals[index] = goal
            }

            var plans = current.analysisInputState.goalFundingPlans.filter {
                $0.goalID != goal.id
            }
            if let fundingPlan {
                plans.append(fundingPlan)
            }
            let stateWithGoal = try current.analysisInputState.replacingGoals(goals)
            let state = try stateWithGoal.replacingGoalFundingPlans(plans)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func archiveFinancialGoal(id: UUID) async -> Bool {
        await mutate { current in
            guard let index = current.analysisInputState.goals.firstIndex(where: {
                $0.id == id
            }) else {
                throw AppStoreError.missingFinancialGoal(id)
            }
            let goal = current.analysisInputState.goals[index]
            var goals = current.analysisInputState.goals
            goals[index] = try FinancialGoal(
                id: goal.id,
                name: goal.name,
                kind: goal.kind,
                targetAmount: goal.targetAmount,
                preparedAmount: goal.preparedAmount,
                targetDate: goal.targetDate,
                priority: goal.priority,
                acceptableDelayDays: goal.acceptableDelayDays,
                isArchived: true
            )
            let state = try current.analysisInputState.replacingGoals(goals)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func setAllocationPolicy(_ policy: AllocationPolicy?) async -> Bool {
        await mutate { current in
            let state = try current.analysisInputState.replacingAllocationPolicy(policy)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func addGoalFundingPlan(_ plan: GoalFundingPlan) async -> Bool {
        await mutate { current in
            guard current.analysisInputState.goals.contains(where: {
                $0.id == plan.goalID
            }) else {
                throw AppStoreError.missingFinancialGoal(plan.goalID)
            }
            guard !current.analysisInputState.goalFundingPlans.contains(where: {
                $0.goalID == plan.goalID
            }) else {
                throw AppStoreError.duplicateGoalFundingPlan(plan.goalID)
            }
            let state = try current.analysisInputState.replacingGoalFundingPlans(
                current.analysisInputState.goalFundingPlans + [plan]
            )
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func updateGoalFundingPlan(_ plan: GoalFundingPlan) async -> Bool {
        await mutate { current in
            guard let index = current.analysisInputState.goalFundingPlans.firstIndex(where: {
                $0.goalID == plan.goalID
            }) else {
                throw AppStoreError.missingGoalFundingPlan(plan.goalID)
            }
            var plans = current.analysisInputState.goalFundingPlans
            plans[index] = plan
            let state = try current.analysisInputState.replacingGoalFundingPlans(plans)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func removeGoalFundingPlan(for goalID: UUID) async -> Bool {
        await mutate { current in
            guard current.analysisInputState.goalFundingPlans.contains(where: {
                $0.goalID == goalID
            }) else {
                throw AppStoreError.missingGoalFundingPlan(goalID)
            }
            let state = try current.analysisInputState.replacingGoalFundingPlans(
                current.analysisInputState.goalFundingPlans.filter {
                    $0.goalID != goalID
                }
            )
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func setRiskProfileVersion(_ version: RiskProfileVersion?) async -> Bool {
        await mutate { current in
            if let existing = current.analysisInputState.riskProfileVersion,
               let version,
               existing.id == version.id,
               existing != version {
                throw AppStoreError.riskProfileVersionIdentityConflict(version.id)
            }
            let state = try current.analysisInputState.replacingRiskProfileVersion(version)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func applyOnboardingConfiguration(
        reportingCurrency: Currency,
        riskProfile: RiskProfileVersion
    ) async -> Bool {
        await mutate { current in
            if let existing = current.analysisInputState.riskProfileVersion,
               existing != riskProfile {
                throw AppStoreError.riskProfileVersionIdentityConflict(existing.id)
            }
            let state = try current.analysisInputState.replacingRiskProfileVersion(
                riskProfile
            )
            guard current.reportingCurrency != reportingCurrency
                    || state != current.analysisInputState else {
                return current
            }
            return try self.replacingSnapshot(
                in: current,
                reportingCurrency: reportingCurrency,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func setOnboardingProgress(
        _ progress: OnboardingProgress
    ) async -> Bool {
        await mutate { current in
            guard current.onboardingProgress
                    != progress else {
                return current
            }
            return try self.replacingSnapshot(
                in: current,
                onboardingProgress: .some(
                    progress
                )
            )
        }
    }

    @discardableResult
    public func applyOnboardingReportingCurrency(
        _ reportingCurrency: Currency,
        advancingTo progress:
            OnboardingProgress
    ) async -> Bool {
        await mutate { current in
            guard current.reportingCurrency
                    != reportingCurrency
                    || current
                        .onboardingProgress
                        != progress else {
                return current
            }
            return try self.replacingSnapshot(
                in: current,
                reportingCurrency:
                    reportingCurrency,
                onboardingProgress:
                    .some(progress)
            )
        }
    }

    @discardableResult
    public func completeOnboarding(
        reportingCurrency: Currency
    ) async -> Bool {
        await mutate { current in
            try self.replacingSnapshot(
                in: current,
                reportingCurrency:
                    reportingCurrency,
                onboardingProgress: .some(nil)
            )
        }
    }

    @discardableResult
    public func updateReportingCurrency(_ currency: Currency) async -> Bool {
        guard operation == .none else {
            recordBusy()
            return false
        }
        guard let current = snapshot else {
            fail(.noSnapshot)
            return false
        }
        guard current.reportingCurrency != currency else {
            return true
        }

        return await mutate { current in
            try self.replacingSnapshot(
                in: current,
                reportingCurrency: currency
            )
        }
    }

    @discardableResult
    public func recordManualExchangeRate(
        _ rate: ExchangeRate
    ) async -> Bool {
        await mutate { current in
            let now = self.clock.now()
            guard BusinessDateValidator
                    .isSupportedUTCInstant(
                        rate.asOf
                    ),
                  rate.asOf <= now else {
                throw AppStoreError
                    .invalidManualExchangeRate
            }
            let rates =
                current.exchangeRateBook
                    .rates.filter {
                        guard $0.asOf
                                == rate.asOf else {
                            return true
                        }
                        let sameDirection =
                            $0.base == rate.base
                                && $0.quote
                                    == rate.quote
                        let reciprocalDirection =
                            $0.base == rate.quote
                                && $0.quote
                                    == rate.base
                        return !sameDirection
                            && !reciprocalDirection
                    } + [rate]
            let book = try ExchangeRateBook(
                rates: rates,
                snapshotDate: max(
                    current
                        .exchangeRateBook
                        .snapshotDate,
                    rate.asOf
                )
            )
            return try self.replacingSnapshot(
                in: current,
                exchangeRateBook: book
            )
        }
    }

    @discardableResult
    public func applyMarketData(_ proposal: MarketRefreshProposal) async -> Bool {
        await mutate { current in
            let applicationTime = self.clock.now()
            guard proposal.ledgerRevision == current.revision else {
                throw AppStoreError.marketDataRevisionMismatch(
                    expected: current.revision,
                    actual: proposal.ledgerRevision
                )
            }
            guard BusinessDateValidator.isSupportedUTCInstant(applicationTime),
                  proposal.generatedAt.timeIntervalSinceReferenceDate.isFinite,
                  proposal.generatedAt <= applicationTime else {
                throw AppStoreError.invalidMarketDataProposal
            }

            let assetsByID = Dictionary(
                uniqueKeysWithValues: current.portfolio.assets.map { ($0.id, $0) }
            )
            let latestValuationDates = current.portfolio.valuations.reduce(
                into: [UUID: Date]()
            ) { result, valuation in
                result[valuation.assetID] = max(
                    result[valuation.assetID] ?? .distantPast,
                    valuation.asOf
                )
            }
            var seenAssetIDs = Set<UUID>()
            var valuationReplacementKeys = Set<MarketValuationTimestampKey>()
            for update in proposal.valuationUpdates {
                let licenseIsValid = update.licenseValidThrough.map {
                    BusinessDateValidator.isSupportedUTCInstant($0)
                        && update.freshThrough <= $0
                        && applicationTime <= $0
                } ?? true
                guard let expectedValue = try? update.quote.price.multiplied(
                    by: update.quantity
                ) else {
                    throw AppStoreError.invalidMarketDataProposal
                }
                guard seenAssetIDs.insert(update.assetID).inserted,
                      let asset = assetsByID[update.assetID],
                      !asset.isArchived,
                      asset.instrumentIdentifier == update.instrument,
                      asset.quantity == update.quantity,
                      update.quantity > .zero,
                      update.quote.instrument == update.instrument,
                      update.quote.price.currency == asset.currency,
                      update.quote.marketTime <= proposal.generatedAt,
                      update.quote.provenance.retrievedAt <= proposal.generatedAt,
                      update.freshThrough.timeIntervalSinceReferenceDate.isFinite,
                      update.freshThrough > update.quote.provenance.retrievedAt,
                      update.freshThrough.timeIntervalSince(
                        update.quote.provenance.retrievedAt
                      ) <= TimeInterval(ProviderDescriptor.maximumTTLSeconds),
                      applicationTime <= update.freshThrough,
                      licenseIsValid,
                      update.quote.provenance.permittedUse == .commercialDisplay,
                      update.valuation.assetID == asset.id,
                      update.valuation.value == expectedValue,
                      update.valuation.asOf == update.quote.marketTime,
                      update.valuation.method == .marketPrice,
                      update.valuation.source == MarketRefreshService.sourceDescription(
                          update.quote.provenance,
                          usage: nil
                      ),
                      (latestValuationDates[asset.id] ?? .distantPast)
                        <= update.quote.marketTime else {
                    throw AppStoreError.invalidMarketDataProposal
                }
                valuationReplacementKeys.insert(
                    MarketValuationTimestampKey(
                        assetID: update.assetID,
                        asOf: update.valuation.asOf
                    )
                )
            }
            let valuations = current.portfolio.valuations.filter {
                !valuationReplacementKeys.contains(
                    MarketValuationTimestampKey(assetID: $0.assetID, asOf: $0.asOf)
                )
            } + proposal.valuationUpdates.map(\.valuation)

            let requiredPairs = Set(MarketRefreshService.requiredCurrencyPairs(in: current))
            let latestFXDates = current.exchangeRateBook.rates.reduce(
                into: [ReciprocalCurrencyPairKey: Date]()
            ) { result, rate in
                let key = ReciprocalCurrencyPairKey(base: rate.base, quote: rate.quote)
                result[key] = max(result[key] ?? .distantPast, rate.asOf)
            }
            var seenPairs = Set<CurrencyPair>()
            var rateReplacementKeys = Set<MarketRateTimestampKey>()
            for update in proposal.fxRateUpdates {
                let licenseIsValid = update.licenseValidThrough.map {
                    BusinessDateValidator.isSupportedUTCInstant($0)
                        && update.freshThrough <= $0
                        && applicationTime <= $0
                } ?? true
                guard let pair = try? CurrencyPair(
                    base: update.externalRate.base,
                    quote: update.externalRate.quote
                ),
                      requiredPairs.contains(pair),
                      seenPairs.insert(pair).inserted,
                      update.externalRate.provenance.permittedUse == .commercialDisplay,
                      update.externalRate.marketTime <= proposal.generatedAt,
                      update.externalRate.provenance.retrievedAt <= proposal.generatedAt,
                      update.freshThrough.timeIntervalSinceReferenceDate.isFinite,
                      update.freshThrough > update.externalRate.provenance.retrievedAt,
                      update.freshThrough.timeIntervalSince(
                        update.externalRate.provenance.retrievedAt
                      ) <= TimeInterval(ProviderDescriptor.maximumTTLSeconds),
                      applicationTime <= update.freshThrough,
                      licenseIsValid,
                      update.rate.base == update.externalRate.base,
                      update.rate.quote == update.externalRate.quote,
                      update.rate.rate == update.externalRate.rate,
                      update.rate.asOf == update.externalRate.marketTime,
                      update.rate.source == MarketRefreshService.sourceDescription(
                          update.externalRate.provenance,
                          usage: update.externalRate.usage
                      ),
                      (latestFXDates[
                        ReciprocalCurrencyPairKey(base: pair.base, quote: pair.quote)
                      ] ?? .distantPast) <= update.rate.asOf else {
                    throw AppStoreError.invalidMarketDataProposal
                }
                rateReplacementKeys.insert(
                    MarketRateTimestampKey(
                        pair: ReciprocalCurrencyPairKey(
                            base: pair.base,
                            quote: pair.quote
                        ),
                        asOf: update.rate.asOf
                    )
                )
            }
            let rates = current.exchangeRateBook.rates.filter {
                !rateReplacementKeys.contains(
                    MarketRateTimestampKey(
                        pair: ReciprocalCurrencyPairKey(base: $0.base, quote: $0.quote),
                        asOf: $0.asOf
                    )
                )
            } + proposal.fxRateUpdates.map(\.rate)

            var assets =
                current.portfolio.assets
            var seenNameInstruments =
                Set<InstrumentIdentifier>()
            for update in
                proposal.stockNameUpdates {
                guard seenNameInstruments
                        .insert(
                            update.instrument
                        ).inserted,
                      current.portfolio
                        .activeAssets
                        .contains(
                            where: {
                                $0.category
                                    == .stock
                                    && $0.instrumentIdentifier
                                        == update.instrument
                            }
                        ),
                      (try? ListedCompanyStock(
                          officialName:
                              update.officialName,
                          instrument:
                              update.instrument
                      )) != nil else {
                    throw AppStoreError
                        .invalidMarketDataProposal
                }
                for index in
                    assets.indices
                where !assets[index]
                    .isArchived
                    && assets[index]
                        .category == .stock
                    && assets[index]
                        .instrumentIdentifier
                        == update.instrument {
                    let asset =
                        assets[index]
                    assets[index] = try Asset(
                        id: asset.id,
                        name:
                            update
                                .officialName,
                        category:
                            asset.category,
                        market:
                            asset.market,
                        currency:
                            asset.currency,
                        liquidity:
                            asset.liquidity,
                        instrumentIdentifier:
                            asset
                                .instrumentIdentifier,
                        quantity:
                            asset.quantity,
                        costBasis:
                            asset.costBasis,
                        maturityDate:
                            asset
                                .maturityDate,
                        renewalDate:
                            asset.renewalDate,
                        accountID:
                            asset.accountID,
                        isArchived:
                            asset.isArchived
                    )
                }
            }

            guard !proposal.valuationUpdates.isEmpty
                    || !proposal.fxRateUpdates.isEmpty
                    || !proposal.stockNameUpdates
                        .isEmpty else {
                return current
            }
            let portfolio = try Portfolio(
                assets: assets,
                liabilities: current.portfolio.liabilities,
                valuations: valuations
            )
            let book = try ExchangeRateBook(
                rates: rates,
                snapshotDate: max(current.exchangeRateBook.snapshotDate, proposal.generatedAt)
            )
            return try self.replacingSnapshot(
                in: current,
                portfolio: portfolio,
                exchangeRateBook: book
            )
        }
    }

    @discardableResult
    private func mutate(_ build: (LedgerSnapshot) throws -> LedgerSnapshot) async -> Bool {
        guard operation == .none else {
            recordBusy()
            return false
        }
        guard let current = snapshot else {
            fail(.noSnapshot)
            return false
        }

        operation = .mutating
        defer { operation = .none }
        do {
            let proposed = try build(current)
            guard proposed != current else {
                loadState = .loaded
                lastError = nil
                return true
            }
            try await repository.save(proposed, expectedRevision: current.revision)
            snapshot = proposed
            loadState = .loaded
            lastError = nil
            return true
        } catch let error as AppStoreError {
            fail(error)
        } catch is PortfolioError {
            fail(.invalidPortfolio)
        } catch let error as LedgerSnapshotError {
            switch error {
            case .missingAssetForTransaction,
                 .transactionCurrencyMismatch,
                 .missingAssetForHistoryCoverage,
                 .missingAssetForImportBatch,
                 .missingValuationForImportBatch:
                fail(.invalidAnalysisInput)
            case .invalidRevision, .invalidUpdatedAt,
                 .invalidRestoredHistorySourceRevisionCeiling,
                 .invalidRestoredHistorySourceUpdatedAt,
                 .invalidActionPlanHistory,
                 .duplicateInstitution, .duplicateAccount, .duplicateTransfer,
                 .duplicateActiveInstitutionName, .duplicateActiveAccountName,
                 .institutionLimitExceeded, .accountLimitExceeded,
                 .transferLimitExceeded,
                 .missingInstitutionForAccount,
                 .missingAccountForAsset, .inactiveAccountForActiveAsset,
                 .missingInstitutionForReferenceHistory,
                 .missingAccountForReferenceHistory,
                 .missingAccountForTransfer,
                 .missingAccountForReconciliation,
                 .missingAssetForReconciliation,
                 .missingValuationForReconciliation,
                 .mismatchedValuationForReconciliation,
                 .invalidReconciliationRevision,
                 .invalidReconciliationTimestamp,
                 .invalidReconciliationTemplateTimestamp,
                 .missingReconciliationTemplateVersion,
                 .duplicateReconciliationSnapshotFingerprint,
                 .missingLiabilityForBalanceObservation,
                 .liabilityBalanceObservationCurrencyMismatch,
                 .invalidLiabilityBalanceObservationTimestamp,
                 .futureLiabilityBalanceObservation,
                 .liabilityCurrentBalanceMismatch,
                 .invalidLiabilityReconciliationRecord,
                 .invalidSecuritiesReconciliationRecord,
                 .missingAccountForSecuritiesReconciliation,
                 .missingAssetForSecuritiesDecision,
                 .missingValuationForSecuritiesDecision,
                 .mismatchedSecuritiesDecision,
                 .missingReviewCadenceSubject,
                 .invalidReviewCadenceTimestamp,
                 .invalidPositionReconciliationAdjustment,
                 .invalidReconciliationWorkflow,
                 .invalidMonthEndBaseline,
                 .invalidExpectedCashEvent,
                 .invalidExpectedCashOccurrence,
                 .invalidCashSafetyForecast,
                 .invalidLongTermWealth,
                 .invalidFinancialReviewSession,
                 .invalidOnboardingProgress:
                fail(.invalidSnapshot)
            }
        } catch is AnalysisInputStateError {
            fail(.invalidAnalysisInput)
        } catch is PeriodicReportError, is PeriodicReportHistoryError {
            fail(.invalidPeriodicReport)
        } catch is ActionPlanError, is ActionPlanProposalError {
            fail(.invalidActionPlan)
        } catch is ReconciliationDomainError, is ReconciliationImportAuditError {
            fail(.invalidReconciliation)
        } catch is ReconciliationMappingTemplateError {
            fail(.invalidReconciliation)
        } catch is LiabilityBalanceHistoryError {
            fail(.invalidReconciliation)
        } catch is SecuritiesReconciliationHistoryError {
            fail(.invalidReconciliation)
        } catch is ReviewCadenceError {
            fail(.invalidSnapshot)
        } catch is PositionReconciliationAdjustmentError {
            fail(.invalidSnapshot)
        } catch is ReconciliationWorkflowError {
            fail(.invalidSnapshot)
        } catch is MonthEndBaselineError {
            fail(.invalidSnapshot)
        } catch is ExpectedCashEventError {
            fail(.invalidExpectedCashEvent)
        } catch is ExpectedCashOccurrenceError {
            fail(.invalidExpectedCashOccurrence)
        } catch is CashSafetyForecastError {
            fail(.invalidCashSafetyForecast)
        } catch is LongTermWealthError {
            fail(.invalidLongTermWealth)
        } catch is FinancialReviewSessionError {
            fail(.invalidFinancialReviewSession)
        } catch {
            fail(mapRepositoryError(error, fallback: .saveFailed))
        }
        return false
    }

    private func replacingPortfolio(
        in current: LedgerSnapshot,
        assets: [Asset]? = nil,
        liabilities: [Liability]? = nil,
        valuations: [Valuation]? = nil,
        liabilityBalanceHistory: LiabilityBalanceHistory? = nil
    ) throws -> LedgerSnapshot {
        let portfolio = try Portfolio(
            assets: assets ?? current.portfolio.assets,
            liabilities: liabilities ?? current.portfolio.liabilities,
            valuations: valuations ?? current.portfolio.valuations
        )
        return try replacingSnapshot(
            in: current,
            portfolio: portfolio,
            liabilityBalanceHistory: liabilityBalanceHistory
        )
    }

    private func snapshotAddingAsset(
        _ asset: Asset,
        initialValuation: Valuation,
        reviewCadence: ReviewCadence?,
        in current: LedgerSnapshot,
        advancingOnboardingTo
            onboardingProgress:
                OnboardingProgress?
    ) throws -> LedgerSnapshot {
        try requireAssignableAccount(
            for: asset,
            in: current
        )
        try requireValidStockPosition(
            asset,
            in: current
        )
        guard initialValuation.assetID
                == asset.id,
              initialValuation.value.currency
                == asset.currency else {
            throw AppStoreError
                .valuationAssetMismatch
        }
        guard !current.portfolio.assets
            .contains(where: {
                $0.id == asset.id
            }) else {
            throw AppStoreError
                .duplicateAsset(asset.id)
        }
        let portfolio = try Portfolio(
            assets:
                current.portfolio.assets
                    + [asset],
            liabilities:
                current.portfolio.liabilities,
            valuations:
                current.portfolio.valuations
                    + [initialValuation]
        )
        return try replacingSnapshot(
            in: current,
            portfolio: portfolio,
            reviewCadenceHistory:
                try reviewCadenceHistory(
                    in: current,
                    asset: asset,
                    cadence:
                        reviewCadence
                ),
            onboardingProgress:
                onboardingProgress.map {
                    Optional.some($0)
                }
        )
    }

    private func snapshotAddingLiability(
        _ liability: Liability,
        in current: LedgerSnapshot,
        timeZone: TimeZone,
        advancingOnboardingTo
            onboardingProgress:
                OnboardingProgress?
    ) throws -> LedgerSnapshot {
        guard !current.portfolio
            .liabilities.contains(where: {
                $0.id == liability.id
            }) else {
            throw AppStoreError
                .duplicateLiability(
                    liability.id
                )
        }
        let now = clock.now()
        let asOf = try liabilityObservationDate(
            at: now,
            timeZone: timeZone
        )
        let observation =
            try LiabilityBalanceObservation(
                liabilityID:
                    liability.id,
                asOf: asOf,
                balance: liability.balance,
                sourceType: .creation,
                sourceLabel: nil,
                createdAt: now
            )
        let history =
            try LiabilityBalanceHistory(
                observations:
                    current
                        .liabilityBalanceHistory
                        .observations
                        + [observation],
                reconciliationRecords:
                    current
                        .liabilityBalanceHistory
                        .reconciliationRecords
            )
        let portfolio = try Portfolio(
            assets:
                current.portfolio.assets,
            liabilities:
                current.portfolio.liabilities
                    + [liability],
            valuations:
                current.portfolio.valuations
        )
        return try replacingSnapshot(
            in: current,
            portfolio: portfolio,
            liabilityBalanceHistory:
                history,
            onboardingProgress:
                onboardingProgress.map {
                    Optional.some($0)
                }
        )
    }

    private func requireAssignableAccount(
        for asset: Asset,
        preserving originalAccountID: UUID? = nil,
        in current: LedgerSnapshot
    ) throws {
        guard let accountID = asset.accountID,
              accountID != originalAccountID else { return }
        guard let account = current.accounts.first(where: { $0.id == accountID }) else {
            throw AppStoreError.missingAccount(accountID)
        }
        guard !account.isArchived else {
            throw AppStoreError.inactiveAccount(accountID)
        }
    }

    private func requireValidStockPosition(
        _ asset: Asset,
        replacing original: Asset? = nil,
        in current: LedgerSnapshot
    ) throws {
        if let original,
           original.category == .stock {
            guard asset.category == .stock,
                  asset.name == original.name,
                  asset.market == original.market,
                  asset.currency
                    == original.currency,
                  asset.instrumentIdentifier
                    == original
                    .instrumentIdentifier
            else {
                throw AppStoreError
                    .stockAssociationImmutable
            }
        }
        guard asset.category == .stock else {
            return
        }
        guard let instrument =
                asset.instrumentIdentifier
        else {
            throw AppStoreError
                .stockAssociationRequired
        }
        guard ListedCompanyStock
                .supportedVenues
                .contains(
                    instrument.venue
                ) else {
            throw AppStoreError
                .stockAssociationRequired
        }
        guard let quantity = asset.quantity,
              quantity > .zero,
              Self.isInteger(quantity)
        else {
            throw AppStoreError
                .invalidStockQuantity
        }
        guard asset.isArchived
                || !current.portfolio
                .activeAssets.contains(
                    where: {
                        $0.id != asset.id
                            && $0.category
                                == .stock
                            && $0
                                .instrumentIdentifier
                                == instrument
                            && $0.accountID
                                == asset.accountID
                    }
                )
        else {
            throw AppStoreError
                .duplicateActiveStockPosition(
                    instrument,
                    asset.accountID
                )
        }
    }

    private static func isInteger(
        _ value: Decimal
    ) -> Bool {
        var source = value
        var rounded = Decimal()
        NSDecimalRound(
            &rounded,
            &source,
            0,
            .plain
        )
        return rounded == value
    }

    private func reviewCadenceHistory(
        in current: LedgerSnapshot,
        asset: Asset,
        cadence: ReviewCadence?
    ) throws -> ReviewCadenceHistory {
        guard asset.accountID == nil,
              let cadence else {
            return current.reviewCadenceHistory
        }
        let latest =
            current.reviewCadenceHistory.latest(
                subjectKind:
                    .unassignedAsset,
                subjectID: asset.id
            )
        guard latest?.cadence != cadence else {
            return current.reviewCadenceHistory
        }
        let setting =
            try ReviewCadenceSetting(
                subjectID: asset.id,
                subjectKind:
                    .unassignedAsset,
                version:
                    (latest?.version ?? 0) + 1,
                cadence: cadence,
                configuredAt: max(
                    clock.now(),
                    current.updatedAt
                )
            )
        return try current.reviewCadenceHistory
            .appending(setting)
    }

    private func isTransferDateAllowed(
        _ date: FinancialDate,
        timeZone: TimeZone
    ) throws -> Bool {
        guard let today =
                FinancialDate.businessDate(
                    from: clock.now(),
                    timeZone: timeZone
                ) else {
            throw AppStoreError.invalidSnapshot
        }
        let transferKey = date.year * 10_000 + date.month * 100 + date.day
        let todayKey =
            today.year * 10_000
            + today.month * 100
            + today.day
        return transferKey <= todayKey
    }

    private func liabilityObservationDate(
        at instant: Date,
        timeZone: TimeZone
    ) throws
        -> FinancialDate {
        guard let date =
                FinancialDate.businessDate(
                    from: instant,
                    timeZone: timeZone
                ) else {
            throw AppStoreError.invalidSnapshot
        }
        return date
    }

    private func cashPlanningDate(
        addingDays days: Int,
        to date: FinancialDate
    ) -> FinancialDate? {
        let calendar =
            BusinessDateValidator.utcGregorianCalendar()
        guard let instant = calendar.date(
            byAdding: .day,
            value: days,
            to: date.utcStartDate
        ),
        let components =
            BusinessDateValidator.supportedComponents(
                for: instant,
                calendar: calendar
            ) else {
            return nil
        }
        return try? FinancialDate(
            year: components.year,
            month: components.month,
            day: components.day
        )
    }

    private func replacingSnapshot(
        in current: LedgerSnapshot,
        portfolio: Portfolio? = nil,
        exchangeRateBook: ExchangeRateBook? = nil,
        reportingCurrency: Currency? = nil,
        analysisInputState: AnalysisInputState? = nil,
        importHistory: ImportHistory? = nil,
        reportHistory: PeriodicReportHistory? = nil,
        actionPlanHistory: ActionPlanHistory? = nil,
        reconciliationHistory: ReconciliationHistory? = nil,
        reconciliationMappingTemplateHistory: ReconciliationMappingTemplateHistory? = nil,
        liabilityBalanceHistory: LiabilityBalanceHistory? = nil,
        securitiesReconciliationHistory:
            SecuritiesReconciliationHistory? = nil,
        reviewCadenceHistory: ReviewCadenceHistory? = nil,
        positionReconciliationAdjustmentHistory:
            PositionReconciliationAdjustmentHistory? = nil,
        reconciliationWorkflowHistory:
            ReconciliationWorkflowHistory? = nil,
        monthEndBaselineHistory:
            MonthEndBaselineHistory? = nil,
        expectedCashEventHistory:
            ExpectedCashEventHistory? = nil,
        expectedCashOccurrenceHistory:
            ExpectedCashOccurrenceHistory? = nil,
        cashSafetyForecastHistory:
            CashSafetyForecastHistory? = nil,
        longTermWealthHistory:
            LongTermWealthHistory? = nil,
        financialReviewSessionHistory:
            FinancialReviewSessionHistory? = nil,
        onboardingProgress:
            OnboardingProgress?? = nil,
        institutions: [Institution]? = nil,
        accounts: [Account]? = nil,
        transfers: [Transfer]? = nil,
        referencedInstitutionIDs: [UUID]? = nil,
        referencedAccountIDs: [UUID]? = nil,
        restoredHistorySourceRevisionCeiling: Int? = nil,
        restoredHistorySourceUpdatedAt: Date? = nil
    ) throws -> LedgerSnapshot {
        let (nextRevision, overflow) = current.revision.addingReportingOverflow(1)
        guard !overflow else {
            throw AppStoreError.revisionOverflow
        }
        return try LedgerSnapshot(
            portfolio: portfolio ?? current.portfolio,
            exchangeRateBook: exchangeRateBook ?? current.exchangeRateBook,
            reportingCurrency: reportingCurrency ?? current.reportingCurrency,
            analysisInputState: analysisInputState ?? current.analysisInputState,
            importHistory: importHistory ?? current.importHistory,
            reportHistory: reportHistory ?? current.reportHistory,
            actionPlanHistory: actionPlanHistory ?? current.actionPlanHistory,
            reconciliationHistory: reconciliationHistory ?? current.reconciliationHistory,
            reconciliationMappingTemplateHistory:
                reconciliationMappingTemplateHistory
                    ?? current.reconciliationMappingTemplateHistory,
            liabilityBalanceHistory:
                liabilityBalanceHistory ?? current.liabilityBalanceHistory,
            securitiesReconciliationHistory:
                securitiesReconciliationHistory
                    ?? current.securitiesReconciliationHistory,
            reviewCadenceHistory:
                reviewCadenceHistory ?? current.reviewCadenceHistory,
            positionReconciliationAdjustmentHistory:
                positionReconciliationAdjustmentHistory
                    ?? current
                        .positionReconciliationAdjustmentHistory,
            reconciliationWorkflowHistory:
                reconciliationWorkflowHistory
                    ?? current.reconciliationWorkflowHistory,
            monthEndBaselineHistory:
                monthEndBaselineHistory
                    ?? current.monthEndBaselineHistory,
            expectedCashEventHistory:
                expectedCashEventHistory
                    ?? current.expectedCashEventHistory,
            expectedCashOccurrenceHistory:
                expectedCashOccurrenceHistory
                    ?? current.expectedCashOccurrenceHistory,
            cashSafetyForecastHistory:
                cashSafetyForecastHistory
                    ?? current.cashSafetyForecastHistory,
            longTermWealthHistory:
                longTermWealthHistory
                    ?? current.longTermWealthHistory,
            financialReviewSessionHistory:
                financialReviewSessionHistory
                    ?? current
                        .financialReviewSessionHistory,
            onboardingProgress:
                onboardingProgress
                    ?? current.onboardingProgress,
            institutions: institutions ?? current.institutions,
            accounts: accounts ?? current.accounts,
            transfers: transfers ?? current.transfers,
            referencedInstitutionIDs:
                referencedInstitutionIDs ?? current.referencedInstitutionIDs,
            referencedAccountIDs: referencedAccountIDs ?? current.referencedAccountIDs,
            revision: nextRevision,
            updatedAt: max(clock.now(), current.updatedAt),
            restoredHistorySourceRevisionCeiling:
                restoredHistorySourceRevisionCeiling
                    ?? current.restoredHistorySourceRevisionCeiling,
            restoredHistorySourceUpdatedAt:
                restoredHistorySourceUpdatedAt
                    ?? current.restoredHistorySourceUpdatedAt
        )
    }

    private func requireOutsideOpenFinancialReview(
        subjectKind:
            FinancialReviewSubjectKind,
        subjectID: UUID,
        in snapshot: LedgerSnapshot
    ) throws {
        let isInOpenSession =
            snapshot
                .financialReviewSessionHistory
                .sessions
                .contains { session in
                    guard session.status.isOpen
                    else {
                        return false
                    }
                    switch subjectKind {
                    case .account:
                        return session
                            .initialAccountIDs
                            .contains(subjectID)
                    case .asset:
                        return session
                            .initialAssetIDs
                            .contains(subjectID)
                    case .liability:
                        return session
                            .initialLiabilityIDs
                            .contains(subjectID)
                    }
                }
        guard !isInOpenSession else {
            throw AppStoreError
                .financialReviewSubjectInOpenSession(
                    subjectKind,
                    subjectID
                )
        }
    }

    private func financialReviewEvidenceRevision(
        for session: FinancialReviewSession,
        in snapshot: LedgerSnapshot
    ) throws -> Int {
        let (localRevision, localOverflow) =
            snapshot.revision
                .addingReportingOverflow(1)
        let (sessionRevision, sessionOverflow) =
            session.sourceLedgerRevision
                .addingReportingOverflow(1)
        guard !localOverflow,
              !sessionOverflow else {
            throw AppStoreError.revisionOverflow
        }
        return max(
            localRevision,
            sessionRevision
        )
    }

    private func validateFinancialReviewConfirmation(
        subject: FinancialReviewSubject,
        session: FinancialReviewSession,
        snapshot: LedgerSnapshot,
        availableAt: Date,
        timeZone: TimeZone
    ) throws {
        if let blocker =
                MonthEndBaselineBuilder()
                    .confirmationBlocker(
                        ledger: snapshot,
                        period: session.period,
                        reportingCurrency:
                            snapshot.reportingCurrency,
                        subject: subject,
                        availableAt: availableAt,
                        timeZone: timeZone
                    ) {
            throw AppStoreError
                .financialReviewConfirmationBlocked(
                    subject.kind,
                    subject.id,
                    blocker
                )
        }
    }

    private func updateFinancialReviewSession(
        id sessionID: UUID,
        transform: (
            FinancialReviewSession,
            Date,
            LedgerSnapshot
        ) throws -> FinancialReviewSession
    ) async -> Bool {
        await mutate { current in
            guard let session =
                    current
                        .financialReviewSessionHistory
                        .sessions.first(
                            where: {
                                $0.id == sessionID
                            }
                        ) else {
                throw AppStoreError
                    .missingFinancialReviewSession(
                        sessionID
                    )
            }
            let now = max(
                self.clock.now(),
                current.updatedAt
            )
            let updated = try transform(
                session,
                now,
                current
            )
            let maximumEvidenceRevision =
                updated.confirmations
                    .map(
                        \.evidenceLedgerRevision
                    )
                    .max()
                    ?? current.revision
            let requiredHistoryCeiling = max(
                current
                    .restoredHistorySourceRevisionCeiling
                    ?? current.revision,
                maximumEvidenceRevision
            )
            let (nextRevision, overflow) =
                current.revision
                    .addingReportingOverflow(1)
            guard !overflow else {
                throw AppStoreError
                    .revisionOverflow
            }
            return try self.replacingSnapshot(
                in: current,
                financialReviewSessionHistory:
                    current
                        .financialReviewSessionHistory
                        .replacing(updated),
                restoredHistorySourceRevisionCeiling:
                    requiredHistoryCeiling
                        > nextRevision
                        ? requiredHistoryCeiling
                        : current
                            .restoredHistorySourceRevisionCeiling
            )
        }
    }

    private func mapRepositoryError(
        _ error: any Error,
        fallback: LedgerRepositoryError
    ) -> AppStoreError {
        if let repositoryError = error as? LedgerRepositoryError {
            return .repository(repositoryError)
        }
        return .repository(fallback)
    }

    private func fail(_ error: AppStoreError) {
        lastError = error
        loadState = .failed(error)
    }

    private func recordBusy() {
        lastError = .busy
    }
}

private struct MarketValuationTimestampKey: Hashable {
    let assetID: UUID
    let asOf: Date
}

private struct MarketRateTimestampKey: Hashable {
    let pair: ReciprocalCurrencyPairKey
    let asOf: Date
}
