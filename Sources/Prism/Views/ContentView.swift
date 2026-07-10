import SwiftUI

struct ContentView: View {
    @State private var selection = AppSection.initial

    var body: some View {
        NavigationSplitView {
            SidebarView(selection: $selection)
        } detail: {
            SectionPlaceholderView(section: selection)
        }
        .navigationTitle(selection.title)
    }
}
