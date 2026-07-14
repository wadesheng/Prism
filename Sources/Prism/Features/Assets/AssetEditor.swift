import Foundation
import SwiftUI

public enum AssetEditorDraftError: Error, Equatable, Sendable {
    case invalidName, invalidCurrentValue, invalidCostBasis, invalidQuantity
    case invalidInstrument
    case invalidReminderDate
    case invalidValuationSource
    case invalidValuationNote
    case currencyChangeRequiresMigration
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
    private var originalCurrency: Currency?
    private var originalValuationID: UUID?
    public var isCurrencyLocked: Bool { originalCurrency != nil }
    public var supportsInstrumentMapping: Bool {
        category == .stock || category == .fund || category == .bond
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

    init(asset: Asset, valuation: Valuation?) {
        id = asset.id
        name = asset.name
        category = asset.category
        market = asset.market
        currency = asset.currency
        originalCurrency = asset.currency
        originalValuationID = valuation?.id
        liquidity = asset.liquidity
        accountID = asset.accountID
        currentValue = valuation.map { NSDecimalNumber(decimal: $0.value.amount).stringValue } ?? ""
        costBasis = asset.costBasis.map { NSDecimalNumber(decimal: $0.amount).stringValue } ?? ""
        quantity = asset.quantity.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
        valuationDate = valuation?.asOf ?? Date()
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
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AssetEditorDraftError.invalidName }
        guard let value = decimal(currentValue), value >= 0 else { throw AssetEditorDraftError.invalidCurrentValue }
        let parsedCost: Decimal?
        if costBasis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parsedCost = nil }
        else if let value = decimal(costBasis), value >= 0 { parsedCost = value }
        else { throw AssetEditorDraftError.invalidCostBasis }
        let parsedQuantity: Decimal?
        if quantity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parsedQuantity = nil }
        else if let value = decimal(quantity), value >= 0 { parsedQuantity = value }
        else { throw AssetEditorDraftError.invalidQuantity }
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
        return AssetEditorBuildResult(asset: asset, valuation: valuation)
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
    let onSave: (AssetEditorBuildResult) async -> String?
    @State private var errorText: String?
    @State private var state = AssetEditorState()

    init(
        draft: AssetEditorDraft,
        title: String,
        accounts: [Account] = [],
        onSave: @escaping (AssetEditorBuildResult) async -> String?
    ) {
        _draft = State(initialValue: draft)
        self.title = title
        self.accounts = accounts
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("名称", text: $draft.name)
                Picker("类别", selection: $draft.category) { ForEach(AssetCategory.allCases, id: \.self) { Text($0.displayName).tag($0) } }
                Picker("市场", selection: $draft.market) { ForEach(Market.allCases, id: \.self) { Text($0.displayName).tag($0) } }
                Picker("币种", selection: $draft.currency) { ForEach(Currency.allCases, id: \.self) { Text($0.isoCode).tag($0) } }
                    .disabled(draft.isCurrencyLocked)
                    .help(draft.isCurrencyLocked ? "已有估值的资产需要迁移流程才能更改币种" : "选择资产及估值使用的币种")
                Picker("流动性", selection: $draft.liquidity) { ForEach(LiquidityLevel.allCases, id: \.self) { Text($0.displayName).tag($0) } }
                Picker("所属账户", selection: $draft.accountID) {
                    Text("未归属").tag(Optional<UUID>.none)
                    ForEach(accounts.filter { !$0.isArchived }) { account in
                        Text(account.name).tag(Optional(account.id))
                    }
                }
                if draft.supportsInstrumentMapping {
                    Section("行情标识（可选）") {
                        Picker("交易场所", selection: $draft.tradingVenue) {
                            Text("不关联行情").tag(Optional<TradingVenue>.none)
                            ForEach(TradingVenue.allCases, id: \.self) { venue in
                                Text(venue.displayName).tag(Optional(venue))
                            }
                        }
                        TextField("证券代码", text: $draft.instrumentSymbol)
                            .textCase(.uppercase)
                        Text("交易场所命名空间用于区分 A 股、港股和美股同名代码。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if draft.supportsMaturityDate || draft.supportsRenewalDate {
                    Section("提醒日期（可选）") {
                        if draft.supportsMaturityDate {
                            Toggle("设置到期日", isOn: $draft.hasMaturityDate)
                            if draft.hasMaturityDate {
                                DatePicker(
                                    "到期日",
                                    selection: $draft.maturityDate,
                                    displayedComponents: .date
                                )
                            }
                        }
                        if draft.supportsRenewalDate {
                            Toggle("设置续期日", isOn: $draft.hasRenewalDate)
                            if draft.hasRenewalDate {
                                DatePicker(
                                    "续期日",
                                    selection: $draft.renewalDate,
                                    displayedComponents: .date
                                )
                            }
                        }
                        Text("Prism 只提醒你复核，不会自动赎回、续期或执行交易。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                TextField("当前价值", text: $draft.currentValue).accessibilityLabel("当前价值")
                TextField("成本基础（可选）", text: $draft.costBasis)
                TextField("数量（可选）", text: $draft.quantity)
                DatePicker("估值日期", selection: $draft.valuationDate)
                Section("估值证据") {
                    Picker("方法", selection: $draft.valuationMethod) {
                        ForEach(ValuationMethod.allCases, id: \.self) { method in
                            Text(method.displayName).tag(method)
                        }
                    }
                    TextField("来源", text: $draft.valuationSource)
                    TextField("备注（可选）", text: $draft.valuationNote, axis: .vertical)
                        .lineLimit(3...6)
                    Text("备注最多 4,096 UTF-8 字节，仅保存在本地账本中。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let errorText { Text(errorText).foregroundStyle(.red).font(.callout) }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                if state.isSaving { ProgressView().controlSize(.small).accessibilityLabel("正在保存") }
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).disabled(!state.canDismiss)
                Button("保存") { save() }.keyboardShortcut(.defaultAction).disabled(state.isSaving)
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
    }

    private func save() {
        do {
            let result = try draft.build()
            state.beginSaving()
            Task {
                let saveError = await onSave(result)
                let shouldDismiss = state.completeSaving(succeeded: saveError == nil)
                if shouldDismiss { dismiss() }
                else { errorText = saveError ?? "保存失败，请检查数据后重试。" }
            }
        } catch let error as AssetEditorDraftError {
            errorText = switch error {
            case .invalidName: "请输入资产名称。"
            case .invalidCurrentValue: "当前价值必须是非负数字。"
            case .invalidCostBasis: "成本基础必须是非负数字。"
            case .invalidQuantity: "数量必须是非负数字。"
            case .invalidInstrument: "请选择匹配市场和币种的交易场所，并输入有效证券代码。"
            case .invalidReminderDate: "到期日或续期日无效，请重新选择。"
            case .invalidValuationSource: "请输入估值来源。"
            case .invalidValuationNote: "估值备注不能超过 4,096 个 UTF-8 字节。"
            case .currencyChangeRequiresMigration: "已有估值的资产不能直接更改币种，请使用后续迁移流程。"
            }
        } catch { errorText = "输入无法创建有效资产。" }
    }
}
