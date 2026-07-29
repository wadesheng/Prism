import SwiftUI
import UniformTypeIdentifiers

enum AssetImportDismissalDecision:
    Equatable
{
    case allow
    case denyWhileWorking
}

struct AssetImportView: View {
    private enum PreviewSection: String, CaseIterable {
        case accepted = "可导入"
        case invalid = "需修正"
    }

    let store: AppStore
    let diagnostics: LocalDiagnosticsController?
    let onboardingProgressAfterImport:
        OnboardingProgress?
    let onImported: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var file: CSVImportFile?
    @State private var headers: [String] = []
    @State private var assignments: [AssetImportColumn: Int] = [:]
    @State private var sourceID = ""
    @State private var sourceDisplayName = ""
    @State private var preview: ImportPreview?
    @State private var includedDuplicates: Set<Int> = []
    @State private var currencyConfirmed = false
    @State private var previewSection: PreviewSection = .accepted
    @State private var isChoosingFile = false
    @State private var isWorking = false
    @State private var isExportingErrors = false
    @State private var errorMessage: String?

    init(
        store: AppStore,
        diagnostics:
            LocalDiagnosticsController?,
        onboardingProgressAfterImport:
            OnboardingProgress? = nil,
        onImported: (() -> Void)? = nil
    ) {
        self.store = store
        self.diagnostics = diagnostics
        self.onboardingProgressAfterImport =
            onboardingProgressAfterImport
        self.onImported = onImported
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                if let preview {
                    previewContent(preview)
                } else {
                    configurationContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(minWidth: 760, idealWidth: 820, minHeight: 620, idealHeight: 680)
        .interactiveDismissDisabled(
            isDismissalDisabled
        )
        .fileImporter(
            isPresented: $isChoosingFile,
            allowedContentTypes: [.commaSeparatedText, .plainText],
            allowsMultipleSelection: false,
            onCompletion: chooseFile
        )
        .fileExporter(
            isPresented: $isExportingErrors,
            document: ImportErrorDocument(rows: preview?.invalidRows ?? []),
            contentType: .commaSeparatedText,
            defaultFilename: "Prism-import-errors.csv"
        ) { result in
            if case .failure = result {
                errorMessage = "错误清单未能导出，请选择其他位置后重试。"
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "tablecells.badge.ellipsis")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 40, height: 40)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text("导入资产快照").font(.title2.weight(.semibold))
                Text(preview == nil ? "选择文件、确认列映射，再检查每一行。" : "确认有效行和可能重复项后，一次写入本地加密账本。")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isWorking { ProgressView().controlSize(.small) }
        }
        .padding(20)
    }

