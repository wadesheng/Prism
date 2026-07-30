import AppKit
import SwiftUI

@main
struct PrismApp: App {
    @NSApplicationDelegateAdaptor(PrismAppDelegate.self) private var appDelegate
    @State private var context = SharedAppContext()
    @State private var preferences = AppPreferences()
    @State private var providerPreferences = MarketDataProviderPreferences()
    @State private var intelligencePreferences = IntelligencePreferences()
    @State private var reminderPreferences = ReminderPreferences()
    @State private var reminderNotificationController = ReminderNotificationController()
    @State private var launchAtLoginController = LaunchAtLoginController()

    var body: some Scene {
        WindowGroup("Prism", id: "main") {
            BootstrapView(
                context: context,
                preferences: preferences,
                providerPreferences: providerPreferences,
                intelligencePreferences: intelligencePreferences,
                reminderPreferences: reminderPreferences,
                reminderNotificationController: reminderNotificationController
            )
                .frame(minWidth: 1_080, minHeight: 700)
                .task {
                    appDelegate.shutdownHandler = { await context.shutdown() }
                }
        }
        .defaultSize(width: 1_360, height: 860)
        .commands {
            PrismCommands()
        }

        Settings {
            SettingsView(
                context: context,
                preferences: preferences,
                providerPreferences: providerPreferences,
                intelligencePreferences: intelligencePreferences,
                reminderPreferences: reminderPreferences,
                reminderNotificationController: reminderNotificationController,
                launchAtLoginController: launchAtLoginController
            )
        }
    }
}

private struct BootstrapView: View {
    let context: SharedAppContext
    let preferences: AppPreferences
    let providerPreferences: MarketDataProviderPreferences
    let intelligencePreferences: IntelligencePreferences
    let reminderPreferences: ReminderPreferences
    let reminderNotificationController: ReminderNotificationController
    @Environment(\.scenePhase) private var scenePhase
    @State private var showOnboarding = false

