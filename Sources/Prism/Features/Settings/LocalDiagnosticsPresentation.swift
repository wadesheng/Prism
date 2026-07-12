import Foundation

enum LocalDiagnosticTone: String, Equatable, Sendable {
    case success
    case warning
    case danger
}

struct LocalDiagnosticRow: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let resultTitle: String
    let detail: String
    let timestamp: String
    let appVersion: String
    let symbolName: String
    let tone: LocalDiagnosticTone
}

enum LocalDiagnosticsPresentation {
    static func title(for event: LocalDiagnosticEventCode) -> String {
        switch event {
        case .appLaunched: "应用启动"
        case .ledgerOpened: "账本打开"
        case .backupCreated: "备份创建"
        case .backupRestored: "备份恢复"
        case .assetImported: "资产导入"
        case .marketDataRefreshed: "行情刷新"
        case .intelligenceRefreshed: "资讯刷新"
        case .dailyBriefGenerated: "日报生成"
        case .actionPlanSaved: "行动计划保存"
        case .periodicReportGenerated: "周期报告生成"
        case .allLocalDataDeleted: "所有本地数据删除"
        }
    }

    static func resultTitle(for result: LocalDiagnosticResult) -> String {
        switch result {
        case .succeeded: "成功"
        case .failed: "失败"
        case .incomplete: "记录不完整"
        }
    }

    static func failureTitle(for failure: LocalDiagnosticFailure) -> String {
        switch failure {
        case .keychainLocked: "Mac 尚未解锁"
        case .accessDenied: "钥匙串访问被拒绝"
        case .keyMissingOrMalformed: "诊断密钥缺失或无效"
        case .storageUnavailable: "本地存储不可用"
        case .storageFull: "磁盘空间不足"
        case .dataCorrupt: "诊断历史无法验证"
        case .incompatibleFormat: "诊断格式需要更新版本"
        case .networkUnavailable: "网络不可用"
        case .providerUnavailable: "数据来源不可用"
        case .validationFailed: "输入验证失败"
        case .operationCancelled: "操作已取消"
        case .diagnosticWriteFailed: "诊断记录未能保存"
        case .unknown: "操作未完成"
        }
    }

    static func rows(
        for history: LocalDiagnosticsHistory,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> [LocalDiagnosticRow] {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return history.records.map { record in
            LocalDiagnosticRow(
                id: record.id,
                title: title(for: record.eventCode),
                resultTitle: resultTitle(for: record.result),
                detail: record.failure.map(failureTitle(for:))
                    ?? "仅保存在当前 Mac",
                timestamp: formatter.string(from: record.occurredAt),
                appVersion: record.appVersion,
                symbolName: symbolName(for: record.result),
                tone: tone(for: record.result)
            )
        }
    }

    private static func symbolName(for result: LocalDiagnosticResult) -> String {
        switch result {
        case .succeeded: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        case .incomplete: "exclamationmark.triangle.fill"
        }
    }

    private static func tone(for result: LocalDiagnosticResult) -> LocalDiagnosticTone {
        switch result {
        case .succeeded: .success
        case .failed: .danger
        case .incomplete: .warning
        }
    }
}
