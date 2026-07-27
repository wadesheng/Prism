import Foundation

enum PreviewData {
    enum Error: Swift.Error {
        case invalidIdentifier
    }

    static func sampleSnapshot() throws -> LedgerSnapshot {
        let date = Date(timeIntervalSince1970: 1_767_225_600)
        guard let cashID = UUID(
            uuidString: "11111111-1111-1111-1111-111111111111"
        ), let stockID = UUID(
            uuidString: "22222222-2222-2222-2222-222222222222"
        ), let previewRate = Decimal(string: "7.18") else {
            throw Error.invalidIdentifier
        }
        let cash = try Asset(
            id: cashID,
            name: "日常现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let stock = try Asset(
            id: stockID,
            name: "全球指数基金",
            category: .fund,
            market: .unitedStates,
            currency: .usd,
            liquidity: .medium,
            quantity: 120,
            costBasis: Money(16_000, currency: .usd)
        )
        let valuations = [
            try Valuation(
                assetID: cashID,
                value: Money(86_000, currency: .cny),
                asOf: date,
                source: "预览",
                method: .manual
            ),
            try Valuation(
                assetID: stockID,
                value: Money(21_500, currency: .usd),
                asOf: date,
                source: "预览",
                method: .marketPrice
            ),
        ]
        let liability = try Liability(
            name: "信用卡",
            kind: .creditCard,
            balance: Money(8_600, currency: .cny),
            annualInterestRate: 0
        )
        let rate = try ExchangeRate(
            base: .usd,
            quote: .cny,
            rate: previewRate,
            asOf: date,
            source: "预览"
        )
        return try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [cash, stock],
                liabilities: [liability],
                valuations: valuations
            ),
            exchangeRateBook: ExchangeRateBook(
                rates: [rate],
                snapshotDate: date
            ),
            reportingCurrency: .cny,
            revision: 1,
            updatedAt: date
        )
    }
}
