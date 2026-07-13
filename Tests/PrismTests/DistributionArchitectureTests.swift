import Foundation
import Testing

@Suite("Apple Silicon release architecture")
struct DistributionArchitectureTests {
    @Test("Packaging and verification require arm64 only")
    func arm64Only() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let package = try String(
            contentsOf: root.appending(path: "script/package_release.sh"),
            encoding: .utf8
        )
        let verify = try String(
            contentsOf: root.appending(path: "script/verify_release_bundle.sh"),
            encoding: .utf8
        )

        #expect(package.contains("SWIFT_BUILD_ARGUMENTS=(-c release --arch arm64)"))
        #expect(!package.contains("--arch x86_64"))
        #expect(package.contains("CFBundleShortVersionString"))
        #expect(package.contains("CFBundleVersion"))
        #expect(package.contains("Prism-$SHORT_VERSION-$BUILD_VERSION.zip"))
        #expect(package.contains(
            "fi\narchive_app\n\nif [[ \"$MODE\" == \"--notarize\" ]]"
        ))
        #expect(package.contains("Release archive: $ARCHIVE"))
        #expect(!package.contains("Prism-0.1.0-1.zip"))
        #expect(verify.contains("ARCHITECTURES\" == \"arm64"))
        #expect(!verify.contains("required_architecture in arm64 x86_64"))
        #expect(!verify.contains("assert_plist CFBundleShortVersionString 0.1.0"))
        #expect(!verify.contains("assert_plist CFBundleVersion 1"))
        #expect(verify.contains("canonical_plist_value CFBundleShortVersionString"))
        #expect(verify.contains("canonical_plist_value CFBundleVersion"))
        #expect(verify.contains("assert_plist CFBundleShortVersionString \"$EXPECTED_SHORT_VERSION\""))
        #expect(verify.contains("assert_plist CFBundleVersion \"$EXPECTED_BUILD_VERSION\""))
    }

    @Test("Release verification accepts validated versions from canonical metadata")
    func canonicalReleaseVersions() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let temporaryRoot = FileManager.default.temporaryDirectory
            .appending(path: "prism-release-version-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporaryRoot) }

        let scriptDirectory = temporaryRoot.appending(path: "script")
        let distributionDirectory = temporaryRoot.appending(path: "Distribution")
        let appContents = temporaryRoot.appending(path: "Fixture.app/Contents")
        try FileManager.default.createDirectory(
            at: scriptDirectory,
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: distributionDirectory,
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: appContents,
            withIntermediateDirectories: true
        )
        let script = scriptDirectory.appending(path: "verify_release_bundle.sh")
        try FileManager.default.copyItem(
            at: root.appending(path: "script/verify_release_bundle.sh"),
            to: script
        )
        let canonicalInfo = distributionDirectory.appending(path: "Info.plist")
        let fixtureInfo = appContents.appending(path: "Info.plist")
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>CFBundleExecutable</key><string>Prism</string>
            <key>CFBundleIdentifier</key><string>com.wadesheng.Prism</string>
            <key>CFBundleShortVersionString</key><string>2.4.6-beta.2</string>
            <key>CFBundleVersion</key><string>42</string>
            <key>LSMinimumSystemVersion</key><string>15.0</string>
            <key>LSApplicationCategoryType</key><string>public.app-category.finance</string>
            <key>CFBundlePackageType</key><string>APPL</string>
            <key>CFBundleIconFile</key><string>Prism.icns</string>
        </dict>
        </plist>
        """
        try plist.write(to: canonicalInfo, atomically: true, encoding: .utf8)
        try FileManager.default.copyItem(at: canonicalInfo, to: fixtureInfo)

        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [
            script.path,
            "--local",
            temporaryRoot.appending(path: "Fixture.app").path,
        ]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        let message = String(
            data: output.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""

        #expect(process.terminationStatus != 0)
        #expect(message.contains("missing executable"))
        #expect(!message.contains("CFBundleShortVersionString must be '0.1.0'"))
        #expect(!message.contains("CFBundleVersion must be '1'"))
    }

    @Test("Official performance entry point enables every isolated Release gate")
    func performanceGateEntryPoint() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let script = try String(
            contentsOf: root.appending(path: "script/run_performance_gates.sh"),
            encoding: .utf8
        )

        #expect(script.contains("set -euo pipefail"))
        #expect(script.contains("export PRISM_ASSERT_PERFORMANCE=1"))
        for filter in [
            "PhaseBBenchmarkTests",
            "PhaseCMarketBenchmarkTests",
            "AssetImportBenchmarkTests",
            "PrismBackupServiceTests.productionPerformance",
            "PhaseDIntelligenceBenchmarkTests",
        ] {
            #expect(script.contains("\"\(filter)\""))
        }

        let testingGuide = try String(
            contentsOf: root.appending(path: "docs/TESTING.md"),
            encoding: .utf8
        )
        let phaseDPlan = try String(
            contentsOf: root.appending(
                path: "docs/superpowers/plans/2026-07-11-holdings-intelligence-daily-brief.md"
            ),
            encoding: .utf8
        )
        #expect(testingGuide.contains("./script/run_performance_gates.sh"))
        #expect(phaseDPlan.contains("./script/run_performance_gates.sh"))
    }

    @Test("Every high-value operation has an explicit fixed diagnostics event")
    func diagnosticsOperationWiring() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let requirements: [(String, [String])] = [
            ("Sources/Prism/App/AppBootstrap.swift", [
                ".appLaunched", ".ledgerOpened", ".allLocalDataDeletion",
            ]),
            ("Sources/Prism/Features/Backup/BackupSettingsView.swift", [
                ".backupCreated", ".backupRestored",
            ]),
            ("Sources/Prism/Features/Import/AssetImportView.swift", [
                ".assetImported",
            ]),
            ("Sources/Prism/Features/Intelligence/MarketDataController.swift", [
                ".marketDataRefreshed",
            ]),
            ("Sources/Prism/Features/Intelligence/HoldingsIntelligenceController.swift", [
                ".dailyBriefGenerated",
            ]),
            ("Sources/Prism/Features/Plans/ActionPlansView.swift", [
                ".actionPlanSaved",
            ]),
            ("Sources/Prism/Features/Plans/ActionPlanConfirmationView.swift", [
                ".actionPlanSaved",
            ]),
            ("Sources/Prism/Features/Reports/PeriodicReportsView.swift", [
                ".periodicReportGenerated",
            ]),
        ]

        for (path, tokens) in requirements {
            let source = try String(
                contentsOf: root.appending(path: path),
                encoding: .utf8
            )
            for token in tokens {
                #expect(source.contains(token), "Missing \(token) in \(path)")
            }
        }
    }

    @Test("Beta settings expose only reviewed official news sources")
    func officialNewsOnlySettings() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let preferencesSource = try String(
            contentsOf: root.appending(
                path: "Sources/Prism/Features/Settings/IntelligencePreferences.swift"
            ),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: root.appending(
                path: "Sources/Prism/Features/Settings/IntelligenceSettingsView.swift"
            ),
            encoding: .utf8
        )

        #expect(!preferencesSource.contains("makeCustomSource"))
        #expect(!preferencesSource.contains("testAndAddCustomSource"))
        #expect(!settingsSource.contains("自定义 RSS / Atom"))
        #expect(!settingsSource.contains("测试并添加"))
    }

    @Test("Legal and compliance documents describe the official-news-only Beta boundary")
    func officialNewsOnlyDocumentation() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let privacy = try String(
            contentsOf: root.appending(path: "docs/legal/PRIVACY.md"),
            encoding: .utf8
        )
        let eula = try String(
            contentsOf: root.appending(path: "docs/legal/EULA.md"),
            encoding: .utf8
        )
        let compliance = try String(
            contentsOf: root.appending(path: "docs/compliance/intelligence-sources.md"),
            encoding: .utf8
        )

        #expect(privacy.contains("仅连接审核目录中的官方资讯来源"))
        #expect(privacy.contains("不发现局域网新闻服务"))
        #expect(privacy.contains("不抓取网页正文"))
        #expect(privacy.contains("不会在官方来源失败时静默回退"))
        #expect(eula.contains("Beta 仅获取审核目录中的官方资讯"))
        #expect(eula.contains("用户配置第三方行情或 OpenAI API 时"))
        #expect(eula.contains("许可、隐私、数据处理和使用限制"))
        #expect(eula.contains("Prism 设置 `store:false` 不构成 OpenAI 停止所有数据保留的保证"))
        #expect(eula.contains("仅提供信息整理、确定性计算、情景分析和决策支持"))
        #expect(eula.contains("不是投资顾问"))
        #expect(compliance.contains("任意自定义 RSS/Atom 已从 Beta 移除"))
        #expect(compliance.contains("已认证的历史证据可能仍加密保留在本机"))
        #expect(compliance.contains("不会再被调度或请求"))
    }

    @Test("Production sources contain no local-model entry point beyond exact preference cleanup keys")
    func noLocalModelEntryPoint() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sources = root.appending(path: "Sources/Prism")
        let files = try #require(
            FileManager.default.enumerator(
                at: sources,
                includingPropertiesForKeys: nil
            )?.allObjects as? [URL]
        ).filter { $0.pathExtension == "swift" }
        var ollamaLines: Set<String> = []
        var legacyNarrativeFiles: Set<String> = []
        var combined = ""
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            combined += source
            if source.contains("ValidatedBriefNarrative")
                || source.contains("aiPromptVersion") {
                legacyNarrativeFiles.insert(file.lastPathComponent)
            }
            for line in source.split(separator: "\n")
            where line.localizedCaseInsensitiveContains("ollama") {
                ollamaLines.insert(line.trimmingCharacters(in: .whitespaces))
            }
        }
        #expect(ollamaLines == [
            "\"intelligence.ollamaEnabled\",",
            "\"intelligence.ollamaEndpoint\",",
            "\"intelligence.ollamaModel\"",
        ])
        #expect(legacyNarrativeFiles == ["DailyBrief.swift"])
        for banned in [
            "OllamaConfiguration", "generateNarrative", "BriefNarrativeProviding",
            "ollamaConfiguration", "saveOllama", "aiUnavailable", "localInferences",
            "11434", "ollama.local", "本地模型", "本地 Ollama", "本地 AI",
        ] {
            #expect(!combined.contains(banned), "Unexpected local-model entry point: \(banned)")
        }
    }
}
