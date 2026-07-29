import SwiftUI

struct ActionPlanConfirmationView: View {
    let store: AppStore
    let proposal: ActionPlanProposal
    let referenceDate: Date
    let diagnostics: LocalDiagnosticsController?
    private let minimumDate: Date

    @Environment(\.dismiss) private var dismiss
    @State private var title = "资产配置复核"
    @State private var reviewDate: Date
    @State private var targetDate: Date
    @State private var isSaving = false
    @State private var errorText: String?

    init(
        store: AppStore,
        proposal: ActionPlanProposal,
        referenceDate: Date,
        diagnostics: LocalDiagnosticsController?
    ) {
        self.store = store
        self.proposal = proposal
        self.referenceDate = referenceDate
        self.diagnostics = diagnostics
        let calendar = Calendar.current
        minimumDate = calendar.startOfDay(for: referenceDate)
        _reviewDate = State(initialValue: calendar.date(
            byAdding: .day,
            value: 14,
            to: referenceDate
        ) ?? referenceDate)
        _targetDate = State(initialValue: calendar.date(
            byAdding: .day,
            value: 30,
            to: referenceDate
        ) ?? referenceDate)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("确认行动计划")
                        .font(.title2.bold())
                    Text("计划来自当前类别配置事实，保存前仍由你明确确认。")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(22)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Form {
                        TextField("计划名称", text: $title)
                        DatePicker("复盘日", selection: $reviewDate, displayedComponents: .date)
                        DatePicker("目标日", selection: $targetDate, displayedComponents: .date)
                    }
                    .formStyle(.grouped)

                    Text("需要确认的类别")
                        .font(.headline)
                    ForEach(proposal.tasks) { task in
                        HStack(spacing: 12) {
                            Image(systemName: task.categorySnapshot.status == .belowMinimum
                                ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(actionPlanCategoryName(task.categorySnapshot.category))
                                    .fontWeight(.semibold)
                                Text(
                                    "当前 \(actionPlanPercent(task.categorySnapshot.currentWeight)) · "
                                        + "目标 \(actionPlanPercent(task.categorySnapshot.targetWeight))"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(actionPlanPriorityText(task.priority))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.orange.opacity(0.12), in: Capsule())
                        }
                        .padding(12)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
                    }

                    Label(
                        "Prism 仅记录类别级复核任务，不推荐具体证券，不会自动交易，也无法从资产变化推断任务执行效果。",
                        systemImage: "lock.shield"
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)

                    if let message = validationMessage ?? errorText {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
                .padding(22)
            }

            Divider()
            HStack {
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("确认并保存") { confirm() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(validationMessage != nil || isSaving)
            }
            .padding(16)
        }
        .frame(minWidth: 620, idealWidth: 680, minHeight: 620)
    }

    private var validationMessage: String? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "请输入计划名称。"
        }
        if title.utf8.count > 512 { return "计划名称过长。" }
        let liveMinimumDate = max(
            minimumDate,
            Calendar.current.startOfDay(for: max(Date(), store.snapshot?.updatedAt ?? Date()))
        )
        if Calendar.current.startOfDay(for: reviewDate) < liveMinimumDate ||
            Calendar.current.startOfDay(for: targetDate) < liveMinimumDate {
            return "复盘日和目标日不能早于确认日。"
        }
        if Calendar.current.startOfDay(for: reviewDate) > Calendar.current.startOfDay(for: targetDate) {
            return "复盘日不能晚于目标日。"
        }
        return nil
    }

    private func confirm() {
        guard validationMessage == nil,
              let review = actionPlanFinancialDate(reviewDate),
              let target = actionPlanFinancialDate(targetDate) else { return }
        isSaving = true
        errorText = nil
        Task {
            let confirmedAt = max(Date(), store.snapshot?.updatedAt ?? Date())
            let saved = await store.confirmActionPlan(
                proposalFingerprint: proposal.fingerprint,
                title: title,
                targetDate: target,
                reviewDate: review,
                at: confirmedAt,
                timeZone: .current
            )
            diagnostics?.enqueueRecord(
                event: .actionPlanSaved,
                result: saved ? .succeeded : .failed,
                failure: saved ? nil : .validationFailed
            )
            isSaving = false
            if saved {
                dismiss()
            } else {
                errorText = store.lastError?.userFacingDescription
                    ?? "账本已变化，请关闭后重新生成计划。"
            }
        }
    }
}

func actionPlanFinancialDate(_ date: Date) -> FinancialDate? {
    let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
    guard let year = components.year, let month = components.month, let day = components.day else {
        return nil
    }
    return try? FinancialDate(year: year, month: month, day: day)
}

func actionPlanPercent(_ value: Decimal) -> String {
    NSDecimalNumber(decimal: value).doubleValue.formatted(
        .percent.precision(.fractionLength(1))
    )
}

func actionPlanPriorityText(_ priority: ActionPlanPriority) -> String {
    switch priority {
    case .critical: "最高优先"
    case .high: "高优先"
    case .medium: "中优先"
    case .low: "低优先"
    }
}

func actionPlanCategoryName(_ category: AssetCategory) -> String {
    switch category {
    case .cash: "现金"
    case .deposit: "存款"
    case .stock: "股票"
    case .fund: "基金"
    case .wealthManagement: "理财"
    case .bond: "债券"
    case .realEstate: "房产"
    case .insuranceCashValue: "保险现金价值"
    case .pension: "养老金"
    case .other: "其他资产"
    }
}
