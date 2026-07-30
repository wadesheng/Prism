import Foundation
import SwiftUI

public enum AssetEditorDraftError: Error, Equatable, Sendable {
    case invalidName, invalidCurrentValue, invalidCostBasis, invalidQuantity
    case invalidInstrument
    case invalidReminderDate
    case invalidValuationSource
    case invalidValuationNote
    case currencyChangeRequiresMigration
    case stockAssociationImmutable
}

public struct AssetEditorState: Equatable, Sendable {
    public private(set) var isSaving = false
    public var canDismiss: Bool { !isSaving }

    public init() {}

    public mutating func beginSaving() { isSaving = true }

    @discardableResult
    public mutating func completeSaving(succeeded: Bool) -> Bool {
        isSaving = false
        return succeeded
    }
}

public struct AssetEditorBuildResult: Sendable {
    public let asset: Asset
    public let valuation: Valuation
    public let reviewCadence: ReviewCadence?
}

public struct AssetEditorDraft: Identifiable, Sendable {
    public var id = UUID()
    public var name = ""
    public var category: AssetCategory = .cash
    public var market: Market = .notApplicable
    public var currency: Currency = .cny
    public var liquidity: LiquidityLevel = .high
    public var accountID: UUID?
    public var currentValue = ""
    public var costBasis = ""
    public var quantity = ""
    public var valuationDate = Date()
    public var tradingVenue: TradingVenue?
    public var instrumentSymbol = ""
    public var hasMaturityDate = false
    public var maturityDate = Date()
    public var hasRenewalDate = false
    public var renewalDate = Date()
    public var valuationMethod: ValuationMethod = .manual
    public var valuationSource = "手动录入"
    public var valuationNote = ""
    public var reviewCadence:
        ReviewCadence?
    private var originalCurrency: Currency?
    private var originalName: String?
    private var originalCategory: AssetCategory?
    private var originalMarket: Market?
    private var originalInstrumentIdentifier: InstrumentIdentifier?
    private var originalValuationID: UUID?
    public var isCurrencyLocked: Bool { originalCurrency != nil }
    public var isExistingAsset: Bool { originalCategory != nil }
    public var isStockIdentityLocked: Bool {
        originalCategory == .stock
    }
    public var supportsInstrumentMapping: Bool {
        category == .fund || category == .bond
    }
    public var supportsMaturityDate: Bool {
        switch category {
        case .deposit, .wealthManagement, .bond, .insuranceCashValue, .pension, .other:
            true
        case .cash, .stock, .fund, .realEstate:
            false
        }
    }
    public var supportsRenewalDate: Bool { category == .insuranceCashValue }

    public init() {}

    init(
        asset: Asset,
        valuation: Valuation?,
        appendingValuationAt:
            Date? = nil
    ) {
        id = asset.id
        name = asset.name
        category = asset.category
        market = asset.market
        currency = asset.currency
        originalCurrency = asset.currency
        originalName = asset.name
        originalCategory = asset.category
        originalMarket = asset.market
        originalInstrumentIdentifier = asset.instrumentIdentifier
        originalValuationID =
            appendingValuationAt == nil
                ? valuation?.id : nil
        liquidity = asset.liquidity
        accountID = asset.accountID
        currentValue = valuation.map { NSDecimalNumber(decimal: $0.value.amount).stringValue } ?? ""
        costBasis = asset.costBasis.map { NSDecimalNumber(decimal: $0.amount).stringValue } ?? ""
        quantity = asset.quantity.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
        valuationDate =
            appendingValuationAt
                ?? valuation?.asOf
                ?? Date()
        valuationSource = valuation?.source ?? valuationSource
        valuationMethod = valuation?.method ?? valuationMethod
        valuationNote = valuation?.note ?? ""
        tradingVenue = asset.instrumentIdentifier?.venue
        instrumentSymbol = asset.instrumentIdentifier?.symbol ?? ""
        if let date = asset.maturityDate,
           let resolved = Self.date(from: date) {
            hasMaturityDate = true
            maturityDate = resolved
        }
        if let date = asset.renewalDate,
           let resolved = Self.date(from: date) {
            hasRenewalDate = true
            renewalDate = resolved
        }
    }

