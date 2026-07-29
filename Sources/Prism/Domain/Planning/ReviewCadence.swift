import Foundation

public enum ReviewCadence:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case monthly
    case quarterly
    case annual
    case onDemand
}

public enum ReviewSubjectKind:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case account
    case liability
    case unassignedAsset
}

public enum ReviewCadenceError: Error, Equatable, Sendable {
    case invalidVersion
    case invalidConfiguredAt
    case duplicateSettingID(UUID)
    case invalidVersionSequence(
        subjectKind: ReviewSubjectKind,
        subjectID: UUID,
        expected: Int,
        actual: Int
    )
    case historyLimitExceeded
}

public struct ReviewCadenceSetting:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public let id: UUID
    public let subjectID: UUID
    public let subjectKind: ReviewSubjectKind
    public let version: Int
    public let cadence: ReviewCadence
    public let configuredAt: Date

    public init(
        id: UUID = UUID(),
        subjectID: UUID,
        subjectKind: ReviewSubjectKind,
        version: Int,
        cadence: ReviewCadence,
        configuredAt: Date
    ) throws {
        let milliseconds = (
            configuredAt.timeIntervalSince1970 * 1_000
        ).rounded(.towardZero)
        guard version > 0 else {
            throw ReviewCadenceError.invalidVersion
        }
        guard milliseconds.isFinite,
              let canonicalMilliseconds = Int64(
                  exactly: milliseconds
              ) else {
            throw ReviewCadenceError.invalidConfiguredAt
        }
        self.id = id
        self.subjectID = subjectID
        self.subjectKind = subjectKind
        self.version = version
        self.cadence = cadence
        self.configuredAt = Date(
            timeIntervalSince1970:
                Double(canonicalMilliseconds) / 1_000
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, subjectID, subjectKind, version, cadence, configuredAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            subjectID: container.decode(
                UUID.self,
                forKey: .subjectID
            ),
            subjectKind: container.decode(
                ReviewSubjectKind.self,
                forKey: .subjectKind
            ),
            version: container.decode(Int.self, forKey: .version),
            cadence: container.decode(
                ReviewCadence.self,
                forKey: .cadence
            ),
            configuredAt: container.decode(
                Date.self,
                forKey: .configuredAt
            )
        )
    }
}

public struct ReviewCadenceHistory:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public static let maximumSettingCount = 10_000
    public static let empty = try! ReviewCadenceHistory()

    public let settings: [ReviewCadenceSetting]

    public init(
        settings: [ReviewCadenceSetting] = []
    ) throws {
        guard settings.count <= Self.maximumSettingCount else {
            throw ReviewCadenceError.historyLimitExceeded
        }
        let ordered = settings.sorted {
            if $0.subjectKind != $1.subjectKind {
                return $0.subjectKind.rawValue
                    < $1.subjectKind.rawValue
            }
            if $0.subjectID != $1.subjectID {
                return $0.subjectID.uuidString
                    < $1.subjectID.uuidString
            }
            return $0.version < $1.version
        }
        var ids: Set<UUID> = []
        var nextVersions: [ReviewSubjectKey: Int] = [:]
        for setting in ordered {
            guard ids.insert(setting.id).inserted else {
                throw ReviewCadenceError
                    .duplicateSettingID(setting.id)
            }
            let key = ReviewSubjectKey(
                kind: setting.subjectKind,
                id: setting.subjectID
            )
            let expected = nextVersions[key, default: 1]
            guard setting.version == expected else {
                throw ReviewCadenceError.invalidVersionSequence(
                    subjectKind: setting.subjectKind,
                    subjectID: setting.subjectID,
                    expected: expected,
                    actual: setting.version
                )
            }
            nextVersions[key] = expected + 1
        }
        self.settings = ordered
    }

    public func latest(
        subjectKind: ReviewSubjectKind,
        subjectID: UUID
    ) -> ReviewCadenceSetting? {
        settings.last {
            $0.subjectKind == subjectKind
                && $0.subjectID == subjectID
        }
    }

    public func appending(
        _ setting: ReviewCadenceSetting
    ) throws -> ReviewCadenceHistory {
        try ReviewCadenceHistory(settings: settings + [setting])
    }

    public func removing(
        subjectKind: ReviewSubjectKind,
        subjectID: UUID
    ) throws -> ReviewCadenceHistory {
        try ReviewCadenceHistory(settings: settings.filter {
            $0.subjectKind != subjectKind
                || $0.subjectID != subjectID
        })
    }

    private enum CodingKeys: String, CodingKey { case settings }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            settings: prismDecodeBoundedArray(
                ReviewCadenceSetting.self,
                from: container,
                forKey: .settings,
                maximumCount: Self.maximumSettingCount,
                description:
                    "Review cadence history exceeds its limit."
            )
        )
    }
}

