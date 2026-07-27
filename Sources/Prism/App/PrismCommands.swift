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

    static let workspaceNavigation: [PrismWorkspaceCommandPresentation] = {
        let workspaces = PrimaryWorkspace.allCases
        let keys = Array("12345")
        guard workspaces.count == keys.count else { return [] }
        return zip(workspaces, keys).map { workspace, key in
            PrismWorkspaceCommandPresentation(
                section: workspace.defaultSection,
                title: "前往\(workspace.title)",
                key: key,
                modifiers: [.command]
            )
        }
    }()
}

struct PrismWorkspaceCommandPresentation {
    let section: AppSection
    let title: String
    let key: Character
    let modifiers: EventModifiers
}

struct PrismFocusedActions {
    let refresh: () -> Void
    let addAsset: () -> Void
    let importAssets: (() -> Void)?
    let selectSection: (AppSection) -> Void

    init(
        refresh: @escaping () -> Void,
        addAsset: @escaping () -> Void,
        importAssets: (() -> Void)? = nil,
        selectSection: @escaping (AppSection) -> Void
    ) {
        self.refresh = refresh
        self.addAsset = addAsset
        self.importAssets = importAssets
        self.selectSection = selectSection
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

            Divider()

            ForEach(
                PrismCommandPresentation.workspaceNavigation,
                id: \.section
            ) { command in
                Button(command.title) {
                    actions?.selectSection(command.section)
                }
                .keyboardShortcut(
                    KeyEquivalent(command.key),
                    modifiers: command.modifiers
                )
                .disabled(actions == nil)
            }
        }
    }
}
