import Foundation

struct PrismCommandPaletteItem: Identifiable {
    let id: String
    let group: String
    let title: String
    let subtitle: String
    let systemImage: String
    let shortcut: String?
    let action: () -> Void

    var searchFields: [String] {
        [title, subtitle, group]
    }
}

struct PrismCommandActions {
    let selectWorkspace: (PrimaryWorkspace) -> Void
    let addAsset: () -> Void
    let importAssets: () -> Void
    let reconcileAccount: () -> Void
    let generateReport: () -> Void
    let refresh: () -> Void
    let openReminders: () -> Void
    let openDataQuality: () -> Void
}

enum PrismCommandCatalog {
    static func items(
        reminderCount: Int,
        actions: PrismCommandActions
    ) -> [PrismCommandPaletteItem] {
        navigationItems(actions: actions)
            + operationItems(actions: actions)
            + reviewItems(
                reminderCount: reminderCount,
                actions: actions
            )
    }

    private static func navigationItems(
        actions: PrismCommandActions
    ) -> [PrismCommandPaletteItem] {
        PrimaryWorkspace.allCases.map { workspace in
            PrismCommandPaletteItem(
                id: "workspace.\(workspace.rawValue)",
                group: "前往",
                title: "前往\(workspace.title)",
                subtitle: workspaceSubtitle(workspace),
                systemImage: workspace.systemImage,
                shortcut: workspaceShortcut(workspace),
                action: {
                    actions.selectWorkspace(workspace)
                }
            )
        }
    }

    private static func operationItems(
        actions: PrismCommandActions
    ) -> [PrismCommandPaletteItem] {
        [
            PrismCommandPaletteItem(
                id: "operation.addAsset",
                group: "操作",
                title: "添加资产…",
                subtitle: "创建资产并记录当前估值",
                systemImage: "plus.circle",
                shortcut: "⌥⌘A",
                action: actions.addAsset
            ),
            PrismCommandPaletteItem(
                id: "operation.import",
                group: "操作",
                title: "导入资产快照…",
                subtitle: "预览并确认 CSV 导入",
                systemImage: "square.and.arrow.down",
                shortcut: "⇧⌘I",
                action: actions.importAssets
            ),
            PrismCommandPaletteItem(
                id: "operation.reconcile",
                group: "操作",
                title: "开始对账…",
                subtitle: "前往 Account 选择对账对象",
                systemImage: "checkmark.seal",
                shortcut: nil,
                action: actions.reconcileAccount
            ),
            PrismCommandPaletteItem(
                id: "operation.report",
                group: "操作",
                title: "生成周期报告…",
                subtitle: "归档当前事实并建立比较基线",
                systemImage: "doc.badge.plus",
                shortcut: nil,
                action: actions.generateReport
            ),
            PrismCommandPaletteItem(
                id: "operation.refresh",
                group: "操作",
                title: "重新载入",
                subtitle: "刷新本地账本与已配置行情",
                systemImage: "arrow.clockwise",
                shortcut: "⌘R",
                action: actions.refresh
            ),
        ]
    }

    private static func reviewItems(
        reminderCount: Int,
        actions: PrismCommandActions
    ) -> [PrismCommandPaletteItem] {
        [
            PrismCommandPaletteItem(
                id: "review.reminders",
                group: "复核",
                title: "查看待复核事项",
                subtitle: "\(reminderCount) 项由当前事实触发",
                systemImage: "checklist",
                shortcut: nil,
                action: actions.openReminders
            ),
            PrismCommandPaletteItem(
                id: "review.quality",
                group: "复核",
                title: "查看数据完整性",
                subtitle: "确认缺失证据影响哪些计算",
                systemImage: "checkmark.shield",
                shortcut: nil,
                action: actions.openDataQuality
            ),
        ]
    }

    private static func workspaceSubtitle(
        _ workspace: PrimaryWorkspace
    ) -> String {
        switch workspace {
        case .decisionBrief: "变化、复核事项与下一项决策"
        case .wealth: "Account、资产、负债与对账"
        case .analysis: "财务健康、收益风险与压力情景"
        case .planning: "目标、现金安全与长期财富"
        case .records: "报告、资讯证据与历史记录"
        }
    }

    private static func workspaceShortcut(
        _ workspace: PrimaryWorkspace
    ) -> String {
        let index =
            PrimaryWorkspace.allCases.firstIndex(of: workspace) ?? 0
        return "⌘\(index + 1)"
    }
}
