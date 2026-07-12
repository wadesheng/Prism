import SwiftUI

struct AssetValuationHistoryView: View {
    let asset: Asset
    let valuations: [Valuation]

    @Environment(\.dismiss) private var dismiss
    private let formatter = MoneyFormatter()

    private var rows: [AssetValuationHistoryRow] {
        AssetValuationHistoryPresentation.build(
            assetID: asset.id,
            valuations: valuations
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("估值历史")
                        .font(.title2.weight(.semibold))
                    Text(asset.name)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(20)

            Divider()

            if rows.isEmpty {
                ContentUnavailableView(
                    "还没有估值记录",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("此资产的历史估值会显示在这里。")
                )
            } else {
                Table(rows) {
                    TableColumn("日期") { row in
                        Text(row.asOf.formatted(date: .abbreviated, time: .shortened))
                    }
                    TableColumn("估值") { row in
                        Text(formatter.string(from: row.value))
                            .monospacedDigit()
                    }
                    TableColumn("方式") { row in
                        Text(row.method.displayName)
                    }
                    TableColumn("来源", value: \.source)
                    TableColumn("备注") { row in
                        Text(row.note ?? "—")
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(row.note ?? "—")
                    }
                    .width(min: 120, ideal: 220)
                }
            }
        }
        .frame(minWidth: 560, idealWidth: 820, minHeight: 420, idealHeight: 500)
    }
}
