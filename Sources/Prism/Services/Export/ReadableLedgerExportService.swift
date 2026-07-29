import Foundation

enum ReadableLedgerExportError: Error, Equatable, Sendable {
    case unsupportedFormat(String)
    case unsupportedVersion(Int)
    case invalidExportDate
    case invalidUTF8
    case exportTooLarge(maximumBytes: Int)
}

struct ReadableLedgerExportEnvelope: Codable, Equatable, Sendable {
    static let formatIdentifier = "Prism Readable Ledger Export"
    static let currentVersion = 2

    let format: String
    let formatVersion: Int
    let exportedAt: Date
    let snapshot: LedgerSnapshot
    let advisorReportHistory: AdvisorReportHistoryExportEnvelope

    init(
        snapshot: LedgerSnapshot,
        advisorReportHistory: [AdvisorReportHistoryRecord],
        exportedAt: Date
    ) throws {
        self.format = Self.formatIdentifier
        self.formatVersion = Self.currentVersion
        self.exportedAt = try Self.canonicalDate(exportedAt)
        self.snapshot = snapshot
        self.advisorReportHistory = try AdvisorReportHistoryExportEnvelope(
            records: advisorReportHistory,
            exportedAt: exportedAt
        )
    }

    private enum CodingKeys: String, CodingKey {
        case format, formatVersion, exportedAt, snapshot, advisorReportHistory
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let format = try container.decode(String.self, forKey: .format)
        guard format == Self.formatIdentifier else {
            throw ReadableLedgerExportError.unsupportedFormat(format)
        }
        let version = try container.decode(Int.self, forKey: .formatVersion)
        guard version == Self.currentVersion else {
            throw ReadableLedgerExportError.unsupportedVersion(version)
        }
        self.format = format
        self.formatVersion = version
        self.exportedAt = try Self.canonicalDate(
            container.decode(Date.self, forKey: .exportedAt)
        )
        self.snapshot = try container.decode(LedgerSnapshot.self, forKey: .snapshot)
        self.advisorReportHistory = try container.decode(
            AdvisorReportHistoryExportEnvelope.self,
            forKey: .advisorReportHistory
        )
        guard advisorReportHistory.exportedAt == exportedAt else {
            throw ReadableLedgerExportError.invalidExportDate
        }
    }

    private static func canonicalDate(_ date: Date) throws -> Date {
        let milliseconds = (date.timeIntervalSince1970 * 1_000).rounded(.towardZero)
        guard milliseconds.isFinite,
              let value = Int64(exactly: milliseconds) else {
            throw ReadableLedgerExportError.invalidExportDate
        }
        return Date(timeIntervalSince1970: Double(value) / 1_000)
    }
}

struct ReadableLedgerExportService: Sendable {
    static let csvHeaders = [
        "recordType", "id", "parentId", "name", "subtype", "market",
        "currency", "amount", "quantity", "costBasis", "asOf", "source",
        "method", "liquidity", "annualInterestRate", "monthlyPayment",
        "dueDate", "isArchived", "institutionId", "accountId", "purpose",
        "accessibility", "targetCashCeiling", "sourceAccountId",
        "destinationAccountId", "sentCurrency", "sentAmount", "receivedCurrency",
        "receivedAmount", "isVoided", "fileFingerprint", "snapshotFingerprint",
        "mappingTemplateVersionId", "templateId", "templateVersion",
        "assetId", "liabilityId", "previousObservationId", "sourceRevision",
        "resultRevision", "targetKind", "targetId",
        "correctsRecordId", "replacementRecordId", "detailsJSON"
    ]

    func json(
        snapshot: LedgerSnapshot,
        advisorReportHistory: [AdvisorReportHistoryRecord],
        exportedAt: Date
    ) throws -> Data {
        let encoder = Self.jsonEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(
            ReadableLedgerExportEnvelope(
                snapshot: snapshot,
                advisorReportHistory: advisorReportHistory,
                exportedAt: exportedAt
            )
        )
        guard data.count <= AdvisorReportExportService.maximumHistoryBytes else {
            throw ReadableLedgerExportError.exportTooLarge(
                maximumBytes: AdvisorReportExportService.maximumHistoryBytes
            )
        }
        return data
    }

    func decodeJSON(_ data: Data) throws -> ReadableLedgerExportEnvelope {
        try Self.jsonDecoder().decode(ReadableLedgerExportEnvelope.self, from: data)
    }

