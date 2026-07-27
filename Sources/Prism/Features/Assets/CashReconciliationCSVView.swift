import SwiftUI
import UniformTypeIdentifiers

struct CashReconciliationCSVView: View {
    @Environment(\.dismiss) private var dismiss

    let store: AppStore
    let account: Account

    @State private var file: CSVImportFile?
    @State private var headers: [String] = []
    @State private var assignments: [ReconciliationColumn: Int] = [:]
    @State private var dateFormat = ReconciliationDateFormat.yearMonthDayHyphen
    @State private var numberFormat = ReconciliationNumberFormat.decimalPoint
    @State private var sourceLabel = ""
    @State private var selectedTemplateVersionID: UUID?
    @State private var templateName = ""
    @State private var preview: CashReconciliationCSVPreview?
    @State private var selectedRow: Int?
    @State private var reconciliationPreview: ManualCashReconciliationPreview?
    @State private var newCashAssetName = ""
    @State private var isChoosingFile = false
    @State private var isWorking = false
    @State private var isExportingErrors = false
    @State private var errorDocument: CashReconciliationErrorDocument?
    @State private var errorMessage: String?

    private let formatter = MoneyFormatter()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Form {
                    targetSection
                    fileSection
                    templateSection
                    if !headers.isEmpty {
                        mappingSection
                    }
                    if let preview {
                        previewSection(preview)
                    }
                    if let reconciliationPreview {
                        differenceSection(reconciliationPreview)
                    }
                    if let errorMessage {
                        Section {
                            Label(
                                errorMessage,
                                systemImage: "exclamationmark.triangle.fill"
                            )
                            .foregroundStyle(.red)
                        }
                    }
                }
                .formStyle(.grouped)
                Divider()
                footer
            }
            .navigationTitle("导入现金快照")
        }
        .frame(minWidth: 760, idealWidth: 820, minHeight: 680)
        .interactiveDismissDisabled(isWorking)
        .fileImporter(
            isPresented: $isChoosingFile,
            allowedContentTypes: [.commaSeparatedText, .plainText],
            allowsMultipleSelection: false,
            onCompletion: chooseFile
        )
        .fileExporter(
            isPresented: $isExportingErrors,
            document: errorDocument,
            contentType: .commaSeparatedText,
            defaultFilename: "Prism-cash-reconciliation-errors.csv"
        ) { result in
            errorDocument = nil
            if case .failure = result {
                errorMessage = "错误清单未能导出，请选择其他位置后重试。"
            }
        }
        .onChange(of: assignments) { _, _ in resetPreview() }
        .onChange(of: dateFormat) { _, _ in resetPreview() }
        .onChange(of: numberFormat) { _, _ in resetPreview() }
        .onChange(of: sourceLabel) { _, _ in resetPreview() }
    }

    private var targetSection: some View {
        Section("目标账户（读取文件前已确定）") {
            LabeledContent("账户", value: account.name)
            LabeledContent("类型", value: account.type.displayName)
            Text("Prism 不会根据文件名或文件内容猜测账户。")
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
                            "\(file.encoding.displayName) · "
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
            Text("文件名和路径只用于本次选择，不写入账本、模板、日志或诊断。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var templateSection: some View {
        Section("映射模板") {
            Picker("已保存模板", selection: $selectedTemplateVersionID) {
                Text("不使用模板").tag(UUID?.none)
                ForEach(templateVersions) { template in
                    Text("\(template.name) · v\(template.version)")
                        .tag(UUID?.some(template.id))
                }
            }
            .onChange(of: selectedTemplateVersionID) { _, newValue in
                guard let newValue,
                      let template = templateVersions.first(where: {
                          $0.id == newValue
                      }) else {
                    return
                }
                apply(template)
            }
            TextField("模板名称", text: $templateName)
            HStack {
                Button("另存为新模板") { saveNewTemplate() }
                    .disabled(mapping == nil || normalizedTemplateName.isEmpty)
                Button("保存为新版本") { saveTemplateVersion() }
                    .disabled(selectedTemplate == nil || mapping == nil)
                Button("删除未使用模板", role: .destructive) {
                    deleteSelectedTemplate()
                }
                .disabled(selectedTemplate == nil)
            }
            Text("改名或调整映射会新增不可变版本；已被对账记录引用的模板不能删除。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var mappingSection: some View {
        Section("显式列映射") {
            ForEach(ReconciliationColumn.allCases, id: \.self) { column in
                Picker(
                    column.displayName + (column.isRequired ? " *" : ""),
                    selection: mappingBinding(for: column)
                ) {
                    if !column.isRequired {
                        Text("未映射").tag(Int?.none)
                    }
                    ForEach(Array(headers.enumerated()), id: \.offset) {
                        index,
                        header in
                        Text(
                            "\(header.isEmpty ? "未命名列" : header)"
                                + " · 第 \(index + 1) 列"
                        )
                        .tag(Int?.some(index))
                    }
                }
            }
            Picker("日期格式", selection: $dateFormat) {
                ForEach(ReconciliationDateFormat.allCases, id: \.self) {
                    Text($0.displayName).tag($0)
                }
            }
            Picker("数字格式", selection: $numberFormat) {
                ForEach(ReconciliationNumberFormat.allCases, id: \.self) {
                    Text($0.displayName).tag($0)
                }
            }
            TextField(
                "安全来源标签（可选）",
                text: $sourceLabel,
                prompt: Text("例如 个人银行导出")
            )
            if mapping == nil {
                Label(
                    "请为日期、币种和余额选择互不重复的列。",
                    systemImage: "exclamationmark.triangle"
                )
                .foregroundStyle(.orange)
            }
        }
    }

    private func previewSection(
        _ preview: CashReconciliationCSVPreview
    ) -> some View {
        Section("标准化预览") {
            if preview.isPreviouslyImportedFile {
                Label(
                    "该文件指纹曾用于对账；仍可检查其中尚未确认的唯一快照。",
                    systemImage: "doc.badge.clock"
                )
                .foregroundStyle(.orange)
            }
            LabeledContent("有效行", value: "\(preview.validRows.count)")
            LabeledContent("错误行", value: "\(preview.invalidRows.count)")
            if !preview.invalidRows.isEmpty {
                Button("导出脱敏错误清单…") {
                    exportErrors(preview.invalidRows)
                }
            }
            if preview.validRows.isEmpty {
                Text("没有可确认的有效快照。")
                    .foregroundStyle(.secondary)
            } else {
                Picker("待确认行", selection: $selectedRow) {
                    Text("请选择").tag(Int?.none)
                    ForEach(preview.validRows) { row in
                        Text(rowSummary(row)).tag(Int?.some(row.sourceRow))
                    }
                }
                .onChange(of: selectedRow) { _, _ in
                    reconciliationPreview = nil
                }
                if selectedValidRow?.duplicateDisposition == .possibleDuplicate {
                    Label(
                        "相同账户、日期、币种和余额已出现；默认不重复写入。",
                        systemImage: "exclamationmark.triangle"
                    )
                    .foregroundStyle(.orange)
                }
                if let sourceValue = selectedValidRow?.sourceValue {
                    LabeledContent("来源值", value: sourceValue)
                }
                if selectedValidRowRequiresAsset {
                    TextField(
                        "新增现金 Asset 名称",
                        text: $newCashAssetName
                    )
                    .onChange(of: newCashAssetName) { _, _ in
                        reconciliationPreview = nil
                    }
                }
                Button("生成所选行差异预览") {
                    buildDifferencePreview()
                }
                .disabled(
                    selectedValidRow == nil
                        || selectedValidRow?.duplicateDisposition
                            == .possibleDuplicate
                        || isWorking
                )
            }
        }
    }

    private func differenceSection(
        _ preview: ManualCashReconciliationPreview
    ) -> some View {
        Section("确认前差异") {
            LabeledContent(
                "原余额",
                value: preview.change.previousBalance.map(formatter.string)
                    ?? "尚无余额事实"
            )
            LabeledContent(
                "CSV 快照余额",
                value: formatter.string(from: preview.snapshot.balance)
            )
            LabeledContent(
                "差额",
                value: formatter.string(from: preview.change.balanceDifference)
            )
            Text("只有点击“确认并写入”才会更改本地加密账本。")
                .font(.caption)
                .foregroundStyle(.secondary)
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
                Button("生成 CSV 预览") { generateCSVPreview() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(file == nil || mapping == nil || isWorking)
            } else {
                Button("返回映射") {
                    preview = nil
                    selectedRow = nil
                    reconciliationPreview = nil
                    errorMessage = nil
                }
                .disabled(isWorking)
                Button("确认并写入所选快照") {
                    confirm()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(reconciliationPreview == nil || isWorking)
            }
        }
        .padding(16)
    }

    private var templateVersions: [ReconciliationMappingTemplateVersion] {
        store.snapshot?.reconciliationMappingTemplateHistory.latestVersions ?? []
    }

    private var selectedTemplate: ReconciliationMappingTemplateVersion? {
        guard let selectedTemplateVersionID else { return nil }
        return templateVersions.first { $0.id == selectedTemplateVersionID }
    }

    private var normalizedTemplateName: String {
        normalizedLedgerName(templateName)
    }

    private var mapping: ReconciliationColumnMapping? {
        try? ReconciliationColumnMapping(assignments: assignments)
    }

    private var selectedValidRow: CashReconciliationCSVValidRow? {
        guard let selectedRow else { return nil }
        return preview?.validRows.first { $0.sourceRow == selectedRow }
    }

    private var selectedValidRowRequiresAsset: Bool {
        guard let row = selectedValidRow else { return false }
        return !(store.snapshot?.portfolio.activeAssets.contains {
            $0.accountID == account.id
                && $0.category == .cash
                && $0.currency == row.input.balance.currency
        } ?? false)
    }

    private func mappingBinding(
        for column: ReconciliationColumn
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

    private func chooseFile(_ result: Result<[URL], Error>) {
        guard case let .success(urls) = result, let url = urls.first else {
            if case .failure = result {
                errorMessage = "未能读取所选文件。"
            }
            return
        }
        isWorking = true
        errorMessage = nil
        Task {
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    let file = try CSVImportFileReader().read(url: url)
                    let records = try CSVParser().parse(
                        file.text,
                        limits: CSVLimits(
                            maxUTF8Bytes:
                                CSVImportFileReader.defaultMaximumByteCount,
                            maxRecords:
                                CashReconciliationCSVService.maximumCandidateCount
                                    + 1,
                            maxColumns:
                                ReconciliationColumnMapping.maximumSourceColumnCount,
                            maxFieldCharacters:
                                CashReconciliationCSVService.maximumFieldCharacters
                        )
                    )
                    return (file, records.first?.fields)
                }.value
                guard let header = loaded.1 else {
                    throw CashReconciliationCSVError.emptyFile
                }
                file = loaded.0
                headers = header
                assignments = [:]
                preview = nil
                selectedRow = nil
                reconciliationPreview = nil
            } catch let error as CSVImportFileError {
                errorMessage = error.userDescription
            } catch let error as CSVParseError {
                errorMessage = CashReconciliationCSVError
                    .parseFailure(error).localizedDescription
            } catch {
                errorMessage = "CSV 格式无法安全读取，请检查文件后重试。"
            }
            isWorking = false
        }
    }

    private func generateCSVPreview() {
        guard let file, let mapping else { return }
        isWorking = true
        errorMessage = nil
        let existingRecords = store.snapshot?.reconciliationHistory.records ?? []
        let existingSnapshots = Set(existingRecords.compactMap {
            $0.importAudit?.normalizedSnapshotFingerprint
        })
        let existingFiles = Set(existingRecords.compactMap {
            $0.importAudit?.fileFingerprint
        })
        let source = sourceLabel
        let selectedDateFormat = dateFormat
        let selectedNumberFormat = numberFormat
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                CashReconciliationCSVService().preview(
                    csv: file.text,
                    fileFingerprint: file.fingerprint,
                    account: account,
                    mapping: mapping,
                    dateFormat: selectedDateFormat,
                    numberFormat: selectedNumberFormat,
                    sourceLabel: source,
                    existingNormalizedSnapshotFingerprints: existingSnapshots,
                    existingFileFingerprints: existingFiles
                )
            }.value
            if result.globalErrors.isEmpty {
                preview = result
                selectedRow = result.validRows.first {
                    $0.duplicateDisposition == .unique
                }?.sourceRow
            } else {
                errorMessage = result.globalErrors
                    .map(\.localizedDescription)
                    .joined(separator: "；")
            }
            isWorking = false
        }
    }

    private func buildDifferencePreview() {
        guard let row = selectedValidRow,
              let file,
              row.duplicateDisposition == .unique else {
            return
        }
        do {
            reconciliationPreview = try store.previewCSVReconciliation(
                row: row,
                fileFingerprint: file.fingerprint,
                mappingTemplateVersionID: selectedTemplate?.id,
                sourceLabel: preview?.sourceLabel,
                newCashAssetName: normalizedLedgerName(newCashAssetName)
            )
            errorMessage = nil
        } catch let error as AppStoreError {
            reconciliationPreview = nil
            errorMessage = error.userFacingDescription
        } catch {
            reconciliationPreview = nil
            errorMessage = "无法安全生成差异预览，请检查映射和数据。"
        }
    }

    private func confirm() {
        guard let reconciliationPreview else { return }
        isWorking = true
        errorMessage = nil
        Task {
            if await store.confirmManualCashReconciliation(
                reconciliationPreview
            ) {
                dismiss()
            } else {
                errorMessage = store.lastError?.userFacingDescription
                    ?? "CSV 对账没有写入，现有账本未改变。"
                self.reconciliationPreview = nil
                isWorking = false
            }
        }
    }

    private func saveNewTemplate() {
        guard let mapping else { return }
        do {
            let template = try ReconciliationMappingTemplateVersion(
                version: 1,
                name: normalizedTemplateName,
                mapping: mapping,
                dateFormat: dateFormat,
                numberFormat: numberFormat,
                sourceLabel: sourceLabel,
                createdAt: Date()
            )
            isWorking = true
            Task {
                if await store.saveReconciliationMappingTemplate(template) {
                    selectedTemplateVersionID = template.id
                } else {
                    errorMessage = store.lastError?.userFacingDescription
                }
                isWorking = false
            }
        } catch {
            errorMessage = "模板名称、来源标签或映射无效。"
        }
    }

    private func saveTemplateVersion() {
        guard let selectedTemplate, let mapping else { return }
        do {
            let template = try ReconciliationMappingTemplateVersion(
                templateID: selectedTemplate.templateID,
                version: selectedTemplate.version + 1,
                name: normalizedTemplateName,
                mapping: mapping,
                dateFormat: dateFormat,
                numberFormat: numberFormat,
                sourceLabel: sourceLabel,
                createdAt: Date()
            )
            isWorking = true
            Task {
                if await store.saveReconciliationMappingTemplate(template) {
                    selectedTemplateVersionID = template.id
                } else {
                    errorMessage = store.lastError?.userFacingDescription
                }
                isWorking = false
            }
        } catch {
            errorMessage = "无法创建模板新版本，请检查名称和映射。"
        }
    }

    private func deleteSelectedTemplate() {
        guard let selectedTemplate else { return }
        isWorking = true
        Task {
            if await store.deleteReconciliationMappingTemplate(
                templateID: selectedTemplate.templateID
            ) {
                selectedTemplateVersionID = nil
                templateName = ""
            } else {
                errorMessage = store.lastError?.userFacingDescription
            }
            isWorking = false
        }
    }

    private func apply(_ template: ReconciliationMappingTemplateVersion) {
        assignments = template.mapping.assignments
        dateFormat = template.dateFormat
        numberFormat = template.numberFormat
        sourceLabel = template.sourceLabel ?? ""
        templateName = template.name
        resetPreview()
    }

    private func exportErrors(_ rows: [CashReconciliationCSVInvalidRow]) {
        do {
            errorDocument = CashReconciliationErrorDocument(
                data: try CashReconciliationErrorCSVExporter().export(rows)
            )
            isExportingErrors = true
        } catch {
            errorMessage = "错误清单无法生成。"
        }
    }

    private func resetPreview() {
        preview = nil
        selectedRow = nil
        reconciliationPreview = nil
        errorMessage = nil
    }

    private func rowSummary(_ row: CashReconciliationCSVValidRow) -> String {
        let date = row.input.asOf
        return "第 \(row.sourceRow) 行 · "
            + String(format: "%04d-%02d-%02d", date.year, date.month, date.day)
            + " · \(formatter.string(from: row.input.balance))"
    }
}

private struct CashReconciliationErrorDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }

    let data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private extension ReconciliationColumn {
    var displayName: String {
        switch self {
        case .reconciliationDate: "核对日期"
        case .currency: "币种"
        case .balance: "余额"
        case .source: "来源（可选）"
        }
    }
}

