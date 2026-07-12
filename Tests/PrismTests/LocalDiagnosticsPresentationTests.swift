import Foundation
import Testing
@testable import Prism

@Suite("Local diagnostics presentation")
struct LocalDiagnosticsPresentationTests {
    @Test("Every fixed event, result, and failure has stable user-facing copy")
    func exhaustiveLabels() {
        #expect(LocalDiagnosticEventCode.allCases.map {
            LocalDiagnosticsPresentation.title(for: $0)
        } == [
            "应用启动", "账本打开", "备份创建", "备份恢复", "资产导入",
            "行情刷新", "资讯刷新", "日报生成", "行动计划保存", "周期报告生成",
            "所有本地数据删除",
        ])
        #expect(LocalDiagnosticResult.allCases.map {
            LocalDiagnosticsPresentation.resultTitle(for: $0)
        } == ["成功", "失败", "记录不完整"])
        #expect(LocalDiagnosticFailure.allCases.allSatisfy {
            !LocalDiagnosticsPresentation.failureTitle(for: $0).isEmpty
        })
    }

    @Test("Rows are newest first and expose symbol, text, tone, time, and version")
    func rowComposition() throws {
        let history = try LocalDiagnosticsHistory(
            revision: 0,
            records: [
                try record(
                    id: "00000000-0000-0000-0000-000000000001",
                    at: 1_700_000_000,
                    event: .ledgerOpened,
                    result: .succeeded,
                    failure: nil
                ),
                try record(
                    id: "00000000-0000-0000-0000-000000000002",
                    at: 1_700_000_100,
                    event: .backupCreated,
                    result: .failed,
                    failure: .storageUnavailable
                ),
            ]
        )

        let rows = LocalDiagnosticsPresentation.rows(
            for: history,
            locale: Locale(identifier: "zh_CN"),
            timeZone: TimeZone(secondsFromGMT: 8 * 3_600)!
        )

        #expect(rows.map(\.title) == ["备份创建", "账本打开"])
        #expect(rows[0].resultTitle == "失败")
        #expect(rows[0].detail == "本地存储不可用")
        #expect(rows[0].symbolName == "xmark.circle.fill")
        #expect(rows[0].tone == .danger)
        #expect(rows[0].appVersion == "1.0.0")
        #expect(rows[1].detail == "仅保存在当前 Mac")
        #expect(rows[1].symbolName == "checkmark.circle.fill")
        #expect(rows[1].tone == .success)
        #expect(!rows[0].timestamp.isEmpty)
    }

    private func record(
        id: String,
        at time: TimeInterval,
        event: LocalDiagnosticEventCode,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) throws -> LocalDiagnosticRecord {
        try LocalDiagnosticRecord(
            id: UUID(uuidString: id)!,
            occurredAt: Date(timeIntervalSince1970: time),
            eventCode: event,
            result: result,
            failure: failure,
            appVersion: "1.0.0"
        )
    }
}
