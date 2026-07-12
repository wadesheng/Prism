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
        #expect(verify.contains("ARCHITECTURES\" == \"arm64"))
        #expect(!verify.contains("required_architecture in arm64 x86_64"))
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
                ".intelligenceRefreshed", ".dailyBriefGenerated",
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
}