private struct ReviewSubjectKey: Hashable {
    let kind: ReviewSubjectKind
    let id: UUID
}

public enum ReviewDueReason:
    String,
    Codable,
    Hashable,
    Sendable
{
    case missingEvidence
    case partialReconciliation
    case cadenceElapsed
}

public struct ReviewDueFact: Equatable, Hashable, Sendable {
    public let subjectKind: ReviewSubjectKind
    public let subjectID: UUID
    public let subjectName: String
    public let cadence: ReviewCadence
    public let evidenceDate: FinancialDate?
    public let dueDate: FinancialDate
    public let reason: ReviewDueReason
}

public struct ReviewCadenceEvaluator: Sendable {
    public init() {}

    public func nextDueDate(
        after evidenceDate: FinancialDate,
        cadence: ReviewCadence,
        timeZone: TimeZone
    ) -> FinancialDate? {
        let component: DateComponents
        switch cadence {
        case .monthly:
            component = DateComponents(month: 1)
        case .quarterly:
            component = DateComponents(month: 3)
        case .annual:
            component = DateComponents(year: 1)
        case .onDemand:
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let start = BusinessDateValidator.startOfDay(
            year: evidenceDate.year,
            month: evidenceDate.month,
            day: 1,
            calendar: calendar
        ),
        let targetMonth = calendar.date(
            byAdding: component,
            to: start
        ) else {
            return nil
        }
        let targetComponents = calendar.dateComponents(
            [.year, .month],
            from: targetMonth
        )
        guard let year = targetComponents.year,
              let month = targetComponents.month,
              let days = calendar.range(
                  of: .day,
                  in: .month,
                  for: targetMonth
              ) else {
            return nil
        }
        return try? FinancialDate(
            year: year,
            month: month,
            day: min(evidenceDate.day, days.count)
        )
    }

    public func dueReviews(
        ledger: LedgerSnapshot,
        referenceDate: Date,
        timeZone: TimeZone
    ) -> [ReviewDueFact] {
        guard let reference = financialDate(
            referenceDate,
            timeZone: timeZone
        ) else {
            return []
        }
        var facts: [ReviewDueFact] = []
        for account in ledger.accounts where !account.isArchived {
            appendDueFact(
                subjectKind: .account,
                subjectID: account.id,
                subjectName: account.name,
                cadence: ledger.reviewCadence(for: account),
                evidence: accountEvidence(
                    accountID: account.id,
                    ledger: ledger,
                    reference: reference,
                    timeZone: timeZone
                ),
                reference: reference,
                timeZone: timeZone,
                to: &facts
            )
        }
        for liability in ledger.portfolio.activeLiabilities {
            appendDueFact(
                subjectKind: .liability,
                subjectID: liability.id,
                subjectName: liability.name,
                cadence: ledger.reviewCadence(for: liability),
                evidence: liabilityEvidence(
                    liabilityID: liability.id,
                    ledger: ledger,
                    reference: reference,
                    timeZone: timeZone
                ),
                reference: reference,
                timeZone: timeZone,
                to: &facts
            )
        }
        for asset in ledger.portfolio.activeAssets
        where asset.accountID == nil {
            appendDueFact(
                subjectKind: .unassignedAsset,
                subjectID: asset.id,
                subjectName: asset.name,
                cadence: ledger.reviewCadence(for: asset),
                evidence: assetEvidence(
                    assetID: asset.id,
                    ledger: ledger,
                    reference: reference,
                    timeZone: timeZone
                ),
                reference: reference,
                timeZone: timeZone,
                to: &facts
            )
        }
        return facts.sorted {
            if $0.dueDate != $1.dueDate {
                return financialDatePrecedes(
                    $0.dueDate,
                    $1.dueDate
                )
            }
            if $0.subjectKind != $1.subjectKind {
                return $0.subjectKind.rawValue
                    < $1.subjectKind.rawValue
            }
            return $0.subjectID.uuidString < $1.subjectID.uuidString
        }
    }

    private func appendDueFact(
        subjectKind: ReviewSubjectKind,
        subjectID: UUID,
        subjectName: String,
        cadence: ReviewCadence,
        evidence: ReviewEvidence?,
        reference: FinancialDate,
        timeZone: TimeZone,
        to facts: inout [ReviewDueFact]
    ) {
        guard cadence != .onDemand else { return }
        if evidence?.isPartial == true {
            facts.append(ReviewDueFact(
                subjectKind: subjectKind,
                subjectID: subjectID,
                subjectName: subjectName,
                cadence: cadence,
                evidenceDate: evidence?.date,
                dueDate: reference,
                reason: .partialReconciliation
            ))
            return
        }
        guard let evidence else {
            facts.append(ReviewDueFact(
                subjectKind: subjectKind,
                subjectID: subjectID,
                subjectName: subjectName,
                cadence: cadence,
                evidenceDate: nil,
                dueDate: reference,
                reason: .missingEvidence
            ))
            return
        }
        guard let dueDate = nextDueDate(
            after: evidence.date,
            cadence: cadence,
            timeZone: timeZone
        ),
        !dueDate.isAfter(reference) else {
            return
        }
        facts.append(ReviewDueFact(
            subjectKind: subjectKind,
            subjectID: subjectID,
            subjectName: subjectName,
            cadence: cadence,
            evidenceDate: evidence.date,
            dueDate: dueDate,
            reason: .cadenceElapsed
        ))
    }

    private func accountEvidence(
        accountID: UUID,
        ledger: LedgerSnapshot,
        reference: FinancialDate,
        timeZone: TimeZone
    ) -> ReviewEvidence? {
        var events: [(date: FinancialDate, createdAt: Date, partial: Bool)] =
            ledger.reconciliationHistory.records.compactMap {
                guard $0.accountID == accountID,
                      isAvailable(
                          evidenceDate:
                              $0.snapshot.asOf,
                          createdAt: $0.createdAt,
                          reference: reference,
                          timeZone: timeZone
                      ) else {
                    return nil
                }
                let status = workflowStatus(
                    recordID: $0.id,
                    fallback: $0.status,
                    ledger: ledger,
                    reference: reference,
                    timeZone: timeZone
                )
                guard status != .undone,
                      status != .superseded else {
                    return nil
                }
                return (
                    $0.snapshot.asOf,
                    $0.createdAt,
                    status != .reconciled
                )
            }
        events += ledger.securitiesReconciliationHistory.records
            .compactMap { record in
                guard record.accountID == accountID,
                      isAvailable(
                          createdAt:
                              record.createdAt,
                          reference: reference,
                          timeZone: timeZone
                      )
                else {
                    return nil
                }
                let status = workflowStatus(
                    recordID: record.id,
                    fallback: record.status,
                    ledger: ledger,
                    reference: reference,
                    timeZone: timeZone
                )
                let eligibleDates =
                    record.decisions
                        .map(\.snapshot.asOf)
                        .filter { date in
                            !date.isAfter(
                                reference
                            )
                        }
                guard status != .undone,
                      status != .superseded,
                      let date = eligibleDates
                        .max(by: financialDatePrecedes)
                else {
                    return nil
                }
                return (
                    date,
                    record.createdAt,
                    status != .reconciled
                )
            }
        guard let latest = events.max(by: {
            if $0.date != $1.date {
                return financialDatePrecedes($0.date, $1.date)
            }
            return $0.createdAt < $1.createdAt
        }) else {
            return nil
        }
        return ReviewEvidence(
            date: latest.date,
            isPartial: latest.partial
        )
    }

    private func liabilityEvidence(
        liabilityID: UUID,
        ledger: LedgerSnapshot,
        reference: FinancialDate,
        timeZone: TimeZone
    ) -> ReviewEvidence? {
        let candidates = ledger
            .liabilityBalanceHistory
            .reconciliationRecords
            .compactMap { record -> (
                observation:
                    LiabilityBalanceObservation,
                status: ReconciliationStatus
            )? in
                guard record.liabilityID
                        == liabilityID,
                      isAvailable(
                          createdAt:
                              record.createdAt,
                          reference: reference,
                          timeZone: timeZone
                      ),
                      let observation =
                        ledger
                            .liabilityBalanceHistory
                            .observations
                            .first(where: {
                                $0.id
                                    == record
                                        .observationID
                            }),
                      isAvailable(
                          evidenceDate:
                              observation.asOf,
                          createdAt:
                              observation.createdAt,
                          reference: reference,
                          timeZone: timeZone
                      )
                else {
                    return nil
                }
                let status = workflowStatus(
                    recordID: record.id,
                    fallback: .reconciled,
                    ledger: ledger,
                    reference: reference,
                    timeZone: timeZone
                )
                guard status != .undone,
                      status != .superseded else {
                    return nil
                }
                return (
                    observation,
                    status
                )
            }
        guard let latest = candidates.max(by: {
            if $0.observation.asOf
                != $1.observation.asOf {
                return financialDatePrecedes(
                    $0.observation.asOf,
                    $1.observation.asOf
                )
            }
            if $0.observation.createdAt
                != $1.observation.createdAt {
                return $0.observation.createdAt
                    < $1.observation.createdAt
            }
            return $0.observation.id.uuidString
                < $1.observation.id.uuidString
        }) else {
            return nil
        }
        return ReviewEvidence(
            date: latest.observation.asOf,
            isPartial:
                latest.status != .reconciled
        )
    }

    private func assetEvidence(
        assetID: UUID,
        ledger: LedgerSnapshot,
        reference: FinancialDate,
        timeZone: TimeZone
    ) -> ReviewEvidence? {
        guard let valuation = ledger.portfolio.valuations
            .filter({
                guard $0.assetID == assetID,
                      let date = financialDate(
                          $0.asOf,
                          timeZone: timeZone
                      ) else {
                    return false
                }
                return !date.isAfter(reference)
            })
            .max(by: { $0.asOf < $1.asOf }),
        let date = financialDate(
            valuation.asOf,
            timeZone: timeZone
        ) else {
            return nil
        }
        return ReviewEvidence(date: date, isPartial: false)
    }

    private func workflowStatus(
        recordID: UUID,
        fallback: ReconciliationStatus,
        ledger: LedgerSnapshot,
        reference: FinancialDate,
        timeZone: TimeZone
    ) -> ReconciliationStatus {
        ledger.reconciliationWorkflowHistory
            .events.filter {
                $0.recordID == recordID
                    && isAvailable(
                        createdAt:
                            $0.occurredAt,
                        reference: reference,
                        timeZone: timeZone
                    )
            }
            .max(by: {
                $0.sequence < $1.sequence
            })?.status ?? fallback
    }

    private func isAvailable(
        evidenceDate: FinancialDate? = nil,
        createdAt: Date,
        reference: FinancialDate,
        timeZone: TimeZone
    ) -> Bool {
        if let evidenceDate,
           evidenceDate.isAfter(reference) {
            return false
        }
        guard let createdDate = financialDate(
            createdAt,
            timeZone: timeZone
        ) else {
            return false
        }
        return !createdDate.isAfter(reference)
    }

    private func financialDate(
        _ instant: Date,
        timeZone: TimeZone
    ) -> FinancialDate? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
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
}

private struct ReviewEvidence {
    let date: FinancialDate
    let isPartial: Bool
}

private func financialDatePrecedes(
    _ lhs: FinancialDate,
    _ rhs: FinancialDate
) -> Bool {
    if lhs.year != rhs.year { return lhs.year < rhs.year }
    if lhs.month != rhs.month { return lhs.month < rhs.month }
    return lhs.day < rhs.day
}

public extension LedgerSnapshot {
    func reviewCadence(for account: Account) -> ReviewCadence {
        reviewCadenceHistory.latest(
            subjectKind: .account,
            subjectID: account.id
        )?.cadence ?? account.type.defaultReviewCadence
    }

