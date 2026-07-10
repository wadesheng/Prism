import AppKit
import SwiftUI

@main
struct PrismApp: App {
    @NSApplicationDelegateAdaptor(PrismAppDelegate.self) private var appDelegate
    @State private var context = SharedAppContext()
    @State private var preferences = AppPreferences()

    var body: some Scene {
        WindowGroup("Prism", id: "main") {
            BootstrapView(context: context)
                .frame(minWidth: 980, minHeight: 640)
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            PrismCommands()
        }

        Settings {
            SettingsView(context: context, preferences: preferences)
        }
    }
}

private struct BootstrapView: View {
    let context: SharedAppContext

    var body: some View {
        if let store = context.store {
            ContentView(store: store)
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
}

final class PrismAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}
