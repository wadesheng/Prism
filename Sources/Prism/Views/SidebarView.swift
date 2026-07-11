import SwiftUI

struct SidebarView: View {
    @Binding var selection: AppSection
    let reminderCount: Int

    var body: some View {
        List(AppSection.sidebarSections, selection: $selection) { section in
            if section == .reminders, reminderCount > 0 {
                Label(section.title, systemImage: section.systemImage)
                    .badge(reminderCount)
                    .tag(section)
                    .accessibilityLabel("提醒，\(reminderCount) 项待复核")
            } else {
                Label(section.title, systemImage: section.systemImage)
                    .tag(section)
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Prism")
    }
}