    func reviewCadence(for liability: Liability) -> ReviewCadence {
        reviewCadenceHistory.latest(
            subjectKind: .liability,
            subjectID: liability.id
        )?.cadence ?? liability.kind.defaultReviewCadence
    }

    func reviewCadence(for asset: Asset) -> ReviewCadence {
        reviewCadenceHistory.latest(
            subjectKind: .unassignedAsset,
            subjectID: asset.id
        )?.cadence ?? asset.category.defaultReviewCadence
    }
}

extension AccountType {
    var defaultReviewCadence: ReviewCadence {
        switch self {
        case .bank, .cash, .electronicWallet: .monthly
        case .securities: .quarterly
        case .retirement: .annual
        case .other: .onDemand
        }
    }
}

extension LiabilityKind {
    var defaultReviewCadence: ReviewCadence {
        switch self {
        case .creditCard: .monthly
        case .consumerLoan: .quarterly
        case .mortgage: .annual
        case .other: .onDemand
        }
    }
}

extension AssetCategory {
    var defaultReviewCadence: ReviewCadence {
        switch self {
        case .cash: .monthly
        case .deposit, .stock, .fund, .wealthManagement, .bond:
            .quarterly
        case .realEstate, .insuranceCashValue, .pension:
            .annual
        case .other:
            .onDemand
        }
    }
}
