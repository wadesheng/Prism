import Foundation

public struct MonthEndBaselineBuilder: Sendable {
    public init() {}

    public func build(
        ledger: LedgerSnapshot,
        cutoff: FinancialDate,
        reportingCurrency: Currency,
        createdAt: Date,
        correcting original:
            MonthEndFinancialBaseline? = nil
    ) throws -> MonthEndFinancialBaseline {
        let exclusive = try cutoffExclusive(cutoff)
        guard createdAt >= exclusive,
              createdAt >= ledger.updatedAt else {
            throw MonthEndBaselineError.invalidCreatedAt
        }
        if let original {
            guard original.cutoff == cutoff,
                  original.reportingCurrency
                    == reportingCurrency else {
                throw MonthEndBaselineError
                    .invalidCorrection(original.id)
            }
        }
        let rates = latestRates(
            ledger.exchangeRateBook.rates.filter {
                $0.asOf < exclusive
            }
        )
        let rateBook = try ExchangeRateBook(
            rates: rates,
            snapshotDate:
                exclusive.addingTimeInterval(-0.001)
        )
        let accountsByID = Dictionary(
            uniqueKeysWithValues:
                ledger.accounts.map { ($0.id, $0) }
        )
        let institutionsByID = Dictionary(
            uniqueKeysWithValues:
                ledger.institutions.map { ($0.id, $0) }
        )
        var assetFacts: [MonthEndAssetFact] = []
        var convertedAssetValue = Money.zero(
            currency: reportingCurrency
        )
        var convertedLiabilityValue = Money.zero(
            currency: reportingCurrency
        )
        var unconvertedValues: [Money] = []
        for asset in ledger.portfolio.activeAssets {
            let valuation = ledger.portfolio.valuations
                .filter {
                    $0.assetID == asset.id
                        && $0.asOf < exclusive
                }
                .max(by: { $0.asOf < $1.asOf })
            let evidenceDate = valuation.flatMap {
                financialDate($0.asOf)
            }
            let cadence: ReviewCadence
            let ownership: MonthEndAccountOwnership
            if let accountID = asset.accountID,
               let account = accountsByID[accountID] {
                cadence = ledger.reviewCadence(for: account)
                let institution = account.institutionID.flatMap {
                    institutionsByID[$0]
                }
                ownership = MonthEndAccountOwnership(
                    accountID: account.id,
                    accountName: account.name,
                    institutionID: institution?.id,
                    institutionName: institution?.name
                )
            } else {
                cadence = ledger.reviewCadence(for: asset)
                ownership = MonthEndAccountOwnership(
                    accountID: nil,
                    accountName: nil,
                    institutionID: nil,
                    institutionName: nil
                )
            }
            let reconciliationStatus =
                assetReconciliationStatus(
                    assetID: asset.id,
                    accountID: asset.accountID,
                    ledger: ledger,
                    cutoff: cutoff,
                    exclusive: exclusive
                )
            let status = objectStatus(
                evidenceDate: evidenceDate,
                cadence: cadence,
                reconciliationStatus:
                    reconciliationStatus,
                cutoff: cutoff
            )
            let converted = valuation.flatMap {
                try? rateBook.convert(
                    $0.value,
                    to: reportingCurrency
                )
            }
            if let converted {
                convertedAssetValue = try
                    convertedAssetValue.adding(converted)
            } else if let value = valuation?.value {
                unconvertedValues.append(value)
            }
            assetFacts.append(MonthEndAssetFact(
                asset: asset,
                ownership: ownership,
                valuation: valuation,
                evidenceDate: evidenceDate,
                reviewCadence: cadence,
                status: status,
                convertedValue: converted
            ))
        }

        var liabilityFacts: [MonthEndLiabilityFact] = []
        for liability in
            ledger.portfolio.activeLiabilities {
            let observation = effectiveObservation(
                liabilityID: liability.id,
                ledger: ledger,
                exclusive: exclusive
            )
            let evidenceDate = observation?.asOf
            let cadence = ledger.reviewCadence(
                for: liability
            )
            let reconciliationStatus =
                liabilityReconciliationStatus(
                    liabilityID: liability.id,
                    ledger: ledger,
                    cutoff: cutoff,
                    exclusive: exclusive
                )
            let status = objectStatus(
                evidenceDate: evidenceDate,
                cadence: cadence,
                reconciliationStatus:
                    reconciliationStatus,
                cutoff: cutoff
            )
            let converted = observation.flatMap {
                try? rateBook.convert(
                    $0.balance,
                    to: reportingCurrency
                )
            }
            if let converted {
                convertedLiabilityValue = try
                    convertedLiabilityValue.adding(converted)
            } else if let value = observation?.balance {
                unconvertedValues.append(value)
            }
            let frozenLiability: Liability
            if let observation {
                frozenLiability = try Liability(
                    id: liability.id,
                    name: liability.name,
                    kind: liability.kind,
                    balance: observation.balance,
                    annualInterestRate:
                        liability.annualInterestRate,
                    monthlyPayment:
                        liability.monthlyPayment,
                    dueDate: liability.dueDate,
                    isArchived: liability.isArchived
                )
            } else {
                frozenLiability = liability
            }
            liabilityFacts.append(MonthEndLiabilityFact(
                liability: frozenLiability,
                observation: observation,
                evidenceDate: evidenceDate,
                reviewCadence: cadence,
                status: status,
                convertedValue: converted
            ))
        }
        assetFacts.sort {
            $0.id.uuidString < $1.id.uuidString
        }
        liabilityFacts.sort {
            $0.id.uuidString < $1.id.uuidString
        }
        let coverage = try MonthEndCoverage(
            objectCount:
                assetFacts.count + liabilityFacts.count,
            convertedObjectCount:
                assetFacts.count {
                    $0.convertedValue != nil
                } + liabilityFacts.count {
                    $0.convertedValue != nil
                },
            convertedAssetValue: convertedAssetValue,
            convertedLiabilityValue:
                convertedLiabilityValue,
            unconvertedValues: unconvertedValues
        )
        return try MonthEndFinancialBaseline(
            cutoff: cutoff,
            reportingCurrency: reportingCurrency,
            sourceLedgerRevision: ledger.revision,
            version: (original?.version ?? 0) + 1,
            createdAt: createdAt,
            correctsBaselineID: original?.id,
            assets: assetFacts,
            liabilities: liabilityFacts,
            exchangeRates: selectedRates(
                for: Set(
                    assetFacts.compactMap {
                        $0.valuation?.value.currency
                    } + liabilityFacts.compactMap {
                        $0.observation?.balance.currency
                    }
                ),
                reportingCurrency: reportingCurrency,
                book: rateBook
            ),
            coverage: coverage
        )
    }

