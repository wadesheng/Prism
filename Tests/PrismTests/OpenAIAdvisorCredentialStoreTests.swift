import Foundation
import LocalAuthentication
import Security
import Testing
@testable import Prism

@Suite("OpenAI advisor credential store")
struct OpenAIAdvisorCredentialStoreTests {
    @Test("Uses an isolated fixed OpenAI service and account")
    func fixedNamespace() throws {
        let client = RecordingOpenAIKeychainClient(result: .found(Data("stored-key".utf8)))
        let store = KeychainOpenAIAdvisorCredentialStore(client: client)

        #expect(try store.apiKey() == "stored-key")
        try store.save(" replacement-key ")
        try store.delete()

        #expect(client.operations == [
            .read(service: "com.wadesheng.Prism.openai-advisor-api-key", account: "openai.responses"),
            .upsert(
                data: Data("replacement-key".utf8),
                service: "com.wadesheng.Prism.openai-advisor-api-key",
                account: "openai.responses"
            ),
            .delete(service: "com.wadesheng.Prism.openai-advisor-api-key", account: "openai.responses")
        ])
        #expect(KeychainOpenAIAdvisorCredentialStore.service != KeychainProviderAPIKeyStore.defaultService)
        #expect(KeychainOpenAIAdvisorCredentialStore.account == OpenAIAdvisorConfiguration.providerID)
        #expect(!String(describing: store).contains("stored-key"))
        #expect(!String(describing: store).contains("replacement-key"))
    }

    @Test("Supports an explicit isolated service without changing the default")
    func explicitService() throws {
        let client = RecordingOpenAIKeychainClient(result: .missing)
        let store = KeychainOpenAIAdvisorCredentialStore(
            service: "com.wadesheng.Prism.openai-advisor-api-key.e2e-test",
            client: client
        )

        try store.save("isolated-key")
        try store.delete()

        #expect(client.operations == [
            .upsert(
                data: Data("isolated-key".utf8),
                service: "com.wadesheng.Prism.openai-advisor-api-key.e2e-test",
                account: "openai.responses"
            ),
            .delete(
                service: "com.wadesheng.Prism.openai-advisor-api-key.e2e-test",
                account: "openai.responses"
            )
        ])
        #expect(
            KeychainOpenAIAdvisorCredentialStore.service
                == "com.wadesheng.Prism.openai-advisor-api-key"
        )
    }

    @Test("Reuses current-Mac non-synchronizing and noninteractive Keychain policy")
    func keychainPolicy() {
        let read = SecurityProviderAPIKeychainClient.readQuery(
            service: KeychainOpenAIAdvisorCredentialStore.service,
            account: KeychainOpenAIAdvisorCredentialStore.account
        )
        let context = read[kSecUseAuthenticationContext] as? LAContext
        #expect(context?.interactionNotAllowed == true)
        #expect(read[kSecUseDataProtectionKeychain] as? Bool == true)
        #expect(read[kSecAttrSynchronizable] as? Bool == false)

        let add = SecurityProviderAPIKeychainClient.addAttributes(
            data: Data("secret".utf8),
            service: KeychainOpenAIAdvisorCredentialStore.service,
            account: KeychainOpenAIAdvisorCredentialStore.account
        )
        #expect(add[kSecUseDataProtectionKeychain] as? Bool == true)
        #expect(add[kSecAttrSynchronizable] as? Bool == false)
        #expect(add[kSecAttrAccessible] as? String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
    }

    @Test("Rejects blank, oversized, and control-character credentials")
    func invalidCredentials() {
        let store = KeychainOpenAIAdvisorCredentialStore(
            client: RecordingOpenAIKeychainClient(result: .missing)
        )
        for invalid in ["   \n", String(repeating: "k", count: 4_097), "secret\u{0}suffix"] {
            #expect(throws: ProviderAPIKeyStoreError.malformed) {
                try store.save(invalid)
            }
        }
    }

    @Test("Preserves typed read, save, and delete failures without exposing credentials")
    func typedRedactedFailures() {
        let reads: [(ProviderAPIKeychainRead, ProviderAPIKeyStoreError)] = [
            (.missing, .missing),
            (.failure(errSecInteractionNotAllowed), .keychainLocked),
            (.failure(errSecAuthFailed), .accessDenied),
            (.failure(errSecNotAvailable), .osStatus(errSecNotAvailable)),
            (.found(Data([0xFF])), .malformed)
        ]
        for (result, expected) in reads {
            let store = KeychainOpenAIAdvisorCredentialStore(
                client: RecordingOpenAIKeychainClient(result: result)
            )
            #expect(throws: expected) { try store.apiKey() }
        }

        let denied = KeychainOpenAIAdvisorCredentialStore(
            client: RecordingOpenAIKeychainClient(
                result: .missing,
                mutationStatus: errSecAuthFailed
            )
        )
        #expect(throws: ProviderAPIKeyStoreError.accessDenied) {
            try denied.save("must-never-appear")
        }
        #expect(throws: ProviderAPIKeyStoreError.accessDenied) { try denied.delete() }
        #expect(!String(describing: ProviderAPIKeyStoreError.accessDenied).contains("must-never-appear"))
    }

    @Test("Background operations never execute on the main thread")
    @MainActor
    func backgroundAccess() async throws {
        let store = ThreadRecordingOpenAICredentialStore()

        #expect(try await AdvisorCredentialBackgroundAccess.apiKey(in: store) == "secret")
        try await AdvisorCredentialBackgroundAccess.save("replacement", in: store)
        #expect(await AdvisorCredentialBackgroundAccess.status(in: store) == .configured)
        try await AdvisorCredentialBackgroundAccess.delete(in: store)

        #expect(store.allOperationsWereOffMainThread)
    }

    @Test("Status probe never returns credential material")
    func statusProbe() async {
        let cases: [(ProviderAPIKeychainRead, AdvisorCredentialStatus)] = [
            (.found(Data("never-return-this".utf8)), .configured),
            (.missing, .missing),
            (.failure(errSecInteractionNotAllowed), .locked),
            (.failure(errSecAuthFailed), .error)
        ]
        for (result, expected) in cases {
            let store = KeychainOpenAIAdvisorCredentialStore(
                client: RecordingOpenAIKeychainClient(result: result)
            )
            #expect(await AdvisorCredentialBackgroundAccess.status(in: store) == expected)
            #expect(!String(describing: expected).contains("never-return-this"))
        }
    }
}

