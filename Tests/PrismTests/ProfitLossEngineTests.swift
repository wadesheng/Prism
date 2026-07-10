import Foundation
import Testing
@testable import Prism

private func pnlDecimal(_ value: String) throws -> Decimal {
    try #require(Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")))
}

private func pnlMoney(_ value: String, currency: Currency = .cny) throws -> Money {
    try Money(pnlDecimal(value), currency: currency)
}

private func pnlDate(_ year: Int, _ month: Int, _ day: Int) throws -> FinancialDate {
    try FinancialDate(year: year, month: month, day: day)
}

private func pnlInstant(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return try #require(calendar.date(from: DateComponents(year: year, month: month, day: day)))
}

private func pnlAsset(
    id: UUID,
    quantity: String?,
    costBasis: String? = nil,
    currency: Currency = .cny
) throws -> Asset {
    try Asset(
        id: id,
        name: "测试持仓",
        category: .stock,
        market: .mainlandChina,
        currency: currency,
        liquidity: .high,
        quantity: try quantity.map(pnlDecimal),
        costBasis: try costBasis.map { try pnlMoney($0, currency: currency) }
    )
}

private func pnlValuation(
    assetID: UUID,
    value: String,
    date: Date,
    currency: Currency = .cny
) throws -> Valuation {
    try Valuation(
        assetID: assetID,
        value: pnlMoney(value, currency: currency),
        asOf: date,
        source: "manual-test",
        method: .manual
    )
}

private func pnlTransaction(
    id: UUID = UUID(),
    assetID: UUID,
    date: FinancialDate,
    order: UInt32,
    kind: PositionTransactionKind
) throws -> PositionTransaction {
    try PositionTransaction(
        id: id,
        assetID: assetID,
        tradeDate: date,
        sameDayOrder: order,
        kind: kind
    )
}

private func requireProfitLossMoney(_ value: ProfitLossMoneyValue) throws -> Money {
    guard case let .available(money) = value else {
        Issue.record("Expected an available profit/loss value")
        return .zero(currency: .cny)
    }
    return money
}

private func requireProfitLossUnavailable(
    _ value: ProfitLossMoneyValue
) throws -> ProfitLossUnavailableReason {
    guard case let .unavailable(reason) = value else {
        Issue.record("Expected an unavailable profit/loss value")
        return .incompleteTransactionHistory
    }
    return reason
}

@Suite("Profit and loss engine")
struct ProfitLossEngineTests {
    private let assetID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
    private let otherAssetID = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!

