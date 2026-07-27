import Foundation

enum PrimaryWorkspace: String, CaseIterable, Identifiable, Sendable {
    case decisionBrief
    case wealth
    case analysis
    case planning
    case records

    var id: String { rawValue }

    var title: String {
        switch self {
        case .decisionBrief: "决策简报"
        case .wealth: "财富"
        case .analysis: "分析"
        case .planning: "计划"
        case .records: "记录"
        }
    }

    var systemImage: String {
        switch self {
        case .decisionBrief: "doc.text.image"
        case .wealth: "chart.pie"
        case .analysis: "chart.xyaxis.line"
        case .planning: "calendar"
        case .records: "books.vertical"
        }
    }

    var defaultSection: AppSection {
        switch self {
        case .decisionBrief: .dashboard
        case .wealth: .assets
        case .analysis: .analysis
        case .planning: .plans
        case .records: .reports
        }
    }
}

enum AppSectionGroup: String, CaseIterable, Identifiable, Sendable {
    case core
    case decision
    case maintenance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .core: "核心"
        case .decision: "决策"
        case .maintenance: "维护"
        }
    }

    var sections: [AppSection] {
        switch self {
        case .core: [.dashboard, .assets, .analysis]
        case .decision: [.intelligence, .plans, .reports]
        case .maintenance: [.reminders, .dataQuality]
        }
    }
}

enum AppSection: String, CaseIterable, Hashable, Identifiable, Sendable {
    case dashboard
    case assets
    case analysis
    case intelligence
    case plans
    case reminders
    case reports
    case dataQuality
    case settings

    static let initial: AppSection = .dashboard
    static let sidebarGroups = AppSectionGroup.allCases
    static let sidebarSections = sidebarGroups.flatMap(\.sections)

    var id: String { rawValue }

    var primaryWorkspace: PrimaryWorkspace {
        switch self {
        case .dashboard: .decisionBrief
        case .assets: .wealth
        case .analysis: .analysis
        case .plans: .planning
        case .intelligence, .reminders, .reports, .dataQuality: .records
        case .settings: .decisionBrief
        }
    }

    var supportsSearch: Bool {
        searchPrompt != nil
    }

    var searchPrompt: String? {
        switch self {
        case .assets: "搜索资产、账户或机构"
        case .analysis: "搜索顾问报告正文"
        case .intelligence: "搜索事件、来源或关联原因"
        case .plans: "搜索目标、计划、状态或类别"
        case .reports: "搜索周期报告类型、期间或状态"
        default: nil
        }
    }

    var showsGlobalRefresh: Bool {
        self != .intelligence && self != .reminders && self != .reports
    }

    var showsGlobalAddAsset: Bool {
        self != .assets && self != .intelligence && self != .reminders
            && self != .reports
    }

    var title: String {
        switch self {
        case .dashboard: "决策简报"
        case .assets: "财富"
        case .analysis: "分析"
        case .intelligence: "情报"
        case .plans: "计划"
        case .reminders: "财务提醒"
        case .reports: "周期报告"
        case .dataQuality: "数据质量"
        case .settings: "设置"
        }
    }

    var systemImage: String {
        switch self {
        case .dashboard: "chart.pie"
        case .assets: "building.columns"
        case .analysis: "chart.xyaxis.line"
        case .intelligence: "newspaper"
        case .plans: "checklist"
        case .reminders: "bell.badge"
        case .reports: "doc.text"
        case .dataQuality: "checkmark.shield"
        case .settings: "gearshape"
        }
    }
}
