import Foundation

enum AdvisorKeychainNamespaceError: Error, Equatable {
    case invalid
}

struct AdvisorKeychainNamespace: Equatable {
    static let environmentKey = "PRISM_E2E_KEYCHAIN_NAMESPACE"

    private let suffix: String?

    var isIsolated: Bool { suffix != nil }

    init(environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        guard let value = environment[Self.environmentKey] else {
            suffix = nil
            return
        }
        guard !value.isEmpty,
              value.count <= 64,
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
            throw AdvisorKeychainNamespaceError.invalid
        }
        suffix = value
    }

    func service(base: String) -> String {
        guard let suffix else { return base }
        return "\(base).\(suffix)"
    }
}
