import SwiftUI

struct ComingSoonView: View {
    let section: AppSection

    var body: some View {
        ContentUnavailableView(
            section.title,
            systemImage: section.systemImage,
            description: Text(description)
        )
        .navigationTitle(section.title)
    }

    private var description: String {
        switch section {
        case .analysis: "后续将提供收益、风险与现金流分析。当前请以总览中的可信账本汇总为准。"
        case .intelligence: "市场情报将在数据来源和隐私控制完善后开放，不会自动将账本发送到云端。"
        case .plans: "目标规划将在情景假设和计划版本管理完成后开放。"
        case .reports: "可导出的资产负债与净资产报告正在路线图中；当前不会生成不完整报告。"
        case .settings: "设置位于独立窗口，可使用 ⌘, 打开。"
        default: "此区域将在后续版本开放。"
        }
    }
}
