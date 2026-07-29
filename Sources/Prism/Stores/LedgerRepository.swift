import Foundation

public enum LedgerSnapshotError: Error, Equatable, Sendable {
    case invalidRevision
    case invalidUpdatedAt
    case invalidRestoredHistorySourceRevisionCeiling
    case invalidRestoredHistorySourceUpdatedAt
    case missingAssetForTransaction(transactionID: UUID, assetID: UUID)
    case transactionCurrencyMismatch(
        transactionID: UUID,
        expected: Currency,
        actual: Currency
    )
    case missingAssetForHistoryCoverage(UUID)
    case missingAssetForImportBatch(batchID: UUID, assetID: UUID)
    case missingValuationForImportBatch(batchID: UUID, valuationID: UUID)
    case invalidActionPlanHistory
    case duplicateInstitution(UUID)
    case duplicateAccount(UUID)
    case duplicateTransfer(UUID)
    case duplicateActiveInstitutionName(String)
    case duplicateActiveAccountName(String)
    case institutionLimitExceeded
    case accountLimitExceeded
    case transferLimitExceeded
    case missingInstitutionForAccount(accountID: UUID, institutionID: UUID)
    case missingAccountForAsset(assetID: UUID, accountID: UUID)
    case inactiveAccountForActiveAsset(assetID: UUID, accountID: UUID)
    case missingInstitutionForReferenceHistory(UUID)
    case missingAccountForReferenceHistory(UUID)
    case missingAccountForTransfer(transferID: UUID, accountID: UUID)
    case missingAccountForReconciliation(recordID: UUID, accountID: UUID)
    case missingAssetForReconciliation(recordID: UUID, assetID: UUID)
    case missingValuationForReconciliation(recordID: UUID, valuationID: UUID)
    case mismatchedValuationForReconciliation(recordID: UUID, valuationID: UUID)
    case invalidReconciliationRevision(recordID: UUID)
    case invalidReconciliationTimestamp(recordID: UUID)
    case invalidReconciliationTemplateTimestamp(versionID: UUID)
    case missingReconciliationTemplateVersion(recordID: UUID, versionID: UUID)
    case duplicateReconciliationSnapshotFingerprint(String)
    case missingLiabilityForBalanceObservation(
        observationID: UUID,
        liabilityID: UUID
    )
    case liabilityBalanceObservationCurrencyMismatch(
        observationID: UUID,
        expected: Currency,
        actual: Currency
    )
    case invalidLiabilityBalanceObservationTimestamp(UUID)
    case futureLiabilityBalanceObservation(UUID)
    case liabilityCurrentBalanceMismatch(UUID)
    case invalidLiabilityReconciliationRecord(UUID)
    case invalidSecuritiesReconciliationRecord(UUID)
    case missingAccountForSecuritiesReconciliation(
        recordID: UUID,
        accountID: UUID
    )
    case missingAssetForSecuritiesDecision(
        recordID: UUID,
        assetID: UUID
    )
    case missingValuationForSecuritiesDecision(
        recordID: UUID,
        valuationID: UUID
    )
    case mismatchedSecuritiesDecision(UUID)
    case missingReviewCadenceSubject(
        settingID: UUID,
        subjectID: UUID
    )
    case invalidReviewCadenceTimestamp(UUID)
    case invalidPositionReconciliationAdjustment(UUID)
    case invalidReconciliationWorkflow(UUID)
    case invalidMonthEndBaseline(UUID)
    case invalidExpectedCashEvent(UUID)
    case invalidExpectedCashOccurrence(UUID)
    case invalidCashSafetyForecast(UUID)
    case invalidLongTermWealth(UUID)
    case invalidFinancialReviewSession(UUID)
    case invalidOnboardingProgress
}

public struct LedgerSnapshot: Codable, Equatable, Sendable {
    public static let maximumInstitutionCount = 100
    public static let maximumAccountCount = 500
    public static let maximumTransferCount = 10_000

    public let portfolio: Portfolio
    public let exchangeRateBook: ExchangeRateBook
    public let reportingCurrency: Currency
    public let analysisInputState: AnalysisInputState
    public let importHistory: ImportHistory
    public let reportHistory: PeriodicReportHistory
    public let actionPlanHistory: ActionPlanHistory
    public let reconciliationHistory: ReconciliationHistory
    public let reconciliationMappingTemplateHistory:
        ReconciliationMappingTemplateHistory
    public let liabilityBalanceHistory: LiabilityBalanceHistory
    public let securitiesReconciliationHistory:
        SecuritiesReconciliationHistory
    public let reviewCadenceHistory: ReviewCadenceHistory
    public let positionReconciliationAdjustmentHistory:
        PositionReconciliationAdjustmentHistory
    public let reconciliationWorkflowHistory:
        ReconciliationWorkflowHistory
    public let monthEndBaselineHistory:
        MonthEndBaselineHistory
    public let expectedCashEventHistory:
        ExpectedCashEventHistory
    public let expectedCashOccurrenceHistory:
        ExpectedCashOccurrenceHistory
    public let cashSafetyForecastHistory:
        CashSafetyForecastHistory
    public let longTermWealthHistory:
        LongTermWealthHistory
    public let financialReviewSessionHistory:
        FinancialReviewSessionHistory
    public let onboardingProgress:
        OnboardingProgress?
    public let institutions: [Institution]
    public let accounts: [Account]
    public let transfers: [Transfer]
    public let referencedInstitutionIDs: [UUID]
    public let referencedAccountIDs: [UUID]
    public let revision: Int
    public let updatedAt: Date
    public let updatedAtMillisecondsSince1970: Int64
    public let restoredHistorySourceRevisionCeiling: Int?
    public let restoredHistorySourceUpdatedAt: Date?

