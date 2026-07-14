import Foundation

enum AppSection: String, CaseIterable, Hashable, Identifiable {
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
    static let sidebarSections: [AppSection] = [
        .dashboard,
        .assets,
        .analysis,
        .intelligence,
        .plans,
        .reports,
        .reminders,
        .dataQuality,
    ]

    var id: String { rawValue }

    var supportsSearch: Bool {
        switch self {
        case .assets, .analysis, .intelligence, .plans, .reports: true
        default: false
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
        case .dashboard: "总览"
        case .assets: "资产"
        case .analysis: "分析"
        case .intelligence: "情报"
        case .plans: "计划"
        case .reminders: "提醒"
        case .reports: "报告"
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