    private func assetReconciliationStatus(
        assetID: UUID,
        accountID: UUID?,
        ledger: LedgerSnapshot,
        cutoff: FinancialDate,
        exclusive: Date
    ) -> ReconciliationStatus? {
        let cash = ledger.reconciliationHistory.records
            .filter {
                $0.confirmedChange.asset.id == assetID
                    && $0.createdAt < exclusive
                    && sameMonth(
                        $0.snapshot.asOf,
                        cutoff
                    )
            }.max(by: { $0.createdAt < $1.createdAt })
        let securities = ledger
            .securitiesReconciliationHistory.records
            .filter {
                $0.accountID == accountID
                    && $0.createdAt < exclusive
                    && $0.decisions.contains {
                        $0.assetID == assetID
                            && sameMonth(
                                $0.snapshot.asOf,
                                cutoff
                            )
                    }
            }.max(by: { $0.createdAt < $1.createdAt })
        let recordID: UUID?
        let fallback: ReconciliationStatus?
        if let cash,
           securities.map({
               cash.createdAt >= $0.createdAt
           }) ?? true {
            recordID = cash.id
            fallback = cash.status
        } else {
            recordID = securities?.id
            fallback = securities?.status
        }
        guard let recordID else { return nil }
        return workflowStatus(
            recordID: recordID,
            fallback: fallback,
            ledger: ledger,
            exclusive: exclusive
        )
    }

    private func liabilityReconciliationStatus(
        liabilityID: UUID,
        ledger: LedgerSnapshot,
        cutoff: FinancialDate,
        exclusive: Date
    ) -> ReconciliationStatus? {
        let candidates = ledger.liabilityBalanceHistory
            .reconciliationRecords.filter({
                $0.liabilityID == liabilityID
                    && $0.createdAt < exclusive
            }).filter { record in
                ledger.liabilityBalanceHistory.observations
                    .first {
                        $0.id == record.observationID
                    }.map {
                        sameMonth($0.asOf, cutoff)
                    } ?? false
            }
        guard let record = candidates.max(by: {
            $0.createdAt < $1.createdAt
        }) else {
            return nil
        }
        return workflowStatus(
            recordID: record.id,
            fallback: .reconciled,
            ledger: ledger,
            exclusive: exclusive
        )
    }

    private func workflowStatus(
        recordID: UUID,
        fallback: ReconciliationStatus?,
        ledger: LedgerSnapshot,
        exclusive: Date
    ) -> ReconciliationStatus? {
        ledger.reconciliationWorkflowHistory.events
            .filter {
                $0.recordID == recordID
                    && $0.occurredAt < exclusive
            }.max(by: { $0.sequence < $1.sequence })?
            .status ?? fallback
    }

