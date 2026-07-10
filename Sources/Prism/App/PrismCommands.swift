import SwiftUI

struct PrismFocusedActions {
    let refresh: () -> Void
    let addAsset: () -> Void
    let importAssets: (() -> Void)?
}

private struct PrismFocusedActionsKey: FocusedValueKey {
    typealias Value = PrismFocusedActions
}

extension FocusedValues {
    var prismActions: PrismFocusedActions? {
        get { self[PrismFocusedActionsKey.self] }
        set { self[PrismFocusedActionsKey.self] = newValue }
    }
}

struct PrismCommands: Commands {
    @FocusedValue(\.prismActions) private var actions

    var body: some Commands {
        CommandMenu("财务") {
            Button("添加资产") {
                actions?.addAsset()
            }
            .keyboardShortcut("n", modifiers: [.command])
            .disabled(actions == nil)

            Button("重新载入") {
                actions?.refresh()
            }
            .keyboardShortcut("r", modifiers: [.command])
            .disabled(actions == nil)

            Divider()

            Button("导入资产") {
                actions?.importAssets?()
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .disabled(actions?.importAssets == nil)
        }
    }
}
