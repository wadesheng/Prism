import SwiftUI

enum SettingsNavigationRouter {
    struct Request:
        Equatable,
        Sendable
    {
        let destination:
            SettingsDestination
        let historicalExchangeRate:
            HistoricalExchangeRateSettingsRequest?
    }

    static let destinationRequested =
        Notification.Name(
            "Prism.SettingsDestinationRequested"
        )
    @MainActor
    private static var pendingRequest:
        Request?

    @MainActor
    static func request(
        _ destination: SettingsDestination,
        historicalExchangeRate:
            HistoricalExchangeRateSettingsRequest? =
                nil
    ) {
        pendingRequest = Request(
            destination: destination,
            historicalExchangeRate:
                historicalExchangeRate
        )
        NotificationCenter.default.post(
            name: destinationRequested,
            object: destination.rawValue
        )
    }

    @MainActor
    static func consumePendingRequest()
        -> Request?
    {
        defer { pendingRequest = nil }
        return pendingRequest
    }

    @MainActor
    static func consumePendingDestination()
        -> SettingsDestination?
    {
        consumePendingRequest()?
            .destination
    }
}

enum SettingsDestination:
    String,
    CaseIterable,
    Identifiable,
    Sendable
{
    case general
    case reminders
    case backup
    case privacy
    case diagnostics
    case cloudAdvisor
    case marketData
    case intelligence

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "常规"
        case .reminders: "提醒"
        case .backup: "数据管理"
        case .privacy: "隐私"
        case .diagnostics: "诊断"
        case .cloudAdvisor: "云端解释"
        case .marketData: "行情"
        case .intelligence: "资讯"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .reminders: "bell"
        case .backup: "externaldrive"
        case .privacy: "hand.raised"
        case .diagnostics: "stethoscope"
        case .cloudAdvisor: "sparkles"
        case .marketData:
            "chart.line.uptrend.xyaxis"
        case .intelligence: "newspaper"
        }
    }
}

struct SettingsNavigationGroup:
    Equatable,
    Sendable
{
    let title: String
    let destinations:
        [SettingsDestination]

    static let all: [Self] = [
        Self(
            title: "应用",
            destinations: [
                .general,
                .reminders,
            ]
        ),
        Self(
            title: "数据与隐私",
            destinations: [
                .backup,
                .privacy,
                .diagnostics,
            ]
        ),
        Self(
            title: "外部服务",
            destinations: [
                .cloudAdvisor,
                .marketData,
                .intelligence,
            ]
        ),
    ]
}

struct SettingsView: View {
    let context: SharedAppContext
    let preferences: AppPreferences
    let providerPreferences:
        MarketDataProviderPreferences
    let intelligencePreferences:
        IntelligencePreferences
    let reminderPreferences:
        ReminderPreferences
    let reminderNotificationController:
        ReminderNotificationController
    let launchAtLoginController:
        LaunchAtLoginController

    @State private var selection:
        SettingsDestination? = .general
    @State private var historicalExchangeRateRequest:
        HistoricalExchangeRateSettingsRequest?

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(
                    SettingsNavigationGroup.all,
                    id: \.title
                ) { group in
                    Section(group.title) {
                        ForEach(
                            group.destinations
                        ) { destination in
                            Label(
                                destination.title,
                                systemImage:
                                    destination
                                    .symbol
                            )
                            .tag(destination)
                            .accessibilityIdentifier(
                                "settings.destination."
                                    + destination
                                    .rawValue
                            )
                        }
                    }
                }
            }
            .navigationTitle("设置")
            .navigationSplitViewColumnWidth(
                min: 170,
                ideal: 190,
                max: 230
            )
        } detail: {
            settingsDetail(
                selection ?? .general
            )
            .navigationTitle(
                (selection ?? .general).title
            )
        }
        .navigationSplitViewStyle(.balanced)
        .frame(
            minWidth: 760,
            idealWidth: 860,
            minHeight: 560,
            idealHeight: 650
        )
        .onAppear {
            if let request =
                    SettingsNavigationRouter
                    .consumePendingRequest() {
                apply(request)
            }
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for:
                    SettingsNavigationRouter
                    .destinationRequested
            )
        ) { notification in
            if let request =
                    SettingsNavigationRouter
                    .consumePendingRequest() {
                apply(request)
                return
            }
            guard let rawValue =
                    notification.object as? String,
                  let destination =
                    SettingsDestination(
                        rawValue: rawValue
            ) else {
                return
            }
            selection = destination
        }
    }

    @ViewBuilder
    private func settingsDetail(
        _ destination: SettingsDestination
    ) -> some View {
        switch destination {
        case .general:
            GeneralSettingsView(
                context: context,
                preferences: preferences,
                launchAtLoginController:
                    launchAtLoginController
            )
        case .reminders:
            ReminderSettingsView(
                preferences:
                    reminderPreferences,
                controller:
                    reminderNotificationController
            )
        case .backup:
            BackupSettingsView(context: context)
        case .privacy:
            PrivacySettingsView()
        case .diagnostics:
            LocalDiagnosticsSettingsView(
                controller:
                    context
                    .localDiagnosticsController,
                initializationFailureMessage:
                    context
                    .localDiagnosticsFailureMessage,
                retryInitialization: {
                    await context
                        .prepareLocalDiagnostics()
                },
                discardUnavailableHistory: {
                    await context
                        .discardUnavailableLocalDiagnostics()
                }
            )
        case .cloudAdvisor:
            CloudAdvisorSettingsView(
                controller:
                    context.advisorController,
                hasCompletedOnboarding:
                    preferences
                    .hasCompletedOnboarding,
                initializationFailureMessage:
                    context
                    .advisorFailureMessage,
                isPreparing:
                    context.isPreparingAdvisor,
                retryInitialization: {
                    await context.prepareAdvisor()
                }
            )
        case .marketData:
            DataProviderSettingsView(
                context: context,
                preferences:
                    providerPreferences,
                historicalExchangeRateRequest:
                    historicalExchangeRateRequest
            )
        case .intelligence:
            IntelligenceSettingsView(
                context: context,
                preferences:
                    intelligencePreferences
            )
        }
    }

    private func apply(
        _ request:
            SettingsNavigationRouter.Request
    ) {
        selection = request.destination
        historicalExchangeRateRequest =
            request.historicalExchangeRate
    }
}
