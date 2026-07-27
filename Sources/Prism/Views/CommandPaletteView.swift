import SwiftUI

struct CommandPaletteView: View {
    let items: [PrismCommandPaletteItem]
    let onDismiss: () -> Void

    @State private var query = ""
    @State private var selection: String?
    @FocusState private var searchIsFocused: Bool

    private var visibleItems: [PrismCommandPaletteItem] {
        guard !query.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).isEmpty else {
            return items
        }
        return items.filter {
            WorkspaceSearch.matches(
                query: query,
                fields: $0.searchFields
            )
        }
    }

    private var groupedItems:
        [(group: String, items: [PrismCommandPaletteItem])]
    {
        Dictionary(grouping: visibleItems, by: \.group)
            .map { (group: $0.key, items: $0.value) }
            .sorted {
                groupOrder($0.group) < groupOrder($1.group)
            }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索或运行命令", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchIsFocused)
                    .onSubmit(performSelection)
                Text("esc")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
            }
            .padding(.horizontal, 16)
            .frame(height: 52)

            Divider()

            if visibleItems.isEmpty {
                ContentUnavailableView(
                    "没有匹配的命令",
                    systemImage: "command",
                    description: Text("尝试工作区名称、对象或动作。")
                )
                .frame(height: 240)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(groupedItems, id: \.group) { group in
                            Text(group.group)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 8)

                            ForEach(group.items) { item in
                                commandRow(item)
                            }
                        }
                    }
                    .padding(8)
                }
                .frame(height: min(CGFloat(visibleItems.count * 48 + 88), 430))
            }
        }
        .frame(width: 620)
        .glassEffect(
            .regular,
            in: .rect(cornerRadius: 22)
        )
        .padding(20)
        .onAppear {
            selection = visibleItems.first?.id
            searchIsFocused = true
        }
        .onChange(of: query) { _, _ in
            selection = visibleItems.first?.id
        }
        .onMoveCommand(perform: moveSelection)
        .onExitCommand(perform: onDismiss)
    }

    private func commandRow(_ item: PrismCommandPaletteItem) -> some View {
        Button {
            item.action()
            onDismiss()
        } label: {
            HStack(spacing: 11) {
                Image(systemName: item.systemImage)
                    .frame(width: 20)
                    .foregroundStyle(PrismTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .foregroundStyle(.primary)
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if let shortcut = item.shortcut {
                    Text(shortcut)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
            .contentShape(Rectangle())
            .background(
                selection == item.id
                    ? PrismTheme.accent.opacity(0.12)
                    : Color.clear,
                in: RoundedRectangle(cornerRadius: 9)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                selection = item.id
            }
        }
        .accessibilityValue(selection == item.id ? "已选择" : "")
    }

    private func performSelection() {
        let item =
            selection.flatMap { selectedID in
                visibleItems.first { $0.id == selectedID }
            }
            ?? visibleItems.first
        item?.action()
        if item != nil { onDismiss() }
    }

    private func moveSelection(_ direction: MoveCommandDirection) {
        let itemIDs = visibleItems.map(\.id)
        guard !itemIDs.isEmpty else { return }
        let currentIndex = selection.flatMap(itemIDs.firstIndex) ?? 0
        switch direction {
        case .down:
            selection = itemIDs[min(currentIndex + 1, itemIDs.count - 1)]
        case .up:
            selection = itemIDs[max(currentIndex - 1, 0)]
        default:
            break
        }
    }

    private func groupOrder(_ group: String) -> Int {
        switch group {
        case "前往": 0
        case "操作": 1
        case "复核": 2
        default: 3
        }
    }
}
