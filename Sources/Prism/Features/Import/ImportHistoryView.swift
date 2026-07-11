import SwiftUI

struct ImportHistoryView: View {
    let store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var batchToRevert: ImportBatch?
    @State private var errorMessage: String?
    @State private var isWorking = false

    private var batches: [ImportBatch] {
        Array(store.snapshot?.importHistory.batches.reversed() ?? [].reversed())
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("导入历史").font(.title2.weight(.semibold))
                    Text("原始文件不会保存；这里只保留加密的批次信息和撤销所需记录。")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(20)
            Divider()
            if batches.isEmpty {
                ContentUnavailableView(
                    "还没有导入记录",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("通过“导入资产快照”写入的批次会显示在这里。")
                )
            } else {
                List(batches, id: \.id) { batch in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: batch.isReverted ? "arrow.uturn.backward.circle" : "checkmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(batch.isReverted ? Color.secondary : Color.green)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(batch.sourceDisplayName).fontWeight(.semibold)
                                Text(batch.isReverted ? "已撤销" : "已导入")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(
                                        (batch.isReverted ? Color.secondary : Color.green)
                                            .opacity(0.12),
                                        in: Capsule()
                                    )
                            }
                            Text(batch.fileName).foregroundStyle(.secondary)
                            HStack(spacing: 14) {
                                Label("\(batch.acceptedRows.count) 项", systemImage: "checkmark")
                                if batch.rejectedRowCount > 0 {
                                    Label("\(batch.rejectedRowCount) 项跳过", systemImage: "exclamationmark.triangle")
                                }
                                Text(batch.importedAt.formatted(date: .abbreviated, time: .shortened))
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            if let revertedAt = batch.revertedAt {
                                Text("撤销于 \(revertedAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if !batch.isReverted {
                            Button("撤销此批次…", role: .destructive) {
                                batchToRevert = batch
                            }
                            .disabled(isWorking)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
            if let errorMessage {
                Divider()
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.bar)
            }
        }
        .frame(minWidth: 680, minHeight: 480)
        .confirmationDialog(
            "撤销整批导入？",
            isPresented: Binding(
                get: { batchToRevert != nil },
                set: { if !$0 { batchToRevert = nil } }
            )
        ) {
            Button("撤销 \(batchToRevert?.acceptedRows.count ?? 0) 项资产", role: .destructive) {
                revertSelectedBatch()
            }
            Button("取消", role: .cancel) { batchToRevert = nil }
        } message: {
            Text("只有尚未修改、且没有新增估值或交易依赖的资产才能安全撤销。其他账本数据不会被改动。")
        }
    }

    private func revertSelectedBatch() {
        guard let id = batchToRevert?.id else { return }
        batchToRevert = nil
        isWorking = true
        errorMessage = nil
        Task {
            if await store.revertAssetImport(batchID: id) == false {
                errorMessage = store.lastError?.userFacingDescription
                    ?? "撤销未完成，现有账本没有变化。"
            }
            isWorking = false
        }
    }
}
