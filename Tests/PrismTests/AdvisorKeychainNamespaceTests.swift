import Foundation
import Testing
@testable import Prism

@Suite("Advisor Keychain namespace")
struct AdvisorKeychainNamespaceTests {
    @Test("Defaults to production service names")
    func defaultNamespace() throws {
        let namespace = try AdvisorKeychainNamespace(environment: [:])
        #expect(namespace.service(base: "com.example.service") == "com.example.service")
        #expect(!namespace.isIsolated)
    }

    @Test("Appends an explicit E2E suffix")
    func isolatedNamespace() throws {
        let namespace = try AdvisorKeychainNamespace(environment: [
            AdvisorKeychainNamespace.environmentKey: "e2e-20260715"
        ])
        #expect(
            namespace.service(base: "com.example.service")
                == "com.example.service.e2e-20260715"
        )
        #expect(namespace.isIsolated)
    }

    @Test("Rejects unsafe or ambiguous suffixes", arguments: [
        "", "contains.dot", "contains space", "路径", String(repeating: "a", count: 65)
    ])
    func invalidNamespace(value: String) {
        #expect(throws: AdvisorKeychainNamespaceError.invalid) {
            _ = try AdvisorKeychainNamespace(environment: [
                AdvisorKeychainNamespace.environmentKey: value
            ])
        }
    }

    @Test("Local GUI launch passes an isolated Advisor Keychain namespace")
    func localLaunchNamespace() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let script = try String(
            contentsOf: root.appending(path: "script/build_and_run.sh"),
            encoding: .utf8
        )

        #expect(script.contains(
            #"E2E_KEYCHAIN_NAMESPACE="${PRISM_E2E_KEYCHAIN_NAMESPACE:-prism-local-development}""#
        ))
        #expect(script.contains(
            #"--env "PRISM_E2E_KEYCHAIN_NAMESPACE=$E2E_KEYCHAIN_NAMESPACE""#
        ))
    }
}
