import SwiftUI

struct ExpectedCashEventsView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let initialSelectedEventID: UUID?

    init(
        store: AppStore,
        snapshot: LedgerSnapshot,
        initialSelectedEventID: UUID? = nil
    ) {
        self.store = store
        self.snapshot = snapshot
        self.initialSelectedEventID = initialSelectedEventID
    }

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selectedEventID: UUID?
    @State private var statusFilter =
        ExpectedCashStatusFilter.all
    @State private var accountFilter =
        ExpectedCashAccountFilter.all
    @State private var dateFilter =
        ExpectedCashDateFilter.all
    @State private var necessityFilter =
        ExpectedCashNecessityFilter.all
    @State private var name = ""
    @State private var direction =
        ExpectedCashEventDirection.outflow
    @State private var necessity =
        ExpectedCashEventNecessity.necessary
    @State private var currency = Currency.cny
    @State private var minimum = ""
    @State private var maximum = ""
    @State private var occurrenceDate =
        Calendar.current.date(
            byAdding: .day,
            value: 7,
            to: Date()
        ) ?? Date()
    @State private var isRecurring = false
    @State private var recurrenceFrequency =
        ExpectedCashRecurrenceFrequency.monthly
    @State private var recurrenceInterval = 1
    @State private var hasEndDate = false
    @State private var recurrenceEndDate =
        Calendar.current.date(
            byAdding: .year,
            value: 1,
            to: Date()
        ) ?? Date()
    @State private var accountID: UUID?
    @State private var isSaving = false
    @State private var errorText: String?

    private var events: [ExpectedCashEventVersion] {
        snapshot.expectedCashEventHistory.latest
            .filter {
                guard statusFilter.includes(
                    occurrences:
                        occurrences(for: $0.eventID),
                    status: occurrenceStatus
                ),
                accountFilter.includes(
                    accountID: $0.accountID
                ),
                necessityFilter.includes(
                    $0.necessity
                ),
                dateFilter.includes(
                    event: $0,
                    occurrences:
                        occurrences(for: $0.eventID),
                    referenceDate: Date()
                ) else {
                    return false
                }
                let accountName = $0.accountID
                    .flatMap { id in
                        snapshot.accounts.first {
                            $0.id == id
                        }?.name
                    } ?? "未分配"
                return WorkspaceSearch.matches(
                    query: query,
                    fields: [
                        $0.name,
                        $0.direction.displayName,
                        $0.necessity.displayName,
                        $0.amount.minimum.currency.rawValue,
                        financialDateText(
                            $0.occurrenceDate
                        ),
                        accountName,
                        $0.recurrence?
                            .displayName ?? "一次性",
                    ] + occurrences(for: $0.eventID)
                        .map {
                            occurrenceStatus($0)
                                .displayName
                        }
                )
            }
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                filterBar
                Divider()
                Group {
                if events.isEmpty {
                    ContentUnavailableView(
                        query.isEmpty
                            ? "还没有现金事项"
                            : "没有匹配事项",
                        systemImage: "calendar.badge.plus",
                        description: Text(
                            query.isEmpty
                                ? "记录未来确定或有区间的收入、支出；不会创建交易或自动转账。"
                                : "尝试名称、日期、币种或必要性。"
                        )
                    )
                } else {
                    List(
                        events,
                        selection: $selectedEventID
                    ) { event in
                        VStack(
                            alignment: .leading,
                            spacing: 5
                        ) {
                            HStack {
                                Text(event.name)
                                    .font(.headline)
                                Spacer()
                                Text(
                                    event.direction
                                        .displayName
                                )
                                .foregroundStyle(
                                    event.direction == .inflow
                                        ? .green : .orange
                                )
                            }
                            Text(
                                "\(financialDateText(event.occurrenceDate)) · \(rangeText(event.amount)) · \(event.recurrence?.displayName ?? "一次性") · \(event.necessity.displayName) · v\(event.version)"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .tag(event.eventID)
                    }
                }
            }
            .searchable(
                text: $query,
                prompt: "搜索名称、日期或币种"
            )
            .navigationTitle("现金事项")
            .toolbar {
                ToolbarItem {
                    Button {
                        resetEditor()
                    } label: {
                        Label(
                            "新增事项",
                            systemImage: "plus"
                    )
                }
                }
            }
            }
        } detail: {
            editor
        }
        .frame(minWidth: 820, minHeight: 540)
        .onAppear {
            guard let initialSelectedEventID,
                  snapshot.expectedCashEventHistory.latest.contains(
                    where: { $0.eventID == initialSelectedEventID }
                  ) else {
                return
            }
            selectedEventID = initialSelectedEventID
        }
        .onChange(of: selectedEventID) {
            _, eventID in
            guard let eventID,
                  let event = snapshot
                    .expectedCashEventHistory.latest
                    .first(where: {
                        $0.eventID == eventID
                    }) else {
                return
            }
            load(event)
        }
        .onChange(of: query) { _, _ in
            repairSelection()
        }
        .onChange(of: statusFilter) { _, _ in
            repairSelection()
        }
        .onChange(of: accountFilter) { _, _ in
            repairSelection()
        }
        .onChange(of: dateFilter) { _, _ in
            repairSelection()
        }
        .onChange(of: necessityFilter) { _, _ in
            repairSelection()
        }
        .onChange(of: snapshot.revision) { _, _ in
            repairSelection()
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("完成") { dismiss() }
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            Picker("状态", selection: $statusFilter) {
                ForEach(
                    ExpectedCashStatusFilter.allCases,
                    id: \.self
                ) {
                    Text($0.displayName).tag($0)
                }
            }
            Picker("账户", selection: $accountFilter) {
                Text("全部账户")
                    .tag(ExpectedCashAccountFilter.all)
                Text("未分配")
                    .tag(
                        ExpectedCashAccountFilter
                            .unassigned
                    )
                ForEach(
                    snapshot.accounts.filter {
                        !$0.isArchived
                    }
                ) {
                    Text($0.name)
                        .tag(
                            ExpectedCashAccountFilter
                                .account($0.id)
                        )
                }
            }
            Picker("日期", selection: $dateFilter) {
                ForEach(
                    ExpectedCashDateFilter.allCases,
                    id: \.self
                ) {
                    Text($0.displayName).tag($0)
                }
            }
            Picker(
                "必要性",
                selection: $necessityFilter
            ) {
                ForEach(
                    ExpectedCashNecessityFilter
                        .allCases,
                    id: \.self
                ) {
                    Text($0.displayName).tag($0)
                }
            }
            }
        .labelsHidden()
        .padding(8)
    }

    private var editor: some View {
        Form {
            Section("事项") {
                TextField("名称", text: $name)
                Picker("方向", selection: $direction) {
                    ForEach(
                        ExpectedCashEventDirection.allCases,
                        id: \.self
                    ) {
                        Text($0.displayName).tag($0)
                    }
                }
                Picker("必要性", selection: $necessity) {
                    ForEach(
                        ExpectedCashEventNecessity.allCases,
                        id: \.self
                    ) {
                        Text($0.displayName).tag($0)
                    }
                }
                DatePicker(
                    "发生日期",
                    selection: $occurrenceDate,
                    displayedComponents: .date
                )
                Picker(
                    "关联账户",
                    selection: $accountID
                ) {
                    Text("不分配到具体账户")
                        .tag(UUID?.none)
                    ForEach(
                        snapshot.accounts.filter {
                            !$0.isArchived
                        }
                    ) {
                        Text($0.name)
                            .tag(UUID?.some($0.id))
                    }
                }
                Toggle(
                    "周期事项",
                    isOn: $isRecurring
                )
                if isRecurring {
                    Picker(
                        "重复频率",
                        selection: $recurrenceFrequency
                    ) {
                        ForEach(
                            ExpectedCashRecurrenceFrequency
                                .allCases,
                            id: \.self
                        ) {
                            Text($0.displayName)
                                .tag($0)
                        }
                    }
                    Stepper(
                        "每 \(recurrenceInterval) 个周期",
                        value: $recurrenceInterval,
                        in: 1...52
                    )
                    Toggle(
                        "设置结束日期",
                        isOn: $hasEndDate
                    )
                    if hasEndDate {
                        DatePicker(
                            "结束日期",
                            selection:
                                $recurrenceEndDate,
                            displayedComponents: .date
                        )
                    }
                }
            }
            Section("金额区间") {
                Picker("币种", selection: $currency) {
                    ForEach(Currency.allCases, id: \.self) {
                        Text($0.rawValue).tag($0)
                    }
                }
                TextField("最小金额", text: $minimum)
                TextField(
                    "最大金额（精确金额可与最小值相同）",
                    text: $maximum
                )
                Text(
                    "预测保留上下界，不把金额区间压平成一个平均数。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if let errorText {
                Section {
                    Label(
                        errorText,
                        systemImage:
                            "exclamationmark.triangle"
                    )
                    .foregroundStyle(.red)
                }
            }
            if let selectedEventID {
                Section("Occurrence 状态") {
                    let values = occurrences(
                        for: selectedEventID
                    )
                    if values.isEmpty {
                        Text(
                            "当前 90 天窗口没有实例。"
                        )
                        .foregroundStyle(.secondary)
                    } else {
                        ForEach(values) { occurrence in
                            occurrenceRow(occurrence)
                        }
                    }
                }
            }
            Section {
                HStack {
                    Spacer()
                    Button(
                        selectedEventID == nil
                            ? "添加事项"
                            : "保存新版本"
                    ) {
                        save()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSaving)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(
            selectedEventID == nil
                ? "新增现金事项"
                : "编辑现金事项"
        )
    }

    private func save() {
        guard let minimumDecimal =
                Decimal(string: minimum),
              let maximumDecimal =
                Decimal(string: maximum) else {
            errorText = "请输入有效的金额区间。"
            return
        }
        let calendar = Calendar.current
        let components = calendar.dateComponents(
            [.year, .month, .day],
            from: occurrenceDate
        )
        guard let year = components.year,
              let month = components.month,
              let day = components.day,
              let financialDate = try? FinancialDate(
                  year: year,
                  month: month,
                  day: day
              ),
              let amount = try? ExpectedCashAmountRange(
                  minimum: Money(
                      minimumDecimal,
                      currency: currency
                  ),
                  maximum: Money(
                      maximumDecimal,
                      currency: currency
                  )
              ) else {
            errorText =
                "金额需为同币种非负区间，且最大金额必须大于 0。"
            return
        }
        let recurrence: ExpectedCashRecurrenceRule?
        if isRecurring {
            let endDate: FinancialDate?
            if hasEndDate {
                let end = calendar.dateComponents(
                    [.year, .month, .day],
                    from: recurrenceEndDate
                )
                guard let year = end.year,
                      let month = end.month,
                      let day = end.day,
                      let value = try? FinancialDate(
                          year: year,
                          month: month,
                          day: day
                      ) else {
                    errorText =
                        "请选择有效的周期结束日期。"
                    return
                }
                endDate = value
            } else {
                endDate = nil
            }
            guard let value =
                    try? ExpectedCashRecurrenceRule(
                        frequency:
                            recurrenceFrequency,
                        interval:
                            recurrenceInterval,
                        endDate: endDate
                    ) else {
                errorText = "周期规则无效。"
                return
            }
            recurrence = value
        } else {
            recurrence = nil
        }
        isSaving = true
        errorText = nil
        Task { @MainActor in
            let saved: Bool
            if let selectedEventID {
                saved = await store
                    .updateExpectedCashEvent(
                        eventID: selectedEventID,
                        name: name,
                        direction: direction,
                        amount: amount,
                        occurrenceDate: financialDate,
                        necessity: necessity,
                        recurrence: recurrence,
                        accountID: accountID
                    )
            } else {
                saved = await store.addExpectedCashEvent(
                    name: name,
                    direction: direction,
                    amount: amount,
                    occurrenceDate: financialDate,
                    necessity: necessity,
                    recurrence: recurrence,
                    accountID: accountID
                )
            }
            isSaving = false
            if saved {
                resetEditor()
            } else {
                errorText = store.lastError?
                    .userFacingDescription
                    ?? "保存失败，账本未被更改。"
            }
        }
    }

    private func load(
        _ event: ExpectedCashEventVersion
    ) {
        name = event.name
        direction = event.direction
        necessity = event.necessity
        currency = event.amount.minimum.currency
        minimum = decimalText(
            event.amount.minimum.amount
        )
        maximum = decimalText(
            event.amount.maximum.amount
        )
        occurrenceDate =
            event.occurrenceDate.utcStartDate
        isRecurring = event.recurrence != nil
        recurrenceFrequency =
            event.recurrence?.frequency ?? .monthly
        recurrenceInterval =
            event.recurrence?.interval ?? 1
        hasEndDate =
            event.recurrence?.endDate != nil
        recurrenceEndDate =
            event.recurrence?.endDate?
                .utcStartDate
                ?? occurrenceDate
        accountID = event.accountID
        errorText = nil
    }

    private func resetEditor() {
        selectedEventID = nil
        name = ""
        direction = .outflow
        necessity = .necessary
        currency = snapshot.reportingCurrency
        minimum = ""
        maximum = ""
        isRecurring = false
        recurrenceFrequency = .monthly
        recurrenceInterval = 1
        hasEndDate = false
        accountID = nil
        occurrenceDate = Calendar.current.date(
            byAdding: .day,
            value: 7,
            to: Date()
        ) ?? Date()
        errorText = nil
    }

    @ViewBuilder
    private func occurrenceRow(
        _ occurrence: ExpectedCashOccurrence
    ) -> some View {
        let status = occurrenceStatus(occurrence)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(
                    financialDateText(
                        occurrence.scheduledDate
                    )
                )
                Spacer()
                Text(status.displayName)
                    .foregroundStyle(
                        status == .dueConfirmation
                            ? .orange : .secondary
                    )
            }
            if status == .dueConfirmation
                || status == .futurePending {
                HStack {
                    Button("确认已发生") {
                        resolve(
                            occurrence,
                            as: .occurred
                        )
                    }
                    Button("跳过") {
                        resolve(
                            occurrence,
                            as: .skipped
                        )
                    }
                    Button("改期到表单日期") {
                        let components =
                            Calendar.current
                                .dateComponents(
                                    [.year, .month, .day],
                                    from: occurrenceDate
                                )
                        guard let year =
                                components.year,
                              let month =
                                components.month,
                              let day = components.day,
                              let newDate =
                                try? FinancialDate(
                                    year: year,
                                    month: month,
                                    day: day
                                ) else {
                            return
                        }
                        resolve(
                            occurrence,
                            as: .rescheduled,
                            newDate: newDate
                        )
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func resolve(
        _ occurrence: ExpectedCashOccurrence,
        as status: ExpectedCashOccurrenceStatus,
        newDate: FinancialDate? = nil
    ) {
        Task { @MainActor in
            let saved = await store
                .resolveExpectedCashOccurrence(
                    occurrenceID: occurrence.id,
                    as: status,
                    rescheduledTo: newDate
                )
            if !saved {
                errorText = store.lastError?
                    .userFacingDescription
                    ?? "状态更新失败。"
            }
        }
    }

    private func occurrences(
        for eventID: UUID
    ) -> [ExpectedCashOccurrence] {
        snapshot.expectedCashOccurrenceHistory
            .occurrences.filter {
                $0.eventID == eventID
            }
    }

    private func repairSelection() {
        guard let selectedEventID else {
            return
        }
        if !events.contains(where: {
            $0.eventID == selectedEventID
        }) {
            self.selectedEventID =
                events.first?.eventID
        }
    }

    private func occurrenceStatus(
        _ occurrence: ExpectedCashOccurrence
    ) -> ExpectedCashOccurrenceStatus {
        let calendar =
            BusinessDateValidator.utcGregorianCalendar()
        guard let components =
                BusinessDateValidator.supportedComponents(
                    for: Date(),
                    calendar: calendar
                ),
              let today = try? FinancialDate(
                  year: components.year,
                  month: components.month,
                  day: components.day
              ) else {
            return .futurePending
        }
        return snapshot.expectedCashOccurrenceHistory
            .status(for: occurrence, on: today)
    }

    private func rangeText(
        _ range: ExpectedCashAmountRange
    ) -> String {
        let currency = range.minimum.currency.rawValue
        if range.minimum == range.maximum {
            return "\(currency) \(decimalText(range.minimum.amount))"
        }
        return "\(currency) \(decimalText(range.minimum.amount))–\(decimalText(range.maximum.amount))"
    }

    private func decimalText(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }

    private func financialDateText(
        _ date: FinancialDate
    ) -> String {
        String(
            format: "%04d-%02d-%02d",
            date.year,
            date.month,
            date.day
        )
    }
}

private extension ExpectedCashEventDirection {
    var displayName: String {
        switch self {
        case .inflow: "流入"
        case .outflow: "流出"
        }
    }
}

private extension ExpectedCashEventNecessity {
    var displayName: String {
        switch self {
        case .necessary: "必要"
        case .optional: "可选"
        }
    }
}

private extension ExpectedCashRecurrenceFrequency {
    var displayName: String {
        switch self {
        case .weekly: "周"
        case .monthly: "月"
        case .quarterly: "季度"
        case .yearly: "年"
        }
    }
}

private extension ExpectedCashRecurrenceRule {
    var displayName: String {
        let suffix = endDate.map {
            "，至 \(String(format: "%04d-%02d-%02d", $0.year, $0.month, $0.day))"
        } ?? ""
        return "每 \(interval) \(frequency.displayName)\(suffix)"
    }
}

private extension ExpectedCashOccurrenceStatus {
    var displayName: String {
        switch self {
        case .futurePending: "未来待发生"
        case .dueConfirmation: "到期待确认"
        case .occurred: "已发生"
        case .skipped: "已跳过"
        case .rescheduled: "已改期"
        }
    }
}

private enum ExpectedCashStatusFilter:
    String,
    CaseIterable,
    Hashable
{
    case all
    case pending
    case due
    case resolved

    var displayName: String {
        switch self {
        case .all: "全部状态"
        case .pending: "待发生"
        case .due: "待确认"
        case .resolved: "已处理"
        }
    }

    func includes(
        occurrences: [ExpectedCashOccurrence],
        status: (ExpectedCashOccurrence)
            -> ExpectedCashOccurrenceStatus
    ) -> Bool {
        if self == .all { return true }
        if occurrences.isEmpty {
            return self == .pending
        }
        return occurrences.contains {
            switch (self, status($0)) {
            case (.pending, .futurePending),
                 (.due, .dueConfirmation),
                 (.resolved, .occurred),
                 (.resolved, .skipped),
                 (.resolved, .rescheduled):
                true
            default:
                false
            }
        }
    }
}

private enum ExpectedCashAccountFilter:
    Hashable
{
    case all
    case unassigned
    case account(UUID)

    func includes(accountID: UUID?) -> Bool {
        switch self {
        case .all:
            true
        case .unassigned:
            accountID == nil
        case .account(let id):
            accountID == id
        }
    }
}

private enum ExpectedCashNecessityFilter:
    String,
    CaseIterable,
    Hashable
{
    case all
    case necessary
    case optional

    var displayName: String {
        switch self {
        case .all: "全部必要性"
        case .necessary: "必要"
        case .optional: "可选"
        }
    }

    func includes(
        _ necessity:
            ExpectedCashEventNecessity
    ) -> Bool {
        switch self {
        case .all:
            true
        case .necessary:
            necessity == .necessary
        case .optional:
            necessity == .optional
        }
    }
}

private enum ExpectedCashDateFilter:
    String,
    CaseIterable,
    Hashable
{
    case all
    case next30Days
    case next90Days
    case overdue

    var displayName: String {
        switch self {
        case .all: "全部日期"
        case .next30Days: "未来 30 天"
        case .next90Days: "未来 90 天"
        case .overdue: "已到期"
        }
    }

    func includes(
        event: ExpectedCashEventVersion,
        occurrences: [ExpectedCashOccurrence],
        referenceDate: Date
    ) -> Bool {
        guard self != .all else { return true }
        let calendar =
            BusinessDateValidator.utcGregorianCalendar()
        guard let reference =
                BusinessDateValidator
                    .supportedComponents(
                        for: referenceDate,
                        calendar: calendar
                    ),
              let referenceDay =
                BusinessDateValidator.startOfDay(
                    year: reference.year,
                    month: reference.month,
                    day: reference.day,
                    calendar: calendar
                ) else {
            return false
        }
        let dates = occurrences.isEmpty
            ? [event.occurrenceDate]
            : occurrences.map(\.scheduledDate)
        return dates.contains { date in
            let days = calendar.dateComponents(
                [.day],
                from: referenceDay,
                to: date.utcStartDate
            ).day ?? .max
            return switch self {
            case .all:
                true
            case .next30Days:
                (0...30).contains(days)
            case .next90Days:
                (0...90).contains(days)
            case .overdue:
                days <= 0
            }
        }
    }
}