    private var configurationContent: some View {
        Form {
            Section("CSV 文件") {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file?.fileName ?? "尚未选择文件")
                            .fontWeight(file == nil ? .regular : .medium)
                        if let file {
                            Text("\(file.encoding.displayName) · \(ByteCountFormatter.string(fromByteCount: Int64(file.byteCount), countStyle: .file))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button(file == nil ? "选择…" : "更换…") { isChoosingFile = true }
                }
            }
            Section("来源") {
                TextField("稳定来源标识", text: $sourceID, prompt: Text("例如 manual-assets"))
                TextField("显示名称", text: $sourceDisplayName, prompt: Text("例如 个人资产表"))
                Text("来源标识用于跨次导入判断重复；同一份资产表请始终使用相同标识。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !headers.isEmpty {
                Section("列映射") {
                    ForEach(AssetImportColumn.allCases, id: \.self) { column in
                        Picker(column.displayName + (column.isRequired ? " *" : ""), selection: mappingBinding(for: column)) {
                            if !column.isRequired {
                                Text("未映射").tag(Int?.none)
                            }
                            ForEach(Array(headers.enumerated()), id: \.offset) { index, name in
                                Text("\(name.isEmpty ? "未命名列" : name) · 第 \(index + 1) 列")
                                    .tag(Int?.some(index))
                            }
                        }
                    }
                    if let mappingMessage {
                        Label(mappingMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
            }
            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: sourceID) { _, _ in resetPreviewState() }
        .onChange(of: sourceDisplayName) { _, _ in resetPreviewState() }
    }

    private func previewContent(_ preview: ImportPreview) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                summary("可导入", value: preview.validRows.count, color: .green)
                summary("需修正", value: preview.invalidRows.count, color: .orange)
                summary("可能重复", value: preview.validRows.filter { $0.duplicateDisposition == .possibleDuplicate }.count, color: .blue)
                Spacer()
                Picker("预览类别", selection: $previewSection) {
                    ForEach(PreviewSection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
            }
            .padding(16)
            Divider()
            if previewSection == .accepted {
                Table(preview.validRows) {
                    TableColumn("导入") { row in
                        if row.duplicateDisposition == .possibleDuplicate {
                            Toggle("导入第 \(row.sourceRow) 行", isOn: duplicateBinding(row.sourceRow))
                                .labelsHidden()
                        } else {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    }.width(48)
                    TableColumn("行") { Text(rowNumber($0.sourceRow)).monospacedDigit() }.width(44)
                    TableColumn("名称", value: \.asset.name)
                    TableColumn("所属账户") { row in
                        Text(accountName(for: row.asset.accountID))
                    }
                    TableColumn("类别") { Text($0.asset.category.displayName) }
                    TableColumn("币种") { Text($0.asset.currency.isoCode) }.width(56)
                    TableColumn("价值") { Text($0.valuation.value.amount.formatted()).monospacedDigit() }
                    TableColumn("状态") { row in
                        Text(row.duplicateDisposition == .possibleDuplicate ? "可能重复" : "有效")
                            .foregroundStyle(row.duplicateDisposition == .possibleDuplicate ? .blue : .secondary)
                    }
                }
            } else if preview.invalidRows.isEmpty {
                ContentUnavailableView("没有错误行", systemImage: "checkmark.seal", description: Text("当前文件中的行均可进入导入检查。"))
            } else {
                Table(preview.invalidRows) {
                    TableColumn("行") { Text(rowNumber($0.sourceRow)).monospacedDigit() }.width(52)
                    TableColumn("问题") { row in
                        Text(row.errors.map(\.shortDescription).joined(separator: "；"))
                    }
                    TableColumn("原始内容") { Text($0.rawFields.joined(separator: " · ")).lineLimit(1) }
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("取消", role: .cancel) {
                guard !isDismissalDisabled else {
                    return
                }
                dismiss()
            }
                .keyboardShortcut(.cancelAction)
                .disabled(isDismissalDisabled)
            if preview != nil {
                Button("返回映射") {
                    preview = nil
                    includedDuplicates = []
                    currencyConfirmed = false
                    errorMessage = nil
                }
                if preview?.invalidRows.isEmpty == false {
                    Button("导出错误清单…") { isExportingErrors = true }
                }
            }
            Spacer()
            if preview == nil {
                Button("生成预览") { generatePreview() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canGeneratePreview || isWorking)
            } else {
                if selectedRowCount > ImportBatch.maximumAcceptedRowCount {
                    Text("单批最多导入 \(ImportBatch.maximumAcceptedRowCount.formatted()) 项")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Toggle("我已确认币种与金额单位", isOn: $currencyConfirmed)
                    .toggleStyle(.checkbox)
                Button("导入 \(selectedRowCount) 项") { applyImport() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(
                        !currencyConfirmed
                            || selectedRowCount == 0
                            || selectedRowCount > ImportBatch.maximumAcceptedRowCount
                            || isWorking
                    )
            }
        }
        .padding(16)
    }

    static func dismissalDecision(
        isWorking: Bool
    ) -> AssetImportDismissalDecision {
        isWorking
            ? .denyWhileWorking
            : .allow
    }

    private var isDismissalDisabled: Bool {
        Self.dismissalDecision(
            isWorking: isWorking
        ) == .denyWhileWorking
    }

    private var canGeneratePreview: Bool {
        file != nil
            && !sourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !sourceDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && mapping != nil
    }

    private var mapping: AssetImportMapping? {
        try? AssetImportMapping(assignments: assignments)
    }

    private var mappingMessage: String? {
        guard mapping == nil else { return nil }
        return "请为所有必填字段选择不同的来源列。"
    }

    private var selectedRowCount: Int {
        preview?.validRows.filter {
            $0.duplicateDisposition == .unique || includedDuplicates.contains($0.sourceRow)
        }.count ?? 0
    }

    private func chooseFile(_ result: Result<[URL], Error>) {
        guard case let .success(urls) = result, let url = urls.first else {
            if case .failure = result { errorMessage = "未能读取所选文件。" }
            return
        }
        isWorking = true
        errorMessage = nil
        Task {
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    let selected = try CSVImportFileReader().read(url: url)
                    let records = try CSVParser().parse(selected.text)
                    return (selected, records.first?.fields)
                }.value
                let selected = loaded.0
                guard let header = loaded.1 else {
                    throw CSVImportFileError.unsupportedEncoding
                }
                file = selected
                headers = header
                assignments = automaticAssignments(headers: header)
                sourceID = sourceID.isEmpty
                    ? (selected.fileName as NSString).deletingPathExtension
                    : sourceID
                sourceDisplayName = sourceDisplayName.isEmpty ? selected.fileName : sourceDisplayName
                resetPreviewState()
            } catch let error as CSVImportFileError {
                errorMessage = error.userDescription
            } catch {
                errorMessage = "CSV 格式无法读取，请检查文件后重试。"
            }
            isWorking = false
        }
    }

    private func generatePreview() {
        guard let file, let mapping else { return }
        isWorking = true
        errorMessage = nil
        let source = ImportSource(id: sourceID, displayName: sourceDisplayName)
        let identities = activeRows.compactMap(\.identityFingerprint)
        let candidates = activeRows.map(\.candidateFingerprint)
        let accounts = store.snapshot?.accounts ?? []
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                AssetImportService().preview(
                    csv: file.text,
                    source: source,
                    mapping: mapping,
                    existingIdentityFingerprints: Set(identities),
                    existingCandidateFingerprints: Set(candidates),
                    accounts: accounts
                )
            }.value
            if result.globalErrors.isEmpty {
                preview = result
                previewSection = result.validRows.isEmpty ? .invalid : .accepted
            } else {
                errorMessage = result.globalErrors.map(\.shortDescription).joined(separator: "；")
            }
            isWorking = false
        }
    }

    private func applyImport() {
        guard let file, let preview else { return }
        isWorking = true
        errorMessage = nil
        Task {
            do {
                let proposal = try AssetImportService().proposal(
                    preview: preview,
                    source: ImportSource(id: sourceID, displayName: sourceDisplayName),
                    fileName: file.fileName,
                    fileFingerprint: file.fingerprint,
                    includedPossibleDuplicateRows: includedDuplicates,
                    existingActiveFileFingerprints: Set(activeBatches.map(\.fileFingerprint)),
                    createdAt: Date()
                )
                let saved =
                    await store
                        .applyAssetImport(
                            proposal,
                            advancingOnboardingTo:
                                onboardingProgressAfterImport
                        )
                diagnostics?.enqueueRecord(
                    event: .assetImported,
                    result: saved ? .succeeded : .failed,
                    failure: saved ? nil : .validationFailed
                )
                if saved {
                    onImported?()
                    dismiss()
                } else {
                    if case .repository =
                            store.lastError {
                        errorMessage =
                            "导入尚未保存；现有账本、导入历史和首次设置进度均未更改。当前预览仍保留，可直接重试。"
                    } else {
                        errorMessage =
                            store.lastError?
                                .userFacingDescription
                            ?? "导入未完成，现有账本没有变化；当前预览仍保留，可直接重试。"
                    }
                }
            } catch AssetImportProposalError.duplicateActiveFileFingerprint {
                errorMessage = "这份文件已经导入且仍然生效。"
                diagnostics?.enqueueRecord(
                    event: .assetImported,
                    result: .failed,
                    failure: .validationFailed
                )
            } catch let AssetImportProposalError.tooManyAcceptedRows(maximum, actual) {
                errorMessage = "当前选择 \(actual.formatted()) 项，单批最多导入 \(maximum.formatted()) 项。"
                diagnostics?.enqueueRecord(
                    event: .assetImported,
                    result: .failed,
                    failure: .validationFailed
                )
            } catch {
                errorMessage = "无法建立安全导入批次，请返回检查映射和重复项。"
                diagnostics?.enqueueRecord(
                    event: .assetImported,
                    result: .failed,
                    failure: .validationFailed
                )
            }
            isWorking = false
        }
    }

    private var activeBatches: [ImportBatch] {
        store.snapshot?.importHistory.batches.filter { !$0.isReverted } ?? []
    }

    private var activeRows: [ImportedAssetRecord] {
        activeBatches.flatMap(\.acceptedRows)
    }

    private func accountName(for accountID: UUID?) -> String {
        guard let accountID else { return "未归属" }
        return store.snapshot?.accounts.first { $0.id == accountID }?.name ?? "账户不可用"
    }

    private func automaticAssignments(headers: [String]) -> [AssetImportColumn: Int] {
        var result: [AssetImportColumn: Int] = [:]
        var used = Set<Int>()
        for column in AssetImportColumn.allCases {
            if let index = headers.firstIndex(where: {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    .caseInsensitiveCompare(column.rawValue) == .orderedSame
            }), used.insert(index).inserted {
                result[column] = index
            }
        }
        return result
    }

    private func mappingBinding(for column: AssetImportColumn) -> Binding<Int?> {
        Binding(
            get: { assignments[column] },
            set: { value in
                assignments[column] = value
                resetPreviewState()
            }
        )
    }

    private func duplicateBinding(_ row: Int) -> Binding<Bool> {
        Binding(
            get: { includedDuplicates.contains(row) },
            set: { selected in
                if selected { includedDuplicates.insert(row) }
                else { includedDuplicates.remove(row) }
            }
        )
    }

    private func resetPreviewState() {
        preview = nil
        includedDuplicates = []
        currencyConfirmed = false
    }

    private func summary(_ title: String, value: Int, color: Color) -> some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).foregroundStyle(.secondary)
            Text(value.formatted()).fontWeight(.semibold).monospacedDigit()
        }
    }

    private func rowNumber(_ value: Int) -> String { value.formatted() }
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
        case .symbolicLink: "为保护本地数据，不能导入符号链接。"
        case .notRegularFile: "请选择一个普通 CSV 文件。"
        case let .fileTooLarge(maximum, _): "文件超过 \(ByteCountFormatter.string(fromByteCount: Int64(maximum), countStyle: .file)) 上限。"
        case .unsupportedEncoding: "仅支持 UTF-8，或带 BOM 的 UTF-16 LE/BE 文件。"
        case .containsNUL: "文件包含不受支持的 NUL 字符。"
        case .readFailed: "文件无法读取，请检查权限后重试。"
        }
    }
}

