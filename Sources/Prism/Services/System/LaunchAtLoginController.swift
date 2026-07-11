import Observation
import ServiceManagement

enum LaunchAtLoginStatus: String, Equatable, Sendable {
    case unknown
    case disabled
    case enabled
    case requiresApproval
    case unavailable
}

@MainActor
protocol LaunchAtLoginManaging {
    func status() -> LaunchAtLoginStatus
    func register() throws
    func unregister() throws
}

@MainActor
struct SystemLaunchAtLoginService: LaunchAtLoginManaging {
    func status() -> LaunchAtLoginStatus {
        switch SMAppService.mainApp.status {
        case .notRegistered: .disabled
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .unavailable
        @unknown default: .unknown
        }
    }

    func register() throws {
        try SMAppService.mainApp.register()
    }

    func unregister() throws {
        try SMAppService.mainApp.unregister()
    }
}

@MainActor
@Observable
final class LaunchAtLoginController {
    private(set) var status: LaunchAtLoginStatus = .unknown
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    @ObservationIgnored private let service: any LaunchAtLoginManaging

    init(service: any LaunchAtLoginManaging = SystemLaunchAtLoginService()) {
        self.service = service
    }

    func refresh(preferences: AppPreferences) async {
        status = service.status()
        synchronizePreference(preferences)
    }

    func enable(preferences: AppPreferences) async {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try service.register()
            status = service.status()
            synchronizePreference(preferences)
            if status == .requiresApproval {
                errorMessage = "macOS 需要你在“系统设置 → 通用 → 登录项”中允许 Prism。"
            } else if status != .enabled {
                preferences.launchAtLoginPreference = false
                errorMessage = "登录项尚未启用，请检查 macOS 登录项设置。"
            }
        } catch {
            status = service.status()
            preferences.launchAtLoginPreference = false
            errorMessage = "无法启用登录时启动，请检查应用位置与 macOS 登录项权限。"
        }
    }

    func disable(preferences: AppPreferences) async {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try service.unregister()
            status = service.status()
            preferences.launchAtLoginPreference = false
            if status != .disabled {
                errorMessage = "登录项尚未完全关闭，请检查 macOS 登录项设置。"
            }
        } catch {
            status = service.status()
            synchronizePreference(preferences)
            errorMessage = "无法关闭登录时启动，请在 macOS 登录项设置中手动关闭。"
        }
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func synchronizePreference(_ preferences: AppPreferences) {
        preferences.launchAtLoginPreference = status == .enabled || status == .requiresApproval
    }
}