    public init(
        portfolio: Portfolio,
        exchangeRateBook: ExchangeRateBook,
        reportingCurrency: Currency,
        analysisInputState: AnalysisInputState = .empty,
        importHistory: ImportHistory = .empty,
        reportHistory: PeriodicReportHistory = .empty,
        actionPlanHistory: ActionPlanHistory = .empty,
        reconciliationHistory: ReconciliationHistory = .empty,
        reconciliationMappingTemplateHistory: ReconciliationMappingTemplateHistory = .empty,
        liabilityBalanceHistory: LiabilityBalanceHistory = .empty,
        securitiesReconciliationHistory:
            SecuritiesReconciliationHistory = .empty,
        reviewCadenceHistory: ReviewCadenceHistory = .empty,
        positionReconciliationAdjustmentHistory:
            PositionReconciliationAdjustmentHistory = .empty,
        reconciliationWorkflowHistory:
            ReconciliationWorkflowHistory = .empty,
        monthEndBaselineHistory:
            MonthEndBaselineHistory = .empty,
        expectedCashEventHistory:
            ExpectedCashEventHistory = .empty,
        expectedCashOccurrenceHistory:
            ExpectedCashOccurrenceHistory = .empty,
        cashSafetyForecastHistory:
            CashSafetyForecastHistory = .empty,
        longTermWealthHistory:
            LongTermWealthHistory = .empty,
        financialReviewSessionHistory:
            FinancialReviewSessionHistory = .empty,
        onboardingProgress:
            OnboardingProgress? = nil,
        institutions: [Institution] = [],
        accounts: [Account] = [],
        transfers: [Transfer] = [],
        referencedInstitutionIDs: [UUID] = [],
        referencedAccountIDs: [UUID] = [],
        revision: Int,
        updatedAt: Date,
        restoredHistorySourceRevisionCeiling: Int? = nil,
        restoredHistorySourceUpdatedAt: Date? = nil
    ) throws {
        guard revision >= 0 else {
            throw LedgerSnapshotError.invalidRevision
        }
        guard updatedAt.timeIntervalSinceReferenceDate.isFinite else {
            throw LedgerSnapshotError.invalidUpdatedAt
        }
        guard restoredHistorySourceRevisionCeiling.map({ $0 >= 0 }) ?? true else {
            throw LedgerSnapshotError
                .invalidRestoredHistorySourceRevisionCeiling
        }
        if let onboardingProgress {
            guard (0...OnboardingProgress
                    .maximumStep)
                    .contains(
                        onboardingProgress.step
                    ),
                  onboardingProgress.manualDraft
                    .name.utf8.count <= 512,
                  onboardingProgress.manualDraft
                    .amount.utf8.count <= 128,
                  onboardingProgress.manualDraft
                    .valuationDate
                    .timeIntervalSinceReferenceDate
                    .isFinite else {
                throw LedgerSnapshotError
                    .invalidOnboardingProgress
            }
        }
        let restoredHistoryTimestampMilliseconds: Int64?
        if let restoredHistorySourceUpdatedAt {
            let milliseconds = (
                restoredHistorySourceUpdatedAt.timeIntervalSince1970 * 1_000
            ).rounded(.towardZero)
            guard milliseconds.isFinite,
                  let value = Int64(exactly: milliseconds) else {
                throw LedgerSnapshotError.invalidRestoredHistorySourceUpdatedAt
            }
            restoredHistoryTimestampMilliseconds = value
        } else {
            restoredHistoryTimestampMilliseconds = nil
        }
        guard institutions.count <= Self.maximumInstitutionCount else {
            throw LedgerSnapshotError.institutionLimitExceeded
        }
        guard accounts.count <= Self.maximumAccountCount else {
            throw LedgerSnapshotError.accountLimitExceeded
        }
        guard transfers.count <= Self.maximumTransferCount else {
            throw LedgerSnapshotError.transferLimitExceeded
        }
        var institutionsByID: [UUID: Institution] = [:]
        var institutionNames: Set<String> = []
        for institution in institutions {
            guard institutionsByID.updateValue(institution, forKey: institution.id) == nil else {
                throw LedgerSnapshotError.duplicateInstitution(institution.id)
            }
            if !institution.isArchived {
                let key = ledgerNameComparisonKey(institution.name)
                guard institutionNames.insert(key).inserted else {
                    throw LedgerSnapshotError.duplicateActiveInstitutionName(institution.name)
                }
            }
        }
        var accountsByID: [UUID: Account] = [:]
        var accountNames: Set<String> = []
        for account in accounts {
            guard accountsByID.updateValue(account, forKey: account.id) == nil else {
                throw LedgerSnapshotError.duplicateAccount(account.id)
            }
            if let institutionID = account.institutionID {
                guard institutionsByID[institutionID] != nil else {
                    throw LedgerSnapshotError.missingInstitutionForAccount(
                        accountID: account.id,
                        institutionID: institutionID
                    )
                }
            }
            if !account.isArchived {
                let key = ledgerNameComparisonKey(account.name)
                guard accountNames.insert(key).inserted else {
                    throw LedgerSnapshotError.duplicateActiveAccountName(account.name)
                }
            }
        }
        let referencedInstitutions = Set(referencedInstitutionIDs).union(
            accounts.compactMap(\.institutionID)
        )
        for institutionID in referencedInstitutions where institutionsByID[institutionID] == nil {
            throw LedgerSnapshotError.missingInstitutionForReferenceHistory(institutionID)
        }
        let assetsByID = Dictionary(
            uniqueKeysWithValues: portfolio.assets.map { ($0.id, $0) }
        )
        for asset in portfolio.assets {
            guard let accountID = asset.accountID else { continue }
            guard let account = accountsByID[accountID] else {
                throw LedgerSnapshotError.missingAccountForAsset(
                    assetID: asset.id,
                    accountID: accountID
                )
            }
            guard asset.isArchived || !account.isArchived else {
                throw LedgerSnapshotError.inactiveAccountForActiveAsset(
                    assetID: asset.id,
                    accountID: accountID
                )
            }
        }
        var transferIDs: Set<UUID> = []
        for transfer in transfers {
            guard transferIDs.insert(transfer.id).inserted else {
                throw LedgerSnapshotError.duplicateTransfer(transfer.id)
            }
            for accountID in [
                transfer.sourceAccountID,
                transfer.destinationAccountID
            ] where accountsByID[accountID] == nil {
                throw LedgerSnapshotError.missingAccountForTransfer(
                    transferID: transfer.id,
                    accountID: accountID
                )
            }
        }
        let referencedAccounts = Set(referencedAccountIDs).union(
            portfolio.assets.compactMap(\.accountID)
        ).union(transfers.flatMap {
            [$0.sourceAccountID, $0.destinationAccountID]
        }).union(reconciliationHistory.records.map(\.accountID))
            .union(
                securitiesReconciliationHistory.records.map(\.accountID)
            )
            .union(
                financialReviewSessionHistory
                    .sessions.flatMap(
                        \.initialAccountIDs
                    )
            )
        for accountID in referencedAccounts where accountsByID[accountID] == nil {
            throw LedgerSnapshotError.missingAccountForReferenceHistory(accountID)
        }
        for transaction in analysisInputState.transactions {
            guard let asset = assetsByID[transaction.assetID] else {
                throw LedgerSnapshotError.missingAssetForTransaction(
                    transactionID: transaction.id,
                    assetID: transaction.assetID
                )
            }
            guard transaction.currency == asset.currency else {
                throw LedgerSnapshotError.transactionCurrencyMismatch(
                    transactionID: transaction.id,
                    expected: asset.currency,
                    actual: transaction.currency
                )
            }
        }
        for assetID in analysisInputState.completeTransactionHistoryAssetIDs
        where assetsByID[assetID] == nil {
            throw LedgerSnapshotError.missingAssetForHistoryCoverage(assetID)
        }
        let valuationIDs = Set(portfolio.valuations.map(\.id))
        for batch in importHistory.batches where !batch.isReverted {
            for row in batch.acceptedRows {
                guard assetsByID[row.asset.id] != nil else {
                    throw LedgerSnapshotError.missingAssetForImportBatch(
                        batchID: batch.id,
                        assetID: row.asset.id
                    )
                }
                guard valuationIDs.contains(row.valuation.id) else {
                    throw LedgerSnapshotError.missingValuationForImportBatch(
                        batchID: batch.id,
                        valuationID: row.valuation.id
                    )
                }
            }
        }
        let milliseconds = (updatedAt.timeIntervalSince1970 * 1_000).rounded(.towardZero)
        guard milliseconds.isFinite,
              let canonicalMilliseconds = Int64(exactly: milliseconds) else {
            throw LedgerSnapshotError.invalidUpdatedAt
        }
        let canonicalUpdatedAt = Date(
            timeIntervalSince1970: Double(canonicalMilliseconds) / 1_000
        )
        let historyTimestampCeiling = max(
            canonicalMilliseconds,
            restoredHistoryTimestampMilliseconds ?? canonicalMilliseconds
        )
        var liabilityObservations = liabilityBalanceHistory.observations
        let observedLiabilityIDs = Set(liabilityObservations.map(\.liabilityID))
        for liability in portfolio.liabilities
        where !observedLiabilityIDs.contains(liability.id) {
            liabilityObservations.append(
                try liabilityInitialObservation(
                    for: liability,
                    ledgerUpdatedAt: canonicalUpdatedAt
                )
            )
        }
        let completeLiabilityBalanceHistory = try LiabilityBalanceHistory(
            observations: liabilityObservations,
            reconciliationRecords:
                liabilityBalanceHistory.reconciliationRecords
        )
        let liabilitiesByID = Dictionary(
            uniqueKeysWithValues: portfolio.liabilities.map { ($0.id, $0) }
        )
        guard let updatedDateComponents =
                BusinessDateValidator.supportedComponents(
                    for: canonicalUpdatedAt,
                    calendar: BusinessDateValidator.utcGregorianCalendar()
                ) else {
            throw LedgerSnapshotError.invalidUpdatedAt
        }
        let updatedFinancialDate = try FinancialDate(
            year: updatedDateComponents.year,
            month: updatedDateComponents.month,
            day: updatedDateComponents.day
        )
        for observation in completeLiabilityBalanceHistory.observations {
            guard let liability = liabilitiesByID[observation.liabilityID] else {
                throw LedgerSnapshotError.missingLiabilityForBalanceObservation(
                    observationID: observation.id,
                    liabilityID: observation.liabilityID
                )
            }
            guard observation.balance.currency == liability.balance.currency else {
                throw LedgerSnapshotError
                    .liabilityBalanceObservationCurrencyMismatch(
                        observationID: observation.id,
                        expected: liability.balance.currency,
                        actual: observation.balance.currency
                    )
            }
            guard ledgerInstant(
                observation.createdAt,
                isNotAfter: historyTimestampCeiling
            ) else {
                throw LedgerSnapshotError
                    .invalidLiabilityBalanceObservationTimestamp(
                        observation.id
                    )
            }
            guard !observation.asOf.isAfter(updatedFinancialDate) else {
                throw LedgerSnapshotError.futureLiabilityBalanceObservation(
                    observation.id
                )
            }
        }
        for liability in portfolio.liabilities {
            guard completeLiabilityBalanceHistory.effectiveObservation(
                for: liability.id,
                workflowHistory: reconciliationWorkflowHistory
            )?.balance == liability.balance else {
                throw LedgerSnapshotError.liabilityCurrentBalanceMismatch(
                    liability.id
                )
            }
        }
        let historyRevisionCeiling = max(
            revision,
            restoredHistorySourceRevisionCeiling ?? revision
        )
        for record in completeLiabilityBalanceHistory.reconciliationRecords {
            guard record.resultLedgerRevision <= historyRevisionCeiling,
                  ledgerInstant(
                      record.createdAt,
                      isNotAfter: historyTimestampCeiling
                  ) else {
                throw LedgerSnapshotError.invalidLiabilityReconciliationRecord(
                    record.id
                )
            }
        }
        let reconciliationTemplateVersionIDs = Set(
            reconciliationMappingTemplateHistory.versions.map(\.id)
        )
        var reconciliationSnapshotFingerprints: Set<String> = []
        for record in reconciliationHistory.records {
            guard accountsByID[record.accountID] != nil else {
                throw LedgerSnapshotError.missingAccountForReconciliation(
                    recordID: record.id,
                    accountID: record.accountID
                )
            }
            let effectiveStatus =
                reconciliationWorkflowHistory.status(
                    for: record.id
                ) ?? record.status
            guard effectiveStatus == .undone
                    || assetsByID[
                        record.confirmedChange.asset.id
                    ] != nil else {
                throw LedgerSnapshotError.missingAssetForReconciliation(
                    recordID: record.id,
                    assetID: record.confirmedChange.asset.id
                )
            }
            if effectiveStatus != .undone {
                guard let recordedValuation =
                    portfolio.valuations.first(where: {
                        $0.id
                            == record.confirmedChange.valuation.id
                    }) else {
                    throw LedgerSnapshotError
                        .missingValuationForReconciliation(
                            recordID: record.id,
                            valuationID:
                                record.confirmedChange.valuation.id
                        )
                }
                guard recordedValuation
                        == record.confirmedChange.valuation else {
                    throw LedgerSnapshotError
                        .mismatchedValuationForReconciliation(
                            recordID: record.id,
                            valuationID:
                                record.confirmedChange.valuation.id
                        )
                }
            }
            guard record.resultLedgerRevision <= historyRevisionCeiling else {
                throw LedgerSnapshotError.invalidReconciliationRevision(recordID: record.id)
            }
            guard ledgerInstant(
                record.createdAt,
                isNotAfter: historyTimestampCeiling
            ) else {
                throw LedgerSnapshotError.invalidReconciliationTimestamp(recordID: record.id)
            }
            if let audit = record.importAudit {
                if let versionID = audit.mappingTemplateVersionID,
                   !reconciliationTemplateVersionIDs.contains(versionID) {
                    throw LedgerSnapshotError.missingReconciliationTemplateVersion(
                        recordID: record.id,
                        versionID: versionID
                    )
                }
                guard reconciliationSnapshotFingerprints.insert(
                    audit.normalizedSnapshotFingerprint
                ).inserted else {
                    throw LedgerSnapshotError.duplicateReconciliationSnapshotFingerprint(
                        audit.normalizedSnapshotFingerprint
                    )
                }
            }
        }
        for template in reconciliationMappingTemplateHistory.versions {
            guard ledgerInstant(
                template.createdAt,
                isNotAfter: historyTimestampCeiling
            ) else {
                throw LedgerSnapshotError.invalidReconciliationTemplateTimestamp(
                    versionID: template.id
                )
            }
        }
        for record in securitiesReconciliationHistory.records {
            guard let account = accountsByID[record.accountID],
                  account.type == .securities else {
                throw LedgerSnapshotError
                    .missingAccountForSecuritiesReconciliation(
                        recordID: record.id,
                        accountID: record.accountID
                    )
            }
            guard record.resultLedgerRevision <= historyRevisionCeiling,
                  ledgerInstant(
                      record.createdAt,
                      isNotAfter: historyTimestampCeiling
                  ) else {
                throw LedgerSnapshotError
                    .invalidSecuritiesReconciliationRecord(record.id)
            }
            let effectiveStatus =
                reconciliationWorkflowHistory.status(
                    for: record.id
                ) ?? record.status
            for decision in record.decisions {
                guard decision.snapshot.asOf.utcStartDate
                        <= record.createdAt else {
                    throw LedgerSnapshotError
                        .invalidSecuritiesReconciliationRecord(
                            record.id
                        )
                }
                guard let assetID = decision.assetID else {
                    guard decision.outcome == .unresolved,
                          decision.valuationID == nil else {
                        throw LedgerSnapshotError
                            .mismatchedSecuritiesDecision(record.id)
                    }
                    continue
                }
                if effectiveStatus == .undone {
                    continue
                }
                guard let asset = assetsByID[assetID],
                      asset.accountID == record.accountID else {
                    throw LedgerSnapshotError
                        .missingAssetForSecuritiesDecision(
                            recordID: record.id,
                            assetID: assetID
                        )
                }
                if let valuationID = decision.valuationID {
                    guard let valuation = portfolio.valuations.first(
                        where: { $0.id == valuationID }
                    ) else {
                        throw LedgerSnapshotError
                            .missingValuationForSecuritiesDecision(
                                recordID: record.id,
                                valuationID: valuationID
                            )
                    }
                    guard valuation.assetID == assetID,
                          valuation.value
                            == decision.snapshot.currentValue,
                          valuation.asOf
                            == decision.snapshot.asOf.utcStartDate else {
                        throw LedgerSnapshotError
                            .mismatchedSecuritiesDecision(record.id)
                    }
                }
            }
        }
        let liabilityIDs = Set(portfolio.liabilities.map(\.id))
        let assetIDs = Set(portfolio.assets.map(\.id))
        for setting in reviewCadenceHistory.settings {
            let subjectExists: Bool
            switch setting.subjectKind {
            case .account:
                subjectExists = accountsByID[setting.subjectID] != nil
            case .liability:
                subjectExists = liabilityIDs.contains(setting.subjectID)
            case .unassignedAsset:
                subjectExists = assetIDs.contains(setting.subjectID)
            }
            guard subjectExists else {
                throw LedgerSnapshotError.missingReviewCadenceSubject(
                    settingID: setting.id,
                    subjectID: setting.subjectID
                )
            }
            guard ledgerInstant(
                setting.configuredAt,
                isNotAfter: historyTimestampCeiling
            ) else {
                throw LedgerSnapshotError
                    .invalidReviewCadenceTimestamp(setting.id)
            }
        }
        let securitiesRecordsByID = Dictionary(
            uniqueKeysWithValues:
                securitiesReconciliationHistory.records.map {
                    ($0.id, $0)
                }
        )
        for adjustment in
            positionReconciliationAdjustmentHistory
                .positionAdjustments {
            guard let record = securitiesRecordsByID[
                adjustment.reconciliationRecordID
            ],
            (reconciliationWorkflowHistory.status(
                for: record.id
            ) == .undone
                || assetsByID[adjustment.assetID] != nil),
            record.decisions.contains(where: {
                $0.assetID == adjustment.assetID
                    && $0.snapshot.asOf == adjustment.asOf
            }),
            ledgerInstant(
                adjustment.createdAt,
                isNotAfter: historyTimestampCeiling
            ) else {
                throw LedgerSnapshotError
                    .invalidPositionReconciliationAdjustment(
                        adjustment.id
                    )
            }
        }
        for baseline in monthEndBaselineHistory.baselines {
            guard baseline.sourceLedgerRevision
                    <= historyRevisionCeiling,
                  ledgerInstant(
                      baseline.createdAt,
                      isNotAfter: historyTimestampCeiling
                  ),
                  baseline.assets.allSatisfy({
                      fact in
                      fact.ownership.accountID.map {
                          accountsByID[$0] != nil
                      } ?? true
                  }) else {
                throw LedgerSnapshotError
                    .invalidMonthEndBaseline(baseline.id)
            }
        }
        let expectedCashVersionIDs = Set(
            expectedCashEventHistory.versions.map(\.id)
        )
        for version in expectedCashEventHistory.versions {
            let eventAccountExists =
                version.accountID.map {
                    accountsByID[$0] != nil
                } ?? true
            guard ledgerInstant(
                version.createdAt,
                isNotAfter: historyTimestampCeiling
            ),
            eventAccountExists else {
                throw LedgerSnapshotError
                    .invalidExpectedCashEvent(version.id)
            }
        }
        let expectedCashOccurrenceIDs = Set(
            expectedCashOccurrenceHistory
                .occurrences.map(\.id)
        )
        for occurrence in expectedCashOccurrenceHistory
            .occurrences {
            let occurrenceAccountExists =
                occurrence.accountID.map {
                    accountsByID[$0] != nil
                } ?? true
            guard expectedCashVersionIDs.contains(
                    occurrence.eventVersionID
                  ),
                  ledgerInstant(
                      occurrence.createdAt,
                      isNotAfter: historyTimestampCeiling
                  ),
                  occurrenceAccountExists else {
                throw LedgerSnapshotError
                    .invalidExpectedCashOccurrence(
                        occurrence.id
                    )
            }
        }
        for transition in expectedCashOccurrenceHistory
            .transitions {
            guard ledgerInstant(
                transition.occurredAt,
                isNotAfter: historyTimestampCeiling
            ) else {
                throw LedgerSnapshotError
                    .invalidExpectedCashOccurrence(
                        transition.id
                    )
            }
        }
        let monthEndBaselinesByID = Dictionary(
            uniqueKeysWithValues:
                monthEndBaselineHistory.baselines.map {
                    ($0.id, $0)
                }
        )
        let cashSafetyForecastsByID = Dictionary(
            uniqueKeysWithValues:
                cashSafetyForecastHistory.forecasts.map {
                    ($0.id, $0)
                }
        )
        let longTermProjectionsByIDForReports =
            Dictionary(
                uniqueKeysWithValues:
                    longTermWealthHistory.projections
                        .map { ($0.id, $0) }
            )
        for report in reportHistory.reports {
            if let fact = report.cashSafetyFact {
                guard let forecast =
                        cashSafetyForecastsByID[
                            fact.forecastID
                        ],
                      fact
                        == PeriodicCashSafetyFact(
                            forecast
                        ),
                      forecast.createdAt
                        <= report.generatedAt else {
                    throw LedgerSnapshotError
                        .invalidCashSafetyForecast(
                            fact.forecastID
                        )
                }
            }
            if let fact = report.longTermFact {
                guard let projection =
                        longTermProjectionsByIDForReports[
                            fact.projectionID
                        ],
                      fact
                        == PeriodicLongTermFact(
                            projection,
                            comparisonMode:
                                fact.comparisonMode
                        ),
                      projection.generatedAt
                        <= report.generatedAt else {
                    throw LedgerSnapshotError
                        .invalidLongTermWealth(
                            fact.projectionID
                        )
                }
            }
            guard let baselineID =
                    report.monthEndBaselineID else {
                continue
            }
            guard let baseline =
                    monthEndBaselinesByID[baselineID],
                  report.kind == .monthly,
                  baseline.reportingCurrency
                    == report.reportingCurrency,
                  baseline.cutoff == report.period.end,
                  baseline.createdAt <= report.generatedAt,
                  baseline.sourceLedgerRevision
                    <= report.sourceLedgerRevision else {
                throw LedgerSnapshotError
                    .invalidMonthEndBaseline(baselineID)
            }
        }
        for forecast in cashSafetyForecastHistory.forecasts {
            let forecastBaselineExists: Bool
            if let baselineID = forecast.baselineID {
                forecastBaselineExists =
                    monthEndBaselinesByID[baselineID] != nil
            } else {
                forecastBaselineExists = true
            }
            guard forecast.sourceLedgerRevision
                    <= historyRevisionCeiling,
                  ledgerInstant(
                      forecast.createdAt,
                      isNotAfter: historyTimestampCeiling
                  ),
                  Set(forecast.eventVersionIDs)
                    .isSubset(of: expectedCashVersionIDs),
                  Set(forecast.occurrenceIDs)
                    .isSubset(
                        of: expectedCashOccurrenceIDs
                    ),
                  forecastBaselineExists else {
                throw LedgerSnapshotError
                    .invalidCashSafetyForecast(forecast.id)
            }
        }
        for scenario in longTermWealthHistory.scenarios {
            guard let baseline =
                    monthEndBaselinesByID[
                        scenario.baselineID
                    ],
                  scenario.baselineCutoff
                    == baseline.cutoff,
                  scenario.baselineStatus
                    == baseline.status,
                  scenario.reportingCurrency
                    == baseline.reportingCurrency,
                  scenario.sourceLedgerRevision
                    <= historyRevisionCeiling,
                  ledgerInstant(
                      scenario.createdAt,
                      isNotAfter: historyTimestampCeiling
                  ) else {
                throw LedgerSnapshotError
                    .invalidLongTermWealth(scenario.id)
            }
        }
        let longTermScenariosByID = Dictionary(
            uniqueKeysWithValues:
                longTermWealthHistory.scenarios.map {
                    ($0.id, $0)
                }
        )
        for projection in
            longTermWealthHistory.projections {
            let projectionBaseline =
                monthEndBaselinesByID[
                    projection.baselineID
                ]
            guard let projectionScenario =
                    longTermScenariosByID[
                        projection.scenarioVersionID
                    ],
                  let projectionBaseline,
                  projection.baselineCutoff
                    == projectionBaseline.cutoff,
                  projection.baselineStatus
                    == projectionBaseline.status,
                  projection.sourceLedgerRevision
                    <= historyRevisionCeiling,
                  ledgerInstant(
                      projection.generatedAt,
                      isNotAfter: historyTimestampCeiling
                  ) else {
                throw LedgerSnapshotError
                    .invalidLongTermWealth(
                        projection.id
                    )
            }
            let expectedProjection =
                try? LongTermProjectionEngine()
                    .project(
                        scenario: projectionScenario,
                        baseline: projectionBaseline,
                        sourceLedgerRevision:
                            projection
                                .sourceLedgerRevision,
                        generatedAt:
                            projection.generatedAt
                    )
            guard let expectedProjection,
                  projection.annual
                    == expectedProjection.annual,
                  projection.gaps
                    == expectedProjection.gaps,
                  projection.retirementNominalNetWorth
                    == expectedProjection
                        .retirementNominalNetWorth,
                  projection.retirementRealNetWorth
                    == expectedProjection
                        .retirementRealNetWorth,
                  projection.earliestShortfallYear
                    == expectedProjection
                        .earliestShortfallYear,
                  projection.endingNominalNetWorth
                    == expectedProjection
                        .endingNominalNetWorth,
                  projection.endingRealNetWorth
                    == expectedProjection
                        .endingRealNetWorth else {
                throw LedgerSnapshotError
                    .invalidLongTermWealth(
                        projection.id
                    )
            }
        }
        let longTermProjectionsByID = Dictionary(
            uniqueKeysWithValues:
                longTermWealthHistory.projections.map {
                    ($0.id, $0)
                }
        )
        for coverage in
            longTermWealthHistory.fundingCoverage {
            guard let projection =
                    longTermProjectionsByID[
                        coverage.projectionID
                    ],
                  projection.scenarioVersionID
                    == coverage.scenarioVersionID,
                  projection.baselineID
                    == coverage.baselineID,
                  coverage.generatedAt
                    == projection.generatedAt,
                  coverage.retirementNominalNetWorth
                    == projection
                        .retirementNominalNetWorth,
                  coverage.retirementRealNetWorth
                    == projection
                        .retirementRealNetWorth,
                  coverage.earliestShortfallYear
                    == projection
                        .earliestShortfallYear,
                  coverage.endingNominalNetWorth
                    == projection
                        .endingNominalNetWorth,
                  coverage.endingRealNetWorth
                    == projection.endingRealNetWorth,
                  ledgerInstant(
                      coverage.generatedAt,
                      isNotAfter: historyTimestampCeiling
                  ) else {
                throw LedgerSnapshotError
                    .invalidLongTermWealth(coverage.id)
            }
        }
        let cashRecordsByID = Dictionary(
            uniqueKeysWithValues: reconciliationHistory.records.map {
                ($0.id, $0.accountID)
            }
        )
        let securitiesTargetsByID = Dictionary(
            uniqueKeysWithValues:
                securitiesReconciliationHistory.records.map {
                    ($0.id, $0.accountID)
                }
        )
        let liabilityTargetsByID = Dictionary(
            uniqueKeysWithValues:
                completeLiabilityBalanceHistory
                    .reconciliationRecords.map {
                        ($0.id, $0.liabilityID)
                    }
        )
        for draft in reconciliationWorkflowHistory.drafts {
            let targetExists: Bool
            switch draft.targetKind {
            case .cashAccount, .securitiesAccount:
                targetExists = accountsByID[draft.targetID] != nil
            case .liability:
                targetExists = liabilityIDs.contains(draft.targetID)
            }
            guard targetExists,
                  draft.sourceLedgerRevision
                    <= historyRevisionCeiling,
                  ledgerInstant(
                      draft.updatedAt,
                      isNotAfter: historyTimestampCeiling
                  ) else {
                throw LedgerSnapshotError
                    .invalidReconciliationWorkflow(draft.id)
            }
        }
        for event in reconciliationWorkflowHistory.events {
            let expectedTargetID: UUID?
            switch event.targetKind {
            case .cashAccount:
                expectedTargetID = cashRecordsByID[event.recordID]
            case .securitiesAccount:
                expectedTargetID =
                    securitiesTargetsByID[event.recordID]
            case .liability:
                expectedTargetID =
                    liabilityTargetsByID[event.recordID]
            }
            guard expectedTargetID == event.targetID,
                  event.resultLedgerRevision
                    <= historyRevisionCeiling,
                  ledgerInstant(
                      event.occurredAt,
                      isNotAfter: historyTimestampCeiling
                  ) else {
                throw LedgerSnapshotError
                    .invalidReconciliationWorkflow(event.id)
            }
        }
        for adjustment in
            positionReconciliationAdjustmentHistory
                .costBasisAdjustments {
            guard let record = securitiesRecordsByID[
                adjustment.reconciliationRecordID
            ],
            (reconciliationWorkflowHistory.status(
                for: record.id
            ) == .undone
                || assetsByID[adjustment.assetID].map {
                    adjustment.afterCostBasis.currency
                        == $0.currency
                } == true),
            record.decisions.contains(where: {
                $0.assetID == adjustment.assetID
                    && $0.snapshot.asOf == adjustment.asOf
            }),
            ledgerInstant(
                adjustment.createdAt,
                isNotAfter: historyTimestampCeiling
            ) else {
                throw LedgerSnapshotError
                    .invalidPositionReconciliationAdjustment(
                        adjustment.id
                    )
            }
        }
        for plan in actionPlanHistory.plans {
            let sourceBelongsToSnapshot = plan.restoredAtLedgerRevision.map {
                $0 <= revision
            } ?? (plan.sourceLedgerRevision <= revision)
            guard sourceBelongsToSnapshot,
                  ledgerInstant(plan.createdAt, isNotAfter: canonicalMilliseconds),
                  plan.tasks.allSatisfy({
                      ledgerInstant($0.statusUpdatedAt, isNotAfter: canonicalMilliseconds)
                  }),
                  plan.reviews.allSatisfy({
                      (plan.restoredAtLedgerRevision != nil ||
                          $0.sourceLedgerRevision <= revision) &&
                          ledgerInstant($0.reviewedAt, isNotAfter: canonicalMilliseconds)
                  }),
                  plan.archivedAt.map({
                      ledgerInstant($0, isNotAfter: canonicalMilliseconds)
                  }) ?? true else {
                throw LedgerSnapshotError.invalidActionPlanHistory
            }
        }
        let completedReviewSessions =
            try financialReviewSessionHistory
                .sessions.map { session in
                    let valuationIDs = Set(
                        portfolio.valuations.map(\.id)
                    )
                    let liabilityObservationIDs =
                        Set(
                            liabilityBalanceHistory
                                .observations.map(\.id)
                        )
                    guard session
                            .sourceLedgerRevision
                            <= historyRevisionCeiling,
                          ledgerInstant(
                              session.startedAt,
                              isNotAfter:
                                historyTimestampCeiling
                          ),
                          ledgerInstant(
                              session.statusUpdatedAt,
                              isNotAfter:
                                historyTimestampCeiling
                          ),
                          session
                            .initialAccountIDs
                            .allSatisfy({
                                accountsByID[$0] != nil
                            }),
                          session.initialAssetIDs
                            .allSatisfy({
                                assetsByID[$0] != nil
                            }),
                          session
                            .initialLiabilityIDs
                            .allSatisfy({
                                liabilityIDs
                                    .contains($0)
                            }),
                          Set(
                              session
                                  .sourceValuationIDs
                          ).isSubset(
                              of: valuationIDs
                          ),
                          Set(
                              session
                                  .sourceLiabilityObservationIDs
                          ).isSubset(
                              of:
                                liabilityObservationIDs
                          ),
                          session.confirmations
                            .allSatisfy({
                                $0.evidenceLedgerRevision
                                    <= historyRevisionCeiling
                                    && ledgerInstant(
                                        $0.confirmedAt,
                                        isNotAfter:
                                            historyTimestampCeiling
                                    )
                            }) else {
                        throw LedgerSnapshotError
                            .invalidFinancialReviewSession(
                                session.id
                            )
                    }
                    guard session.status
                            != .completed else {
                        // Completion is immutable evidence
                        // bound to its ledger revision. A
                        // later undo/correction makes it
                        // stale; it must not make the new
                        // ledger undecodable or block a
                        // replacement review.
                        return session
                    }
                    let progress =
                        FinancialReviewEvidenceResolver
                            .progress(
                                for: session,
                                portfolio:
                                    portfolio,
                                accounts: accounts,
                                reconciliationHistory:
                                    reconciliationHistory,
                                securitiesReconciliationHistory:
                                    securitiesReconciliationHistory,
                                liabilityBalanceHistory:
                                    completeLiabilityBalanceHistory,
                                reconciliationWorkflowHistory:
                                    reconciliationWorkflowHistory,
                                reviewCadenceHistory:
                                    reviewCadenceHistory,
                                exchangeRateBook:
                                    exchangeRateBook,
                                reportingCurrency:
                                    reportingCurrency
                            )
                    return try session
                        .completingIfNeeded(
                            progress: progress,
                            completionLedgerRevision:
                                revision,
                            at: canonicalUpdatedAt
                        )
                }
        let completeFinancialReviewHistory =
            try FinancialReviewSessionHistory(
                sessions:
                    completedReviewSessions
            )
        self.portfolio = portfolio
        self.exchangeRateBook = exchangeRateBook
        self.reportingCurrency = reportingCurrency
        self.analysisInputState = analysisInputState
        self.importHistory = importHistory
        self.reportHistory = reportHistory
        self.actionPlanHistory = actionPlanHistory
        self.reconciliationHistory = reconciliationHistory
        self.reconciliationMappingTemplateHistory =
            reconciliationMappingTemplateHistory
        self.liabilityBalanceHistory = completeLiabilityBalanceHistory
        self.securitiesReconciliationHistory =
            securitiesReconciliationHistory
        self.reviewCadenceHistory = reviewCadenceHistory
        self.positionReconciliationAdjustmentHistory =
            positionReconciliationAdjustmentHistory
        self.reconciliationWorkflowHistory =
            reconciliationWorkflowHistory
        self.monthEndBaselineHistory =
            monthEndBaselineHistory
        self.expectedCashEventHistory =
            expectedCashEventHistory
        self.expectedCashOccurrenceHistory =
            expectedCashOccurrenceHistory
        self.cashSafetyForecastHistory =
            cashSafetyForecastHistory
        self.longTermWealthHistory =
            longTermWealthHistory
        self.financialReviewSessionHistory =
            completeFinancialReviewHistory
        self.onboardingProgress =
            onboardingProgress
        self.institutions = institutions
        self.accounts = accounts
        self.transfers = transfers
        self.referencedInstitutionIDs = referencedInstitutions.sorted {
            $0.uuidString < $1.uuidString
        }
        self.referencedAccountIDs = referencedAccounts.sorted {
            $0.uuidString < $1.uuidString
        }
        self.revision = revision
        self.updatedAt = canonicalUpdatedAt
        updatedAtMillisecondsSince1970 = canonicalMilliseconds
        self.restoredHistorySourceRevisionCeiling =
            restoredHistorySourceRevisionCeiling
        self.restoredHistorySourceUpdatedAt =
            restoredHistoryTimestampMilliseconds.map {
                Date(timeIntervalSince1970: Double($0) / 1_000)
            }
    }