    func decodeSnapshotJSON(_ data: Data) throws -> LedgerSnapshot {
        try Self.jsonDecoder().decode(LedgerSnapshot.self, from: data)
    }

    func csv(snapshot: LedgerSnapshot) throws -> Data {
        var rows = [Self.csvHeaders]
        for institution in snapshot.institutions.sorted(by: Self.sortByID) {
            rows.append(Self.row([
                "recordType": "institution",
                "id": institution.id.uuidString,
                "name": institution.name,
                "isArchived": String(institution.isArchived),
            ]))
        }
        for account in snapshot.accounts.sorted(by: Self.sortByID) {
            rows.append(Self.row([
                "recordType": "account",
                "id": account.id.uuidString,
                "name": account.name,
                "subtype": account.type.rawValue,
                "currency": account.baseCurrency.rawValue,
                "isArchived": String(account.isArchived),
                "institutionId": account.institutionID?.uuidString ?? "",
                "purpose": account.purpose.rawValue,
                "accessibility": account.accessibility.rawValue,
                "targetCashCeiling": account.targetCashCeiling.map(Self.money) ?? "",
            ]))
        }
        for asset in snapshot.portfolio.assets.sorted(by: Self.sortByID) {
            rows.append(Self.row([
                "recordType": "asset",
                "id": asset.id.uuidString,
                "name": asset.name,
                "subtype": asset.category.rawValue,
                "market": asset.market.rawValue,
                "currency": asset.currency.rawValue,
                "quantity": asset.quantity.map(Self.decimal) ?? "",
                "costBasis": asset.costBasis.map(Self.money) ?? "",
                "liquidity": asset.liquidity.rawValue,
                "isArchived": String(asset.isArchived),
                "accountId": asset.accountID?.uuidString ?? "",
            ]))
        }
        for valuation in snapshot.portfolio.valuations.sorted(by: Self.sortValuations) {
            rows.append(Self.row([
                "recordType": "valuation",
                "id": valuation.id.uuidString,
                "parentId": valuation.assetID.uuidString,
                "currency": valuation.value.currency.rawValue,
                "amount": Self.money(valuation.value),
                "asOf": Self.timestamp(valuation.asOf),
                "source": valuation.source,
                "method": valuation.method.rawValue,
            ]))
        }
        for liability in snapshot.portfolio.liabilities.sorted(by: Self.sortByID) {
            rows.append(Self.row([
                "recordType": "liability",
                "id": liability.id.uuidString,
                "name": liability.name,
                "subtype": liability.kind.rawValue,
                "currency": liability.balance.currency.rawValue,
                "amount": Self.money(liability.balance),
                "annualInterestRate": Self.decimal(liability.annualInterestRate),
                "monthlyPayment": liability.monthlyPayment.map(Self.money) ?? "",
                "dueDate": liability.dueDate.map(Self.timestamp) ?? "",
                "isArchived": String(liability.isArchived),
            ]))
        }
        for observation in snapshot.liabilityBalanceHistory.observations {
            rows.append(Self.row([
                "recordType": "liabilityBalanceObservation",
                "id": observation.id.uuidString,
                "parentId": observation.liabilityID.uuidString,
                "name": observation.sourceLabel ?? "",
                "currency": observation.balance.currency.rawValue,
                "amount": Self.money(observation.balance),
                "asOf": Self.financialDate(observation.asOf),
                "source": observation.sourceType.rawValue,
                "liabilityId": observation.liabilityID.uuidString,
            ]))
        }
        for record in snapshot.liabilityBalanceHistory.reconciliationRecords {
            let status = snapshot.reconciliationWorkflowHistory
                .status(for: record.id) ?? .reconciled
            rows.append(Self.row([
                "recordType": "liabilityReconciliation",
                "id": record.id.uuidString,
                "parentId": record.observationID.uuidString,
                "subtype": status.rawValue,
                "currency": record.balanceDifference.currency.rawValue,
                "amount": Self.money(record.balanceDifference),
                "method": "appendBalanceObservation",
                "liabilityId": record.liabilityID.uuidString,
                "previousObservationId":
                    record.previousObservationID?.uuidString ?? "",
                "sourceRevision": String(record.sourceLedgerRevision),
                "resultRevision": String(record.resultLedgerRevision),
            ]))
        }
        for transfer in snapshot.transfers.sorted(by: Self.sortByID) {
            rows.append(Self.row([
                "recordType": "transfer",
                "id": transfer.id.uuidString,
                "asOf": Self.financialDate(transfer.date),
                "sourceAccountId": transfer.sourceAccountID.uuidString,
                "destinationAccountId": transfer.destinationAccountID.uuidString,
                "sentCurrency": transfer.sentAmount.currency.rawValue,
                "sentAmount": Self.money(transfer.sentAmount),
                "receivedCurrency": transfer.receivedAmount.currency.rawValue,
                "receivedAmount": Self.money(transfer.receivedAmount),
                "isVoided": String(transfer.isVoided),
            ]))
        }
        for record in snapshot.reconciliationHistory.records.sorted(by: Self.sortByID) {
            let status = snapshot.reconciliationWorkflowHistory
                .status(for: record.id) ?? record.status
            rows.append(Self.row([
                "recordType": "reconciliation",
                "id": record.id.uuidString,
                "parentId": record.confirmedChange.asset.id.uuidString,
                "subtype": status.rawValue,
                "currency": record.snapshot.balance.currency.rawValue,
                "amount": Self.money(record.snapshot.balance),
                "asOf": Self.financialDate(record.snapshot.asOf),
                "source": record.snapshot.sourceType.rawValue,
                "method": record.confirmedChange.createsAsset
                    ? "createCashAsset"
                    : "updateCashValuation",
                "accountId": record.accountID.uuidString,
                "name": record.importAudit?.sourceLabel ?? "",
                "market": record.importAudit?.sourceValue ?? "",
                "fileFingerprint": record.importAudit?.fileFingerprint ?? "",
                "snapshotFingerprint":
                    record.importAudit?.normalizedSnapshotFingerprint ?? "",
                "mappingTemplateVersionId":
                    record.importAudit?.mappingTemplateVersionID?.uuidString ?? "",
            ]))
        }
        for template in snapshot.reconciliationMappingTemplateHistory.versions {
            rows.append(Self.row([
                "recordType": "reconciliationMappingTemplate",
                "id": template.id.uuidString,
                "parentId": template.templateID.uuidString,
                "name": template.name,
                "subtype": template.dateFormat.rawValue,
                "source": template.sourceLabel ?? "",
                "method": template.numberFormat.rawValue,
                "asOf": Self.timestamp(template.createdAt),
                "templateId": template.templateID.uuidString,
                "templateVersion": String(template.version),
            ]))
        }
        for setting in snapshot.reviewCadenceHistory.settings {
            rows.append(Self.row([
                "recordType": "reviewCadence",
                "id": setting.id.uuidString,
                "parentId": setting.subjectID.uuidString,
                "subtype": setting.subjectKind.rawValue,
                "method": setting.cadence.rawValue,
                "asOf": Self.timestamp(setting.configuredAt),
                "templateVersion": String(setting.version),
            ]))
        }
        let detailsEncoder = Self.jsonEncoder()
        detailsEncoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        for record in snapshot.securitiesReconciliationHistory.records.sorted(
            by: Self.sortByID
        ) {
            let status = snapshot.reconciliationWorkflowHistory
                .status(for: record.id) ?? record.status
            let summary = [
                "invalidRowCount": record.invalidRowCount,
                "cashRowCount": record.cashRowCount,
                "unresolvedRowCount": record.unresolvedRowCount,
            ]
            let summaryData = try detailsEncoder.encode(summary)
            guard let summaryJSON = String(
                data: summaryData,
                encoding: .utf8
            ) else {
                throw ReadableLedgerExportError.invalidUTF8
            }
            rows.append(Self.row([
                "recordType": "securitiesReconciliation",
                "id": record.id.uuidString,
                "name": record.sourceLabel ?? "",
                "subtype": status.rawValue,
                "accountId": record.accountID.uuidString,
                "fileFingerprint": record.fileFingerprint,
                "sourceRevision": String(record.sourceLedgerRevision),
                "resultRevision": String(record.resultLedgerRevision),
                "asOf": Self.timestamp(record.createdAt),
                "detailsJSON": summaryJSON,
            ]))
            for decision in record.decisions.sorted(by: {
                $0.sourceRow < $1.sourceRow
            }) {
                let decisionData = try detailsEncoder.encode(decision)
                guard let decisionJSON = String(
                    data: decisionData,
                    encoding: .utf8
                ) else {
                    throw ReadableLedgerExportError.invalidUTF8
                }
                rows.append(Self.row([
                    "recordType": "securitiesPositionDecision",
                    "id": "\(record.id.uuidString):\(decision.sourceRow)",
                    "parentId": record.id.uuidString,
                    "name": decision.snapshot.name,
                    "subtype": decision.outcome.rawValue,
                    "market":
                        decision.snapshot.marketNamespace ?? "",
                    "currency": decision.snapshot.currency.rawValue,
                    "amount": Self.money(
                        decision.snapshot.currentValue
                    ),
                    "quantity": decision.snapshot.quantity.map(
                        Self.decimal
                    ) ?? "",
                    "costBasis": decision.snapshot.totalCost.map(
                        Self.money
                    ) ?? "",
                    "asOf": Self.financialDate(
                        decision.snapshot.asOf
                    ),
                    "source":
                        decision.snapshot.instrumentIdentifier?.canonical
                            ?? decision.snapshot.code
                            ?? "",
                    "method": decision.matchRule?.rawValue ?? "",
                    "accountId": record.accountID.uuidString,
                    "detailsJSON": decisionJSON,
                ]))
            }
        }
        for draft in snapshot.reconciliationWorkflowHistory.drafts {
            let details = try detailsEncoder.encode(
                draft.retainedFields
            )
            guard let detailsJSON = String(
                data: details,
                encoding: .utf8
            ) else {
                throw ReadableLedgerExportError.invalidUTF8
            }
            rows.append(Self.row([
                "recordType": "reconciliationDraft",
                "id": draft.id.uuidString,
                "subtype": ReconciliationStatus.draft.rawValue,
                "targetKind": draft.targetKind.rawValue,
                "targetId": draft.targetID.uuidString,
                "sourceRevision":
                    String(draft.sourceLedgerRevision),
                "asOf": Self.timestamp(draft.updatedAt),
                "detailsJSON": detailsJSON,
            ]))
        }
        for event in snapshot.reconciliationWorkflowHistory.events {
            let details = try detailsEncoder.encode(
                event.blockingScopes
            )
            guard let detailsJSON = String(
                data: details,
                encoding: .utf8
            ) else {
                throw ReadableLedgerExportError.invalidUTF8
            }
            rows.append(Self.row([
                "recordType": "reconciliationWorkflowEvent",
                "id": event.id.uuidString,
                "parentId": event.recordID.uuidString,
                "subtype": event.status.rawValue,
                "targetKind": event.targetKind.rawValue,
                "targetId": event.targetID.uuidString,
                "sourceRevision":
                    String(event.sourceLedgerRevision),
                "resultRevision":
                    String(event.resultLedgerRevision),
                "asOf": Self.timestamp(event.occurredAt),
                "correctsRecordId":
                    event.correctsRecordID?.uuidString ?? "",
                "replacementRecordId":
                    event.replacementRecordID?.uuidString ?? "",
                "detailsJSON": detailsJSON,
            ]))
        }
        for baseline in
            snapshot.monthEndBaselineHistory.baselines {
            rows.append(Self.row([
                "recordType": "monthEndBaseline",
                "id": baseline.id.uuidString,
                "parentId":
                    baseline.correctsBaselineID?
                        .uuidString ?? "",
                "subtype":
                    snapshot.monthEndBaselineHistory
                        .isSuperseded(baseline.id)
                        ? "superseded"
                        : baseline.status.rawValue,
                "currency":
                    baseline.reportingCurrency.rawValue,
                "amount":
                    Self.money(baseline.coverage.netWorth),
                "asOf":
                    Self.financialDate(baseline.cutoff),
                "method": baseline.formulaVersion,
                "sourceRevision":
                    String(baseline.sourceLedgerRevision),
                "templateVersion":
                    String(baseline.version),
                "quantity": Self.decimal(
                    baseline.coverage.coverageRatio
                ),
            ]))
            for fact in baseline.assets {
                rows.append(Self.row([
                    "recordType":
                        "monthEndBaselineAsset",
                    "id":
                        "\(baseline.id.uuidString):\(fact.id.uuidString)",
                    "parentId": baseline.id.uuidString,
                    "name": fact.asset.name,
                    "subtype": fact.status.rawValue,
                    "currency":
                        fact.valuation?.value.currency
                            .rawValue ?? "",
                    "amount": fact.valuation.map {
                        Self.money($0.value)
                    } ?? "",
                    "asOf": fact.evidenceDate.map(
                        Self.financialDate
                    ) ?? "",
                    "method":
                        fact.reviewCadence.rawValue,
                    "assetId": fact.id.uuidString,
                    "accountId":
                        fact.ownership.accountID?
                            .uuidString ?? "",
                    "institutionId":
                        fact.ownership.institutionID?
                            .uuidString ?? "",
                ]))
            }
            for fact in baseline.liabilities {
                rows.append(Self.row([
                    "recordType":
                        "monthEndBaselineLiability",
                    "id":
                        "\(baseline.id.uuidString):\(fact.id.uuidString)",
                    "parentId": baseline.id.uuidString,
                    "name": fact.liability.name,
                    "subtype": fact.status.rawValue,
                    "currency":
                        fact.observation?.balance.currency
                            .rawValue ?? "",
                    "amount": fact.observation.map {
                        Self.money($0.balance)
                    } ?? "",
                    "asOf": fact.evidenceDate.map(
                        Self.financialDate
                    ) ?? "",
                    "method":
                        fact.reviewCadence.rawValue,
                    "liabilityId":
                        fact.id.uuidString,
                ]))
            }
        }
        for report in snapshot.reportHistory.reports {
            let evidence =
                PeriodicReportEvidencePresentation(
                    report: report
                )
            let reportDetailsData =
                evidence.cashSafetyFact == nil
                    && evidence.longTermFact == nil
                    && evidence.cashSafetyNotice == nil
                    && evidence.longTermNotice == nil
                ? nil
                : try detailsEncoder.encode(
                    PeriodicReportReadableDetails(
                        cashSafety:
                            evidence.cashSafetyFact,
                        longTerm:
                            evidence.longTermFact,
                        cashSafetyNotice:
                            evidence.cashSafetyNotice,
                        longTermNotice:
                            evidence.longTermNotice
                    )
                )
            let reportDetailsJSON = try reportDetailsData.map {
                data in
                guard let value = String(
                    data: data,
                    encoding: .utf8
                ) else {
                    throw ReadableLedgerExportError
                        .invalidUTF8
                }
                return value
            } ?? ""
            rows.append(Self.row([
                "recordType": "periodicReport",
                "id": report.id,
                "parentId":
                    report.monthEndBaselineID?
                        .uuidString ?? "",
                "subtype": report.status.rawValue,
                "currency":
                    report.reportingCurrency.rawValue,
                "amount": report.snapshot.netWorth.map(
                    Self.money
                ) ?? "",
                "asOf":
                    Self.financialDate(report.period.end),
                "method": report.formulaVersion,
                "sourceRevision":
                    String(report.sourceLedgerRevision),
                "detailsJSON": reportDetailsJSON,
            ]))
        }
        for event in snapshot.expectedCashEventHistory.versions {
            let details = try detailsEncoder.encode(
                event
            )
            guard let detailsJSON = String(
                data: details,
                encoding: .utf8
            ) else {
                throw ReadableLedgerExportError.invalidUTF8
            }
            rows.append(Self.row([
                "recordType": "expectedCashEventVersion",
                "id": event.id.uuidString,
                "parentId": event.eventID.uuidString,
                "name": event.name,
                "subtype":
                    "\(event.direction.rawValue):\(event.necessity.rawValue)",
                "currency":
                    event.amount.minimum.currency.rawValue,
                "amount": Self.money(
                    event.amount.minimum
                ),
                "asOf":
                    Self.financialDate(
                        event.occurrenceDate
                    ),
                "templateVersion":
                    String(event.version),
                "accountId":
                    event.accountID?.uuidString ?? "",
                "detailsJSON": detailsJSON,
            ]))
        }
        for occurrence in snapshot
            .expectedCashOccurrenceHistory.occurrences {
            let status = snapshot
                .expectedCashOccurrenceHistory.status(
                    for: occurrence,
                    on: snapshot.updatedAtFinancialDate
                )
            rows.append(Self.row([
                "recordType": "expectedCashOccurrence",
                "id": occurrence.id.uuidString,
                "parentId":
                    occurrence.eventVersionID.uuidString,
                "subtype": status.rawValue,
                "asOf":
                    Self.financialDate(
                        occurrence.scheduledDate
                    ),
                "accountId":
                    occurrence.accountID?.uuidString ?? "",
                "replacementRecordId":
                    occurrence.reschedulesOccurrenceID?
                        .uuidString ?? "",
            ]))
        }
        for transition in snapshot
            .expectedCashOccurrenceHistory.transitions {
            rows.append(Self.row([
                "recordType":
                    "expectedCashOccurrenceTransition",
                "id": transition.id.uuidString,
                "parentId":
                    transition.occurrenceID.uuidString,
                "subtype": transition.status.rawValue,
                "asOf":
                    Self.timestamp(
                        transition.occurredAt
                    ),
                "replacementRecordId":
                    transition.replacementOccurrenceID?
                        .uuidString ?? "",
            ]))
        }
        for forecast in
            snapshot.cashSafetyForecastHistory.forecasts {
            let details = try detailsEncoder.encode(
                CashSafetyReadableDetails(
                    gaps: forecast.gaps,
                    occurrenceIDs:
                        forecast.occurrenceIDs,
                    unassignedOccurrenceCount:
                        forecast.unassignedOccurrenceCount,
                    unassignedNetLowerAmount:
                        forecast.unassignedNetLowerAmount,
                    unassignedNetUpperAmount:
                        forecast.unassignedNetUpperAmount
                )
            )
            guard let detailsJSON = String(
                data: details,
                encoding: .utf8
            ) else {
                throw ReadableLedgerExportError.invalidUTF8
            }
            rows.append(Self.row([
                "recordType": "cashSafetyForecast",
                "id": forecast.id.uuidString,
                "parentId":
                    forecast.baselineID?.uuidString ?? "",
                "subtype":
                    forecast.earliestShortfallDate == nil
                        ? "noShortfall"
                        : "shortfall",
                "currency":
                    forecast.reportingCurrency.rawValue,
                "amount": Self.money(
                    forecast.minimumLowerBalance
                ),
                "asOf":
                    Self.financialDate(
                        forecast.analysisDate
                    ),
                "method": forecast.formulaVersion,
                "sourceRevision":
                    String(forecast.sourceLedgerRevision),
                "detailsJSON": detailsJSON,
            ]))
            for point in forecast.points {
                rows.append(Self.row([
                    "recordType": "cashSafetyForecastPoint",
                    "id":
                        "\(forecast.id.uuidString):\(Self.financialDate(point.date))",
                    "parentId":
                        forecast.id.uuidString,
                    "currency":
                        forecast.reportingCurrency.rawValue,
                    "amount":
                        Self.money(point.lowerBalance),
                    "costBasis":
                        Self.money(point.upperBalance),
                    "asOf":
                        Self.financialDate(point.date),
                ]))
            }
            for account in forecast.accountForecasts {
                rows.append(Self.row([
                    "recordType":
                        "accountCashSafetyForecast",
                    "id":
                        "\(forecast.id.uuidString):\(account.accountID.uuidString)",
                    "parentId":
                        forecast.id.uuidString,
                    "subtype":
                        account.isComplete
                            ? "complete"
                            : "incomplete",
                    "currency":
                        forecast.reportingCurrency.rawValue,
                    "amount":
                        Self.money(
                            account.minimumLowerBalance
                        ),
                    "costBasis":
                        Self.money(
                            account.minimumUpperBalance
                        ),
                    "asOf":
                        Self.financialDate(
                            account.minimumBalanceDate
                        ),
                    "accountId":
                        account.accountID.uuidString,
                ]))
            }
        }
        for scenario in
            snapshot.longTermWealthHistory.scenarios {
            let details = try detailsEncoder.encode(
                scenario.assumptions
            )
            guard let detailsJSON = String(
                data: details,
                encoding: .utf8
            ) else {
                throw ReadableLedgerExportError.invalidUTF8
            }
            rows.append(Self.row([
                "recordType": "longTermScenario",
                "id": scenario.id.uuidString,
                "parentId":
                    scenario.parentVersionID?
                        .uuidString
                        ?? scenario.baselineID.uuidString,
                "name": scenario.name,
                "subtype":
                    snapshot.longTermWealthHistory
                        .archivedFamilyIDs.contains(
                            scenario.familyID
                        )
                        ? "\(scenario.kind.rawValue):archived"
                        : scenario.kind.rawValue,
                "currency":
                    scenario.reportingCurrency.rawValue,
                "asOf":
                    Self.timestamp(scenario.createdAt),
                "sourceRevision":
                    String(scenario.sourceLedgerRevision),
                "templateId":
                    scenario.familyID.uuidString,
                "templateVersion":
                    String(scenario.version),
                "detailsJSON": detailsJSON,
            ]))
        }
        for projection in
            snapshot.longTermWealthHistory.projections {
            let summary = try detailsEncoder.encode(
                LongTermProjectionReadableDetails(
                    baselineID: projection.baselineID,
                    baselineStatus:
                        projection.baselineStatus,
                    retirementNominalNetWorth:
                        projection
                            .retirementNominalNetWorth,
                    retirementRealNetWorth:
                        projection
                            .retirementRealNetWorth,
                    earliestShortfallYear:
                        projection.earliestShortfallYear,
                    endingRealNetWorth:
                        projection.endingRealNetWorth,
                    gaps: projection.gaps
                )
            )
            guard let detailsJSON = String(
                data: summary,
                encoding: .utf8
            ) else {
                throw ReadableLedgerExportError.invalidUTF8
            }
            rows.append(Self.row([
                "recordType": "longTermProjection",
                "id": projection.id.uuidString,
                "parentId":
                    projection.scenarioVersionID.uuidString,
                "subtype":
                    projection.earliestShortfallYear == nil
                        ? "covered"
                        : "shortfall",
                "currency": projection
                    .endingNominalNetWorth.currency.rawValue,
                "amount": Self.money(
                    projection.endingNominalNetWorth
                ),
                "asOf":
                    Self.timestamp(projection.generatedAt),
                "dueDate": Self.financialDate(
                    projection.baselineCutoff
                ),
                "method": projection.formulaVersion,
                "sourceRevision":
                    String(projection.sourceLedgerRevision),
                "detailsJSON": detailsJSON,
            ]))
            for point in projection.annual {
                let balances = try detailsEncoder.encode(
                    point.categoryBalances
                )
                guard let balancesJSON = String(
                    data: balances,
                    encoding: .utf8
                ) else {
                    throw ReadableLedgerExportError
                        .invalidUTF8
                }
                rows.append(Self.row([
                    "recordType":
                        "longTermProjectionAnnual",
                    "id":
                        "\(projection.id.uuidString):\(point.calendarYear)",
                    "parentId": projection.id.uuidString,
                    "subtype":
                        point.simulatedRebalance
                            ? "simulatedRebalance"
                            : "naturalEvolution",
                    "currency":
                        point.nominalNetWorth.currency
                            .rawValue,
                    "amount":
                        Self.money(point.nominalNetWorth),
                    "costBasis":
                        Self.money(point.realNetWorth),
                    "asOf": String(point.calendarYear),
                    "quantity": String(point.age),
                    "monthlyPayment":
                        Self.money(
                            point.annualContribution
                        ),
                    "detailsJSON": balancesJSON,
                ]))
            }
        }
        for coverage in
            snapshot.longTermWealthHistory.fundingCoverage {
            let details = try detailsEncoder.encode(coverage)
            guard let detailsJSON = String(
                data: details,
                encoding: .utf8
            ) else {
                throw ReadableLedgerExportError.invalidUTF8
            }
            rows.append(Self.row([
                "recordType":
                    "longTermFundingCoverage",
                "id": coverage.id.uuidString,
                "parentId":
                    coverage.scenarioVersionID.uuidString,
                "subtype": coverage.status.rawValue,
                "currency":
                    coverage.currentMonthlyContribution
                        .currency.rawValue,
                "amount": coverage
                    .requiredMonthlyUpperBound.map(
                        Self.money
                    ) ?? "",
                "asOf":
                    Self.timestamp(coverage.generatedAt),
                "method": coverage.formulaVersion,
                "detailsJSON": detailsJSON,
            ]))
        }
        for adjustment in snapshot
            .positionReconciliationAdjustmentHistory
            .positionAdjustments {
            rows.append(Self.row([
                "recordType": "positionReconciliationAdjustment",
                "id": adjustment.id.uuidString,
                "parentId":
                    adjustment.reconciliationRecordID.uuidString,
                "source": adjustment.source ?? "",
                "quantity": Self.decimal(
                    adjustment.afterQuantity
                ),
                "amount": Self.decimal(adjustment.difference),
                "asOf": Self.financialDate(adjustment.asOf),
                "assetId": adjustment.assetID.uuidString,
            ]))
        }
        for adjustment in snapshot
            .positionReconciliationAdjustmentHistory
            .costBasisAdjustments {
            rows.append(Self.row([
                "recordType": "costBasisReconciliationAdjustment",
                "id": adjustment.id.uuidString,
                "parentId":
                    adjustment.reconciliationRecordID.uuidString,
                "subtype": adjustment.kind.rawValue,
                "source": adjustment.source ?? "",
                "currency":
                    adjustment.afterCostBasis.currency.rawValue,
                "amount": Self.money(adjustment.difference),
                "costBasis":
                    Self.money(adjustment.afterCostBasis),
                "asOf": Self.financialDate(adjustment.asOf),
                "assetId": adjustment.assetID.uuidString,
            ]))
        }
        let snapshotDetailsData = try detailsEncoder.encode(snapshot)
        guard let snapshotDetails = String(data: snapshotDetailsData, encoding: .utf8) else {
            throw ReadableLedgerExportError.invalidUTF8
        }
        rows.append(Self.row([
            "recordType": "completeSnapshot",
            "detailsJSON": snapshotDetails,
        ]))
        let text = rows.map { row in
            row.map { Self.escape(Self.formulaSafe($0)) }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
        guard let data = text.data(using: .utf8) else {
            throw ReadableLedgerExportError.invalidUTF8
        }
        return data
    }

    static func jsonEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(timestamp(date))
        }
        return encoder
    }

    private static func jsonDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            guard let date = timestampFormatter().date(from: value) else {
                throw ReadableLedgerExportError.invalidExportDate
            }
            return date
        }
        return decoder
    }

    private static func timestamp(_ date: Date) -> String {
        timestampFormatter().string(from: date)
    }

    private static func financialDate(_ date: FinancialDate) -> String {
        String(format: "%04d-%02d-%02d", date.year, date.month, date.day)
    }

    private static func row(_ values: [String: String]) -> [String] {
        csvHeaders.map { values[$0] ?? "" }
    }

    private static func timestampFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }

    private static func money(_ value: Money) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = value.currency.fractionDigits
        formatter.maximumFractionDigits = value.currency.fractionDigits
        return formatter.string(from: NSDecimalNumber(decimal: value.amount))
            ?? decimal(value.amount)
    }

    private static func decimal(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }

    private static func formulaSafe(_ value: String) -> String {
        let significant = value.drop { character in
            character == " " || character == "\t" || character == "\r" || character == "\n"
        }
        guard let first = significant.first, "=+-@".contains(first) else { return value }
        return "'" + value
    }

    private static func escape(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func sortByID<T>(_ lhs: T, _ rhs: T) -> Bool where T: LedgerIdentifiable {
        lhs.id.uuidString < rhs.id.uuidString
    }

    private static func sortValuations(_ lhs: Valuation, _ rhs: Valuation) -> Bool {
        if lhs.assetID != rhs.assetID {
            return lhs.assetID.uuidString < rhs.assetID.uuidString
        }
        if lhs.asOf != rhs.asOf { return lhs.asOf < rhs.asOf }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

private protocol LedgerIdentifiable {
    var id: UUID { get }
}

extension Asset: LedgerIdentifiable {}
extension Institution: LedgerIdentifiable {}
extension Account: LedgerIdentifiable {}
extension Transfer: LedgerIdentifiable {}
extension Liability: LedgerIdentifiable {}
extension ReconciliationRecord: LedgerIdentifiable {}
extension SecuritiesReconciliationRecord: LedgerIdentifiable {}

private struct CashSafetyReadableDetails: Codable {
    let gaps: [CashSafetyForecastGap]
    let occurrenceIDs: [UUID]
    let unassignedOccurrenceCount: Int
    let unassignedNetLowerAmount: Money
    let unassignedNetUpperAmount: Money
}

private struct LongTermProjectionReadableDetails:
    Codable
{
    let baselineID: UUID
    let baselineStatus: MonthEndBaselineStatus
    let retirementNominalNetWorth: Money
    let retirementRealNetWorth: Money
    let earliestShortfallYear: Int?
    let endingRealNetWorth: Money
    let gaps: [LongTermProjectionGap]
}

private struct PeriodicReportReadableDetails: Codable {
    let cashSafety: PeriodicCashSafetyFact?
    let longTerm: PeriodicLongTermFact?
    let cashSafetyNotice: String?
    let longTermNotice: String?
}

private extension LedgerSnapshot {
    var updatedAtFinancialDate: FinancialDate {
        let calendar =
            BusinessDateValidator.utcGregorianCalendar()
        let components =
            BusinessDateValidator.supportedComponents(
                for: updatedAt,
                calendar: calendar
            )!
        return try! FinancialDate(
            year: components.year,
            month: components.month,
            day: components.day
        )
    }
}
