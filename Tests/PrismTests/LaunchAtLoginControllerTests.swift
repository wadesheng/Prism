import Foundation
import Testing
@testable import Prism

@Suite("macOS launch at login control")
struct LaunchAtLoginControllerTests {
    private enum Failure: Error { case expected }

    @Test("Explicit enable and disable synchronize the recorded preference")
    @MainActor
    func enableDisable() async throws {
        let suite = "prism-login-item-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        let service = RecordingLaunchAtLoginService(status: .disabled)
        let controller = LaunchAtLoginController(service: service)

        await controller.refresh(preferences: preferences)
        #expect(controller.status == .disabled)
        #expect(service.registerCount == 0)

        await controller.enable(preferences: preferences)
        #expect(controller.status == .enabled)
        #expect(preferences.launchAtLoginPreference)
        #expect(service.registerCount == 1)

        await controller.disable(preferences: preferences)
        #expect(controller.status == .disabled)
        #expect(!preferences.launchAtLoginPreference)
        #expect(service.unregisterCount == 1)
    }

    @Test("Registration failure remains visible and never records a false enabled state")
    @MainActor
    func failure() async throws {
        let suite = "prism-login-item-failure-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        let service = RecordingLaunchAtLoginService(
            status: .disabled,
            registerError: Failure.expected
        )
        let controller = LaunchAtLoginController(service: service)

        await controller.enable(preferences: preferences)

        #expect(controller.status == .disabled)
        #expect(!preferences.launchAtLoginPreference)
        #expect(controller.errorMessage != nil)
    }
}

@MainActor
private final class RecordingLaunchAtLoginService: LaunchAtLoginManaging {
    var currentStatus: LaunchAtLoginStatus
    var registerCount = 0
    var unregisterCount = 0
    let registerError: Error?

    init(status: LaunchAtLoginStatus, registerError: Error? = nil) {
        currentStatus = status
        self.registerError = registerError
    }

    func status() -> LaunchAtLoginStatus { currentStatus }

    func register() throws {
        registerCount += 1
        if let registerError { throw registerError }
        currentStatus = .enabled
    }

    func unregister() throws {
        unregisterCount += 1
        currentStatus = .disabled
    }
}
