import SwiftUI

struct SidebarView: View {
    @Binding var selection: AppSection
    let reminderCount: Int

    var body: some View {
        List(selection: $selection) {
            ForEach(AppSection.sidebarGroups) { group in
                Section(group.title) {
                    ForEach(group.sections) { section in
                        if section == .reminders, reminderCount > 0 {
                            Label(section.title, systemImage: section.systemImage)
                                .badge(reminderCount)
                                .tag(section)
                                .accessibilityLabel("\(section.title)，\(reminderCount) 项待复核")
                        } else {
                            Label(section.title, systemImage: section.systemImage)
                                .tag(section)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Prism")
    }
}
