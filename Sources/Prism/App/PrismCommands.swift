import SwiftUI

struct PrismCommandPresentation {
    let title: String
    let key: Character
    let modifiers: EventModifiers

    static let menuTitle = "财务"
    static let addAsset = PrismCommandPresentation(
        title: "添加资产",
        key: "a",
        modifiers: [.command, .option]
    )
    static let refresh = PrismCommandPresentation(
        title: "重新载入",
        key: "r",
        modifiers: [.command]
    )
    static let importAssets = PrismCommandPresentation(
        title: "导入资产快照…",
        key: "i",
        modifiers: [.command, .shift]
    )
}

struct PrismFocusedActions {
    let refresh: () -> Void
    let addAsset: () -> Void
    let importAssets: (() -> Void)?

    init(
        refresh: @escaping () -> Void,
        addAsset: @escaping () -> Void,
        importAssets: (() -> Void)? = nil
    ) {
        self.refresh = refresh
        self.addAsset = addAsset
        self.importAssets = importAssets
    }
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
        CommandMenu(PrismCommandPresentation.menuTitle) {
            Button(PrismCommandPresentation.addAsset.title) {
                actions?.addAsset()
            }
            .keyboardShortcut(
                KeyEquivalent(PrismCommandPresentation.addAsset.key),
                modifiers: PrismCommandPresentation.addAsset.modifiers
            )
            .disabled(actions == nil)

            if let importAssets = actions?.importAssets {
                Button(PrismCommandPresentation.importAssets.title) {
                    importAssets()
                }
                .keyboardShortcut(
                    KeyEquivalent(PrismCommandPresentation.importAssets.key),
                    modifiers: PrismCommandPresentation.importAssets.modifiers
                )
            }

            Button(PrismCommandPresentation.refresh.title) {
                actions?.refresh()
            }
            .keyboardShortcut(
                KeyEquivalent(PrismCommandPresentation.refresh.key),
                modifiers: PrismCommandPresentation.refresh.modifiers
            )
            .disabled(actions == nil)
        }
    }
}
