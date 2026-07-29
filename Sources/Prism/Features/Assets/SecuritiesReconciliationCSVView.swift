import SwiftUI
import UniformTypeIdentifiers

struct SecuritiesReconciliationCSVView: View {
    @Environment(\.dismiss) private var dismiss

    let store: AppStore
    let account: Account
    let financialReviewRoute:
        FinancialReviewEvidenceRoute?

    init(
        store: AppStore,
        account: Account,
        financialReviewRoute:
            FinancialReviewEvidenceRoute? = nil
    ) {
        self.store = store
        self.account = account
        self.financialReviewRoute =
            financialReviewRoute
    }

    @State private var file: CSVImportFile?
    @State private var headers: [String] = []
    @State private var assignments:
        [SecuritiesReconciliationColumn: Int] = [:]
    @State private var sourceLabel = ""
    @State private var preview: SecuritiesReconciliationPreview?
    @State private var resolutions: [Int: ResolutionChoice] = [:]
    @State private var categories: [Int: AssetCategory] = [:]
    @State private var liquidities: [Int: LiquidityLevel] = [:]
    @State private var confirmedQuantityRows: Set<Int> = []
    @State private var confirmedCostRows: Set<Int> = []
    @State private var costKinds:
        [Int: CostBasisReconciliationKind] = [:]
    @State private var cashAssetName = ""
    @State private var isChoosingFile = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    private let formatter = MoneyFormatter()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Form {
                    targetSection
                    fileSection
                    if !headers.isEmpty {
                        mappingSection
                    }
                    if let preview {
                        previewSection(preview)
                    }
                    if let errorMessage {
                        Section {
                            Label(
                                errorMessage,
                                systemImage:
                                    "exclamationmark.triangle.fill"
                            )
                            .foregroundStyle(.red)
                        }
                    }
                }
                .formStyle(.grouped)
                Divider()
                footer
            }
            .navigationTitle("导入证券持仓快照")
        }
        .frame(minWidth: 840, idealWidth: 920, minHeight: 720)
        .interactiveDismissDisabled(isWorking)
        .fileImporter(
            isPresented: $isChoosingFile,
            allowedContentTypes: [.commaSeparatedText, .plainText],
            allowsMultipleSelection: false,
            onCompletion: chooseFile
        )
        .onChange(of: assignments) { _, _ in resetPreview() }
        .onChange(of: sourceLabel) { _, _ in resetPreview() }
    }

    private var targetSection: some View {
        Section("目标账户（读取文件前已确定）") {
            LabeledContent("账户", value: account.name)
            LabeledContent("类型", value: account.type.displayName)
            LabeledContent("账户主币种", value: account.baseCurrency.isoCode)
            if let route =
                financialReviewRoute {
                Label(
                    "本次导入用于截至 \(route.cutoffLabel) 的财务复核；请确认文件日期列记录该截止日或更早的期末事实。",
                    systemImage: "calendar.badge.clock"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Text("只处理这个活跃证券账户；Prism 不会根据文件名、账户号或持仓内容猜测目标账户。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var fileSection: some View {
        Section("CSV 文件") {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(file?.fileName ?? "尚未选择文件")
                    if let file {
                        Text(
                            "\(encodingTitle(file.encoding)) · "
                                + ByteCountFormatter.string(
                                    fromByteCount: Int64(file.byteCount),
                                    countStyle: .file
                                )
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(file == nil ? "选择…" : "更换…") {
                    isChoosingFile = true
                }
                .disabled(isWorking)
            }
            Text("路径和文件名不写入账本；审计只保留内容指纹、安全来源标签和标准化持仓事实。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var mappingSection: some View {
        Section("显式列映射") {
            ForEach(
                SecuritiesReconciliationColumn.allCases,
                id: \.self
            ) { column in
                Picker(
                    columnTitle(column)
                        + (column.isRequired ? " *" : ""),
                    selection: mappingBinding(for: column)
                ) {
                    if !column.isRequired {
                        Text("未映射").tag(Int?.none)
                    }
                    ForEach(
                        Array(headers.enumerated()),
                        id: \.offset
                    ) { index, header in
                        Text(
                            "\(header.isEmpty ? "未命名列" : header)"
                                + " · 第 \(index + 1) 列"
                        )
                        .tag(Int?.some(index))
                    }
                }
            }
            TextField(
                "安全来源标签（可选）",
                text: $sourceLabel,
                prompt: Text("例如 券商月结单")
            )
            if mapping == nil {
                Label(
                    "至少映射日期、币种和当前市值，且每列只能使用一次。",
                    systemImage: "exclamationmark.triangle"
                )
                .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private func previewSection(
        _ preview: SecuritiesReconciliationPreview
    ) -> some View {
        Section("标准化预览") {
            LabeledContent(
                "持仓行",
                value: "\(preview.positionRows.count)"
            )
            LabeledContent(
                "现金行",
                value: "\(preview.cashRows.count)"
            )
            LabeledContent(
                "错误行",
                value: "\(preview.invalidRows.count)"
            )
            if !snapshotTotals(preview).isEmpty {
                LabeledContent(
                    "文件持仓市值（仅交叉检查）",
                    value: snapshotTotals(preview)
                )
                Text("该合计不会成为可编辑的账户总额；账户总额仍由资产最新估值派生。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !preview.invalidRows.isEmpty {
                DisclosureGroup("查看脱敏错误行") {
                    ForEach(preview.invalidRows) { row in
                        Text(
                            "第 \(row.sourceRow) 行 · "
                                + row.errors.map(errorTitle)
                                    .joined(separator: "、")
                        )
                        .font(.caption)
                    }
                }
            }
        }

        if !preview.positionRows.isEmpty {
            Section("匹配与决策") {
                ForEach(preview.positionRows) { row in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text(
                                "第 \(row.sourceRow) 行 · "
                                    + row.snapshot.name
                            )
                            Spacer()
                            Text(
                                formatter.string(
                                    from: row.snapshot.currentValue
                                )
                            )
                            .monospacedDigit()
                        }
                        Text(matchTitle(row.match))
                            .font(.caption)
                            .foregroundStyle(matchColor(row.match))
                        resolutionEditor(row)
                        adjustmentControls(row)
                    }
                    .padding(.vertical, 3)
                }
            }
        }

        if !preview.cashRows.isEmpty {
            Section("账户内现金") {
                Text("现金行复用现金对账路径，并单独确认；确认后请基于最新账本数据重新生成持仓预览。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(
                    "缺少对应现金 Asset 时使用的名称",
                    text: $cashAssetName,
                    prompt: Text("例如 证券账户美元现金")
                )
                ForEach(preview.cashRows) { row in
                    HStack {
                        Text("第 \(row.sourceRow) 行")
                        Spacer()
                        Text(formatter.string(from: row.input.balance))
                        Button("单独确认现金") {
                            confirmCash(row)
                        }
                        .disabled(isWorking)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func resolutionEditor(
        _ row: SecuritiesPositionPreviewRow
    ) -> some View {
        switch row.match {
        case .matched:
            Text("将追加当前市值估值；相同日期相同金额不会重复写入。")
                .font(.caption)
                .foregroundStyle(.secondary)
        case let .ambiguous(candidateIDs, _):
            Picker(
                "处理方式",
                selection: resolutionBinding(for: row.sourceRow)
            ) {
                Text("保留未解决").tag(ResolutionChoice.unresolved)
                ForEach(candidateIDs, id: \.self) { assetID in
                    Text(
                        "匹配到 "
                            + (assetName(assetID) ?? "未知 Asset")
                    )
                    .tag(ResolutionChoice.existing(assetID))
                }
                if row.snapshot.instrumentIdentifier != nil {
                    Text("创建新 Asset")
                        .tag(ResolutionChoice.create)
                }
            }
            createFieldsIfNeeded(row)
        case .unmatchedReliableCandidate:
            Picker(
                "处理方式",
                selection: resolutionBinding(for: row.sourceRow)
            ) {
                Text("保留未解决").tag(ResolutionChoice.unresolved)
                Text("确认创建新 Asset")
                    .tag(ResolutionChoice.create)
            }
            createFieldsIfNeeded(row)
        }
    }

    @ViewBuilder
    private func createFieldsIfNeeded(
        _ row: SecuritiesPositionPreviewRow
    ) -> some View {
        if resolutions[row.sourceRow] == .create {
            Picker(
                "资产类别",
                selection: categoryBinding(for: row.sourceRow)
            ) {
                ForEach(
                    [AssetCategory.stock, .fund, .bond],
                    id: \.self
                ) {
                    Text($0.displayName).tag($0)
                }
            }
            Picker(
                "流动性",
                selection: liquidityBinding(for: row.sourceRow)
            ) {
                ForEach(LiquidityLevel.allCases, id: \.self) {
                    Text($0.displayName).tag($0)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("取消", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .disabled(isWorking)
            Spacer()
            if isWorking {
                ProgressView().controlSize(.small)
            }
            if preview == nil {
                Button("生成匹配预览") { generatePreview() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(file == nil || mapping == nil || isWorking)
            } else {
                Button("返回映射") { resetPreview() }
                    .disabled(isWorking)
                Button("确认持仓决策并写入") { confirmPositions() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(
                        preview?.positionRows.isEmpty != false
                            || isWorking
                    )
            }
        }
        .padding(16)
    }

    private var mapping: SecuritiesReconciliationMapping? {
        try? SecuritiesReconciliationMapping(
            assignments: assignments
        )
    }

    private func chooseFile(_ result: Result<[URL], Error>) {
        guard case let .success(urls) = result,
              let url = urls.first else {
            if case .failure = result {
                errorMessage = "未能读取所选文件。"
            }
            return
        }
        isWorking = true
        errorMessage = nil
        Task {
            do {
                let loaded = try await Task.detached(
                    priority: .userInitiated
                ) {
                    let file = try CSVImportFileReader().read(url: url)
                    let records = try CSVParser().parse(
                        file.text,
                        limits: CSVLimits(
                            maxUTF8Bytes:
                                CSVImportFileReader
                                    .defaultMaximumByteCount,
                            maxRecords:
                                SecuritiesReconciliationCSVService
                                    .maximumCandidateCount + 1,
                            maxColumns:
                                SecuritiesReconciliationMapping
                                    .maximumSourceColumnCount,
                            maxFieldCharacters:
                                SecuritiesReconciliationCSVService
                                    .maximumFieldCharacters
                        )
                    )
                    return (file, records.first?.fields)
                }.value
                guard let header = loaded.1 else {
                    throw SecuritiesReconciliationCSVError.emptyFile
                }
                file = loaded.0
                headers = header
                assignments = suggestedAssignments(header)
                resetPreview()
            } catch let error as CSVImportFileError {
                errorMessage = fileErrorTitle(error)
            } catch {
                errorMessage = "CSV 格式无法安全读取，请检查文件大小、编码和列数。"
            }
            isWorking = false
        }
    }

    private func generatePreview() {
        guard let file, let mapping,
              let snapshot = store.snapshot else { return }
        isWorking = true
        errorMessage = nil
        Task {
            let result = await Task.detached(
                priority: .userInitiated
            ) {
                SecuritiesReconciliationCSVService().preview(
                    csv: file.text,
                    fileFingerprint: file.fingerprint,
                    account: account,
                    mapping: mapping,
                    assets: snapshot.portfolio.assets,
                    valuations: snapshot.portfolio.valuations,
                    sourceLedgerRevision: snapshot.revision
                )
            }.value
            if result.globalErrors.isEmpty {
                preview = result
                resolutions = Dictionary(
                    uniqueKeysWithValues: result.positionRows.compactMap {
                        row in
                        switch row.match {
                        case .matched:
                            nil
                        case .ambiguous, .unmatchedReliableCandidate:
                            (row.sourceRow, .unresolved)
                        }
                    }
                )
                categories = Dictionary(
                    uniqueKeysWithValues: result.positionRows.map {
                        ($0.sourceRow, .stock)
                    }
                )
                liquidities = Dictionary(
                    uniqueKeysWithValues: result.positionRows.map {
                        ($0.sourceRow, .high)
                    }
                )
                confirmedQuantityRows = []
                confirmedCostRows = []
                costKinds = Dictionary(
                    uniqueKeysWithValues:
                        result.positionRows.compactMap {
                            row in
                            if row.snapshot.totalCost != nil {
                                return (row.sourceRow, .total)
                            }
                            if row.snapshot.unitCost != nil {
                                return (row.sourceRow, .unit)
                            }
                            return nil
                        }
                )
            } else {
                errorMessage = result.globalErrors
                    .map(errorTitle)
                    .joined(separator: "；")
            }
            isWorking = false
        }
    }

    private func confirmPositions() {
        guard let preview else { return }
        do {
            let domainResolutions = Dictionary(
                uniqueKeysWithValues: preview.positionRows.compactMap {
                    row -> (Int, SecuritiesRowResolution)? in
                    switch resolutions[row.sourceRow] {
                    case .existing(let assetID):
                        (row.sourceRow, .existing(assetID: assetID))
                    case .create:
                        (
                            row.sourceRow,
                            .create(
                                category:
                                    categories[row.sourceRow] ?? .stock,
                                liquidity:
                                    liquidities[row.sourceRow] ?? .high
                            )
                        )
                    case .unresolved:
                        (row.sourceRow, .unresolved)
                    case nil:
                        nil
                    }
                }
            )
            let proposal = try preview.proposal(
                resolutions: domainResolutions,
                confirmedQuantityAdjustmentRows:
                    confirmedQuantityRows,
                confirmedCostBasisAdjustmentRows: Dictionary(
                    uniqueKeysWithValues:
                        confirmedCostRows.compactMap { row in
                            costKinds[row].map { (row, $0) }
                        }
                ),
                sourceLabel: sourceLabel
            )
            isWorking = true
            errorMessage = nil
            Task {
                if await store.confirmSecuritiesReconciliation(
                    proposal
                ) {
                    dismiss()
                } else {
                    errorMessage =
                        store.lastError?.userFacingDescription
                        ?? "持仓对账没有写入，现有账本未改变。"
                    isWorking = false
                }
            }
        } catch {
            errorMessage = "无法生成安全的确认批次；请检查歧义选择、币种和同日估值。"
        }
    }

    private func confirmCash(_ row: SecuritiesCashPreviewRow) {
        guard let file else { return }
        do {
            let cashRow = CashReconciliationCSVValidRow(
                sourceRow: row.sourceRow,
                input: row.input,
                sourceValue: nil,
                normalizedSnapshotFingerprint:
                    row.normalizedSnapshotFingerprint,
                duplicateDisposition: .unique
            )
            let cashPreview = try store.previewCSVReconciliation(
                row: cashRow,
                fileFingerprint: file.fingerprint,
                mappingTemplateVersionID: nil,
                sourceLabel: normalizedLedgerName(sourceLabel),
                newCashAssetName:
                    normalizedLedgerName(cashAssetName)
            )
            isWorking = true
            Task {
                if await store.confirmManualCashReconciliation(
                    cashPreview
                ) {
                    preview = nil
                    generatePreview()
                } else {
                    errorMessage =
                        store.lastError?.userFacingDescription
                        ?? "现金行没有写入，现有账本未改变。"
                    isWorking = false
                }
            }
        } catch let error as AppStoreError {
            errorMessage = error.userFacingDescription
        } catch {
            errorMessage = "无法安全确认现金行，请检查现金 Asset 名称和重复快照。"
        }
    }

    private func resetPreview() {
        preview = nil
        resolutions = [:]
        categories = [:]
        liquidities = [:]
        confirmedQuantityRows = []
        confirmedCostRows = []
        costKinds = [:]
        errorMessage = nil
    }

    private func mappingBinding(
        for column: SecuritiesReconciliationColumn
    ) -> Binding<Int?> {
        Binding(
            get: { assignments[column] },
            set: { value in
                if let value {
                    assignments[column] = value
                } else {
                    assignments.removeValue(forKey: column)
                }
            }
        )
    }

    private func resolutionBinding(for row: Int)
        -> Binding<ResolutionChoice> {
        Binding(
            get: { resolutions[row] ?? .unresolved },
            set: { resolutions[row] = $0 }
        )
    }

    private func categoryBinding(for row: Int)
        -> Binding<AssetCategory> {
        Binding(
            get: { categories[row] ?? .stock },
            set: { categories[row] = $0 }
        )
    }

    private func liquidityBinding(for row: Int)
        -> Binding<LiquidityLevel> {
        Binding(
            get: { liquidities[row] ?? .high },
            set: { liquidities[row] = $0 }
        )
    }

    private func suggestedAssignments(
        _ headers: [String]
    ) -> [SecuritiesReconciliationColumn: Int] {
        let aliases: [SecuritiesReconciliationColumn: Set<String>] = [
            .reconciliationDate: ["date", "asof", "valuationdate"],
            .name: ["name", "assetname", "securityname"],
            .market: ["market", "venue", "exchange"],
            .code: ["code", "symbol", "ticker"],
            .externalID: ["externalid", "instrumentid", "identifier"],
            .currency: ["currency", "ccy"],
            .quantity: ["quantity", "shares"],
            .currentValue: ["currentvalue", "marketvalue", "value"],
            .unitPrice: ["unitprice", "price"],
            .totalCost: ["totalcost", "costbasis"],
            .unitCost: ["unitcost", "averagecost"],
            .rowType: ["rowtype", "type"],
        ]
        var result: [SecuritiesReconciliationColumn: Int] = [:]
        for (index, header) in headers.enumerated() {
            let key = header
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .filter { $0.isLetter || $0.isNumber }
            if let column = aliases.first(where: {
                $0.value.contains(key)
            })?.key {
                result[column] = index
            }
        }
        return result
    }

    private func assetName(_ id: UUID) -> String? {
        store.snapshot?.portfolio.assets.first { $0.id == id }?.name
    }

    @ViewBuilder
    private func adjustmentControls(
        _ row: SecuritiesPositionPreviewRow
    ) -> some View {
        if let assetID = selectedAssetID(for: row),
           let asset = store.snapshot?.portfolio.assets.first(
               where: { $0.id == assetID }
           ) {
            if let quantity = row.snapshot.quantity,
               quantity != (asset.quantity ?? .zero) {
                Toggle(
                    "确认数量校准：\(decimal(asset.quantity ?? .zero)) → \(decimal(quantity))（差额 \(decimal(quantity - (asset.quantity ?? .zero)))）",
                    isOn: setBinding(
                        row.sourceRow,
                        in: $confirmedQuantityRows
                    )
                )
                .help("保存不可变数量校准记录；不会创建买卖、转账、费用或现金流")
            }
            if row.snapshot.totalCost != nil
                || row.snapshot.unitCost != nil {
                Toggle(
                    "确认成本基础校准",
                    isOn: setBinding(
                        row.sourceRow,
                        in: $confirmedCostRows
                    )
                )
                if confirmedCostRows.contains(row.sourceRow) {
                    Picker(
                        "成本口径",
                        selection: Binding(
                            get: {
                                costKinds[row.sourceRow] ?? .total
                            },
                            set: { costKinds[row.sourceRow] = $0 }
                        )
                    ) {
                        if row.snapshot.totalCost != nil {
                            Text("总成本").tag(
                                CostBasisReconciliationKind.total
                            )
                        }
                        if row.snapshot.unitCost != nil,
                           row.snapshot.quantity != nil {
                            Text("单位成本 × 快照数量").tag(
                                CostBasisReconciliationKind.unit
                            )
                        }
                    }
                    Text("当前成本 \(asset.costBasis.map(formatter.string) ?? "未记录")；确认后只改善当前未实现盈亏输入，校准前收益仍标记证据不足。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else if row.snapshot.quantity != nil
                    || row.snapshot.totalCost != nil
                    || row.snapshot.unitCost != nil {
            Text("先解决匹配，才能显式确认数量或成本校准。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func selectedAssetID(
        for row: SecuritiesPositionPreviewRow
    ) -> UUID? {
        switch resolutions[row.sourceRow] {
        case .existing(let id):
            id
        case .create, .unresolved:
            nil
        case nil:
            if case .matched(let id, _) = row.match {
                id
            } else {
                nil
            }
        }
    }

    private func setBinding(
        _ value: Int,
        in set: Binding<Set<Int>>
    ) -> Binding<Bool> {
        Binding(
            get: { set.wrappedValue.contains(value) },
            set: { enabled in
                if enabled {
                    set.wrappedValue.insert(value)
                } else {
                    set.wrappedValue.remove(value)
                }
            }
        )
    }

    private func decimal(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }

    private func snapshotTotals(
        _ preview: SecuritiesReconciliationPreview
    ) -> String {
        let totals = Dictionary(
            grouping: preview.positionRows,
            by: \.snapshot.currency
        ).mapValues {
            $0.reduce(Decimal.zero) {
                $0 + $1.snapshot.currentValue.amount
            }
        }
        return totals.keys.sorted { $0.rawValue < $1.rawValue }
            .compactMap { currency in
                try? Money(
                    totals[currency, default: 0],
                    currency: currency
                )
            }
            .map(formatter.string)
            .joined(separator: " · ")
    }

    private func matchTitle(
        _ match: SecuritiesPositionMatch
    ) -> String {
        switch match {
        case let .matched(assetID, rule):
            "已匹配 \(assetName(assetID) ?? assetID.uuidString) · \(rule.rawValue)"
        case let .ambiguous(ids, reason):
            "需处理歧义：\(reason.rawValue) · \(ids.count) 个候选"
        case .unmatchedReliableCandidate:
            "未匹配；标识证据足以创建候选，但必须补齐类别和流动性"
        }
    }

    private func matchColor(
        _ match: SecuritiesPositionMatch
    ) -> Color {
        switch match {
        case .matched: .secondary
        case .ambiguous: .orange
        case .unmatchedReliableCandidate: .blue
        }
    }

    private func columnTitle(
        _ column: SecuritiesReconciliationColumn
    ) -> String {
        switch column {
        case .reconciliationDate: "快照日期"
        case .name: "证券名称"
        case .market: "市场 / 交易所命名空间"
        case .code: "证券代码"
        case .externalID: "稳定证券标识"
        case .currency: "币种"
        case .quantity: "数量"
        case .currentValue: "当前市值 / 现金余额"
        case .unitPrice: "单位价格"
        case .totalCost: "总成本"
        case .unitCost: "单位成本"
        case .rowType: "行类型（position / cash）"
        }
    }

    private func errorTitle(
        _ error: SecuritiesReconciliationCSVError
    ) -> String {
        switch error {
        case .invalidFileFingerprint: "文件指纹无效"
        case .invalidTargetAccount: "目标不是活跃证券账户"
        case .invalidSourceRevision: "账本版本无效"
        case .emptyFile: "文件为空"
        case .parseFailure: "CSV 格式错误或超出安全上限"
        case .mappedColumnOutOfRange: "映射列不存在"
        case .fieldCount: "列数不一致"
        case .missingValue(let column): "缺少\(columnTitle(column))"
        case .invalidDate: "日期无效"
        case .invalidCurrency: "币种无效"
        case .invalidNumber(let column, _):
            "\(columnTitle(column))不是普通非负数字"
        case .negativeNumber(let column):
            "\(columnTitle(column))不能为负"
        case .invalidMarket: "市场命名空间无效"
        case .invalidInstrumentIdentifier: "证券标识无效"
        case .invalidRowType: "行类型无效"
        case .invalidPositionEvidence: "缺少可靠持仓识别证据"
        }
    }

    private func encodingTitle(
        _ encoding: CSVImportTextEncoding
    ) -> String {
        switch encoding {
        case .utf8: "UTF-8"
        case .utf16LittleEndian: "UTF-16 LE"
        case .utf16BigEndian: "UTF-16 BE"
        }
    }

    private func fileErrorTitle(
        _ error: CSVImportFileError
    ) -> String {
        switch error {
        case .symbolicLink:
            "不读取符号链接，请直接选择原始 CSV 文件。"
        case .notRegularFile:
            "只能读取普通 CSV 文件。"
        case .fileTooLarge:
            "文件超过 25 MB 安全上限。"
        case .unsupportedEncoding:
            "仅支持 UTF-8、UTF-8 BOM 和带 BOM 的 UTF-16。"
        case .containsNUL:
            "文件包含 NUL 字符，已拒绝读取。"
        case .readFailed:
            "文件读取失败，请确认权限后重试。"
        }
    }
}

private enum ResolutionChoice: Hashable {
    case unresolved
    case existing(UUID)
    case create
}
