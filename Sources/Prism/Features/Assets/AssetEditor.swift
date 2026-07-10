import Foundation
import SwiftUI

public enum AssetEditorDraftError: Error, Equatable, Sendable {
    case invalidName, invalidCurrentValue, invalidCostBasis, invalidQuantity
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
    public var currentValue = ""
    public var costBasis = ""
    public var quantity = ""
    public var valuationDate = Date()
    private var originalCurrency: Currency?
    public var isCurrencyLocked: Bool { originalCurrency != nil }

    public init() {}

    init(asset: Asset, valuation: Valuation?) {
        id = asset.id
        name = asset.name
        category = asset.category
        market = asset.market
        currency = asset.currency
        originalCurrency = asset.currency
        liquidity = asset.liquidity
        currentValue = valuation.map { NSDecimalNumber(decimal: $0.value.amount).stringValue } ?? ""
        costBasis = asset.costBasis.map { NSDecimalNumber(decimal: $0.amount).stringValue } ?? ""
        quantity = asset.quantity.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
        valuationDate = valuation?.asOf ?? Date()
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

        let asset = try Asset(
            id: id, name: name, category: category, market: market, currency: currency, liquidity: liquidity,
            quantity: parsedQuantity, costBasis: try parsedCost.map { try Money($0, currency: currency) }
        )
        let valuation = try Valuation(assetID: id, value: Money(value, currency: currency), asOf: valuationDate, source: "手动录入", method: .manual)
        return AssetEditorBuildResult(asset: asset, valuation: valuation)
    }

    private func decimal(_ text: String) -> Decimal? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: #"^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$"#, options: .regularExpression) != nil else {
            return nil
        }
        return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
    }
}

struct AssetEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: AssetEditorDraft
    let title: String
    let onSave: (AssetEditorBuildResult) async -> String?
    @State private var errorText: String?
    @State private var state = AssetEditorState()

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
                TextField("当前价值", text: $draft.currentValue).accessibilityLabel("当前价值")
                TextField("成本基础（可选）", text: $draft.costBasis)
                TextField("数量（可选）", text: $draft.quantity)
                DatePicker("估值日期", selection: $draft.valuationDate)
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
        .frame(width: 520, height: 560)
        .navigationTitle(title)
        .interactiveDismissDisabled(state.isSaving)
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
            case .currencyChangeRequiresMigration: "已有估值的资产不能直接更改币种，请使用后续迁移流程。"
            }
        } catch { errorText = "输入无法创建有效资产。" }
    }
}
