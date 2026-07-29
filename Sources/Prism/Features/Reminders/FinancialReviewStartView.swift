import SwiftUI

struct FinancialReviewStartView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var isStarting = false
    @State private var errorText: String?
    let onStart:
        (FinancialReviewPeriod) async -> String?

    init(
        referenceDate: Date = Date(),
        initialPeriod:
            FinancialReviewPeriod? = nil,
        onStart: @escaping
            (FinancialReviewPeriod) async -> String?
    ) {
        let calendar = Calendar.current
        let defaultStart =
            calendar.dateInterval(
                of: .month,
                for: referenceDate
            )?.start ?? referenceDate
        let defaultEnd =
            calendar.date(
                byAdding:
                    DateComponents(
                        month: 1,
                        day: -1
                    ),
                to: defaultStart
            ) ?? referenceDate
        let start = initialPeriod.flatMap {
            Self.date(
                from: $0.start,
                calendar: calendar
            )
        } ?? defaultStart
        let end = initialPeriod.flatMap {
            Self.date(
                from: $0.end,
                calendar: calendar
            )
        } ?? min(
            defaultEnd,
            referenceDate
        )
        _startDate = State(initialValue: start)
        _endDate = State(initialValue: end)
        self.onStart = onStart
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("复核期间") {
                    DatePicker(
                        "开始日期",
                        selection: $startDate,
                        in: ...Date(),
                        displayedComponents: .date
                    )
                    DatePicker(
                        "结束日期",
                        selection: $endDate,
                        in: startDate...max(
                            startDate,
                            Date()
                        ),
                        displayedComponents: .date
                    )
                }
                Section {
                    Text(
                        "开始时会固定本期已到期的账户、未归属资产、负债和账本版本。同一期间只能有一个未完成会话；关闭应用后仍可继续。"
                    )
                    Text(
                        "有到期事实时，必须形成新的对账、估值、余额或明确的“事实无变化”确认；没有到期事实时会直接记录本期无需更新。"
                    )
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if let errorText {
                    Label(
                        errorText,
                        systemImage:
                            "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                if isStarting {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("取消", role: .cancel) {
                    dismiss()
                }
                .disabled(isStarting)
                Button("开始复核") {
                    start()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isStarting)
            }
            .padding()
        }
        .frame(width: 520, height: 390)
        .interactiveDismissDisabled(isStarting)
    }

    private func start() {
        do {
            let period =
                try FinancialReviewPeriod(
                    start: financialDate(
                        from: startDate
                    ),
                    end: financialDate(
                        from: endDate
                    )
                )
            isStarting = true
            errorText = nil
            Task {
                let error = await onStart(period)
                isStarting = false
                if let error {
                    errorText = error
                } else {
                    dismiss()
                }
            }
        } catch {
            errorText =
                "请选择有效的开始和结束日期。"
        }
    }

    private func financialDate(
        from date: Date
    ) throws -> FinancialDate {
        let values = Calendar.current
            .dateComponents(
                [.year, .month, .day],
                from: date
            )
        guard let year = values.year,
              let month = values.month,
              let day = values.day else {
            throw FinancialReviewSessionError
                .invalidPeriod
        }
        return try FinancialDate(
            year: year,
            month: month,
            day: day
        )
    }

    private static func date(
        from value: FinancialDate,
        calendar: Calendar
    ) -> Date? {
        calendar.date(
            from: DateComponents(
                year: value.year,
                month: value.month,
                day: value.day
            )
        )
    }
}