private extension AssetImportColumn {
    var displayName: String {
        switch self {
        case .name: "名称"
        case .category: "类别"
        case .market: "市场"
        case .currency: "币种"
        case .liquidity: "流动性"
        case .currentValue: "当前价值"
        case .valuationDate: "估值时间"
        case .costBasis: "成本"
        case .quantity: "数量"
        case .externalId: "外部唯一标识"
        case .accountName: "所属账户名称"
        }
    }
}

private extension ImportValidationError {
    var shortDescription: String {
        switch self {
        case .emptyFile: "文件为空"
        case .invalidSourceID: "来源标识无效"
        case .invalidSourceDisplayName: "来源名称无效"
        case .parseFailure: "CSV 格式错误"
        case let .missingRequiredHeaders(headers): "缺少列：\(headers.joined(separator: "、"))"
        case let .duplicateHeader(header): "重复列：\(header)"
        case let .fieldCount(expected, actual): "列数应为 \(expected)，实际 \(actual)"
        case let .missingValue(field): "缺少 \(field)"
        case let .invalidValue(field, _): "\(field) 值无效"
        case let .negativeValue(field): "\(field) 不能为负数"
        case .duplicateFingerprint: "确定重复"
        case .unknownAccountName: "找不到活跃账户"
        case .ambiguousAccountName: "匹配到多个活跃账户"
        case .mappedColumnOutOfRange: "映射列不存在"
        }
    }
}
