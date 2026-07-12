import Foundation

protocol OpenAIAdvisorCredentialManaging: Sendable {
    func apiKey() throws -> String
    func save(_ apiKey: String) throws
    func delete() throws
}

enum OpenAIAdvisorCredentialStatus: Equatable, Sendable {
    case configured
    case missing
    case locked
    case error
}

struct KeychainOpenAIAdvisorCredentialStore: OpenAIAdvisorCredentialManaging, CustomStringConvertible {
    static let service = "com.wadesheng.Prism.openai-advisor-api-key"
    static let account = OpenAIAdvisorConfiguration.providerID

    private let store: KeychainProviderAPIKeyStore

    init() {
        store = KeychainProviderAPIKeyStore(service: Self.service)
    }

    init(client: any ProviderAPIKeychainClient) {
        store = KeychainProviderAPIKeyStore(service: Self.service, client: client)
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

enum OpenAIAdvisorCredentialBackgroundAccess {
    static func apiKey(
        in store: any OpenAIAdvisorCredentialManaging
    ) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            try store.apiKey()
        }.value
    }

    static func save(
        _ apiKey: String,
        in store: any OpenAIAdvisorCredentialManaging
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            try store.save(apiKey)
        }.value
    }

    static func delete(
        in store: any OpenAIAdvisorCredentialManaging
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            try store.delete()
        }.value
    }

    static func status(
        in store: any OpenAIAdvisorCredentialManaging
    ) async -> OpenAIAdvisorCredentialStatus {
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
