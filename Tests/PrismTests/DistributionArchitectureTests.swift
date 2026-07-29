import Foundation
import Testing

@Suite("Apple Silicon release architecture")
struct DistributionArchitectureTests {
    @Test("Release metadata permits user-configured HTTP API roots")
    func releaseAllowsHTTPAPIBaseURLs() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let data = try Data(
            contentsOf: root.appending(path: "Distribution/Info.plist")
        )
        let rootObject = try #require(
            PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
            ) as? [String: Any]
        )
        let transportSecurity = try #require(
            rootObject["NSAppTransportSecurity"] as? [String: Any]
        )
        #expect(transportSecurity["NSAllowsArbitraryLoads"] as? Bool == true)
    }

    @Test("Release archive command excludes AppleDouble metadata")
    func releaseArchiveExcludesAppleDoubleMetadata() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let package = try String(
            contentsOf: root.appending(path: "script/package_release.sh"),
            encoding: .utf8
        )
        let archiveStart = try #require(package.range(of: "archive_app() {"))
        let archiveTail = package[archiveStart.lowerBound...]
        let archiveEnd = try #require(archiveTail.range(of: "\n}"))
        let archiveFunction = archiveTail[..<archiveEnd.upperBound]
        let dittoCommands = archiveFunction.split(separator: "\n").filter {
            $0.contains("/usr/bin/ditto")
        }
        let archiveCommand = try #require(dittoCommands.first)

        #expect(dittoCommands.count == 1)
        let archiveTokens = Set(archiveCommand.split(whereSeparator: { $0.isWhitespace }))
        for flag in ["--norsrc", "--noextattr", "--noqtn", "--noacl"] {
            #expect(archiveTokens.contains(Substring(flag)), "Missing \(flag) from archive ditto command")
        }
        #expect(archiveTokens.contains("--keepParent"))
        #expect(archiveCommand.contains("\"$APP_BUNDLE\" \"$ARCHIVE\""))
    }

    @Test("Metadata-free ditto archive extracts only fixture files")
    func metadataFreeDittoArchiveContents() throws {
        let fileManager = FileManager.default
        let temporaryRoot = fileManager.temporaryDirectory
            .appending(path: "prism-release-archive-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: temporaryRoot) }

        let app = temporaryRoot.appending(path: "Fixture.app")
        let contents = app.appending(path: "Contents")
        let fixtureFile = contents.appending(path: "file")
        let archive = temporaryRoot.appending(path: "Fixture.zip")
        let extraction = temporaryRoot.appending(path: "extracted")
        try fileManager.createDirectory(at: contents, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: fixtureFile)

        let xattr = try runProcess(
            "/usr/bin/xattr",
            ["-w", "com.wadesheng.prism.test", "value", fixtureFile.path]
        )
        try #require(
            xattr.status == 0,
            "Fixture filesystem must support extended attributes: \(xattr.output)"
        )

        let ditto = try runProcess(
            "/usr/bin/ditto",
            [
                "-c", "-k", "--norsrc", "--noextattr", "--noqtn", "--noacl",
                "--keepParent", app.path, archive.path,
            ]
        )
        try #require(ditto.status == 0, "ditto failed: \(ditto.output)")

        let zipInfo = try runProcess("/usr/bin/unzip", ["-Z1", archive.path])
        try #require(zipInfo.status == 0, "zip listing failed: \(zipInfo.output)")
        let entries = zipInfo.output.split(separator: "\n").map(String.init)
        #expect(!entries.contains { entry in
            entry.split(separator: "/").contains { $0.hasPrefix("._") }
        })
        #expect(!entries.contains { entry in
            entry.split(separator: "/").contains(".__CodeSignature")
        })

        try fileManager.createDirectory(at: extraction, withIntermediateDirectories: true)
        let unzip = try runProcess(
            "/usr/bin/unzip",
            ["-q", archive.path, "-d", extraction.path]
        )
        try #require(unzip.status == 0, "unzip failed: \(unzip.output)")
        let extractedURLs = try #require(
            fileManager.enumerator(
                at: extraction,
                includingPropertiesForKeys: nil
            )?.allObjects as? [URL]
        )
        let resolvedExtraction = extraction.resolvingSymlinksInPath()
        let extractedPaths = Set(extractedURLs.map {
            let resolvedURL = $0.resolvingSymlinksInPath()
            return String(resolvedURL.path.dropFirst(resolvedExtraction.path.count + 1))
        })
        #expect(extractedPaths == [
            "Fixture.app",
            "Fixture.app/Contents",
            "Fixture.app/Contents/file",
        ])
    }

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
        #expect(package.contains(
            "SWIFT_BUILD_ARGUMENTS+=(-Xswiftc -DPRISM_LOCAL_PERSONAL_RELEASE)"
        ))
        #expect(package.contains(
            "SWIFT_BUILD_ARGUMENTS+=(-Xswiftc -DPRISM_DISTRIBUTION_RELEASE)"
        ))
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

    @Test("Runtime and Release gates exclude Keychain item access")
    func runtimeExcludesKeychainItemAccess() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let packageManifest = try String(
            contentsOf: root.appending(path: "Package.swift"),
            encoding: .utf8
        )
        #expect(!packageManifest.contains(".linkedFramework(\"Security\")"))

        let sourceRoot = root.appending(path: "Sources/Prism")
        let sourceURLs = try #require(
            FileManager.default.enumerator(
                at: sourceRoot,
                includingPropertiesForKeys: nil
            )?.allObjects as? [URL]
        ).filter { $0.pathExtension == "swift" }
        for sourceURL in sourceURLs {
            let source = try String(contentsOf: sourceURL, encoding: .utf8)
            #expect(!source.contains("SecItem"), "Keychain item API in \(sourceURL.path)")
            #expect(
                !source.contains("kSecUseDataProtectionKeychain"),
                "Data Protection Keychain API in \(sourceURL.path)"
            )
        }

        let releaseScript = try String(
            contentsOf: root.appending(path: "script/package_release.sh"),
            encoding: .utf8
        )
        #expect(releaseScript.contains("-DPRISM_DISTRIBUTION_RELEASE"))

        let verificationScript = try String(
            contentsOf: root.appending(path: "script/verify_release_bundle.sh"),
            encoding: .utf8
        )
        #expect(verificationScript.contains("/usr/bin/nm -u \"$EXECUTABLE\""))
        #expect(verificationScript.contains("_SecItem(Add|CopyMatching|Delete|Update)"))
        #expect(verificationScript.contains("_kSecUseDataProtectionKeychain"))
        #expect(verificationScript.contains(
            "runtime executable must not contain Keychain item access"
        ))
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
            <key>LSMinimumSystemVersion</key><string>26.0</string>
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
            "AccountTransferBenchmarkTests",
            "AdvisorReportHistoryBenchmarkTests",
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

    @Test("Release documents describe the integrated Account and Advisor capability boundary")
    func integratedAccountAdvisorDocumentation() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        func document(_ path: String) throws -> String {
            try String(contentsOf: root.appending(path: path), encoding: .utf8)
        }
        let readme = try document("README.md")
        let capabilities = try document("docs/PRODUCT_CAPABILITIES.md")
        let ownerDevelopment = try document("docs/OWNER_DEVELOPMENT.md")
        let privacy = try document("docs/legal/PRIVACY.md")
        let eula = try document("docs/legal/EULA.md")
        let compliance = try document("docs/compliance/intelligence-sources.md")
        let testing = try document("docs/TESTING.md")
        let releaseGate = try document("docs/release/phase-d-intelligence-gate.md")
        let publicDocumentation = [readme, capabilities, ownerDevelopment]
            .joined(separator: "\n")
        func expectContains(_ document: String, _ required: [String], name: String) {
            for value in required {
                #expect(document.contains(value), "\(name) missing: \(value)")
            }
        }
        func expectExcludes(_ document: String, _ stale: [String], name: String) {
            for value in stale {
                #expect(!document.contains(value), "\(name) retains stale claim: \(value)")
            }
        }

        expectContains(readme, [
            "可显式选择 BYOK 云端顾问", "白名单内的脱敏聚合证据",
            "不发送资产、账户或机构名称", "不要求启用云端 Provider",
            "不提供可公开使用的二进制发行版",
        ], name: "README")
        expectContains(publicDocumentation, [
            "500 个 Account", "10,000 条 Transfer", "advisor-history.enc",
            "5,000 份", "每日自动顾问分析", "Markdown、HTML 和版本化 JSON",
        ], name: "Public documentation")
        expectExcludes(publicDocumentation, [
            "容量 1", "最近云端顾问报告", "首版资讯 ID 固定为空",
            "不存在每日自动顾问调度", "不联合资讯分析",
        ], name: "Public documentation")

        expectContains(privacy, [
            "匿名 Account 聚合证据", "Account 与 Institution 名称",
            "Transfer 明细", "资讯 URL、作者", "完整 Advisor Report History 随财务账本进入",
            "单份顾问报告可分别导出为 Markdown 或 HTML", "有界标题与截断摘要",
            "关系类型、强度和匿名敞口引用",
        ], name: "Privacy draft")
        #expect(!privacy.contains("固定为空的资讯 ID 数组"))
        #expect(!privacy.contains("最近云端顾问报告"))

        expectContains(eula, [
            "每日自动顾问分析默认关闭", "完整顾问报告历史", "Cloud-Eligible News",
            "当前内置来源全部保持禁用",
        ], name: "EULA draft")
        #expect(!eula.contains("当前云端顾问仅允许用户手动请求"))
        #expect(!eula.contains("最近一份顾问报告"))

        #expect(compliance.contains("Cloud-Eligible News 三项独立权限"))
        #expect(compliance.contains("当前内置来源的三项权限全部为 `false`"))
        #expect(compliance.contains("云端处理、长期证据保留和导出署名"))
        #expect(testing.contains("三个高层测试 seam"))
        #expect(releaseGate.contains("七个独立 Release 性能门"))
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

private func runProcess(
    _ executable: String,
    _ arguments: [String]
) throws -> (status: Int32, output: String) {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.standardOutput = output
    process.standardError = output
    try process.run()
    process.waitUntilExit()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    return (
        process.terminationStatus,
        String(data: data, encoding: .utf8) ?? ""
    )
}