    public func build() throws -> AssetEditorBuildResult {
        if let originalCurrency, currency != originalCurrency {
            throw AssetEditorDraftError.currencyChangeRequiresMigration
        }
        if originalCategory == .stock,
           name != originalName
            || category != originalCategory
            || market != originalMarket
            || tradingVenue != originalInstrumentIdentifier?.venue
            || instrumentSymbol != originalInstrumentIdentifier?.symbol {
            throw AssetEditorDraftError.stockAssociationImmutable
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AssetEditorDraftError.invalidName }
        guard let value = decimal(currentValue), value >= 0 else { throw AssetEditorDraftError.invalidCurrentValue }
        let parsedCost: Decimal?
        if costBasis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parsedCost = nil }
        else if let value = decimal(costBasis), value >= 0 { parsedCost = value }
        else { throw AssetEditorDraftError.invalidCostBasis }
        let parsedQuantity: Decimal?
        if quantity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parsedQuantity = nil }
        else if let value = decimal(quantity),
                value >= 0,
                category != .stock || value > 0 && Self.isInteger(value) {
            parsedQuantity = value
        }
        else { throw AssetEditorDraftError.invalidQuantity }
        if category == .stock, parsedQuantity == nil {
            throw AssetEditorDraftError.invalidQuantity
        }
        let normalizedValuationSource = valuationSource.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !normalizedValuationSource.isEmpty else {
            throw AssetEditorDraftError.invalidValuationSource
        }

        let normalizedSymbol = instrumentSymbol.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let instrumentIdentifier: InstrumentIdentifier?
        if category == .stock {
            guard let originalInstrumentIdentifier,
                  originalCategory == .stock else {
                throw AssetEditorDraftError.invalidInstrument
            }
            instrumentIdentifier = originalInstrumentIdentifier
        } else {
        switch (tradingVenue, normalizedSymbol.isEmpty) {
        case (nil, true):
            instrumentIdentifier = nil
        case let (venue?, false):
            guard supportsInstrumentMapping,
                  venue.market == market,
                  venue.currency == currency else {
                throw AssetEditorDraftError.invalidInstrument
            }
            do {
                instrumentIdentifier = try InstrumentIdentifier(
                    venue: venue,
                    symbol: normalizedSymbol
                )
            } catch {
                throw AssetEditorDraftError.invalidInstrument
            }
        case (nil, false), (.some, true):
            throw AssetEditorDraftError.invalidInstrument
        }
        }

        let asset = try Asset(
            id: id, name: name, category: category, market: market, currency: currency, liquidity: liquidity,
            instrumentIdentifier: instrumentIdentifier,
            quantity: parsedQuantity,
            costBasis: try parsedCost.map { try Money($0, currency: currency) },
            maturityDate: hasMaturityDate && supportsMaturityDate
                ? try Self.financialDate(from: maturityDate) : nil,
            renewalDate: hasRenewalDate && supportsRenewalDate
                ? try Self.financialDate(from: renewalDate) : nil,
            accountID: accountID
        )
        let valuation: Valuation
        do {
            valuation = try Valuation(
                id: originalValuationID ?? UUID(),
                assetID: id,
                value: Money(value, currency: currency),
                asOf: valuationDate,
                source: normalizedValuationSource,
                method: valuationMethod,
                note: valuationNote
            )
        } catch ValuationError.invalidNote {
            throw AssetEditorDraftError.invalidValuationNote
        }
        return AssetEditorBuildResult(
            asset: asset,
            valuation: valuation,
            reviewCadence: accountID == nil
                ? reviewCadence
                : nil
        )
    }

    public mutating func applyVenueDefaults() {
        guard let tradingVenue else { return }
        market = tradingVenue.market
        currency = tradingVenue.currency
    }

    private func decimal(_ text: String) -> Decimal? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: #"^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$"#, options: .regularExpression) != nil else {
            return nil
        }
        return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func financialDate(from date: Date) throws -> FinancialDate {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        guard let year = components.year,
              let month = components.month,
              let day = components.day else {
            throw AssetEditorDraftError.invalidReminderDate
        }
        return try FinancialDate(year: year, month: month, day: day)
    }

    private static func isInteger(_ value: Decimal) -> Bool {
        var source = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 0, .plain)
        return rounded == value
    }

    private static func date(from date: FinancialDate) -> Date? {
        Calendar.current.date(from: DateComponents(
            year: date.year,
            month: date.month,
            day: date.day,
            hour: 12
        ))
    }
}