private extension ReconciliationDateFormat {
    var displayName: String {
        switch self {
        case .yearMonthDayHyphen: "YYYY-MM-DD"
        case .yearMonthDaySlash: "YYYY/MM/DD"
        case .iso8601: "ISO 8601 日期时间"
        }
    }
}

private extension ReconciliationNumberFormat {
    var displayName: String {
        switch self {
        case .decimalPoint: "小数点（1234.56）"
        case .decimalComma: "小数逗号（1234,56）"
        }
    }
}

private extension CSVImportTextEncoding {
    var displayName: String {
        switch self {
        case .utf8: "UTF-8"
        case .utf16LittleEndian: "UTF-16 LE"
        case .utf16BigEndian: "UTF-16 BE"
        }
    }
}

private extension CSVImportFileError {
    var userDescription: String {
        switch self {
        case .symbolicLink:
            "为保护本地数据，不能导入符号链接。"
        case .notRegularFile:
            "请选择一个普通 CSV 文件。"
        case let .fileTooLarge(maximum, _):
            "文件过大；上限为 "
                + ByteCountFormatter.string(
                    fromByteCount: Int64(maximum),
                    countStyle: .file
                )
                + "。"
        case .unsupportedEncoding:
            "仅支持 UTF-8，或带 BOM 的 UTF-16 LE/BE 文件。"
        case .containsNUL:
            "文件包含不安全的 NUL 字符。"
        case .readFailed:
            "无法安全读取所选文件。"
        }
    }
}
