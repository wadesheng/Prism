import SwiftUI

struct SettingsView: View {
    let context: SharedAppContext
    let preferences: AppPreferences
    let providerPreferences: MarketDataProviderPreferences
    let intelligencePreferences: IntelligencePreferences

    var body: some View {
        TabView {
            GeneralSettingsView(context: context, preferences: preferences)
                .tabItem { Label("常规", systemImage: "gearshape") }

            PrivacySettingsView()
                .tabItem { Label("隐私", systemImage: "hand.raised") }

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
        }
        .frame(width: 720, height: 600)
    }
}
