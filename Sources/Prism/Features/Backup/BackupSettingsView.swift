import AppKit
import SwiftUI

struct BackupSettingsView: View {
    let context: SharedAppContext

    @State private var showExportPassphrase = false
    @State private var exportPassphrase = ""
    @State private var exportConfirmation = ""
    @State private var exportDocument: PrismBackupDocument?
    @State private var showExporter = false

    @State private var readableCSVDocument: ReadableLedgerCSVDocument?
    @State private var showReadableCSVExporter = false

    @State private var showImporter = false
    @State private var encryptedImportData: Data?
    @State private var showImportPassphrase = false
    @State private var importPassphrase = ""
    @State private var pendingRestore: PendingBackupRestore?
    @State private var showRestorePreview = false
    @State private var showRestoreConfirmation = false

    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?
    @State private var showDeletionSheet = false
    @State private var deletionConfirmation = ""

    var body: some View {
        Form {
            Section("本地账本") {
                LabeledContent(
                    "存储目录",
                    value: AppBootstrap.storageDirectoryDisplayName
                )
                .help("为保护隐私，设置中不显示完整用户主目录路径。")
                LabeledContent("存储方式", value: "本地加密 SQLite")
                Text("完整用户主目录不会显示在这里。\(AppBootstrap.keyProtectionDisplayName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("加密备份与恢复") {
                Text(BackupWorkflowCopy.scope)
                    .font(.callout)
                Text(BackupWorkflowCopy.passphraseWarning)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Button("创建加密备份…") {
                        resetMessages()
                        showExportPassphrase = true
                    }
                    .disabled(context.store?.snapshot == nil || isWorking)

                    Button("恢复加密备份…") {
                        resetMessages()
                        showImporter = true
                    }
                    .disabled(context.store?.snapshot == nil || isWorking)
                }

            }

            Section("可读数据导出") {
                Text("JSON 和 CSV 均包含完整账本；JSON 另包含完整 Advisor Report History，CSV 不承载顾问报告。")
                    .font(.callout)
                Label(
                    "JSON/CSV 均未加密，可能包含 Account/Institution 名称和敏感财务信息；JSON 还包含资讯引用。请只保存到可信位置。",
                    systemImage: "lock.open.trianglebadge.exclamationmark"
                )
                .font(.caption)
                .foregroundStyle(.orange)

                HStack {
                    Button("导出完整 JSON…") {
                        createReadableExport(.json)
                    }
                    .disabled(context.store?.snapshot == nil || isWorking)

                    Button("导出完整 CSV…") {
                        createReadableExport(.csv)
                    }
                    .disabled(context.store?.snapshot == nil || isWorking)
                }
            }

            Section("删除 Prism 本地数据") {
                Label(
                    "不可恢复：删除账本与报告、缓存、偏好、钥匙串密钥，以及 Prism 通知和登录项。",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.red)
                Text("你已导出到其他位置的 .prismbackup、Markdown、HTML、JSON 或 CSV 文件不受 Prism 管理，不会被删除。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("彻底删除本地数据…", role: .destructive) {
                    resetMessages()
                    deletionConfirmation = ""
                    showDeletionSheet = true
                }
                .disabled(isWorking || context.localDataDeletionState == .deleting)
            }

            if isWorking || errorMessage != nil || statusMessage != nil {
                Section("操作状态") {
                    if isWorking {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在处理本地数据…")
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                    if let statusMessage {
                        Label(statusMessage, systemImage: "checkmark.circle")
                            .foregroundStyle(.green)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showExportPassphrase) {
            BackupExportPassphraseView(
                passphrase: $exportPassphrase,
                confirmation: $exportConfirmation,
                isWorking: isWorking,
                errorMessage: errorMessage,
                cancel: cancelExport,
                create: createBackup
            )
        }
        .sheet(isPresented: $showImportPassphrase) {
            BackupImportPassphraseView(
                passphrase: $importPassphrase,
                isWorking: isWorking,
                errorMessage: errorMessage,
                cancel: cancelImport,
                open: openImportedBackup
            )
        }
        .sheet(isPresented: $showRestorePreview) {
            if let pendingRestore {
                BackupRestorePreviewView(
                    pending: pendingRestore,
                    isWorking: isWorking,
                    errorMessage: errorMessage,
                    cancel: cancelRestore,
                    requestRestore: { showRestoreConfirmation = true }
                )
            }
        }
        .sheet(isPresented: $showDeletionSheet) {
            LocalDataDeletionConfirmationView(
                confirmation: $deletionConfirmation,
                isWorking: isWorking,
                errorMessage: errorMessage,
                cancel: {
                    guard !isWorking else { return }
                    deletionConfirmation = ""
                    errorMessage = nil
                    showDeletionSheet = false
                },
                delete: deleteAllLocalData
            )
        }
        .confirmationDialog(
            "替换当前账本？",
            isPresented: $showRestoreConfirmation,
            titleVisibility: .visible
        ) {
            Button("替换当前账本", role: .destructive) {
                restorePendingBackup()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("恢复会保留备份中的财务数据，并在当前账本上创建一个新的本地修订。保存失败时现有账本不会改变。")
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: .prismBackup,
            defaultFilename: Self.defaultBackupFilename
        ) { result in
            exportDocument = nil
            switch result {
            case .success:
                statusMessage = "加密账本备份已保存。"
                Task {
                    await context.recordDiagnostic(
                        event: .backupCreated,
                        result: .succeeded,
                        failure: nil
                    )
                }
            case .failure(let error):
                Task {
                    await context.recordDiagnostic(
                        event: .backupCreated,
                        result: .failed,
                        failure: Self.isUserCancellation(error)
                            ? .operationCancelled : .storageUnavailable
                    )
                }
                if !Self.isUserCancellation(error) {
                    errorMessage = error.localizedDescription
                }
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.prismBackup],
            allowsMultipleSelection: false
        ) { result in
            handleImportSelection(result)
        }
        .fileExporter(
            isPresented: $showReadableCSVExporter,
            document: readableCSVDocument,
            contentType: .commaSeparatedText,
            defaultFilename: Self.defaultReadableFilename(extension: "csv")
        ) { result in
            readableCSVDocument = nil
            handleReadableExportResult(result, format: "CSV")
        }
    }

    private func deleteAllLocalData() {
        guard LocalDataDeletionConfirmation.isValid(deletionConfirmation) else {
            errorMessage = "请输入“\(LocalDataDeletionConfirmation.requiredPhrase)”后再继续。"
            return
        }
        let service: CompleteLocalDataDeletionService
        do {
            service = try .live()
        } catch {
            errorMessage = "无法确定 Prism 的本地存储范围，未执行删除。"
            return
        }
        isWorking = true
        errorMessage = nil
        Task { @MainActor in
            let completed = await context.deleteAllLocalData(using: service)
            isWorking = false
            deletionConfirmation = ""
            if completed {
                showDeletionSheet = false
                NSApp.terminate(nil)
            } else {
                errorMessage = "删除未完成。Prism 已停止使用本地数据；请解锁钥匙串，并检查文件、通知和登录项权限后重试。"
            }
        }
    }

    private func createBackup() {
        let validation = BackupPassphraseRules.exportError(
            hasSnapshot: context.store?.snapshot != nil,
            passphrase: exportPassphrase,
            confirmation: exportConfirmation
        )
        guard validation == nil else {
            errorMessage = BackupWorkflowCopy.message(
                for: validation ?? BackupWorkflowValidationError.ledgerUnavailable
            )
            return
        }

        let passphrase = exportPassphrase
        isWorking = true
        errorMessage = nil
        Task { @MainActor in
            defer { isWorking = false }
            do {
                let payload = try await context.makeCoordinatedBackupPayload(
                    exportedAt: Date()
                )
                let data = try await Task.detached(priority: .userInitiated) {
                    try PrismBackupService().seal(
                        snapshot: payload.snapshot,
                        advisorReportHistory: payload.advisorReportHistory,
                        passphrase: passphrase,
                        exportedAt: payload.exportedAt
                    )
                }.value
                clearExportPassphrases()
                showExportPassphrase = false
                exportDocument = PrismBackupDocument(encryptedData: data)
                showExporter = true
            } catch {
                errorMessage = BackupWorkflowCopy.message(for: error)
                await context.recordDiagnostic(
                    event: .backupCreated,
                    result: .failed,
                    failure: .validationFailed
                )
            }
        }
    }

    private enum ReadableExportKind { case json, csv }

    private func createReadableExport(_ kind: ReadableExportKind) {
        guard let snapshot = context.store?.snapshot else {
            errorMessage = "账本尚未载入，无法导出。"
            return
        }
        let jsonDestination: URL?
        switch kind {
        case .json:
            guard let destination = ExportSavePanel.destination(
                defaultFilename: Self.defaultReadableFilename(extension: "json"),
                contentType: .json
            ) else { return }
            jsonDestination = destination
        case .csv:
            jsonDestination = nil
        }
        resetMessages()
        isWorking = true
        Task { @MainActor in
            defer { isWorking = false }
            do {
                switch kind {
                case .json:
                    if context.advisorController == nil {
                        await context.prepareAdvisor()
                    }
                    guard let advisorController = context.advisorController else {
                        throw AdvisorAnalysisServiceError.storageFailure
                    }
                    guard let jsonDestination else {
                        throw AdvisorReportExportError.invalidHistory
                    }
                    try await ReadableLedgerExportService().writeJSON(
                        snapshot: snapshot,
                        to: jsonDestination,
                        exportedAt: Date()
                    ) { visit in
                        try await advisorController.enumerateHistoryExportRecords(visit)
                    }
                    statusMessage = "JSON 数据已导出。"
                case .csv:
                    let data = try await Task.detached(priority: .userInitiated) {
                        try ReadableLedgerExportService().csv(snapshot: snapshot)
                    }.value
                    readableCSVDocument = ReadableLedgerCSVDocument(data: data)
                    showReadableCSVExporter = true
                }
            } catch {
                errorMessage = "可读账本导出失败，未创建文件。"
            }
        }
    }

    private func handleReadableExportResult(
        _ result: Result<URL, Error>,
        format: String
    ) {
        switch result {
        case .success:
            statusMessage = "\(format) 数据已导出。"
        case .failure(let error):
            if !Self.isUserCancellation(error) {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func handleImportSelection(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else {
            if case .failure(let error) = result {
                errorMessage = error.localizedDescription
            }
            return
        }
        isWorking = true
        Task { @MainActor in
            defer { isWorking = false }
            do {
                encryptedImportData = try await Task.detached(priority: .userInitiated) {
                    try PrismBackupFileReader().read(from: url)
                }.value
                importPassphrase = ""
                errorMessage = nil
                showImportPassphrase = true
            } catch {
                errorMessage = BackupWorkflowCopy.message(for: error)
            }
        }
    }

    private func openImportedBackup() {
        guard let encryptedImportData else {
            errorMessage = BackupWorkflowCopy.message(
                for: PrismBackupError.invalidEnvelope
            )
            return
        }
        guard BackupPassphraseRules.isValid(importPassphrase) else {
            errorMessage = BackupWorkflowCopy.message(
                for: BackupWorkflowValidationError.invalidPassphrase
            )
            return
        }
        let passphrase = importPassphrase
        isWorking = true
        errorMessage = nil
        Task { @MainActor in
            defer { isWorking = false }
            do {
                let payload = try await Task.detached(priority: .userInitiated) {
                    try PrismBackupService().open(
                        encryptedImportData,
                        passphrase: passphrase
                    )
                }.value
                self.encryptedImportData = nil
                importPassphrase = ""
                pendingRestore = PendingBackupRestore(payload: payload)
                showImportPassphrase = false
                showRestorePreview = true
            } catch {
                importPassphrase = ""
                errorMessage = BackupWorkflowCopy.message(for: error)
            }
        }
    }

    private func restorePendingBackup() {
        guard var pendingRestore, context.store != nil else {
            errorMessage = BackupWorkflowCopy.message(
                for: BackupWorkflowValidationError.ledgerUnavailable
            )
            return
        }
        pendingRestore.confirm()
        self.pendingRestore = pendingRestore
        guard pendingRestore.confirmedSnapshot != nil else { return }

        isWorking = true
        errorMessage = nil
        Task { @MainActor in
            defer { isWorking = false }
            let restored = await context.performAuditedOperation(
                event: .backupRestored,
                failure: .validationFailed
            ) {
                await context.restoreCoordinatedBackup(pendingRestore.payload)
            }
            if restored {
                let sourceRevision = pendingRestore.payload.snapshot.revision
                self.pendingRestore = nil
                showRestorePreview = false
                statusMessage = "账本已从备份修订 \(sourceRevision) 恢复，并创建新的本地修订。"
                await context.marketDataController?.reloadLedgerAndRefresh()
                await context.intelligenceController?.refresh()
            } else {
                errorMessage = context.store?.lastError?.userFacingDescription
                    ?? "恢复失败，未报告成功。请保留备份文件并重试。"
            }
        }
    }

    private func cancelExport() {
        guard !isWorking else { return }
        clearExportPassphrases()
        errorMessage = nil
        showExportPassphrase = false
    }

    private func cancelImport() {
        guard !isWorking else { return }
        importPassphrase = ""
        encryptedImportData = nil
        errorMessage = nil
        showImportPassphrase = false
    }

    private func cancelRestore() {
        guard !isWorking else { return }
        pendingRestore = nil
        errorMessage = nil
        showRestorePreview = false
    }

    private func clearExportPassphrases() {
        exportPassphrase = ""
        exportConfirmation = ""
    }

    private func resetMessages() {
        errorMessage = nil
        statusMessage = nil
    }

    private static var defaultBackupFilename: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return "Prism-Ledger-\(formatter.string(from: Date())).prismbackup"
    }

    private static func defaultReadableFilename(extension fileExtension: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return "Prism-Readable-Ledger-\(formatter.string(from: Date())).\(fileExtension)"
    }

    private static func isUserCancellation(_ error: Error) -> Bool {
        let cocoa = error as NSError
        return cocoa.domain == NSCocoaErrorDomain
            && cocoa.code == NSUserCancelledError
    }
}

private struct BackupExportPassphraseView: View {
    @Binding var passphrase: String
    @Binding var confirmation: String
    let isWorking: Bool
    let errorMessage: String?
    let cancel: () -> Void
    let create: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("创建加密账本备份").font(.title2.weight(.semibold))
            Text(BackupWorkflowCopy.scope).foregroundStyle(.secondary)
            SecureField("备份口令", text: $passphrase)
            SecureField("再次输入口令", text: $confirmation)
            Text(BackupWorkflowCopy.passphraseWarning)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
            Spacer()
            HStack {
                Spacer()
                if isWorking { ProgressView().controlSize(.small) }
                Button("取消", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button("创建备份", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isWorking)
            }
        }
        .padding(24)
        .frame(width: 500, height: 330)
        .interactiveDismissDisabled(isWorking)
    }
}

private struct BackupImportPassphraseView: View {
    @Binding var passphrase: String
    let isWorking: Bool
    let errorMessage: String?
    let cancel: () -> Void
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("打开加密账本备份").font(.title2.weight(.semibold))
            Text("输入创建此备份时使用的口令。解密成功后会先显示内容摘要，不会立即修改账本。")
                .foregroundStyle(.secondary)
            SecureField("备份口令", text: $passphrase)
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
            Spacer()
            HStack {
                Spacer()
                if isWorking { ProgressView().controlSize(.small) }
                Button("取消", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button("验证备份", action: open)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isWorking)
            }
        }
        .padding(24)
        .frame(width: 500, height: 270)
        .interactiveDismissDisabled(isWorking)
    }
}

private struct BackupRestorePreviewView: View {
    let pending: PendingBackupRestore
    let isWorking: Bool
    let errorMessage: String?
    let cancel: () -> Void
    let requestRestore: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("确认恢复内容").font(.title2.weight(.semibold))
            Text("备份创建于 \(pending.preview.exportedAt.formatted(date: .abbreviated, time: .shortened))，来源修订 \(pending.preview.sourceRevision)。")
                .foregroundStyle(.secondary)
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 8) {
                    ForEach(pending.preview.rows) { row in
                        GridRow {
                            Text(row.label).foregroundStyle(.secondary)
                            Text(row.value).monospacedDigit()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                if isWorking { ProgressView().controlSize(.small) }
                Button("取消", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button("继续恢复…", role: .destructive, action: requestRestore)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isWorking)
            }
        }
        .padding(24)
        .frame(width: 520, height: 420)
        .interactiveDismissDisabled(isWorking)
    }
}

private struct LocalDataDeletionConfirmationView: View {
    @Binding var confirmation: String
    let isWorking: Bool
    let errorMessage: String?
    let cancel: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("彻底删除 Prism 本地数据", systemImage: "trash.slash.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.red)
            Text("此操作不可恢复。账本与报告、缓存、偏好、Prism 钥匙串密钥、摘要通知和登录项都会被删除；应用随后退出。")
            Text("已导出到其他位置的备份、JSON 和 CSV 不会被删除。")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("请输入“\(LocalDataDeletionConfirmation.requiredPhrase)”以确认：")
                .fontWeight(.medium)
            TextField(LocalDataDeletionConfirmation.requiredPhrase, text: $confirmation)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("永久删除确认短语")
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .accessibilityLabel("删除错误：\(errorMessage)")
            }
            Spacer()
            HStack {
                Spacer()
                if isWorking {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("正在删除")
                }
                Button("取消", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button("永久删除并退出", role: .destructive, action: delete)
                    .keyboardShortcut(.defaultAction)
                    .disabled(
                        isWorking
                            || !LocalDataDeletionConfirmation.isValid(confirmation)
                    )
            }
        }
        .padding(24)
        .frame(width: 540, height: 390)
        .interactiveDismissDisabled(isWorking)
    }
}
