import Foundation
import Observation

public struct StockPositionCreationInput:
    Equatable, Sendable {
    public let quantity: String
    public let averageCostPerShare: String
    public let accountID: UUID?
    public let manualUnitPrice: String
    public let manualValuationDate: Date?
    public let manualValuationSource: String

    public init(
        quantity: String,
        averageCostPerShare: String = "",
        accountID: UUID?,
        manualUnitPrice: String = "",
        manualValuationDate: Date? = nil,
        manualValuationSource: String = ""
    ) {
        self.quantity = quantity
        self.averageCostPerShare =
            averageCostPerShare
        self.accountID = accountID
        self.manualUnitPrice =
            manualUnitPrice
        self.manualValuationDate =
            manualValuationDate
        self.manualValuationSource =
            manualValuationSource
    }
}

@MainActor
@Observable
final class StockPositionCreationController {
    let store: AppStore
    private(set) var matches:
        [ListedCompanyStock] = []
    private(set) var confirmedSecurity:
        ListedCompanyStock?
    private(set) var quote: MarketQuote?
    private(set) var lastErrorMessage: String?
    private(set) var isSearching = false
    private(set) var isConfirming = false
    private(set) var isSaving = false

    @ObservationIgnored
    private let directoryProvider:
        any SecurityDirectoryProvider
    @ObservationIgnored
    private let quoteProvider:
        any QuoteProvider
    @ObservationIgnored
    private let clock: any AppClock
    @ObservationIgnored
    private var confirmationGeneration:
        UInt64 = 0

    init(
        store: AppStore,
        directoryProvider:
            any SecurityDirectoryProvider,
        quoteProvider: any QuoteProvider,
        clock: any AppClock = SystemAppClock()
    ) {
        self.store = store
        self.directoryProvider =
            directoryProvider
        self.quoteProvider = quoteProvider
        self.clock = clock
    }

    func search(
        market: Market,
        exactCode: String
    ) async {
        guard !isSearching, !isSaving else {
            return
        }
        isSearching = true
        confirmationGeneration &+= 1
        isConfirming = false
        defer { isSearching = false }
        matches = []
        confirmedSecurity = nil
        quote = nil
        lastErrorMessage = nil
        do {
            let response =
                try await ProviderContract
                    .companyStocks(
                        from:
                            directoryProvider,
                        matchingExact:
                            exactCode,
                        in: market
                    )
            guard !response.isEmpty else {
                lastErrorMessage =
                    "没有找到匹配的公司股票。"
                return
            }
            matches = response
        } catch {
            lastErrorMessage =
                Self.message(for: error)
        }
    }

    func clearSelection() {
        guard !isSearching, !isSaving else { return }
        confirmationGeneration &+= 1
        isConfirming = false
        matches = []
        confirmedSecurity = nil
        quote = nil
        lastErrorMessage = nil
    }

    func confirm(
        _ security: ListedCompanyStock
    ) async {
        guard matches.contains(security),
              !isSearching, !isSaving
        else {
            lastErrorMessage =
                "请先查询并选择有效的公司股票。"
            return
        }
        confirmedSecurity = security
        quote = nil
        lastErrorMessage = nil
        confirmationGeneration &+= 1
        let generation =
            confirmationGeneration
        isConfirming = true
        defer {
            if generation
                == confirmationGeneration {
                isConfirming = false
            }
        }
        do {
            let resolvedQuote =
                try await ProviderContract.quotes(
                    from: quoteProvider,
                    for: [
                        security.instrument
                    ]
                ).first
            guard generation
                    == confirmationGeneration,
                  confirmedSecurity
                    == security else {
                return
            }
            guard resolvedQuote?
                    .instrument
                    == security.instrument else {
                lastErrorMessage =
                    "报价与已确认股票不匹配。"
                return
            }
            quote = resolvedQuote
        } catch {
            guard generation
                    == confirmationGeneration,
                  confirmedSecurity
                    == security else {
                return
            }
            lastErrorMessage =
                "股票已确认，但报价暂不可用。"
        }
    }