    @Test("Transactions validate quantities, money and currencies through init and Codable")
    func transactionValidation() throws {
        let date = try pnlDate(2026, 1, 1)

        #expect(throws: PositionTransactionError.invalidQuantity) {
            try pnlTransaction(
                assetID: assetID,
                date: date,
                order: 0,
                kind: .buy(
                    quantity: .zero,
                    grossAmount: pnlMoney("100"),
                    fee: pnlMoney("1")
                )
            )
        }
        #expect(throws: PositionTransactionError.invalidGrossAmount) {
            try pnlTransaction(
                assetID: assetID,
                date: date,
                order: 0,
                kind: .buy(
                    quantity: 1,
                    grossAmount: pnlMoney("0"),
                    fee: pnlMoney("0")
                )
            )
        }
        #expect(throws: PositionTransactionError.invalidFee) {
            try pnlTransaction(
                assetID: assetID,
                date: date,
                order: 0,
                kind: .fee(amount: pnlMoney("0"))
            )
        }
        #expect(throws: PositionTransactionError.currencyMismatch(expected: .cny, actual: .usd)) {
            try pnlTransaction(
                assetID: assetID,
                date: date,
                order: 0,
                kind: .sell(
                    quantity: 1,
                    grossAmount: pnlMoney("1"),
                    fee: pnlMoney("1", currency: .usd)
                )
            )
        }

        let valid = try pnlTransaction(
            assetID: assetID,
            date: date,
            order: 0,
            kind: .sell(
                quantity: 1,
                grossAmount: pnlMoney("0"),
                fee: pnlMoney("1")
            )
        )
        let encoded = try JSONEncoder().encode(valid)
        #expect(try JSONDecoder().decode(PositionTransaction.self, from: encoded) == valid)

        var object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        var kind = try #require(object["kind"] as? [String: Any])
        kind["quantity"] = 0
        object["kind"] = kind
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                PositionTransaction.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }
    }

    @Test("Average-cost golden fixture includes fees in realized and unrealized P&L")
    func averageCostGolden() throws {
        let buyOne = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 1),
            order: 0,
            kind: .buy(
                quantity: 10,
                grossAmount: pnlMoney("1000"),
                fee: pnlMoney("10")
            )
        )
        let buyTwo = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 2),
            order: 0,
            kind: .buy(
                quantity: 10,
                grossAmount: pnlMoney("1200"),
                fee: pnlMoney("12")
            )
        )
        let sell = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 3),
            order: 0,
            kind: .sell(
                quantity: 8,
                grossAmount: pnlMoney("1040"),
                fee: pnlMoney("8")
            )
        )
        let fee = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 4),
            order: 0,
            kind: .fee(amount: pnlMoney("5"))
        )
        let asset = try pnlAsset(id: assetID, quantity: "12")
        let valuation = try pnlValuation(
            assetID: assetID,
            value: "1560",
            date: pnlInstant(2026, 1, 5)
        )

        let result = ProfitLossEngine().analyze(
            asset: asset,
            historyCoverage: .completeFromInception,
            transactions: [fee, sell, buyTwo, buyOne],
            currentValuation: valuation
        )

        #expect(result.orderedTransactions == [buyOne, buyTwo, sell, fee])
        #expect(result.remainingQuantity == Decimal(12))
        #expect(result.remainingCostBasis == (try pnlMoney("1333.20")))
        #expect(try requireProfitLossMoney(result.costOfQuantitySold) == pnlMoney("888.80"))
        #expect(try requireProfitLossMoney(result.realizedProfitLoss) == pnlMoney("138.20"))
        #expect(try requireProfitLossMoney(result.unrealizedProfitLoss) == pnlMoney("226.80"))
        #expect(try requireProfitLossMoney(result.totalProfitLoss) == pnlMoney("365.00"))
        #expect(result.formulaVersion == "profit-loss-v1")
        #expect(result.costBasisPolicy == .analyticsAverageCostV1)
        #expect(!result.costBasisPolicy.isSuitableForTaxReporting)
    }

    @Test("Transaction input order never changes a valid result")
    func inputOrderIndependence() throws {
        let buy = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 1),
            order: 0,
            kind: .buy(quantity: 2, grossAmount: pnlMoney("20"), fee: pnlMoney("0"))
        )
        let sell = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 2),
            order: 0,
            kind: .sell(quantity: 1, grossAmount: pnlMoney("12"), fee: pnlMoney("0"))
        )
        let asset = try pnlAsset(id: assetID, quantity: "1")
        let valuation = try pnlValuation(
            assetID: assetID,
            value: "11",
            date: pnlInstant(2026, 1, 3)
        )

        let forward = ProfitLossEngine().analyze(
            asset: asset,
            historyCoverage: .completeFromInception,
            transactions: [buy, sell],
            currentValuation: valuation
        )
        let reverse = ProfitLossEngine().analyze(
            asset: asset,
            historyCoverage: .completeFromInception,
            transactions: [sell, buy],
            currentValuation: valuation
        )
        #expect(forward == reverse)
    }

    @Test("Successful average-cost paths are currency-generic for HKD and USD")
    func supportedCurrencyPaths() throws {
        for currency in [Currency.hkd, .usd] {
            let buy = try pnlTransaction(
                assetID: assetID,
                date: pnlDate(2026, 1, 1),
                order: 0,
                kind: .buy(
                    quantity: 1,
                    grossAmount: pnlMoney("10", currency: currency),
                    fee: pnlMoney("0", currency: currency)
                )
            )
            let result = ProfitLossEngine().analyze(
                asset: try pnlAsset(id: assetID, quantity: "1", currency: currency),
                historyCoverage: .completeFromInception,
                transactions: [buy],
                currentValuation: try pnlValuation(
                    assetID: assetID,
                    value: "12",
                    date: pnlInstant(2026, 1, 2),
                    currency: currency
                )
            )

            #expect(
                try requireProfitLossMoney(result.unrealizedProfitLoss)
                    == pnlMoney("2", currency: currency)
            )
        }
    }

    @Test("Explicit same-day order controls whether a sell overshoots the position")
    func sameDayOrderControlsOversell() throws {
        let date = try pnlDate(2026, 1, 1)
        let sellFirst = try pnlTransaction(
            assetID: assetID,
            date: date,
            order: 0,
            kind: .sell(quantity: 1, grossAmount: pnlMoney("10"), fee: pnlMoney("0"))
        )
        let buySecond = try pnlTransaction(
            assetID: assetID,
            date: date,
            order: 1,
            kind: .buy(quantity: 1, grossAmount: pnlMoney("8"), fee: pnlMoney("0"))
        )
        let asset = try pnlAsset(id: assetID, quantity: "0")
        let result = ProfitLossEngine().analyze(
            asset: asset,
            historyCoverage: .completeFromInception,
            transactions: [buySecond, sellFirst],
            currentValuation: nil
        )

        #expect(
            try requireProfitLossUnavailable(result.realizedProfitLoss)
                == .oversell(transactionID: sellFirst.id, available: .zero, attempted: 1)
        )
    }

    @Test("Duplicate IDs and duplicate business order are rejected deterministically")
    func duplicateTransactions() throws {
        let sharedID = UUID(uuidString: "20000000-0000-0000-0000-000000000001")!
        let date = try pnlDate(2026, 1, 1)
        let first = try pnlTransaction(
            id: sharedID,
            assetID: assetID,
            date: date,
            order: 0,
            kind: .buy(quantity: 1, grossAmount: pnlMoney("1"), fee: pnlMoney("0"))
        )
        let repeatedID = try pnlTransaction(
            id: sharedID,
            assetID: assetID,
            date: try pnlDate(2026, 1, 2),
            order: 0,
            kind: .buy(quantity: 1, grossAmount: pnlMoney("1"), fee: pnlMoney("0"))
        )
        let repeatedOrder = try pnlTransaction(
            assetID: assetID,
            date: date,
            order: 0,
            kind: .buy(quantity: 1, grossAmount: pnlMoney("1"), fee: pnlMoney("0"))
        )
        let asset = try pnlAsset(id: assetID, quantity: "2")
        let engine = ProfitLossEngine()

        let duplicateID = engine.analyze(
            asset: asset,
            historyCoverage: .completeFromInception,
            transactions: [first, repeatedID],
            currentValuation: nil
        )
        #expect(
            try requireProfitLossUnavailable(duplicateID.realizedProfitLoss)
                == .duplicateTransactionID(sharedID)
        )

        let duplicateOrder = engine.analyze(
            asset: asset,
            historyCoverage: .completeFromInception,
            transactions: [repeatedOrder, first],
            currentValuation: nil
        )
        #expect(
            try requireProfitLossUnavailable(duplicateOrder.realizedProfitLoss)
                == .duplicateTransactionOrder(date: date, sameDayOrder: 0)
        )
    }

    @Test("Complete history rejects wrong asset and wrong transaction currency")
    func transactionIdentityValidation() throws {
        let wrongAsset = try pnlTransaction(
            assetID: otherAssetID,
            date: pnlDate(2026, 1, 1),
            order: 0,
            kind: .buy(quantity: 1, grossAmount: pnlMoney("1"), fee: pnlMoney("0"))
        )
        let wrongCurrency = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 1),
            order: 0,
            kind: .buy(
                quantity: 1,
                grossAmount: pnlMoney("1", currency: .usd),
                fee: pnlMoney("0", currency: .usd)
            )
        )
        let asset = try pnlAsset(id: assetID, quantity: "1")
        let engine = ProfitLossEngine()

        let assetMismatch = engine.analyze(
            asset: asset,
            historyCoverage: .completeFromInception,
            transactions: [wrongAsset],
            currentValuation: nil
        )
        #expect(
            try requireProfitLossUnavailable(assetMismatch.realizedProfitLoss)
                == .transactionAssetMismatch(
                    transactionID: wrongAsset.id,
                    expected: assetID,
                    actual: otherAssetID
                )
        )

        let currencyMismatch = engine.analyze(
            asset: asset,
            historyCoverage: .completeFromInception,
            transactions: [wrongCurrency],
            currentValuation: nil
        )
        #expect(
            try requireProfitLossUnavailable(currencyMismatch.realizedProfitLoss)
                == .currencyMismatch(
                    transactionID: wrongCurrency.id,
                    expected: .cny,
                    actual: .usd
                )
        )
    }

    @Test("Incomplete history uses recorded cost only for unrealized P&L")
    func incompleteHistoryIsHonest() throws {
        let asset = try pnlAsset(id: assetID, quantity: "10", costBasis: "100")
        let valuation = try pnlValuation(
            assetID: assetID,
            value: "130",
            date: pnlInstant(2026, 1, 2)
        )
        let partialTransaction = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 1),
            order: 0,
            kind: .buy(quantity: 1, grossAmount: pnlMoney("5"), fee: pnlMoney("0"))
        )
        let partialSale = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 1),
            order: 1,
            kind: .sell(quantity: 1, grossAmount: pnlMoney("10"), fee: pnlMoney("1"))
        )
        let result = ProfitLossEngine().analyze(
            asset: asset,
            historyCoverage: .incomplete,
            transactions: [partialSale, partialTransaction],
            currentValuation: valuation
        )

        #expect(result.remainingQuantity == Decimal(10))
        #expect(result.remainingCostBasis == (try pnlMoney("100")))
        #expect(try requireProfitLossMoney(result.unrealizedProfitLoss) == pnlMoney("30"))
        #expect(
            try requireProfitLossUnavailable(result.realizedProfitLoss)
                == .incompleteTransactionHistory
        )
        #expect(
            try requireProfitLossUnavailable(result.costOfQuantitySold)
                == .incompleteTransactionHistory
        )
        #expect(
            try requireProfitLossUnavailable(result.totalProfitLoss)
                == .incompleteTransactionHistory
        )
    }

    @Test("Incomplete history still validates known transaction facts and valuation timing")
    func incompleteHistoryValidatesKnownFacts() throws {
        let asset = try pnlAsset(id: assetID, quantity: "1", costBasis: "10")
        let wrongAsset = try pnlTransaction(
            assetID: otherAssetID,
            date: pnlDate(2026, 2, 1),
            order: 0,
            kind: .buy(quantity: 1, grossAmount: pnlMoney("10"), fee: pnlMoney("0"))
        )
        let wrongResult = ProfitLossEngine().analyze(
            asset: asset,
            historyCoverage: .incomplete,
            transactions: [wrongAsset],
            currentValuation: try pnlValuation(
                assetID: assetID,
                value: "12",
                date: pnlInstant(2026, 2, 2)
            )
        )
        #expect(
            try requireProfitLossUnavailable(wrongResult.unrealizedProfitLoss)
                == .transactionAssetMismatch(
                    transactionID: wrongAsset.id,
                    expected: assetID,
                    actual: otherAssetID
                )
        )

        let sharedID = UUID(uuidString: "30000000-0000-0000-0000-000000000001")!
        let first = try pnlTransaction(
            id: sharedID,
            assetID: assetID,
            date: pnlDate(2026, 2, 1),
            order: 0,
            kind: .buy(quantity: 1, grossAmount: pnlMoney("10"), fee: pnlMoney("0"))
        )
        let duplicate = try pnlTransaction(
            id: sharedID,
            assetID: assetID,
            date: pnlDate(2026, 2, 2),
            order: 0,
            kind: .sell(quantity: 1, grossAmount: pnlMoney("11"), fee: pnlMoney("0"))
        )
        let duplicateResult = ProfitLossEngine().analyze(
            asset: asset,
            historyCoverage: .incomplete,
            transactions: [first, duplicate],
            currentValuation: try pnlValuation(
                assetID: assetID,
                value: "12",
                date: pnlInstant(2026, 2, 3)
            )
        )
        #expect(
            try requireProfitLossUnavailable(duplicateResult.unrealizedProfitLoss)
                == .duplicateTransactionID(sharedID)
        )

        let staleResult = ProfitLossEngine().analyze(
            asset: asset,
            historyCoverage: .incomplete,
            transactions: [first],
            currentValuation: try pnlValuation(
                assetID: assetID,
                value: "12",
                date: pnlInstant(2026, 1, 31)
            )
        )
        #expect(
            try requireProfitLossUnavailable(staleResult.unrealizedProfitLoss)
                == .valuationPredatesLatestTransaction
        )
    }

    @Test("Incomplete zero position rejects a positive recorded cost basis")
    func incompleteClosedPositionConsistency() throws {
        let result = ProfitLossEngine().analyze(
            asset: try pnlAsset(id: assetID, quantity: "0", costBasis: "1"),
            historyCoverage: .incomplete,
            transactions: [],
            currentValuation: try pnlValuation(
                assetID: assetID,
                value: "0",
                date: pnlInstant(2026, 1, 1)
            )
        )

        #expect(
            try requireProfitLossUnavailable(result.unrealizedProfitLoss)
                == .inconsistentRecordedPosition
        )
    }

    @Test("Complete empty history is valid only for an empty recorded position")
    func completeEmptyHistory() throws {
        let empty = ProfitLossEngine().analyze(
            asset: try pnlAsset(id: assetID, quantity: "0"),
            historyCoverage: .completeFromInception,
            transactions: [],
            currentValuation: nil
        )
        #expect(empty.remainingQuantity == .zero)
        #expect(try requireProfitLossMoney(empty.realizedProfitLoss) == pnlMoney("0"))
        #expect(try requireProfitLossMoney(empty.unrealizedProfitLoss) == pnlMoney("0"))

        let unexplained = ProfitLossEngine().analyze(
            asset: try pnlAsset(id: assetID, quantity: "1"),
            historyCoverage: .completeFromInception,
            transactions: [],
            currentValuation: nil
        )
        #expect(
            try requireProfitLossUnavailable(unexplained.realizedProfitLoss)
                == .missingTransactionHistory
        )
    }

    @Test("Oversells and recorded quantity mismatches remain explicit")
    func quantityFailures() throws {
        let buy = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 1),
            order: 0,
            kind: .buy(quantity: 1, grossAmount: pnlMoney("10"), fee: pnlMoney("0"))
        )
        let oversell = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 2),
            order: 0,
            kind: .sell(quantity: 2, grossAmount: pnlMoney("20"), fee: pnlMoney("0"))
        )
        let engine = ProfitLossEngine()

        let tooLarge = engine.analyze(
            asset: try pnlAsset(id: assetID, quantity: "0"),
            historyCoverage: .completeFromInception,
            transactions: [buy, oversell],
            currentValuation: nil
        )
        #expect(
            try requireProfitLossUnavailable(tooLarge.realizedProfitLoss)
                == .oversell(transactionID: oversell.id, available: 1, attempted: 2)
        )

        let mismatch = engine.analyze(
            asset: try pnlAsset(id: assetID, quantity: "2"),
            historyCoverage: .completeFromInception,
            transactions: [buy],
            currentValuation: nil
        )
        #expect(
            try requireProfitLossUnavailable(mismatch.realizedProfitLoss)
                == .quantityMismatch(recorded: 2, calculated: 1)
        )
    }

    @Test("A full sale assigns every remaining cent of cost basis")
    func fullSaleClearsCost() throws {
        let buy = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 1),
            order: 0,
            kind: .buy(quantity: 3, grossAmount: pnlMoney("10"), fee: pnlMoney("0"))
        )
        let partial = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 2),
            order: 0,
            kind: .sell(quantity: 1, grossAmount: pnlMoney("4"), fee: pnlMoney("0"))
        )
        let final = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 3),
            order: 0,
            kind: .sell(quantity: 2, grossAmount: pnlMoney("8"), fee: pnlMoney("0"))
        )
        let result = ProfitLossEngine().analyze(
            asset: try pnlAsset(id: assetID, quantity: "0"),
            historyCoverage: .completeFromInception,
            transactions: [buy, partial, final],
            currentValuation: nil
        )

        #expect(result.remainingQuantity == .zero)
        #expect(result.remainingCostBasis == (try pnlMoney("0")))
        #expect(try requireProfitLossMoney(result.costOfQuantitySold) == pnlMoney("10"))
    }

    @Test("Average-cost allocation uses bankers rounding at half a minor unit")
    func averageCostBankersRounding() throws {
        func allocatedCost(for gross: String) throws -> Money {
            let buy = try pnlTransaction(
                assetID: assetID,
                date: pnlDate(2026, 1, 1),
                order: 0,
                kind: .buy(quantity: 2, grossAmount: pnlMoney(gross), fee: pnlMoney("0"))
            )
            let sell = try pnlTransaction(
                assetID: assetID,
                date: pnlDate(2026, 1, 2),
                order: 0,
                kind: .sell(quantity: 1, grossAmount: pnlMoney("0"), fee: pnlMoney("0"))
            )
            let result = ProfitLossEngine().analyze(
                asset: try pnlAsset(id: assetID, quantity: "1"),
                historyCoverage: .completeFromInception,
                transactions: [buy, sell],
                currentValuation: nil
            )
            return try requireProfitLossMoney(result.costOfQuantitySold)
        }

        #expect(try allocatedCost(for: "0.01") == pnlMoney("0.00"))
        #expect(try allocatedCost(for: "0.03") == pnlMoney("0.02"))
    }

    @Test("Money overflow becomes a typed unavailable calculation")
    func calculationOverflow() throws {
        let maximum = try Money(Decimal.greatestFiniteMagnitude, currency: .usd)
        let first = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 1),
            order: 0,
            kind: .buy(quantity: 1, grossAmount: maximum, fee: .zero(currency: .usd))
        )
        let second = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 2),
            order: 0,
            kind: .buy(quantity: 1, grossAmount: maximum, fee: .zero(currency: .usd))
        )
        let result = ProfitLossEngine().analyze(
            asset: try pnlAsset(id: assetID, quantity: "2", currency: .usd),
            historyCoverage: .completeFromInception,
            transactions: [first, second],
            currentValuation: nil
        )

        #expect(
            try requireProfitLossUnavailable(result.realizedProfitLoss)
                == .calculation(.overflow)
        )
    }

    @Test("Missing valuation leaves tracked realized P&L available")
    func missingValuationIsPartial() throws {
        let buy = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 1),
            order: 0,
            kind: .buy(quantity: 1, grossAmount: pnlMoney("10"), fee: pnlMoney("0"))
        )
        let result = ProfitLossEngine().analyze(
            asset: try pnlAsset(id: assetID, quantity: "1"),
            historyCoverage: .completeFromInception,
            transactions: [buy],
            currentValuation: nil
        )

        #expect(try requireProfitLossMoney(result.realizedProfitLoss) == pnlMoney("0"))
        #expect(
            try requireProfitLossUnavailable(result.unrealizedProfitLoss)
                == .missingCurrentValuation
        )
        #expect(
            try requireProfitLossUnavailable(result.totalProfitLoss)
                == .missingCurrentValuation
        )
        let encoded = try JSONEncoder().encode(result)
        #expect(try JSONDecoder().decode(ProfitLossResult.self, from: encoded) == result)
    }

    @Test("Valuation identity, currency, date and closed-position value are validated")
    func valuationValidation() throws {
        let buy = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 2, 1),
            order: 0,
            kind: .buy(quantity: 1, grossAmount: pnlMoney("10"), fee: pnlMoney("0"))
        )
        let openAsset = try pnlAsset(id: assetID, quantity: "1")
        let engine = ProfitLossEngine()

        let wrongAsset = engine.analyze(
            asset: openAsset,
            historyCoverage: .completeFromInception,
            transactions: [buy],
            currentValuation: try pnlValuation(
                assetID: otherAssetID,
                value: "10",
                date: pnlInstant(2026, 2, 2)
            )
        )
        #expect(
            try requireProfitLossUnavailable(wrongAsset.unrealizedProfitLoss)
                == .valuationAssetMismatch(expected: assetID, actual: otherAssetID)
        )

        let wrongCurrency = engine.analyze(
            asset: openAsset,
            historyCoverage: .completeFromInception,
            transactions: [buy],
            currentValuation: try pnlValuation(
                assetID: assetID,
                value: "10",
                date: pnlInstant(2026, 2, 2),
                currency: .usd
            )
        )
        #expect(
            try requireProfitLossUnavailable(wrongCurrency.unrealizedProfitLoss)
                == .valuationCurrencyMismatch(expected: .cny, actual: .usd)
        )

        let stale = engine.analyze(
            asset: openAsset,
            historyCoverage: .completeFromInception,
            transactions: [buy],
            currentValuation: try pnlValuation(
                assetID: assetID,
                value: "10",
                date: pnlInstant(2026, 1, 31)
            )
        )
        #expect(
            try requireProfitLossUnavailable(stale.unrealizedProfitLoss)
                == .valuationPredatesLatestTransaction
        )

        let negativeValue = engine.analyze(
            asset: openAsset,
            historyCoverage: .completeFromInception,
            transactions: [buy],
            currentValuation: try pnlValuation(
                assetID: assetID,
                value: "-1",
                date: pnlInstant(2026, 2, 2)
            )
        )
        #expect(
            try requireProfitLossUnavailable(negativeValue.unrealizedProfitLoss)
                == .invalidCurrentValuationValue
        )

        let closed = engine.analyze(
            asset: try pnlAsset(id: assetID, quantity: "0"),
            historyCoverage: .completeFromInception,
            transactions: [],
            currentValuation: try pnlValuation(
                assetID: assetID,
                value: "1",
                date: pnlInstant(2026, 2, 2)
            )
        )
        #expect(
            try requireProfitLossUnavailable(closed.unrealizedProfitLoss)
                == .nonZeroValuationForClosedPosition
        )
    }

    @Test("Profit and loss result round-trips and rejects derived-field tampering")
    func resultCodableValidation() throws {
        let buy = try pnlTransaction(
            assetID: assetID,
            date: pnlDate(2026, 1, 1),
            order: 0,
            kind: .buy(quantity: 1, grossAmount: pnlMoney("10"), fee: pnlMoney("0"))
        )
        let result = ProfitLossEngine().analyze(
            asset: try pnlAsset(id: assetID, quantity: "1"),
            historyCoverage: .completeFromInception,
            transactions: [buy],
            currentValuation: try pnlValuation(
                assetID: assetID,
                value: "12",
                date: pnlInstant(2026, 1, 2)
            )
        )
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let encoded = try encoder.encode(result)
        #expect(try decoder.decode(ProfitLossResult.self, from: encoded) == result)

        var formula = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        formula["formulaVersion"] = "tampered"
        #expect(throws: (any Error).self) {
            try decoder.decode(
                ProfitLossResult.self,
                from: JSONSerialization.data(withJSONObject: formula)
            )
        }

        var realized = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        var realizedValue = try #require(realized["realizedProfitLoss"] as? [String: Any])
        var money = try #require(realizedValue["money"] as? [String: Any])
        money["amount"] = 999
        realizedValue["money"] = money
        realized["realizedProfitLoss"] = realizedValue
        #expect(throws: (any Error).self) {
            try decoder.decode(
                ProfitLossResult.self,
                from: JSONSerialization.data(withJSONObject: realized)
            )
        }
    }
}