enum AssetEditorLayout {
    static let width: CGFloat = 540
    static let minimumHeight: CGFloat = 560
    static let idealHeight: CGFloat = 680
    static let maximumHeight: CGFloat = 760
}

struct AssetEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: AssetEditorDraft
    let title: String
    let accounts: [Account]
    let financialReviewRoute:
        FinancialReviewEvidenceRoute?
    let onSave: (AssetEditorBuildResult) async -> String?
    @State private var errorText: String?
    @State private var state = AssetEditorState()
    @State private var showsAdvanced: Bool
    @State private var stockPositionController:
        StockPositionCreationController?
    @State private var stockMarket: Market =
        .mainlandChina
    @State private var stockCode = ""
    @State private var stockQuantity = ""
    @State private var stockAverageCost = ""
    @State private var stockAccountID: UUID?
    @State private var stockManualUnitPrice = ""
    @State private var stockManualValuationDate =
        Date()
    @State private var stockManualSource =
        "手工估值"

    init(
        draft: AssetEditorDraft,
        title: String,
        accounts: [Account] = [],
        showsAdvanced: Bool = false,
        financialReviewRoute:
            FinancialReviewEvidenceRoute? = nil,
        stockPositionController:
            StockPositionCreationController? = nil,
        onSave: @escaping (AssetEditorBuildResult) async -> String?
    ) {
        _draft = State(initialValue: draft)
        _showsAdvanced = State(
            initialValue: showsAdvanced
        )
        self.title = title
        self.accounts = accounts
        self.financialReviewRoute =
            financialReviewRoute
        _stockPositionController = State(
            initialValue:
                stockPositionController
        )
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("基础信息") {
                    Picker(
                        "类别",
                        selection: $draft.category
                    ) {
                        ForEach(
                            AssetCategory.allCases,
                            id: \.self
                        ) {
                            Text($0.displayName)
                                .tag($0)
                        }
                    }
                    .disabled(
                        draft.isStockIdentityLocked
                    )
                    if isCreatingStock {
                        stockCreationFields
                    } else {
                        standardBasicFields
                    }
                }
                if !isCreatingStock {
                    Section {
                    Button {
                        withAnimation(
                            .easeInOut(duration: 0.16)
                        ) {
                            showsAdvanced.toggle()
                        }
                    } label: {
                        HStack(
                            alignment: .center,
                            spacing: 8
                        ) {
                            Image(
                                systemName:
                                    "chevron.right"
                            )
                            .rotationEffect(
                                .degrees(
                                    showsAdvanced
                                        ? 90 : 0
                                )
                            )
                            .foregroundStyle(
                                .secondary
                            )
                            VStack(
                                alignment: .leading,
                                spacing: 2
                            ) {
                                Text("高级信息")
                                Text(
                                    "账户归属、持仓成本、行情标识、复核频率、提醒日期与估值证据"
                                )
                                .font(.caption)
                                .foregroundStyle(
                                    .secondary
                                )
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("高级信息")
                    .accessibilityValue(
                        showsAdvanced
                            ? "已展开" : "已折叠"
                    )
                    .accessibilityHint(
                        showsAdvanced
                            ? "按下可收起高级信息"
                            : "按下可展开高级信息"
                    )
                    if showsAdvanced {
                        advancedFields
                            .disabled(
                                draft
                                    .isStockIdentityLocked
                            )
                    }
                    }
                }
                if let errorText {
                    Label(
                        errorText,
                        systemImage:
                            "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(.red)
                    .font(.callout)
                    .accessibilityLabel(
                        "保存错误：\(errorText)"
                    )
                }
                if draft
                    .isStockIdentityLocked {
                    Label(
                        "已保存股票由许可行情更新估值和正式名称；如已全部卖出，请关闭持仓。当前版本不在通用资产编辑器中改写股票持仓事实。",
                        systemImage:
                            "lock.shield"
                    )
                    .font(.callout)
                    .foregroundStyle(
                        .secondary
                    )
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                if state.isSaving { ProgressView().controlSize(.small).accessibilityLabel("正在保存") }
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).disabled(!state.canDismiss)
                Button("保存") { save() }
                    .keyboardShortcut(
                        .defaultAction
                    )
                    .disabled(
                        state.isSaving
                            || draft
                                .isStockIdentityLocked
                            || isCreatingStock
                                && stockPositionController
                                    == nil
                            || stockPositionController?
                                .isConfirming
                                == true
                    )
            }
            .padding()
        }
        .frame(
            minWidth: AssetEditorLayout.width,
            idealWidth: AssetEditorLayout.width,
            maxWidth: AssetEditorLayout.width,
            minHeight: AssetEditorLayout.minimumHeight,
            idealHeight: AssetEditorLayout.idealHeight,
            maxHeight: AssetEditorLayout.maximumHeight
        )
        .navigationTitle(title)
        .interactiveDismissDisabled(state.isSaving)
        .onChange(of: draft.tradingVenue) { _, _ in
            draft.applyVenueDefaults()
        }
        .onChange(of: draft.category) { _, category in
            if category != .stock, category != .fund, category != .bond {
                draft.tradingVenue = nil
                draft.instrumentSymbol = ""
            }
            if !draft.supportsMaturityDate { draft.hasMaturityDate = false }
            if !draft.supportsRenewalDate { draft.hasRenewalDate = false }
        }
        .onChange(of: stockMarket) { _, _ in
            stockPositionController?
                .clearSelection()
        }
        .onChange(of: stockCode) { _, _ in
            if stockPositionController?
                .confirmedSecurity == nil {
                stockPositionController?
                    .clearSelection()
            }
        }
    }

    private var isCreatingStock: Bool {
        draft.category == .stock
            && !draft.isExistingAsset
    }

    @ViewBuilder
    private var standardBasicFields:
        some View {
        TextField(
            "名称",
            text: $draft.name
        )
        .disabled(
            draft.isStockIdentityLocked
        )
        TextField(
            "当前金额",
            text: $draft.currentValue
        )
        .accessibilityLabel("当前金额")
        .disabled(
            draft.isStockIdentityLocked
        )
        Picker(
            "币种",
            selection: $draft.currency
        ) {
            ForEach(
                Currency.allCases,
                id: \.self
            ) {
                Text($0.isoCode).tag($0)
            }
        }
        .disabled(draft.isCurrencyLocked)
        .help(
            draft.isCurrencyLocked
                ? "已有估值的资产需要迁移流程才能更改币种"
                : "选择资产及估值使用的币种"
        )
        if let route =
            financialReviewRoute {
            Text(
                "本次录入用于截至 \(route.cutoffLabel) 的财务复核；请保存该日或更早、能代表期末状况的估值。"
            )
            .font(.caption)
            .foregroundStyle(
                .secondary
            )
            if route.subject.kind
                == .account {
                Text(
                    "保存后请返回“需要处理”，点击“确认账户事实已核对”，完成整个账户的复核。"
                )
                .font(.caption)
                .foregroundStyle(
                    .secondary
                )
            }
            DatePicker(
                "截至 \(route.cutoffLabel) 的估值日期",
                selection:
                    $draft
                        .valuationDate,
                in:
                    ...(
                        route
                            .cutoffDate()
                            ?? draft
                                .valuationDate
                    ),
                displayedComponents:
                    .date
            )
            .environment(
                \.timeZone,
                route.timeZone
            )
        } else {
            DatePicker(
                "估值日期",
                selection:
                    $draft
                        .valuationDate,
                displayedComponents:
                    .date
            )
        }
    }

    @ViewBuilder
    private var stockCreationFields:
        some View {
        if stockPositionController == nil {
            Label(
                "请先在设置中配置 Twelve Data API Key、商业展示授权和可用交易所。",
                systemImage:
                    "exclamationmark.triangle"
            )
            .font(.callout)
            .foregroundStyle(.orange)
        }
        Picker(
            "市场",
            selection: $stockMarket
        ) {
            Text("A 股")
                .tag(Market.mainlandChina)
            Text("港股")
                .tag(Market.hongKong)
            Text("美股")
                .tag(Market.unitedStates)
        }
        .disabled(
            stockPositionController?
                .confirmedSecurity != nil
        )
        HStack {
            TextField(
                "精确股票代码",
                text: $stockCode
            )
            .textCase(.uppercase)
            .disabled(
                stockPositionController?
                    .confirmedSecurity != nil
            )
            Button("查询") {
                guard let controller =
                        stockPositionController
                else { return }
                Task {
                    await controller.search(
                        market: stockMarket,
                        exactCode: stockCode
                    )
                }
            }
            .disabled(
                stockPositionController == nil
                    || stockPositionController?
                        .isSearching == true
                    || stockPositionController?
                        .confirmedSecurity != nil
            )
        }
        if stockPositionController?
            .isSearching == true {
            ProgressView("正在验证股票代码…")
                .controlSize(.small)
        }
        if let controller =
            stockPositionController {
            ForEach(
                controller.matches,
                id: \.instrument
            ) { match in
                HStack {
                    VStack(
                        alignment: .leading,
                        spacing: 2
                    ) {
                        Text(
                            match.officialName
                        )
                        Text(
                            "\(match.instrument.venue.displayName) · \(match.instrument.symbol) · \(match.instrument.currency.isoCode)"
                        )
                        .font(.caption)
                        .foregroundStyle(
                            .secondary
                        )
                    }
                    Spacer()
                    if controller
                        .confirmedSecurity
                        == match {
                        Label(
                            "已确认",
                            systemImage:
                                "checkmark.seal.fill"
                        )
                        .foregroundStyle(.green)
                    } else {
                        Button("确认关联") {
                            Task {
                                await controller
                                    .confirm(match)
                            }
                        }
                        .disabled(
                            controller
                                .isConfirming
                        )
                    }
                }
            }
            if let security =
                controller.confirmedSecurity {
                LabeledContent(
                    "正式名称",
                    value:
                        security.officialName
                )
                LabeledContent(
                    "证券标识",
                    value:
                        security.instrument
                        .canonical
                )
                LabeledContent(
                    "币种",
                    value:
                        security.instrument
                        .currency.isoCode
                )
                Button("重新选择股票") {
                    controller
                        .clearSelection()
                }
                .disabled(
                    controller.isConfirming
                )
                if controller.isConfirming {
                    ProgressView(
                        "正在获取参考报价…"
                    )
                    .controlSize(.small)
                }
                if let quote =
                    controller.quote {
                    LabeledContent(
                        "参考单价",
                        value:
                            "\(quote.price.currency.isoCode) \(NSDecimalNumber(decimal: quote.price.amount).stringValue)"
                    )
                    Text(
                        "当前金额将按持有数量 × 参考单价自动计算。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else if !controller
                    .isConfirming {
                    TextField(
                        "手工单价",
                        text:
                            $stockManualUnitPrice
                    )
                    DatePicker(
                        "估值日期",
                        selection:
                            $stockManualValuationDate,
                        in: ...Date(),
                        displayedComponents:
                            .date
                    )
                    TextField(
                        "估值来源",
                        text:
                            $stockManualSource
                    )
                }
                TextField(
                    "持有数量（正整数）",
                    text: $stockQuantity
                )
                TextField(
                    "每股平均成本（可选）",
                    text:
                        $stockAverageCost
                )
                Picker(
                    "所属账户",
                    selection:
                        $stockAccountID
                ) {
                    Text(
                        "未归属（稍后可关联）"
                    )
                    .tag(
                        Optional<UUID>
                            .none
                    )
                    ForEach(
                        accounts.filter {
                            !$0.isArchived
                        }
                    ) { account in
                        Text(account.name)
                            .tag(
                                Optional(
                                    account.id
                                )
                            )
                    }
                }
            }
            if let message =
                controller.lastErrorMessage {
                Label(
                    message,
                    systemImage:
                        "exclamationmark.triangle.fill"
                )
                .foregroundStyle(
                    controller
                        .confirmedSecurity
                        == nil
                        ? .red : .orange
                )
                .font(.callout)
            }
        }
    }

    @ViewBuilder
    private var advancedFields:
        some View {
        Picker(
            "所属账户",
            selection: $draft.accountID
        ) {
            Text("未归属（稍后可关联）")
                .tag(Optional<UUID>.none)
            ForEach(
                accounts.filter {
                    !$0.isArchived
                }
            ) { account in
                Text(account.name)
                    .tag(Optional(account.id))
            }
        }
        if draft.accountID == nil {
            Picker(
                "复核频率",
                selection:
                    $draft.reviewCadence
            ) {
                Text("按资产类别默认")
                    .tag(
                        Optional<
                            ReviewCadence
                        >.none
                    )
                ForEach(
                    ReviewCadence.allCases,
                    id: \.self
                ) {
                    Text($0.displayName)
                        .tag(Optional($0))
                }
            }
        }
        Picker(
            "市场",
            selection: $draft.market
        ) {
            ForEach(Market.allCases, id: \.self) {
                Text($0.displayName).tag($0)
            }
        }
        .disabled(
            draft.isStockIdentityLocked
        )
        Picker(
            "流动性",
            selection: $draft.liquidity
        ) {
            ForEach(
                LiquidityLevel.allCases,
                id: \.self
            ) {
                Text($0.displayName).tag($0)
            }
        }
        Divider()
        Text("持仓与行情")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
        TextField(
            draft.category == .stock
                ? "总成本（可选）"
                : "成本基础（可选）",
            text: $draft.costBasis
        )
        TextField(
            draft.category == .stock
                ? "持有数量（正整数）"
                : "数量（可选）",
            text: $draft.quantity
        )
        if draft.isStockIdentityLocked,
           let venue = draft.tradingVenue {
            LabeledContent(
                "已关联股票",
                value:
                    "\(venue.displayName) · \(draft.instrumentSymbol)"
            )
            Text(
                "正式名称、市场、币种、交易场所和股票代码已锁定。关闭持仓后，如再次买入会创建新的活跃持仓。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        if draft.supportsInstrumentMapping {
            Picker(
                "交易场所",
                selection:
                    $draft.tradingVenue
            ) {
                Text("不关联行情")
                    .tag(
                        Optional<
                            TradingVenue
                        >.none
                    )
                ForEach(
                    TradingVenue.allCases,
                    id: \.self
                ) { venue in
                    Text(venue.displayName)
                        .tag(Optional(venue))
                }
            }
            TextField(
                "证券代码",
                text: $draft.instrumentSymbol
            )
            .textCase(.uppercase)
            Text(
                "交易场所和证券代码必须成对填写，并与市场、币种匹配。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        if draft.supportsMaturityDate
            || draft.supportsRenewalDate {
            Divider()
            Text("到期与续期")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if draft.supportsMaturityDate {
                Toggle(
                    "设置到期日",
                    isOn:
                        $draft.hasMaturityDate
                )
                if draft.hasMaturityDate {
                    DatePicker(
                        "到期日",
                        selection:
                            $draft.maturityDate,
                        displayedComponents: .date
                    )
                }
            }
            if draft.supportsRenewalDate {
                Toggle(
                    "设置续期日",
                    isOn:
                        $draft.hasRenewalDate
                )
                if draft.hasRenewalDate {
                    DatePicker(
                        "续期日",
                        selection:
                            $draft.renewalDate,
                        displayedComponents: .date
                    )
                }
            }
            Text(
                "Prism 只提醒你更新事实，不会自动赎回、续期或执行交易。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Divider()
        Text("估值证据")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
        Picker(
            "估值方法",
            selection: $draft.valuationMethod
        ) {
            ForEach(
                ValuationMethod.allCases,
                id: \.self
            ) { method in
                Text(method.displayName)
                    .tag(method)
            }
        }
        TextField(
            "估值来源",
            text: $draft.valuationSource
        )
        TextField(
            "备注（可选）",
            text: $draft.valuationNote,
            axis: .vertical
        )
        .lineLimit(3...6)
        Text(
            "备注最多 4,096 UTF-8 字节，仅保存在本地账本中。"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func save() {
        if isCreatingStock {
            saveStockPosition()
            return
        }
        do {
            let result = try draft.build()
            state.beginSaving()
            Task {
                let saveError = await onSave(result)
                let shouldDismiss = state.completeSaving(succeeded: saveError == nil)
                if shouldDismiss { dismiss() }
                else {
                    errorText =
                        (saveError
                            ?? "保存失败，请检查数据后重试。")
                        + " 已输入内容仍保留；请按提示修正后再次保存。"
                }
            }
        } catch let error as AssetEditorDraftError {
            let reason = switch error {
            case .invalidName: "请输入资产名称。"
            case .invalidCurrentValue: "当前金额必须是非负数字。"
            case .invalidCostBasis: "成本基础必须是非负数字。"
            case .invalidQuantity: "数量必须是非负数字。"
            case .invalidInstrument: "请选择匹配市场和币种的交易场所，并输入有效证券代码。"
            case .invalidReminderDate: "到期日或续期日无效，请重新选择。"
            case .invalidValuationSource: "请输入估值来源。"
            case .invalidValuationNote: "估值备注不能超过 4,096 个 UTF-8 字节。"
            case .currencyChangeRequiresMigration: "已有估值的资产不能直接更改币种，请使用后续迁移流程。"
            case .stockAssociationImmutable: "已关联股票的正式名称、市场、币种和证券标识不能修改。"
            }
            errorText =
                reason
                + " 已输入内容仍保留；修正后可再次保存。"
        } catch {
            errorText =
                "输入无法创建有效资产；内容已保留，请检查基础字段和高级信息。"
        }
    }

    private func saveStockPosition() {
        guard let controller =
                stockPositionController else {
            errorText =
                "请先在设置中配置可用的证券目录与行情授权。"
            return
        }
        state.beginSaving()
        Task {
            let succeeded =
                await controller.save(
                    StockPositionCreationInput(
                        quantity:
                            stockQuantity,
                        averageCostPerShare:
                            stockAverageCost,
                        accountID:
                            stockAccountID,
                        manualUnitPrice:
                            stockManualUnitPrice,
                        manualValuationDate:
                            controller.quote
                                == nil
                                ? stockManualValuationDate
                                : nil,
                        manualValuationSource:
                            stockManualSource
                    )
                )
            let shouldDismiss =
                state.completeSaving(
                    succeeded: succeeded
                )
            if shouldDismiss {
                dismiss()
            }
        }
    }
}
