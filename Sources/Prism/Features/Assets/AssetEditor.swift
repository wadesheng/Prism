import Foundation
import SwiftUI

public enum AssetEditorDraftError: Error, Equatable, Sendable {
    case invalidName, invalidCurrentValue, invalidCostBasis, invalidQuantity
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

    public init() {}

    init(asset: Asset, valuation: Valuation?) {
        id = asset.id
        name = asset.name
        category = asset.category
        market = asset.market
        currency = asset.currency
        liquidity = asset.liquidity
        currentValue = valuation.map { NSDecimalNumber(decimal: $0.value.amount).stringValue } ?? ""
        costBasis = asset.costBasis.map { NSDecimalNumber(decimal: $0.amount).stringValue } ?? ""
        quantity = asset.quantity.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
        valuationDate = valuation?.asOf ?? Date()
    }

    public func build() throws -> AssetEditorBuildResult {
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
    let onSave: (AssetEditorBuildResult) async -> Bool
    @State private var errorText: String?
    @State private var isSaving = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("名称", text: $draft.name)
                Picker("类别", selection: $draft.category) { ForEach(AssetCategory.allCases, id: \.self) { Text($0.displayName).tag($0) } }
                Picker("市场", selection: $draft.market) { ForEach(Market.allCases, id: \.self) { Text($0.displayName).tag($0) } }
                Picker("币种", selection: $draft.currency) { ForEach(Currency.allCases, id: \.self) { Text($0.isoCode).tag($0) } }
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
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save() }.keyboardShortcut(.defaultAction).disabled(isSaving)
            }
            .padding()
        }
        .frame(width: 520, height: 560)
        .navigationTitle(title)
    }

    private func save() {
        do {
            let result = try draft.build()
            isSaving = true
            Task {
                if await onSave(result) { dismiss() }
                else { errorText = "保存失败。账本未发生更改，请检查数据后重试。" }
                isSaving = false
            }
        } catch let error as AssetEditorDraftError {
            errorText = switch error {
            case .invalidName: "请输入资产名称。"
            case .invalidCurrentValue: "当前价值必须是非负数字。"
            case .invalidCostBasis: "成本基础必须是非负数字。"
            case .invalidQuantity: "数量必须是非负数字。"
            }
        } catch { errorText = "输入无法创建有效资产。" }
    }
}
