import Foundation
import Testing
@testable import Prism

@Suite("ProductLanguageGuardTests")
struct ProductLanguageGuardTests {
    @Test(
        "User-facing surfaces do not restore retired product language"
    )
    func retiredLanguage() throws {
        let root = repositoryRoot
        let paths = [
            "Sources/Prism/Views",
            "Sources/Prism/Features",
            "Sources/Prism/App",
            "Sources/Prism/Services/Export",
            "Sources/Prism/Domain/Advisor",
            "Sources/Prism/Domain/Planning",
        ]
        let source = try paths.map {
            try swiftSource(
                below: root.appendingPathComponent(
                    $0
                )
            )
        }.joined(separator: "\n")
        let retired = [
            "待复核",
            "Daily Brief",
            "Account/Institution",
            "匿名 Account",
            "逐 Account",
            "归属 Account",
            "Account、",
            "Account 证据覆盖",
            "查看数据完整性",
            "Picker(\"Provider\"",
            "请先选择 Provider",
            "Provider 使用",
            "当前 Provider",
            "云端顾问 Provider",
            "行情 Provider",
            "报价 Provider",
            "Data Completeness",
            "简报 revision",
            "最新 revision",
            "来源 revision",
            "结果 revision",
            "账本 revision",
            "自动创建 Transfer",
            "Instrument Identifier",
        ]

        for phrase in retired {
            #expect(
                !source.contains(phrase),
                "Retired user-facing phrase: \(phrase)"
            )
        }
    }

    @Test(
        "Complete capabilities have one workspace owner"
    )
    func uniqueOwnership() throws {
        let source = try swiftSource(
            below: repositoryRoot
                .appendingPathComponent(
                    "Sources/Prism"
                )
        )

        #expect(
            occurrenceCount(
                "AdvisorReportHistoryView(",
                in: source
            ) == 1
        )
        #expect(
            occurrenceCount(
                "LongTermWealthView(",
                in: source
            ) == 1
        )
        #expect(
            occurrenceCount(
                "ExpectedCashEventsView(",
                in: source
            ) == 1
        )
        #expect(
            occurrenceCount(
                "FinancialReminderCenterView(",
                in: source
            ) == 1
        )
        #expect(
            !source.contains("DataQualityView(")
        )
        #expect(
            !source.contains(
                "enum AppSectionGroup"
            )
        )
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func swiftSource(
        below root: URL
    ) throws -> String {
        let enumerator = FileManager.default
            .enumerator(
                at: root,
                includingPropertiesForKeys: nil
            )
        var result = ""
        while let url = enumerator?
            .nextObject() as? URL {
            guard url.pathExtension == "swift" else {
                continue
            }
            result += try String(
                contentsOf: url,
                encoding: .utf8
            )
            result += "\n"
        }
        return result
    }

    private func occurrenceCount(
        _ needle: String,
        in source: String
    ) -> Int {
        source.components(separatedBy: needle)
            .count - 1
    }
}
