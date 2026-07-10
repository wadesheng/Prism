import SwiftUI

struct SectionPlaceholderView: View {
    let section: AppSection

    var body: some View {
        ContentUnavailableView {
            Label(section.title, systemImage: section.systemImage)
        } description: {
            Text("项目骨架已就绪，功能将在需求文档确认后分阶段实现。")
        }
    }
}
