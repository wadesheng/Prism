import SwiftUI

struct SettingsView: View {
    let context: SharedAppContext
    let preferences: AppPreferences
    let providerPreferences: MarketDataProviderPreferences
    let intelligencePreferences: IntelligencePreferences
    let reminderPreferences: ReminderPreferences
    let reminderNotificationController: ReminderNotificationController
    let launchAtLoginController: LaunchAtLoginController

    var body: some View {
        TabView {
            GeneralSettingsView(
                context: context,
                preferences: preferences,
                launchAtLoginController: launchAtLoginController
            )
                .tabItem { Label("常规", systemImage: "gearshape") }

            CloudAdvisorSettingsView(
                controller: context.advisorController,
                hasCompletedOnboarding: preferences.hasCompletedOnboarding,
                initializationFailureMessage: context.advisorFailureMessage,
                isPreparing: context.isPreparingAdvisor,
                retryInitialization: { await context.prepareAdvisor() }
            )
            .tabItem { Label("云分析", systemImage: "sparkles") }

            PrivacySettingsView()
                .tabItem { Label("隐私", systemImage: "hand.raised") }

            LocalDiagnosticsSettingsView(
                controller: context.localDiagnosticsController,
                initializationFailureMessage: context.localDiagnosticsFailureMessage,
                retryInitialization: { await context.prepareLocalDiagnostics() },
                discardUnavailableHistory: {
                    await context.discardUnavailableLocalDiagnostics()
                }
            )
            .tabItem { Label("诊断", systemImage: "stethoscope") }

            BackupSettingsView(context: context)
                .tabItem { Label("数据", systemImage: "externaldrive") }

            DataProviderSettingsView(
                context: context,
                preferences: providerPreferences
            )
            .tabItem { Label("行情", systemImage: "chart.line.uptrend.xyaxis") }

            IntelligenceSettingsView(
                context: context,
                preferences: intelligencePreferences
            )
            .tabItem { Label("资讯", systemImage: "newspaper") }

            ReminderSettingsView(
                preferences: reminderPreferences,
                controller: reminderNotificationController
            )
            .tabItem { Label("提醒", systemImage: "bell") }
        }
        .frame(width: 720, height: 600)
    }
}