    private func effectiveObservation(
        liabilityID: UUID,
        ledger: LedgerSnapshot,
        exclusive: Date
    ) -> LiabilityBalanceObservation? {
        let inactive = Set(
            ledger.liabilityBalanceHistory
                .reconciliationRecords.compactMap {
                    record -> UUID? in
                    let status = workflowStatus(
                        recordID: record.id,
                        fallback: .reconciled,
                        ledger: ledger,
                        exclusive: exclusive
                    )
                    return status == .undone
                        || status == .superseded
                        ? record.observationID
                        : nil
                }
        )
        return ledger.liabilityBalanceHistory.observations
            .filter {
                $0.liabilityID == liabilityID
                    && $0.createdAt < exclusive
                    && $0.asOf.utcStartDate < exclusive
                    && !inactive.contains($0.id)
            }.max(by: liabilityObservationPrecedes)
    }

    private func objectStatus(
        evidenceDate: FinancialDate?,
        cadence: ReviewCadence,
        reconciliationStatus: ReconciliationStatus?,
        cutoff: FinancialDate
    ) -> MonthEndObjectStatus {
        if reconciliationStatus == .partial {
            return .partial
        }
        if reconciliationStatus == .reconciled {
            return .reconciled
        }
        guard let evidenceDate else { return .missing }
        if cadence == .onDemand { return .notDue }
        guard let due = addingCadence(
            cadence,
            to: evidenceDate
        ) else {
            return .overdue
        }
        if monthEndDateKey(due)
            >= monthEndDateKey(cutoff) {
            return .notDue
        }
        let monthStart = try? FinancialDate(
            year: cutoff.year,
            month: cutoff.month,
            day: 1
        )
        if let monthStart,
           monthEndDateKey(due)
            >= monthEndDateKey(monthStart) {
            return .due
        }
        return .overdue
    }

    private func addingCadence(
        _ cadence: ReviewCadence,
        to date: FinancialDate
    ) -> FinancialDate? {
        let months: Int
        switch cadence {
        case .monthly: months = 1
        case .quarterly: months = 3
        case .annual: months = 12
        case .onDemand: return nil
        }
        let calendar =
            BusinessDateValidator.utcGregorianCalendar()
        guard let instant = calendar.date(
            from: DateComponents(
                year: date.year,
                month: date.month,
                day: date.day
            )
        ),
        let result = calendar.date(
            byAdding: .month,
            value: months,
            to: instant
        ),
        let components =
            BusinessDateValidator.supportedComponents(
                for: result,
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

    private func latestRates(
        _ rates: [ExchangeRate]
    ) -> [ExchangeRate] {
        Dictionary(
            grouping: rates,
            by: {
                "\($0.base.rawValue)|\($0.quote.rawValue)"
            }
        ).compactMap {
            $0.value.max(by: { $0.asOf < $1.asOf })
        }.sorted {
            if $0.base != $1.base {
                return $0.base.rawValue < $1.base.rawValue
            }
            return $0.quote.rawValue < $1.quote.rawValue
        }
    }

    private func selectedRates(
        for currencies: Set<Currency>,
        reportingCurrency: Currency,
        book: ExchangeRateBook
    ) -> [ExchangeRate] {
        var selected: Set<ExchangeRate> = []
        for currency in currencies
        where currency != reportingCurrency {
            if let selection = try? book.rateSelection(
                from: currency,
                to: reportingCurrency
            ) {
                switch selection {
                case .identity:
                    break
                case .direct(let rate),
                     .inverse(let rate):
                    selected.insert(rate)
                }
            }
        }
        return selected.sorted {
            if $0.base != $1.base {
                return $0.base.rawValue < $1.base.rawValue
            }
            return $0.quote.rawValue < $1.quote.rawValue
        }
    }

    private func cutoffExclusive(
        _ cutoff: FinancialDate
    ) throws -> Date {
        let calendar =
            BusinessDateValidator.utcGregorianCalendar()
        guard let instant = calendar.date(
            from: DateComponents(
                year: cutoff.year,
                month: cutoff.month,
                day: cutoff.day
            )
        ),
        let next = calendar.date(
            byAdding: .day,
            value: 1,
            to: instant
        ),
        calendar.component(.month, from: instant)
            != calendar.component(.month, from: next) else {
            throw MonthEndBaselineError.invalidCutoff
        }
        return next
    }

    private func financialDate(
        _ instant: Date
    ) -> FinancialDate? {
        let calendar =
            BusinessDateValidator.utcGregorianCalendar()
        guard let components =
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

    private func sameMonth(
        _ lhs: FinancialDate,
        _ rhs: FinancialDate
    ) -> Bool {
        lhs.year == rhs.year && lhs.month == rhs.month
    }
}

private func monthEndDateKey(
    _ date: FinancialDate
) -> Int {
    date.year * 10_000 + date.month * 100 + date.day
}
