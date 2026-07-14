import Foundation

public enum AccountType: String, CaseIterable, Codable, Hashable, Sendable {
    case bank
    case securities
    case cash
    case electronicWallet
    case retirement
    case other
}

public enum AccountPurpose: String, CaseIterable, Codable, Hashable, Sendable {
    case dailySpending
    case emergencyReserve
    case savingsGoal
    case investment
    case retirement
    case other
}

public enum AccountAccessibility: String, CaseIterable, Codable, Hashable, Sendable {
    case immediatelyAvailable
    case conditional
    case restricted
    case longTermLocked
}

public enum AccountError: Error, Equatable, Sendable {
    case emptyName
    case targetCashCeilingCurrencyMismatch
    case invalidTargetCashCeiling
}

public struct Account: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let institutionID: UUID?
    public let type: AccountType
    public let baseCurrency: Currency
    public let purpose: AccountPurpose
    public let accessibility: AccountAccessibility
    public let targetCashCeiling: Money?
    public let isArchived: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        institutionID: UUID? = nil,
        type: AccountType,
        baseCurrency: Currency,
        purpose: AccountPurpose,
        accessibility: AccountAccessibility,
        targetCashCeiling: Money? = nil,
        isArchived: Bool = false
    ) throws {
        let name = normalizedLedgerName(name)
        guard !name.isEmpty else { throw AccountError.emptyName }
        if let targetCashCeiling {
            guard targetCashCeiling.currency == baseCurrency else {
                throw AccountError.targetCashCeilingCurrencyMismatch
            }
            guard targetCashCeiling.amount >= 0 else {
                throw AccountError.invalidTargetCashCeiling
            }
        }
        self.id = id
        self.name = name
        self.institutionID = institutionID
        self.type = type
        self.baseCurrency = baseCurrency
        self.purpose = purpose
        self.accessibility = accessibility
        self.targetCashCeiling = targetCashCeiling
        self.isArchived = isArchived
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, institutionID, type, baseCurrency, purpose, accessibility
        case targetCashCeiling, isArchived
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            name: container.decode(String.self, forKey: .name),
            institutionID: container.decodeIfPresent(UUID.self, forKey: .institutionID),
            type: container.decode(AccountType.self, forKey: .type),
            baseCurrency: container.decode(Currency.self, forKey: .baseCurrency),
            purpose: container.decode(AccountPurpose.self, forKey: .purpose),
            accessibility: container.decode(
                AccountAccessibility.self,
                forKey: .accessibility
            ),
            targetCashCeiling: container.decodeIfPresent(
                Money.self,
                forKey: .targetCashCeiling
            ),
            isArchived: container.decode(Bool.self, forKey: .isArchived)
        )
    }

    func archiving() throws -> Account {
        try Account(
            id: id,
            name: name,
            institutionID: institutionID,
            type: type,
            baseCurrency: baseCurrency,
            purpose: purpose,
            accessibility: accessibility,
            targetCashCeiling: targetCashCeiling,
            isArchived: true
        )
    }
}

public struct AccountTotal: Equatable, Sendable {
    public let value: Money
    public let includedAssetIDs: Set<UUID>
    public let missingValuationAssetIDs: Set<UUID>
    public let missingExchangeRateAssetIDs: Set<UUID>

    public var isComplete: Bool {
        missingValuationAssetIDs.isEmpty && missingExchangeRateAssetIDs.isEmpty
    }
}

public enum AccountTotalError: Error, Equatable, Sendable {
    case missingAccount(UUID)
}

func normalizedLedgerName(_ name: String) -> String {
    name.components(separatedBy: .whitespacesAndNewlines)
        .filter { !$0.isEmpty }
        .joined(separator: " ")
}

func ledgerNameComparisonKey(_ name: String) -> String {
    normalizedLedgerName(name).folding(
        options: [.caseInsensitive],
        locale: Locale(identifier: "en_US_POSIX")
    )
}

public extension LedgerSnapshot {
    func accountTotal(for accountID: UUID) throws -> AccountTotal {
        guard let account = accounts.first(where: { $0.id == accountID }) else {
            throw AccountTotalError.missingAccount(accountID)
        }
        var value = Money.zero(currency: account.baseCurrency)
        var included: Set<UUID> = []
        var missingValuation: Set<UUID> = []
        var missingExchangeRate: Set<UUID> = []
        for asset in portfolio.activeAssets where asset.accountID == accountID {
            guard let valuation = portfolio.latestValuation(for: asset.id) else {
                missingValuation.insert(asset.id)
                continue
            }
            do {
                let converted = try exchangeRateBook.convert(
                    valuation.value,
                    to: account.baseCurrency
                )
                value = try value.adding(converted)
                included.insert(asset.id)
            } catch ExchangeRateBookError.missingRate {
                missingExchangeRate.insert(asset.id)
            }
        }
        return AccountTotal(
            value: value,
            includedAssetIDs: included,
            missingValuationAssetIDs: missingValuation,
            missingExchangeRateAssetIDs: missingExchangeRate
        )
    }
}
