import Foundation
import Testing
@testable import Prism

@Suite("Deterministic Account insights")
struct AccountInsightsEngineTests {
    private let asOf = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("Concentration uses covered assets and exposes valuation and FX gaps")
    func concentrationAndCoverage() throws {
        let bank = try Institution(name: "招商银行")
        let broker = try Institution(name: "某证券")
        let savings = try makeAccount(
            name: "储蓄账户",
            institutionID: bank.id,
            type: .bank,
            purpose: .savingsGoal
        )
        let securities = try makeAccount(
            name: "证券账户",
            institutionID: broker.id,
            type: .securities,
            purpose: .investment,
            currency: .usd
        )
        let archivedAccount = try makeAccount(
            name: "历史账户",
            type: .cash,
            purpose: .other,
            isArchived: true
        )
        let bankCash = try makeAsset(name: "活期", accountID: savings.id)
        let stocks = try makeAsset(
            name: "股票",
            category: .stock,
            currency: .usd,
            accountID: securities.id
        )
        let unassigned = try makeAsset(name: "备用金")
        let missingValuation = try makeAsset(
            name: "待估值",
            category: .fund,
            accountID: savings.id
        )
        let missingRate = try makeAsset(
            name: "港币现金",
            currency: .hkd,
            accountID: savings.id
        )
        let archivedAsset = try makeAsset(
            name: "历史资产",
            accountID: archivedAccount.id,
            isArchived: true
        )
        let snapshot = try makeSnapshot(
            institutions: [bank, broker],
            accounts: [savings, securities, archivedAccount],
            assets: [
                bankCash, stocks, unassigned, missingValuation, missingRate, archivedAsset
            ],
            valuations: [
                try makeValuation(bankCash, amount: 600),
                try makeValuation(stocks, amount: 200),
                try makeValuation(unassigned, amount: 500),
                try makeValuation(missingRate, amount: 100),
                try makeValuation(archivedAsset, amount: 9_999)
            ],
            rates: [
                try ExchangeRate(
                    base: .usd,
                    quote: .cny,
                    rate: 7,
                    asOf: asOf,
                    source: "fixture"
                )
            ]
        )

        let result = try AccountInsightsEngine().concentration(in: snapshot)
        let expectedCoveredValue = try Money(2_500, currency: .cny)
        let expectedUnassignedValue = try Money(500, currency: .cny)

        #expect(result.coverage.activeAssetCount == 5)
        #expect(result.coverage.includedAssetIDs == [bankCash.id, stocks.id, unassigned.id])
        #expect(result.coverage.missingValuationAssetIDs == [missingValuation.id])
        #expect(result.coverage.missingExchangeRateAssetIDs == [missingRate.id])
        #expect(result.coverage.coveredValue == expectedCoveredValue)
        #expect(result.institutions.map(\.institutionID) == [broker.id, bank.id])
        #expect(result.institutions.map(\.valueShare.share) == [
            Decimal(string: "0.56"), Decimal(string: "0.24")
        ])
        #expect(result.accountTypes.map(\.accountType) == [.securities, .bank])
        #expect(result.accounts.map(\.accountID) == [securities.id, savings.id])
        #expect(result.unassignedAssets.value == expectedUnassignedValue)
        #expect(result.unassignedAssets.share == Decimal(string: "0.2"))
        #expect(result.accountsWithoutActiveInstitution.value == Money.zero(currency: .cny))
        #expect(result.accountsWithoutActiveInstitution.share == .zero)
    }

    @Test("Distribution counts active containers, empty Accounts, and Unassigned Assets")
    func distributionFacts() throws {
        let activeInstitution = try Institution(name: "活跃机构")
        let emptyInstitution = try Institution(name: "空机构")
        let archivedInstitution = try Institution(name: "归档机构", isArchived: true)
        let funded = try makeAccount(
            name: "有资产账户",
            institutionID: activeInstitution.id,
            type: .bank,
            purpose: .savingsGoal
        )
        let empty = try makeAccount(
            name: "空账户",
            institutionID: emptyInstitution.id,
            type: .bank,
            purpose: .emergencyReserve
        )
        let noActiveInstitution = try makeAccount(
            name: "无活跃机构账户",
            institutionID: archivedInstitution.id,
            type: .securities,
            purpose: .investment
        )
        let archivedAccount = try makeAccount(
            name: "归档账户",
            type: .cash,
            purpose: .other,
            isArchived: true
        )
        let fundedAsset = try makeAsset(name: "存款", accountID: funded.id)
        let noInstitutionAsset = try makeAsset(
            name: "基金",
            category: .fund,
            accountID: noActiveInstitution.id
        )
        let unassigned = try makeAsset(name: "未归属现金")
        let archivedAsset = try makeAsset(
            name: "归档资产",
            accountID: archivedAccount.id,
            isArchived: true
        )
        let snapshot = try makeSnapshot(
            institutions: [activeInstitution, emptyInstitution, archivedInstitution],
            accounts: [funded, empty, noActiveInstitution, archivedAccount],
            assets: [fundedAsset, noInstitutionAsset, unassigned, archivedAsset],
            valuations: [
                try makeValuation(fundedAsset, amount: 75),
                try makeValuation(noInstitutionAsset, amount: 25),
                try makeValuation(unassigned, amount: 100),
                try makeValuation(archivedAsset, amount: 1_000)
            ]
        )

        let result = try AccountInsightsEngine().distribution(in: snapshot)

        #expect(result.activeAccountCount == 3)
        #expect(result.activeInstitutionCount == 2)
        #expect(result.emptyAccountIDs == [empty.id])
        #expect(result.unassignedAssetCount == 1)
        #expect(result.accounts.map(\.accountID) == [funded.id, noActiveInstitution.id, empty.id])
        #expect(result.accounts.map(\.activeAssetCount) == [1, 1, 0])
        #expect(result.institutions.map(\.institutionID) == [
            activeInstitution.id, emptyInstitution.id
        ])
        #expect(result.institutions.map(\.activeAccountCount) == [1, 1])
        #expect(result.accountTypes.map(\.accountType) == [.bank, .securities])
        #expect(result.accountTypes.map(\.activeAccountCount) == [2, 1])
        #expect(result.purposes.map(\.purpose) == [
            .savingsGoal, .investment, .emergencyReserve
        ])
        #expect(result.accountsWithoutActiveInstitutionCount == 1)
        #expect(result.unassignedAssets.share == Decimal(string: "0.5"))
    }

    @Test("Cash Above Target requires a user ceiling and complete cash FX evidence")
    func cashTargetFacts() throws {
        let above = try makeAccount(
            name: "超过目标",
            type: .bank,
            purpose: .dailySpending,
            ceiling: 100
        )
        let incomplete = try makeAccount(
            name: "资料不完整",
            type: .bank,
            purpose: .emergencyReserve,
            currency: .usd,
            ceiling: 100
        )
        let notConfigured = try makeAccount(
            name: "未设置目标",
            type: .cash,
            purpose: .other
        )
        let within = try makeAccount(
            name: "目标以内",
            type: .cash,
            purpose: .savingsGoal,
            ceiling: 100
        )
        let aboveCash = try makeAsset(
            name: "美元现金",
            currency: .usd,
            accountID: above.id
        )
        let aboveFund = try makeAsset(
            name: "基金",
            category: .fund,
            accountID: above.id
        )
        let missingRateCash = try makeAsset(
            name: "港币现金",
            currency: .hkd,
            accountID: incomplete.id
        )
        let missingValuationCash = try makeAsset(
            name: "待估值现金",
            accountID: incomplete.id
        )
        let configuredCash = try makeAsset(name: "备用现金", accountID: notConfigured.id)
        let withinCash = try makeAsset(name: "日常现金", accountID: within.id)
        let snapshot = try makeSnapshot(
            accounts: [above, incomplete, notConfigured, within],
            assets: [
                aboveCash, aboveFund, missingRateCash, missingValuationCash,
                configuredCash, withinCash
            ],
            valuations: [
                try makeValuation(aboveCash, amount: 20),
                try makeValuation(aboveFund, amount: 60),
                try makeValuation(missingRateCash, amount: 50),
                try makeValuation(configuredCash, amount: 0),
                try makeValuation(withinCash, amount: 80)
            ],
            rates: [
                try ExchangeRate(
                    base: .usd,
                    quote: .cny,
                    rate: 7,
                    asOf: asOf,
                    source: "fixture"
                )
            ]
        )

        let positions = try AccountInsightsEngine().cashPositions(in: snapshot)
        let abovePosition = try #require(positions.first { $0.accountID == above.id })
        let incompletePosition = try #require(
            positions.first { $0.accountID == incomplete.id }
        )
        let notConfiguredPosition = try #require(
            positions.first { $0.accountID == notConfigured.id }
        )
        let withinPosition = try #require(positions.first { $0.accountID == within.id })

        #expect(abovePosition.cashValue == (try Money(140, currency: .cny)))
        #expect(abovePosition.cashShareOfCoveredAccountValue == Decimal(string: "0.7"))
        #expect(abovePosition.assessment == .aboveTarget(try Money(40, currency: .cny)))
        #expect(incompletePosition.assessment == .insufficientData)
        #expect(incompletePosition.missingValuationCashAssetIDs == [missingValuationCash.id])
        #expect(incompletePosition.missingExchangeRateCashAssetIDs == [missingRateCash.id])
        #expect(notConfiguredPosition.assessment == .notConfigured)
        #expect(notConfiguredPosition.activeCashAssetCount == 1)
        #expect(notConfiguredPosition.cashValue == Money.zero(currency: .cny))
        #expect(withinPosition.assessment == .withinTarget)
    }

    @Test("Maximum Account capacity remains deterministic without inventing thresholds")
    func maximumAccountCapacity() throws {
        let accounts = try (0..<LedgerSnapshot.maximumAccountCount).map { index in
            try makeAccount(
                name: "账户 \(index)",
                type: AccountType.allCases[index % AccountType.allCases.count],
                purpose: AccountPurpose.allCases[index % AccountPurpose.allCases.count]
            )
        }
        let forward = try makeSnapshot(accounts: accounts)
        let reversed = try makeSnapshot(accounts: Array(accounts.reversed()))

        let forwardResult = try AccountInsightsEngine().distribution(in: forward)
        let reversedResult = try AccountInsightsEngine().distribution(in: reversed)

        #expect(forwardResult == reversedResult)
        #expect(forwardResult.activeAccountCount == LedgerSnapshot.maximumAccountCount)
        #expect(forwardResult.emptyAccountIDs.count == LedgerSnapshot.maximumAccountCount)
        #expect(forwardResult.accounts.count == LedgerSnapshot.maximumAccountCount)
        #expect(forwardResult.accounts.allSatisfy { $0.valueShare.share == nil })
    }

    private func makeAccount(
        name: String,
        institutionID: UUID? = nil,
        type: AccountType,
        purpose: AccountPurpose,
        currency: Currency = .cny,
        ceiling: Decimal? = nil,
        isArchived: Bool = false
    ) throws -> Account {
        try Account(
            name: name,
            institutionID: institutionID,
            type: type,
            baseCurrency: currency,
            purpose: purpose,
            accessibility: .immediatelyAvailable,
            targetCashCeiling: try ceiling.map { try Money($0, currency: currency) },
            isArchived: isArchived
        )
    }

    private func makeAsset(
        name: String,
        category: AssetCategory = .cash,
        currency: Currency = .cny,
        accountID: UUID? = nil,
        isArchived: Bool = false
    ) throws -> Asset {
        try Asset(
            name: name,
            category: category,
            market: category == .stock ? .mainlandChina : .notApplicable,
            currency: currency,
            liquidity: .high,
            accountID: accountID,
            isArchived: isArchived
        )
    }

    private func makeValuation(_ asset: Asset, amount: Decimal) throws -> Valuation {
        try Valuation(
            assetID: asset.id,
            value: Money(amount, currency: asset.currency),
            asOf: asOf,
            source: "fixture",
            method: .manual
        )
    }

    private func makeSnapshot(
        institutions: [Institution] = [],
        accounts: [Account] = [],
        assets: [Asset] = [],
        valuations: [Valuation] = [],
        rates: [ExchangeRate] = []
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: assets, valuations: valuations),
            exchangeRateBook: ExchangeRateBook(rates: rates, snapshotDate: asOf),
            reportingCurrency: .cny,
            institutions: institutions,
            accounts: accounts,
            revision: 0,
            updatedAt: asOf
        )
    }
}