private enum OpenAIKeychainOperation: Equatable {
    case read(service: String, account: String)
    case upsert(data: Data, service: String, account: String)
    case delete(service: String, account: String)
}

private final class RecordingOpenAIKeychainClient: ProviderAPIKeychainClient, @unchecked Sendable {
    private let lock = NSLock()
    private let result: ProviderAPIKeychainRead
    private let mutationStatus: OSStatus
    private(set) var operations: [OpenAIKeychainOperation] = []

    init(result: ProviderAPIKeychainRead, mutationStatus: OSStatus = errSecSuccess) {
        self.result = result
        self.mutationStatus = mutationStatus
    }

    func read(service: String, account: String) -> ProviderAPIKeychainRead {
        lock.withLock {
            operations.append(.read(service: service, account: account))
            return result
        }
    }

    func upsert(data: Data, service: String, account: String) -> OSStatus {
        lock.withLock {
            operations.append(.upsert(data: data, service: service, account: account))
            return mutationStatus
        }
    }

    func delete(service: String, account: String) -> OSStatus {
        lock.withLock {
            operations.append(.delete(service: service, account: account))
            return mutationStatus
        }
    }
}

private final class ThreadRecordingOpenAICredentialStore: AdvisorCredentialManaging, @unchecked Sendable {
    private let lock = NSLock()
    private var mainThreadResults: [Bool] = []

    var allOperationsWereOffMainThread: Bool {
        lock.withLock { mainThreadResults == [false, false, false, false] }
    }

    func apiKey() throws -> String {
        recordThread()
        return "secret"
    }

    func save(_ apiKey: String) throws { recordThread() }
    func delete() throws { recordThread() }

    private func recordThread() {
        lock.withLock { mainThreadResults.append(Thread.isMainThread) }
    }
}
