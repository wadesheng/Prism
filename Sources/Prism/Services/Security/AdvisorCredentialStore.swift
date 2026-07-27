import Foundation

protocol AdvisorCredentialManaging: Sendable {
    func apiKey() throws -> String
    func save(_ apiKey: String) throws
    func delete() throws
}

enum AdvisorCredentialStatus: Equatable, Sendable {
    case configured
    case missing
    case locked
    case error
}

struct KeychainOpenAIAdvisorCredentialStore: AdvisorCredentialManaging, CustomStringConvertible {
    static let service = "com.wadesheng.Prism.openai-advisor-api-key"
    static let account = OpenAIAdvisorConfiguration.providerID

    private let store: KeychainProviderAPIKeyStore

    init(service: String = Self.service) {
        store = KeychainProviderAPIKeyStore(service: service)
    }

    init(
        service: String = Self.service,
        client: any ProviderAPIKeychainClient
    ) {
        store = KeychainProviderAPIKeyStore(service: service, client: client)
    }

    var description: String { "KeychainOpenAIAdvisorCredentialStore(redacted)" }

    func apiKey() throws -> String {
        try store.apiKey(for: Self.account)
    }

    func save(_ apiKey: String) throws {
        try store.saveAPIKey(apiKey, for: Self.account)
    }

    func delete() throws {
        try store.deleteAPIKey(for: Self.account)
    }
}

struct KeychainDeepSeekAdvisorCredentialStore: AdvisorCredentialManaging, CustomStringConvertible {
    static let service = "com.wadesheng.Prism.deepseek-advisor-api-key"
    static let account = DeepSeekAdvisorConfiguration.providerID

    private let store: KeychainProviderAPIKeyStore

    init(service: String = Self.service) {
        store = KeychainProviderAPIKeyStore(service: service)
    }

    init(
        service: String = Self.service,
        client: any ProviderAPIKeychainClient
    ) {
        store = KeychainProviderAPIKeyStore(service: service, client: client)
    }

    var description: String { "KeychainDeepSeekAdvisorCredentialStore(redacted)" }

    func apiKey() throws -> String { try store.apiKey(for: Self.account) }
    func save(_ apiKey: String) throws { try store.saveAPIKey(apiKey, for: Self.account) }
    func delete() throws { try store.deleteAPIKey(for: Self.account) }
}

enum AdvisorCredentialBackgroundAccess {
    static func apiKey(
        in store: any AdvisorCredentialManaging
    ) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            try store.apiKey()
        }.value
    }

    static func save(
        _ apiKey: String,
        in store: any AdvisorCredentialManaging
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            try store.save(apiKey)
        }.value
    }

    static func delete(
        in store: any AdvisorCredentialManaging
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            try store.delete()
        }.value
    }

    static func status(
        in store: any AdvisorCredentialManaging
    ) async -> AdvisorCredentialStatus {
        do {
            _ = try await apiKey(in: store)
            return .configured
        } catch ProviderAPIKeyStoreError.missing {
            return .missing
        } catch ProviderAPIKeyStoreError.keychainLocked {
            return .locked
        } catch {
            return .error
        }
    }
}
