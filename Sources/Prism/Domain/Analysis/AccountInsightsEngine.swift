import Foundation

public struct AccountInsightCoverage: Equatable, Sendable {
    public let activeAssetCount: Int
    public let includedAssetIDs: Set<UUID>
    public let missingValuationAssetIDs: Set<UUID>
    public let missingExchangeRateAssetIDs: Set<UUID>
    public let coveredValue: Money

    public var isComplete: Bool {
        includedAssetIDs.count == activeAssetCount
            && missingValuationAssetIDs.isEmpty
            && missingExchangeRateAssetIDs.isEmpty
    }
}

public struct AccountInsightValueShare: Equatable, Sendable {
    public let value: Money
    public let share: Decimal?
}

public struct InstitutionConcentration: Equatable, Identifiable, Sendable {
    public var id: UUID { institutionID }
    public let institutionID: UUID
    public let valueShare: AccountInsightValueShare
}

public struct AccountTypeConcentration: Equatable, Identifiable, Sendable {
    public var id: AccountType { accountType }
    public let accountType: AccountType
    public let valueShare: AccountInsightValueShare
}

public struct SingleAccountConcentration: Equatable, Identifiable, Sendable {
    public var id: UUID { accountID }
    public let accountID: UUID
    public let valueShare: AccountInsightValueShare
}

public struct AccountConcentrationReport: Equatable, Sendable {
    public let coverage: AccountInsightCoverage
    public let institutions: [InstitutionConcentration]
    public let accountTypes: [AccountTypeConcentration]
    public let accounts: [SingleAccountConcentration]
    public let unassignedAssets: AccountInsightValueShare
    public let accountsWithoutActiveInstitution: AccountInsightValueShare
}

public struct InstitutionDistribution: Equatable, Identifiable, Sendable {
    public var id: UUID { institutionID }
    public let institutionID: UUID
    public let activeAccountCount: Int
    public let valueShare: AccountInsightValueShare
}

public struct AccountTypeDistribution: Equatable, Identifiable, Sendable {
    public var id: AccountType { accountType }
    public let accountType: AccountType
    public let activeAccountCount: Int
    public let valueShare: AccountInsightValueShare
}

public struct AccountPurposeDistribution: Equatable, Identifiable, Sendable {
    public var id: AccountPurpose { purpose }
    public let purpose: AccountPurpose
    public let activeAccountCount: Int
    public let valueShare: AccountInsightValueShare
}

public struct SingleAccountDistribution: Equatable, Identifiable, Sendable {
    public var id: UUID { accountID }
    public let accountID: UUID
    public let activeAssetCount: Int
    public let valueShare: AccountInsightValueShare
}

public struct AccountDistributionReport: Equatable, Sendable {
    public let coverage: AccountInsightCoverage
    public let activeAccountCount: Int
    public let activeInstitutionCount: Int
    public let emptyAccountIDs: Set<UUID>
    public let unassignedAssetCount: Int
    public let accountsWithoutActiveInstitutionCount: Int
    public let institutions: [InstitutionDistribution]
    public let accountTypes: [AccountTypeDistribution]
    public let purposes: [AccountPurposeDistribution]
    public let accounts: [SingleAccountDistribution]
    public let unassignedAssets: AccountInsightValueShare
    public let accountsWithoutActiveInstitution: AccountInsightValueShare
}

public enum AccountCashTargetAssessment: Equatable, Sendable {
    case notConfigured
    case insufficientData
    case withinTarget
    case aboveTarget(Money)
}

public struct AccountCashPosition: Equatable, Identifiable, Sendable {
    public var id: UUID { accountID }
    public let accountID: UUID
    public let activeCashAssetCount: Int
    public let cashValue: Money
    public let cashShareOfCoveredAccountValue: Decimal?
    public let targetCashCeiling: Money?
    public let accountTotal: AccountTotal
    public let missingValuationCashAssetIDs: Set<UUID>
    public let missingExchangeRateCashAssetIDs: Set<UUID>
    public let assessment: AccountCashTargetAssessment
}

