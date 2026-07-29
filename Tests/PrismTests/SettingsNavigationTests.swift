import Foundation
import Testing
@testable import Prism

@Suite(
    "SettingsNavigationTests",
    .serialized
)
struct SettingsNavigationTests {
    @Test(
        "Settings use three stable sidebar groups"
    )
    func groups() {
        let groups =
            SettingsNavigationGroup.all

        #expect(
            groups.map(\.title) == [
                "应用",
                "数据与隐私",
                "外部服务",
            ]
        )
        #expect(
            groups[0].destinations == [
                .general,
                .reminders,
            ]
        )
        #expect(
            groups[1].destinations == [
                .backup,
                .privacy,
                .diagnostics,
            ]
        )
        #expect(
            groups[2].destinations == [
                .cloudAdvisor,
                .marketData,
                .intelligence,
            ]
        )
    }

    @Test(
        "Every setting destination is reachable exactly once"
    )
    func reachability() {
        let destinations =
            SettingsNavigationGroup.all
                .flatMap(\.destinations)

        #expect(
            destinations.count
                == SettingsDestination
                    .allCases.count
        )
        #expect(
            Set(destinations)
                == Set(
                    SettingsDestination
                        .allCases
                )
        )
        #expect(
            destinations.first == .general
        )
        #expect(
            SettingsNavigationGroup.all[1]
                .destinations.contains(.backup)
        )
    }

    @Test(
        "Sidebar rows use concrete tags so pointer and keyboard selection update the optional destination"
    )
    func concreteSidebarTags()
        throws
    {
        let source = try settingsSource()

        #expect(
            source.contains(
                ".tag(destination)"
            )
        )
        #expect(
            !source.contains(
                """
                .tag(
                                Optional(
                                    destination
                                )
                            )
                """
            )
        )
        #expect(
            source.contains(
                "\"settings.destination.\""
            )
        )
    }

    @Test(
        "A contextual settings action preserves its requested destination until the window consumes it"
    )
    @MainActor
    func contextualDestination() {
        SettingsNavigationRouter.request(
            .marketData
        )

        #expect(
            SettingsNavigationRouter
                .consumePendingDestination()
                == .marketData
        )
        #expect(
            SettingsNavigationRouter
                .consumePendingDestination()
                == nil
        )
    }

    @Test(
        "Settings open on General and each destination owns its exact detail view"
    )
    func defaultAndDetailOwnership()
        throws
    {
        let source = try settingsSource()

        #expect(
            source.contains(
                """
                @State private var selection:
                        SettingsDestination? = .general
                """
            )
        )
        #expect(
            source.contains(
                """
                case .general:
                            GeneralSettingsView(
                """
            )
        )
        #expect(
            source.contains(
                """
                case .backup:
                            BackupSettingsView(context: context)
                """
            )
        )
        #expect(
            source.contains(
                """
                case .cloudAdvisor:
                            CloudAdvisorSettingsView(
                """
            )
        )
    }

    @Test(
        "Switching destinations preserves persisted ordinary settings"
    )
    @MainActor
    func switchingPreservesSettingsState()
        throws
    {
        let suiteName =
            "Prism.SettingsNavigationTests."
            + UUID().uuidString
        let defaults = try #require(
            UserDefaults(
                suiteName: suiteName
            )
        )
        defaults.removePersistentDomain(
            forName: suiteName
        )
        defer {
            defaults.removePersistentDomain(
                forName: suiteName
            )
        }
        let preferences = AppPreferences(
            defaults: defaults
        )
        preferences.preferredReportCurrency =
            .usd
        preferences.launchAtLoginPreference =
            true

        for destination in [
            SettingsDestination.backup,
            .cloudAdvisor,
            .reminders,
            .general,
        ] {
            SettingsNavigationRouter.request(
                destination
            )
            #expect(
                SettingsNavigationRouter
                    .consumePendingDestination()
                    == destination
            )
        }

        let restored = AppPreferences(
            defaults: defaults
        )
        #expect(
            restored.preferredReportCurrency
                == .usd
        )
        #expect(
            restored.launchAtLoginPreference
        )
    }

    @Test(
        "Backup, restore, deletion, and credential operations remain in dedicated high-risk destinations"
    )
    func highRiskOperationsAreSeparated()
        throws
    {
        let settings = try settingsSource()
        let backup = try source(
            at:
                "Sources/Prism/Features/Backup/BackupSettingsView.swift"
        )
        let cloud = try source(
            at:
                "Sources/Prism/Features/Settings/CloudAdvisorSettingsView.swift"
        )
        let generalBlock =
            try #require(
                sourceBlock(
                    in: settings,
                    from: "case .general:",
                    to: "case .reminders:"
                )
            )

        #expect(
            settings.contains(
                """
                case .backup:
                            BackupSettingsView(context: context)
                """
            )
        )
        #expect(
            backup.contains(
                "Button(\"恢复加密备份…\")"
            )
        )
        #expect(
            backup.contains(
                "Button(\"彻底删除本地数据…\", role: .destructive)"
            )
        )
        #expect(
            settings.contains(
                """
                case .cloudAdvisor:
                            CloudAdvisorSettingsView(
                """
            )
        )
        #expect(
            cloud.contains(
                "Button(\"保存 API Key\")"
            )
        )
        #expect(
            cloud.contains(
                "Button(\"删除 API Key\", role: .destructive)"
            )
        )
        #expect(
            !generalBlock.contains(
                "BackupSettingsView"
            )
        )
        #expect(
            !generalBlock.contains(
                "CloudAdvisorSettingsView"
            )
        )
        #expect(
            !generalBlock.contains(
                "LocalDiagnosticsSettingsView"
            )
        )
    }

    private func settingsSource()
        throws -> String
    {
        try source(
            at:
                "Sources/Prism/Views/SettingsView.swift"
        )
    }

    private func source(
        at relativePath: String
    ) throws -> String {
        try String(
            contentsOf:
                repositoryRoot
                .appendingPathComponent(
                    relativePath
                ),
            encoding: .utf8
        )
    }

    private func sourceBlock(
        in source: String,
        from start: String,
        to end: String
    ) -> Substring? {
        guard let startRange =
                source.range(of: start) else {
            return nil
        }
        let searchRange =
            startRange.upperBound..<source.endIndex
        guard let endRange =
                source.range(
                    of: end,
                    range: searchRange
                ) else {
            return nil
        }
        let blockRange =
            startRange.lowerBound..<endRange.lowerBound
        return source[blockRange]
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
