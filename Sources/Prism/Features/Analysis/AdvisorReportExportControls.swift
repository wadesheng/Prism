import SwiftUI

struct AdvisorReportExportControls: View {
    let controller: AdvisorAnalysisController
    let selectedRecord: AdvisorReportHistoryRecord?

    @State private var pendingExport: PendingExport?
    @State private var markdownDocument: AdvisorReportMarkdownDocument?
    @State private var htmlDocument: AdvisorReportHTMLDocument?
    @State private var preparedMarkdownFilename = "Prism-Advisor-Report.md"
    @State private var preparedHTMLFilename = "Prism-Advisor-Report.html"
    @State private var showMarkdownExporter = false
    @State private var showHTMLExporter = false
    @State private var isPreparing = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu {
                    Button("导出单份 Markdown…") {
                        if let selectedRecord { pendingExport = .markdown(selectedRecord) }
                    }
                    .disabled(selectedRecord == nil)
                    Button("导出单份离线 HTML…") {
                        if let selectedRecord { pendingExport = .html(selectedRecord) }
                    }
                    .disabled(selectedRecord == nil)
                    Divider()
                    Button("导出完整历史 JSON…") { pendingExport = .history }
                } label: {
                    Label("导出…", systemImage: "square.and.arrow.up")
                }
                .disabled(isPreparing || controller.isDeletingHistory)
                if isPreparing {
                    ProgressView().controlSize(.small)
                    Text("正在准备导出…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            if let message = errorMessage ?? statusMessage {
                Label(
                    message,
                    systemImage: errorMessage == nil
                        ? "checkmark.circle" : "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(errorMessage == nil ? .green : .red)
            }
        }
        .confirmationDialog(
            "导出未加密文件？",
            isPresented: exportConfirmation,
            titleVisibility: .visible
        ) {
            Button("继续导出") {
                guard let export = pendingExport else { return }
                pendingExport = nil
                Task { @MainActor in
                    await Task.yield()
                    prepare(export)
                }
            }
            Button("取消", role: .cancel) { pendingExport = nil }
        } message: {
            Text("文件未加密，可能包含 Account/Institution 名称、资讯引用和敏感财务信息。请只保存到可信位置。")
        }
        .fileExporter(
            isPresented: $showMarkdownExporter,
            document: markdownDocument,
            contentType: .plainText,
            defaultFilename: preparedMarkdownFilename
        ) {
            finish($0, format: "Markdown")
            markdownDocument = nil
        }
        .fileExporter(
            isPresented: $showHTMLExporter,
            document: htmlDocument,
            contentType: .html,
            defaultFilename: preparedHTMLFilename
        ) {
            finish($0, format: "HTML")
            htmlDocument = nil
        }
    }

    private var exportConfirmation: Binding<Bool> {
        Binding(
            get: { pendingExport != nil },
            set: { if !$0 { pendingExport = nil } }
        )
    }

    private func prepare(_ export: PendingExport) {
        guard !isPreparing else { return }
        let historyDestination: URL?
        switch export {
        case .history:
            guard let destination = ExportSavePanel.destination(
                defaultFilename: "Prism-Advisor-History-\(Self.filenameDate(Date())).json",
                contentType: .json
            ) else { return }
            historyDestination = destination
        case .markdown, .html:
            historyDestination = nil
        }
        isPreparing = true
        statusMessage = nil
        errorMessage = nil
        Task { @MainActor in
            defer { isPreparing = false }
            do {
                switch export {
                case .markdown(let record):
                    let data = try await Task.detached(priority: .userInitiated) {
                        try AdvisorReportExportService().markdown(record: record)
                    }.value
                    preparedMarkdownFilename = filename(record, fileExtension: "md")
                    markdownDocument = AdvisorReportMarkdownDocument(data: data)
                    showMarkdownExporter = true
                case .html(let record):
                    let data = try await Task.detached(priority: .userInitiated) {
                        try AdvisorReportExportService().html(record: record)
                    }.value
                    preparedHTMLFilename = filename(record, fileExtension: "html")
                    htmlDocument = AdvisorReportHTMLDocument(data: data)
                    showHTMLExporter = true
                case .history:
                    guard let historyDestination else {
                        throw AdvisorReportExportError.invalidHistory
                    }
                    try await AdvisorReportExportService().writeHistoryJSON(
                        to: historyDestination,
                        exportedAt: Date()
                    ) { visit in
                        try await controller.enumerateHistoryExportRecords(visit)
                    }
                    statusMessage = "完整历史 JSON 已导出。"
                }
            } catch {
                errorMessage = "报告导出失败，未创建文件。"
            }
        }
    }

    private func finish(_ result: Result<URL, Error>, format: String) {
        switch result {
        case .success:
            statusMessage = "\(format) 已导出。"
        case .failure(let error):
            let cocoa = error as NSError
            if !(cocoa.domain == NSCocoaErrorDomain && cocoa.code == NSUserCancelledError) {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func filename(
        _ record: AdvisorReportHistoryRecord,
        fileExtension: String
    ) -> String {
        "Prism-Advisor-\(Self.filenameDate(record.summary.generatedAt)).\(fileExtension)"
    }

    private static func filenameDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return formatter.string(from: date)
    }

    private enum PendingExport {
        case markdown(AdvisorReportHistoryRecord)
        case html(AdvisorReportHistoryRecord)
        case history
    }
}