private struct AccountCashAccumulator {
    var totalValue: Money
    var includedAssetIDs: Set<UUID> = []
    var missingValuationAssetIDs: Set<UUID> = []
    var missingExchangeRateAssetIDs: Set<UUID> = []
    var activeCashAssetCount = 0
    var cashValue: Money
    var missingValuationCashAssetIDs: Set<UUID> = []
    var missingExchangeRateCashAssetIDs: Set<UUID> = []
}

public struct AccountInsightsEngine: Sendable {
    public init() {}

    public func concentration(
        in snapshot: LedgerSnapshot
    ) throws -> AccountConcentrationReport {
        let currency = snapshot.reportingCurrency
        let activeAccounts = snapshot.accounts.filter { !$0.isArchived }
        let activeAccountsByID = Dictionary(
            uniqueKeysWithValues: activeAccounts.map { ($0.id, $0) }
        )
        let activeInstitutionIDs = Set(
            snapshot.institutions.lazy.filter { !$0.isArchived }.map(\.id)
        )
        let latestValuations = snapshot.portfolio.latestValuationsByAssetID
        var coveredValue = Money.zero(currency: currency)
        var includedAssetIDs: Set<UUID> = []
        var missingValuationAssetIDs: Set<UUID> = []
        var missingExchangeRateAssetIDs: Set<UUID> = []
        var institutionValues = Dictionary(
            uniqueKeysWithValues: activeInstitutionIDs.map {
                ($0, Money.zero(currency: currency))
            }
        )
        var accountValues = Dictionary(
            uniqueKeysWithValues: activeAccounts.map {
                ($0.id, Money.zero(currency: currency))
            }
        )
        var typeValues = Dictionary(
            uniqueKeysWithValues: Set(activeAccounts.map(\.type)).map {
                ($0, Money.zero(currency: currency))
            }
        )
        var unassignedValue = Money.zero(currency: currency)
        var accountsWithoutActiveInstitutionValue = Money.zero(currency: currency)
        let activeAssets = snapshot.portfolio.activeAssets

        for asset in activeAssets {
            guard let valuation = latestValuations[asset.id] else {
                missingValuationAssetIDs.insert(asset.id)
                continue
            }
            let value: Money
            do {
                value = try snapshot.exchangeRateBook.convert(
                    valuation.value,
                    to: currency
                )
            } catch ExchangeRateBookError.missingRate {
                missingExchangeRateAssetIDs.insert(asset.id)
                continue
            }
            coveredValue = try coveredValue.adding(value)
            includedAssetIDs.insert(asset.id)

            guard let accountID = asset.accountID,
                  let account = activeAccountsByID[accountID] else {
                unassignedValue = try unassignedValue.adding(value)
                continue
            }
            accountValues[accountID] = try accountValues[accountID, default: .zero(
                currency: currency
            )].adding(value)
            typeValues[account.type] = try typeValues[account.type, default: .zero(
                currency: currency
            )].adding(value)
            if let institutionID = account.institutionID,
               activeInstitutionIDs.contains(institutionID) {
                institutionValues[institutionID] = try institutionValues[
                    institutionID,
                    default: .zero(currency: currency)
                ].adding(value)
            } else {
                accountsWithoutActiveInstitutionValue = try
                    accountsWithoutActiveInstitutionValue.adding(value)
            }
        }

        let total = coveredValue.amount
        return AccountConcentrationReport(
            coverage: AccountInsightCoverage(
                activeAssetCount: activeAssets.count,
                includedAssetIDs: includedAssetIDs,
                missingValuationAssetIDs: missingValuationAssetIDs,
                missingExchangeRateAssetIDs: missingExchangeRateAssetIDs,
                coveredValue: coveredValue
            ),
            institutions: institutionValues.map {
                InstitutionConcentration(
                    institutionID: $0.key,
                    valueShare: valueShare($0.value, total: total)
                )
            }.sorted(by: concentrationOrder),
            accountTypes: typeValues.map {
                AccountTypeConcentration(
                    accountType: $0.key,
                    valueShare: valueShare($0.value, total: total)
                )
            }.sorted(by: concentrationOrder),
            accounts: accountValues.map {
                SingleAccountConcentration(
                    accountID: $0.key,
                    valueShare: valueShare($0.value, total: total)
                )
            }.sorted(by: concentrationOrder),
            unassignedAssets: valueShare(unassignedValue, total: total),
            accountsWithoutActiveInstitution: valueShare(
                accountsWithoutActiveInstitutionValue,
                total: total
            )
        )
    }