    func save(
        _ input: StockPositionCreationInput
    ) async -> Bool {
        guard !isSaving,
              !isConfirming,
              let confirmedSecurity
        else {
            lastErrorMessage =
                "请先确认有效的公司股票。"
            return false
        }
        if let quote,
           quote.instrument
            != confirmedSecurity.instrument {
            lastErrorMessage =
                "报价与已确认股票不匹配，请重新确认。"
            return false
        }
        guard let quantity =
                Self.positiveInteger(
                    input.quantity
                )
        else {
            lastErrorMessage =
                "持有数量必须是大于零的整数。"
            return false
        }
        let averageCost:
            Decimal?
        do {
            averageCost =
                try Self.optionalNonnegativeDecimal(
                    input
                        .averageCostPerShare
                )
        } catch {
            lastErrorMessage =
                "每股平均成本必须是非负数字。"
            return false
        }
        do {
            let totalCost =
                try averageCost.map {
                    try Money(
                        $0,
                        currency:
                            confirmedSecurity
                            .instrument.currency
                    ).multiplied(
                        by: quantity
                    )
                }
            let asset = try Asset(
                name:
                    confirmedSecurity
                    .officialName,
                category: .stock,
                market:
                    confirmedSecurity
                    .instrument.market,
                currency:
                    confirmedSecurity
                    .instrument.currency,
                liquidity: .high,
                instrumentIdentifier:
                    confirmedSecurity
                    .instrument,
                quantity: quantity,
                costBasis: totalCost,
                accountID: input.accountID
            )
            let valuation: Valuation
            if let quote {
                valuation = try Valuation(
                    assetID: asset.id,
                    value:
                        try quote.price
                        .multiplied(
                            by: quantity
                        ),
                    asOf: quote.marketTime,
                    source:
                        quote.provenance
                            .sourceName,
                    method: .marketPrice
                )
            } else {
                guard let manualPrice =
                        try Self
                        .positiveDecimal(
                            input
                                .manualUnitPrice
                        ),
                      let valuationDate =
                        input
                        .manualValuationDate,
                      valuationDate
                        <= clock.now()
                else {
                    lastErrorMessage =
                        "报价不可用时，请填写正数手工单价和有效估值日期。"
                    return false
                }
                let source =
                    input
                    .manualValuationSource
                    .trimmingCharacters(
                        in:
                            .whitespacesAndNewlines
                    )
                guard !source.isEmpty else {
                    lastErrorMessage =
                        "请输入手工估值来源。"
                    return false
                }
                valuation = try Valuation(
                    assetID: asset.id,
                    value:
                        try Money(
                            manualPrice,
                            currency:
                                confirmedSecurity
                                .instrument
                                .currency
                        ).multiplied(
                            by: quantity
                        ),
                    asOf: valuationDate,
                    source: source,
                    method: .manual
                )
            }
            isSaving = true
            defer { isSaving = false }
            await store.addAsset(
                asset,
                initialValuation:
                    valuation
            )
            if let error = store.lastError {
                lastErrorMessage =
                    error.userFacingDescription
                return false
            }
            lastErrorMessage = nil
            return true
        } catch {
            lastErrorMessage =
                "股票持仓数据无效。"
            return false
        }
    }

    private static func positiveInteger(
        _ text: String
    ) -> Decimal? {
        let normalized =
            text.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
        guard normalized.range(
            of: #"^[1-9][0-9]*$"#,
            options: .regularExpression
        ) != nil else {
            return nil
        }
        return Decimal(
            string: normalized,
            locale: Locale(
                identifier: "en_US_POSIX"
            )
        )
    }

    private static func optionalNonnegativeDecimal(
        _ text: String
    ) throws -> Decimal? {
        let normalized =
            text.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
        guard !normalized.isEmpty else {
            return nil
        }
        guard normalized.range(
            of:
                #"^(?:\d+(?:\.\d*)?|\.\d+)$"#,
            options: .regularExpression
        ) != nil,
              let value = Decimal(
                  string: normalized,
                  locale: Locale(
                      identifier:
                          "en_US_POSIX"
                  )
              ),
              value >= .zero
        else {
            throw StockPositionCreationInputError
                .invalidAverageCost
        }
        return value
    }

    private static func positiveDecimal(
        _ text: String
    ) throws -> Decimal? {
        guard let value =
                try optionalNonnegativeDecimal(
                    text
                )
        else {
            return nil
        }
        return value > .zero ? value : nil
    }

    private static func message(
        for error: any Error
    ) -> String {
        switch error as? ProviderError {
        case .unauthorized:
            "请先配置有效的行情服务 API Key。"
        case .licenseNotPermitted:
            "当前授权不允许查询该市场。"
        case .rateLimited:
            "查询过于频繁，请稍后重试。"
        case .timeout:
            "证券目录查询超时，请重试。"
        case .transportUnavailable:
            "网络不可用，无法验证股票。"
        case .serviceUnavailable:
            "证券目录服务暂不可用。"
        case .cancelled:
            "证券目录查询已取消。"
        default:
            "无法验证股票代码。"
        }
    }
}

private enum StockPositionCreationInputError:
    Error {
    case invalidAverageCost
}