    var body: some View {
        if context.localDataDeletionState == .deleting {
            ProgressView("正在彻底删除 Prism 本地数据…")
                .accessibilityLabel("正在彻底删除 Prism 本地数据")
        } else if context.localDataDeletionState == .completed {
            ContentUnavailableView(
                "本地数据已删除",
                systemImage: "checkmark.shield",
                description: Text("Prism 即将退出。")
            )
        } else if case .failed(let components) = context.localDataDeletionState {
            ContentUnavailableView(
                "本地数据删除未完成",
                systemImage: "exclamationmark.shield",
                description: Text("仍需重试：\(Self.deletionComponentNames(components))。请保持设置窗口打开并再次执行删除。")
            )
        } else if let store = context.store {
            ContentView(
                store: store,
                marketDataController: context.marketDataController,
                marketDataFailureMessage: context.marketDataFailureMessage,
                retryMarketData: {
                    await context.prepareMarketData(
                        providerPreferences: providerPreferences
                    )
                    if scenePhase == .active {
                        context.marketDataController?.startScheduling()
                    }
                },
                makeStockPositionCreationController: {
                    context.makeStockPositionCreationController()
                },
                intelligenceController: context.intelligenceController,
                intelligenceFailureMessage: context.intelligenceFailureMessage,
                retryIntelligence: {
                    await prepareIntelligence()
                    if scenePhase == .active {
                        context.intelligenceController?.startScheduling()
                    }
                },
                localDiagnosticsController: context.localDiagnosticsController,
                advisorController: context.advisorController,
                advisorFailureMessage: context.advisorFailureMessage,
                isPreparingAdvisor: context.isPreparingAdvisor,
                retryAdvisor: {
                    await context.prepareAdvisor()
                    if scenePhase == .active {
                        context.advisorController?.startDailyScheduling()
                    }
                },
                reminderPreferences: reminderPreferences,
                reminderNotificationController: reminderNotificationController
            )
            .sheet(isPresented: $showOnboarding) {
                OnboardingView(
                    store: store,
                    preferences: preferences,
                    onCompleted: {
                        showOnboarding = false
                        await prepareExternalServices()
                    }
                )
            }
            .task(id: ObjectIdentifier(store)) {
                if store.loadState == .idle {
                    await store.load()
                }
                guard case .loaded = store.loadState else { return }
                await DevelopmentAnalysisFixture.resetLedgerIfRequested(in: store)
                guard case .loaded = store.loadState else { return }
                guard canStartAfterOnboarding(store) else { return }
                await prepareExternalServices()
            }
            .onChange(of: store.loadState) { _, state in
                guard case .loaded = state else { return }
                Task {
                    guard canStartAfterOnboarding(store) else { return }
                    if context.marketDataController == nil {
                        await context.prepareMarketData(
                            providerPreferences: providerPreferences
                        )
                    }
                    if context.intelligenceController == nil {
                        await prepareIntelligence()
                    }
                    if context.advisorController == nil {
                        await context.prepareAdvisor()
                    }
                    if scenePhase == .active {
                        context.marketDataController?.startScheduling()
                        context.intelligenceController?.startScheduling()
                        context.advisorController?.startDailyScheduling()
                    }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    context.marketDataController?.startScheduling()
                    context.intelligenceController?.startScheduling()
                    context.advisorController?.startDailyScheduling()
                } else {
                    Task {
                        await context.marketDataController?.stopScheduling()
                        await context.intelligenceController?.stopScheduling()
                        await context.advisorController?.stopDailyScheduling()
                        if scenePhase == .active {
                            context.marketDataController?.startScheduling()
                            context.intelligenceController?.startScheduling()
                            context.advisorController?.startDailyScheduling()
                        }
                    }
                }
            }
        } else if context.isLoading || context.failure == nil {
            ProgressView("正在初始化加密账本…")
                .task {
                    if !context.isLoading, context.failure == nil {
                        await context.retry()
                    }
                }
        } else {
            VStack(spacing: 12) {
                ContentUnavailableView(
                    "无法启动 Prism",
                    systemImage: "xmark.octagon",
                    description: Text(context.failure?.message ?? "本地账本不可用。")
                )
                if context.failure?.isRetryable == true {
                    Button("重试") {
                        Task { await context.retry() }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private static func deletionComponentNames(
        _ components: Set<LocalDataDeletionComponent>
    ) -> String {
        components.sorted { $0.rawValue < $1.rawValue }.map {
            switch $0 {
            case .storage: "本地数据库与缓存"
            case .preferences: "应用偏好"
            case .systemRegistrations: "系统通知与登录项"
            }
        }.joined(separator: "、")
    }

    private func prepareIntelligence() async {
        let retention = (try? IntelligenceRetentionPolicy(
            metadataRetentionDays: intelligencePreferences.metadataRetentionDays,
            briefRetentionDays: intelligencePreferences.briefRetentionDays
        )) ?? .standard
        await context.prepareIntelligence(
            sources: intelligencePreferences.configuredSources,
            retentionPolicy: retention
        )
    }

    private func canStartAfterOnboarding(_ store: AppStore) -> Bool {
        guard let snapshot = store.snapshot else { return false }
        _ = preferences.adoptExistingLedgerIfNeeded(snapshot)
        guard preferences.hasCompletedOnboarding else {
            showOnboarding = true
            return false
        }
        return true
    }

    private func prepareExternalServices() async {
        await context.prepareMarketData(providerPreferences: providerPreferences)
        await prepareIntelligence()
        await context.prepareAdvisor()
        if scenePhase == .active {
            context.marketDataController?.startScheduling()
            context.intelligenceController?.startScheduling()
            context.advisorController?.startDailyScheduling()
        }
    }
}

@MainActor
final class PrismAppDelegate: NSObject, NSApplicationDelegate {
    var shutdownHandler: (@MainActor @Sendable () async -> Void)?
    private var isTerminating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let shutdownHandler else { return .terminateNow }
        guard !isTerminating else { return .terminateLater }
        isTerminating = true
        Task {
            await shutdownHandler()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
