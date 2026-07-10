import AppKit
import SwiftUI

@main
struct PrismApp: App {
    @NSApplicationDelegateAdaptor(PrismAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Prism", id: "main") {
            BootstrapView()
                .frame(minWidth: 980, minHeight: 640)
        }
        .defaultSize(width: 1180, height: 760)

        Settings {
            SettingsView()
        }
    }
}

private enum BootstrapResult {
    case ready(AppStore)
    case failed(String)

    @MainActor static func make() -> BootstrapResult {
        do {
            let now = Date()
            let snapshot = try LedgerSnapshot(
                portfolio: Portfolio(),
                exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
                reportingCurrency: .cny,
                revision: 0,
                updatedAt: now
            )
            return .ready(AppStore(repository: InMemoryLedgerRepository(snapshot: snapshot)))
        } catch {
            return .failed("Prism 无法创建本地账本。请重新启动应用；若问题持续，请保留诊断信息并联系支持。")
        }
    }
}

private struct BootstrapView: View {
    @State private var result = BootstrapResult.make()

    var body: some View {
        switch result {
        case .ready(let store): ContentView(store: store)
        case .failed(let message):
            ContentUnavailableView("无法启动 Prism", systemImage: "xmark.octagon", description: Text(message))
        }
    }
}

final class PrismAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}