    public func distribution(
        in snapshot: LedgerSnapshot
    ) throws -> AccountDistributionReport {
        let concentration = try concentration(in: snapshot)
        let activeAccounts = snapshot.accounts.filter { !$0.isArchived }
        let activeInstitutions = snapshot.institutions.filter { !$0.isArchived }
        let activeInstitutionIDs = Set(activeInstitutions.map(\.id))
        var activeAssetCounts = Dictionary(
            uniqueKeysWithValues: activeAccounts.map { ($0.id, 0) }
        )
        var unassignedAssetCount = 0
        for asset in snapshot.portfolio.activeAssets {
            if let accountID = asset.accountID, activeAssetCounts[accountID] != nil {
                activeAssetCounts[accountID, default: 0] += 1
            } else {
                unassignedAssetCount += 1
            }
        }
        let institutionShares = Dictionary(
            uniqueKeysWithValues: concentration.institutions.map {
                ($0.institutionID, $0.valueShare)
            }
        )
        let typeShares = Dictionary(
            uniqueKeysWithValues: concentration.accountTypes.map {
                ($0.accountType, $0.valueShare)
            }
        )
        let accountShares = Dictionary(
            uniqueKeysWithValues: concentration.accounts.map {
                ($0.accountID, $0.valueShare)
            }
        )
        var purposeValues: [AccountPurpose: Money] = [:]
        var purposeCounts: [AccountPurpose: Int] = [:]
        for account in activeAccounts {
            purposeCounts[account.purpose, default: 0] += 1
            let accountValue = accountShares[account.id]?.value
                ?? .zero(currency: snapshot.reportingCurrency)
            purposeValues[account.purpose] = try purposeValues[
                account.purpose,
                default: .zero(currency: snapshot.reportingCurrency)
            ].adding(accountValue)
        }
        let total = concentration.coverage.coveredValue.amount

        let institutions = activeInstitutions.map { institution in
            InstitutionDistribution(
                institutionID: institution.id,
                activeAccountCount: activeAccounts.count {
                    $0.institutionID == institution.id
                },
                valueShare: institutionShares[institution.id]
                    ?? valueShare(.zero(currency: snapshot.reportingCurrency), total: total)
            )
        }.sorted(by: distributionOrder)
        let accountTypes = Set(activeAccounts.map(\.type)).map { type in
            AccountTypeDistribution(
                accountType: type,
                activeAccountCount: activeAccounts.count { $0.type == type },
                valueShare: typeShares[type]
                    ?? valueShare(.zero(currency: snapshot.reportingCurrency), total: total)
            )
        }.sorted(by: distributionOrder)
        let purposes = purposeCounts.map { purpose, count in
            AccountPurposeDistribution(
                purpose: purpose,
                activeAccountCount: count,
                valueShare: valueShare(
                    purposeValues[purpose]
                        ?? .zero(currency: snapshot.reportingCurrency),
                    total: total
                )
            )
        }.sorted(by: distributionOrder)
        let accounts = activeAccounts.map { account in
            SingleAccountDistribution(
                accountID: account.id,
                activeAssetCount: activeAssetCounts[account.id, default: 0],
                valueShare: accountShares[account.id]
                    ?? valueShare(.zero(currency: snapshot.reportingCurrency), total: total)
            )
        }.sorted(by: distributionOrder)

        return AccountDistributionReport(
            coverage: concentration.coverage,
            activeAccountCount: activeAccounts.count,
            activeInstitutionCount: activeInstitutions.count,
            emptyAccountIDs: Set(activeAssetCounts.compactMap {
                $0.value == 0 ? $0.key : nil
            }),
            unassignedAssetCount: unassignedAssetCount,
            accountsWithoutActiveInstitutionCount: activeAccounts.count {
                guard let institutionID = $0.institutionID else { return true }
                return !activeInstitutionIDs.contains(institutionID)
            },
            institutions: institutions,
            accountTypes: accountTypes,
            purposes: purposes,
            accounts: accounts,
            unassignedAssets: concentration.unassignedAssets,
            accountsWithoutActiveInstitution: concentration.accountsWithoutActiveInstitution
        )
    }