    private enum CodingKeys: String, CodingKey {
        case portfolio
        case exchangeRateBook
        case reportingCurrency
        case analysisInputState
        case importHistory
        case reportHistory
        case actionPlanHistory
        case reconciliationHistory
        case reconciliationMappingTemplateHistory
        case liabilityBalanceHistory
        case securitiesReconciliationHistory
        case reviewCadenceHistory
        case positionReconciliationAdjustmentHistory
        case reconciliationWorkflowHistory
        case monthEndBaselineHistory
        case expectedCashEventHistory
        case expectedCashOccurrenceHistory
        case cashSafetyForecastHistory
        case longTermWealthHistory
        case financialReviewSessionHistory
        case onboardingProgress
        case institutions
        case accounts
        case transfers
        case referencedInstitutionIDs
        case referencedAccountIDs
        case revision
        case updatedAt
        case restoredHistorySourceRevisionCeiling
        case restoredHistorySourceUpdatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let analysisInputState: AnalysisInputState
        if container.contains(.analysisInputState) {
            analysisInputState = try container.decode(
                AnalysisInputState.self,
                forKey: .analysisInputState
            )
        } else {
            analysisInputState = .empty
        }
        let importHistory: ImportHistory
        if container.contains(.importHistory) {
            importHistory = try container.decode(ImportHistory.self, forKey: .importHistory)
        } else {
            importHistory = .empty
        }
        let reportHistory: PeriodicReportHistory
        if container.contains(.reportHistory) {
            reportHistory = try container.decode(
                PeriodicReportHistory.self,
                forKey: .reportHistory
            )
        } else {
            reportHistory = .empty
        }
        let actionPlanHistory: ActionPlanHistory
        if container.contains(.actionPlanHistory) {
            actionPlanHistory = try container.decode(
                ActionPlanHistory.self,
                forKey: .actionPlanHistory
            )
        } else {
            actionPlanHistory = .empty
        }
        let reconciliationHistory: ReconciliationHistory
        if container.contains(.reconciliationHistory) {
            reconciliationHistory = try container.decode(
                ReconciliationHistory.self,
                forKey: .reconciliationHistory
            )
        } else {
            reconciliationHistory = .empty
        }
        let reconciliationMappingTemplateHistory: ReconciliationMappingTemplateHistory
        if container.contains(.reconciliationMappingTemplateHistory) {
            reconciliationMappingTemplateHistory = try container.decode(
                ReconciliationMappingTemplateHistory.self,
                forKey: .reconciliationMappingTemplateHistory
            )
        } else {
            reconciliationMappingTemplateHistory = .empty
        }
        let liabilityBalanceHistory: LiabilityBalanceHistory
        if container.contains(.liabilityBalanceHistory) {
            liabilityBalanceHistory = try container.decode(
                LiabilityBalanceHistory.self,
                forKey: .liabilityBalanceHistory
            )
        } else {
            liabilityBalanceHistory = .empty
        }
        let securitiesReconciliationHistory:
            SecuritiesReconciliationHistory
        if container.contains(.securitiesReconciliationHistory) {
            securitiesReconciliationHistory = try container.decode(
                SecuritiesReconciliationHistory.self,
                forKey: .securitiesReconciliationHistory
            )
        } else {
            securitiesReconciliationHistory = .empty
        }
        let reviewCadenceHistory: ReviewCadenceHistory
        if container.contains(.reviewCadenceHistory) {
            reviewCadenceHistory = try container.decode(
                ReviewCadenceHistory.self,
                forKey: .reviewCadenceHistory
            )
        } else {
            reviewCadenceHistory = .empty
        }
        let positionReconciliationAdjustmentHistory:
            PositionReconciliationAdjustmentHistory
        if container.contains(
            .positionReconciliationAdjustmentHistory
        ) {
            positionReconciliationAdjustmentHistory =
                try container.decode(
                    PositionReconciliationAdjustmentHistory.self,
                    forKey:
                        .positionReconciliationAdjustmentHistory
                )
        } else {
            positionReconciliationAdjustmentHistory = .empty
        }
        let reconciliationWorkflowHistory:
            ReconciliationWorkflowHistory
        if container.contains(.reconciliationWorkflowHistory) {
            reconciliationWorkflowHistory = try container.decode(
                ReconciliationWorkflowHistory.self,
                forKey: .reconciliationWorkflowHistory
            )
        } else {
            reconciliationWorkflowHistory = .empty
        }
        let monthEndBaselineHistory:
            MonthEndBaselineHistory
        if container.contains(.monthEndBaselineHistory) {
            monthEndBaselineHistory = try container.decode(
                MonthEndBaselineHistory.self,
                forKey: .monthEndBaselineHistory
            )
        } else {
            monthEndBaselineHistory = .empty
        }
        let expectedCashEventHistory:
            ExpectedCashEventHistory
        if container.contains(.expectedCashEventHistory) {
            expectedCashEventHistory = try container.decode(
                ExpectedCashEventHistory.self,
                forKey: .expectedCashEventHistory
            )
        } else {
            expectedCashEventHistory = .empty
        }
        let expectedCashOccurrenceHistory:
            ExpectedCashOccurrenceHistory
        if container.contains(
            .expectedCashOccurrenceHistory
        ) {
            expectedCashOccurrenceHistory =
                try container.decode(
                    ExpectedCashOccurrenceHistory.self,
                    forKey:
                        .expectedCashOccurrenceHistory
                )
        } else {
            expectedCashOccurrenceHistory = .empty
        }
        let cashSafetyForecastHistory:
            CashSafetyForecastHistory
        if container.contains(.cashSafetyForecastHistory) {
            cashSafetyForecastHistory = try container.decode(
                CashSafetyForecastHistory.self,
                forKey: .cashSafetyForecastHistory
            )
        } else {
            cashSafetyForecastHistory = .empty
        }
        let longTermWealthHistory:
            LongTermWealthHistory
        if container.contains(.longTermWealthHistory) {
            longTermWealthHistory = try container.decode(
                LongTermWealthHistory.self,
                forKey: .longTermWealthHistory
            )
        } else {
            longTermWealthHistory = .empty
        }
        let financialReviewSessionHistory:
            FinancialReviewSessionHistory
        if container.contains(
            .financialReviewSessionHistory
        ) {
            financialReviewSessionHistory =
                try container.decode(
                    FinancialReviewSessionHistory
                        .self,
                    forKey:
                        .financialReviewSessionHistory
                )
        } else {
            financialReviewSessionHistory =
                .empty
        }
        let onboardingProgress =
            try container.decodeIfPresent(
                OnboardingProgress.self,
                forKey: .onboardingProgress
            )
        let institutions = try container.contains(.institutions)
            ? prismDecodeBoundedArray(
                Institution.self,
                from: container,
                forKey: .institutions,
                maximumCount: Self.maximumInstitutionCount,
                description: "Institution collection exceeds its limit."
            )
            : []
        let accounts = try container.contains(.accounts)
            ? prismDecodeBoundedArray(
                Account.self,
                from: container,
                forKey: .accounts,
                maximumCount: Self.maximumAccountCount,
                description: "Account collection exceeds its limit."
            )
            : []
        let transfers = try container.contains(.transfers)
            ? prismDecodeBoundedArray(
                Transfer.self,
                from: container,
                forKey: .transfers,
                maximumCount: Self.maximumTransferCount,
                description: "Transfer collection exceeds its limit."
            )
            : []
        let referencedInstitutionIDs = try container.contains(.referencedInstitutionIDs)
            ? prismDecodeBoundedArray(
                UUID.self,
                from: container,
                forKey: .referencedInstitutionIDs,
                maximumCount: Self.maximumInstitutionCount,
                description: "Institution reference history exceeds its limit."
            )
            : []
        let referencedAccountIDs = try container.contains(.referencedAccountIDs)
            ? prismDecodeBoundedArray(
                UUID.self,
                from: container,
                forKey: .referencedAccountIDs,
                maximumCount: Self.maximumAccountCount,
                description: "Account reference history exceeds its limit."
            )
            : []
        try self.init(
            portfolio: container.decode(Portfolio.self, forKey: .portfolio),
            exchangeRateBook: container.decode(ExchangeRateBook.self, forKey: .exchangeRateBook),
            reportingCurrency: container.decode(Currency.self, forKey: .reportingCurrency),
            analysisInputState: analysisInputState,
            importHistory: importHistory,
            reportHistory: reportHistory,
            actionPlanHistory: actionPlanHistory,
            reconciliationHistory: reconciliationHistory,
            reconciliationMappingTemplateHistory:
                reconciliationMappingTemplateHistory,
            liabilityBalanceHistory: liabilityBalanceHistory,
            securitiesReconciliationHistory:
                securitiesReconciliationHistory,
            reviewCadenceHistory: reviewCadenceHistory,
            positionReconciliationAdjustmentHistory:
                positionReconciliationAdjustmentHistory,
            reconciliationWorkflowHistory:
                reconciliationWorkflowHistory,
            monthEndBaselineHistory:
                monthEndBaselineHistory,
            expectedCashEventHistory:
                expectedCashEventHistory,
            expectedCashOccurrenceHistory:
                expectedCashOccurrenceHistory,
            cashSafetyForecastHistory:
                cashSafetyForecastHistory,
            longTermWealthHistory:
                longTermWealthHistory,
            financialReviewSessionHistory:
                financialReviewSessionHistory,
            onboardingProgress:
                onboardingProgress,
            institutions: institutions,
            accounts: accounts,
            transfers: transfers,
            referencedInstitutionIDs: referencedInstitutionIDs,
            referencedAccountIDs: referencedAccountIDs,
            revision: container.decode(Int.self, forKey: .revision),
            updatedAt: container.decode(Date.self, forKey: .updatedAt),
            restoredHistorySourceRevisionCeiling: container.decodeIfPresent(
                Int.self,
                forKey: .restoredHistorySourceRevisionCeiling
            ),
            restoredHistorySourceUpdatedAt: container.decodeIfPresent(
                Date.self,
                forKey: .restoredHistorySourceUpdatedAt
            )
        )
    }

}

private func ledgerInstant(_ date: Date, isNotAfter limit: Int64) -> Bool {
    let milliseconds = (date.timeIntervalSince1970 * 1_000).rounded(.towardZero)
    guard milliseconds.isFinite,
          let value = Int64(exactly: milliseconds) else { return false }
    return value <= limit
}

public enum LedgerRepositoryError: Error, Equatable, Sendable {
    case loadFailed
    case saveFailed
    case staleRevision(current: Int, attempted: Int)
    case invalidRevisionTransition(expected: Int, proposed: Int)
}

public protocol LedgerRepository: Sendable {
    func load() async throws -> LedgerSnapshot
    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws
    func close() async
}

public extension LedgerRepository {
    func close() async {}
}

public protocol AppClock: Sendable {
    func now() -> Date
}

public struct SystemAppClock: AppClock {
    public init() {}

    public func now() -> Date { Date() }
}
