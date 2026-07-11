import Foundation

enum PerformanceAssertionGate {
    static let environmentKey = "PRISM_ASSERT_PERFORMANCE"

    static var isEnabled: Bool {
        isEnabled(environment: ProcessInfo.processInfo.environment)
    }

    static func isEnabled(environment: [String: String]) -> Bool {
        environment[environmentKey] == "1"
    }
}