    public func cashPositions(
        in snapshot: LedgerSnapshot
    ) throws -> [AccountCashPosition] {
        let latestValuations = snapshot.portfolio.latestValuationsByAssetID
        let activeAccounts = snapshot.accounts.filter { !$0.isArchived }
        let activeAccountsByID = Dictionary(
            uniqueKeysWithValues: activeAccounts.map { ($0.id, $0) }
        )
        var accumulators = Dictionary(
            uniqueKeysWithValues: activeAccounts.map { account in
                (
                    account.id,
                    AccountCashAccumulator(
                        totalValue: .zero(currency: account.baseCurrency),
                        cashValue: .zero(currency: account.baseCurrency)
                    )
                )
            }
        )

        for asset in snapshot.portfolio.activeAssets {
            guard let accountID = asset.accountID,
                  let account = activeAccountsByID[accountID],
                  var accumulator = accumulators[accountID] else { continue }
            if asset.category == .cash {
                accumulator.activeCashAssetCount += 1
            }
            guard let valuation = latestValuations[asset.id] else {
                accumulator.missingValuationAssetIDs.insert(asset.id)
                if asset.category == .cash {
                    accumulator.missingValuationCashAssetIDs.insert(asset.id)
                }
                accumulators[accountID] = accumulator
                continue
            }
            do {
                let converted = try snapshot.exchangeRateBook.convert(
                    valuation.value,
                    to: account.baseCurrency
                )
                accumulator.totalValue = try accumulator.totalValue.adding(converted)
                accumulator.includedAssetIDs.insert(asset.id)
                if asset.category == .cash {
                    accumulator.cashValue = try accumulator.cashValue.adding(converted)
                }
            } catch ExchangeRateBookError.missingRate {
                accumulator.missingExchangeRateAssetIDs.insert(asset.id)
                if asset.category == .cash {
                    accumulator.missingExchangeRateCashAssetIDs.insert(asset.id)
                }
            }
            accumulators[accountID] = accumulator
        }

        return try activeAccounts.map { account in
            let accumulator = accumulators[account.id]!
            let accountTotal = AccountTotal(
                value: accumulator.totalValue,
                includedAssetIDs: accumulator.includedAssetIDs,
                missingValuationAssetIDs: accumulator.missingValuationAssetIDs,
                missingExchangeRateAssetIDs: accumulator.missingExchangeRateAssetIDs
            )
            let assessment: AccountCashTargetAssessment
            if let target = account.targetCashCeiling {
                if !accumulator.missingValuationCashAssetIDs.isEmpty
                    || !accumulator.missingExchangeRateCashAssetIDs.isEmpty {
                    assessment = .insufficientData
                } else if accumulator.cashValue.amount > target.amount {
                    assessment = .aboveTarget(
                        try accumulator.cashValue.subtracting(target)
                    )
                } else {
                    assessment = .withinTarget
                }
            } else {
                assessment = .notConfigured
            }
            return AccountCashPosition(
                accountID: account.id,
                activeCashAssetCount: accumulator.activeCashAssetCount,
                cashValue: accumulator.cashValue,
                cashShareOfCoveredAccountValue: share(
                    accumulator.cashValue.amount,
                    total: accountTotal.value.amount
                ),
                targetCashCeiling: account.targetCashCeiling,
                accountTotal: accountTotal,
                missingValuationCashAssetIDs: accumulator.missingValuationCashAssetIDs,
                missingExchangeRateCashAssetIDs: accumulator.missingExchangeRateCashAssetIDs,
                assessment: assessment
            )
        }.sorted { $0.accountID.uuidString < $1.accountID.uuidString }
    }

    private func valueShare(_ value: Money, total: Decimal) -> AccountInsightValueShare {
        AccountInsightValueShare(
            value: value,
            share: share(value.amount, total: total)
        )
    }

    private func share(_ value: Decimal, total: Decimal) -> Decimal? {
        guard total > .zero, value >= .zero else { return nil }
        var value = value
        var total = total
        var result = Decimal()
        let error = NSDecimalDivide(&result, &value, &total, .bankers)
        guard error == .noError || error == .lossOfPrecision,
              !result.isNaN else { return nil }
        return result
    }

    private func concentrationOrder(
        _ lhs: InstitutionConcentration,
        _ rhs: InstitutionConcentration
    ) -> Bool {
        order(
            lhs: lhs.valueShare,
            rhs: rhs.valueShare,
            lhsTie: lhs.institutionID.uuidString,
            rhsTie: rhs.institutionID.uuidString
        )
    }

    private func distributionOrder(
        _ lhs: InstitutionDistribution,
        _ rhs: InstitutionDistribution
    ) -> Bool {
        order(
            lhs: lhs.valueShare,
            rhs: rhs.valueShare,
            lhsTie: lhs.institutionID.uuidString,
            rhsTie: rhs.institutionID.uuidString
        )
    }

    private func distributionOrder(
        _ lhs: AccountTypeDistribution,
        _ rhs: AccountTypeDistribution
    ) -> Bool {
        order(
            lhs: lhs.valueShare,
            rhs: rhs.valueShare,
            lhsTie: lhs.accountType.rawValue,
            rhsTie: rhs.accountType.rawValue
        )
    }

    private func distributionOrder(
        _ lhs: AccountPurposeDistribution,
        _ rhs: AccountPurposeDistribution
    ) -> Bool {
        order(
            lhs: lhs.valueShare,
            rhs: rhs.valueShare,
            lhsTie: lhs.purpose.rawValue,
            rhsTie: rhs.purpose.rawValue
        )
    }

    private func distributionOrder(
        _ lhs: SingleAccountDistribution,
        _ rhs: SingleAccountDistribution
    ) -> Bool {
        order(
            lhs: lhs.valueShare,
            rhs: rhs.valueShare,
            lhsTie: lhs.accountID.uuidString,
            rhsTie: rhs.accountID.uuidString
        )
    }

    private func concentrationOrder(
        _ lhs: AccountTypeConcentration,
        _ rhs: AccountTypeConcentration
    ) -> Bool {
        order(
            lhs: lhs.valueShare,
            rhs: rhs.valueShare,
            lhsTie: lhs.accountType.rawValue,
            rhsTie: rhs.accountType.rawValue
        )
    }

    private func concentrationOrder(
        _ lhs: SingleAccountConcentration,
        _ rhs: SingleAccountConcentration
    ) -> Bool {
        order(
            lhs: lhs.valueShare,
            rhs: rhs.valueShare,
            lhsTie: lhs.accountID.uuidString,
            rhsTie: rhs.accountID.uuidString
        )
    }

    private func order(
        lhs: AccountInsightValueShare,
        rhs: AccountInsightValueShare,
        lhsTie: String,
        rhsTie: String
    ) -> Bool {
        switch (lhs.share, rhs.share) {
        case let (lhsShare?, rhsShare?) where lhsShare != rhsShare:
            lhsShare > rhsShare
        case (.some, .none):
            true
        case (.none, .some):
            false
        default:
            lhsTie < rhsTie
        }
    }
}
