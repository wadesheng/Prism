import Foundation

protocol AdvisorCredentialManaging: Sendable {
    func apiKey() throws -> String
    func save(_ apiKey: String) throws
    func delete() throws
}

enum AdvisorCredentialStatus: Equatable, Sendable {
    case configured
    case missing
    case unavailable
    case error
}

struct LocalDatabaseOpenAIAdvisorCredentialStore:
    AdvisorCredentialManaging,
    CustomStringConvertible
{
    static let namespace = "advisor-openai-credentials"
    static let account = OpenAIAdvisorConfiguration.providerID

    private let store: LocalDatabaseProviderAPIKeyStore

    init(databaseURL: URL) {
        store = LocalDatabaseProviderAPIKeyStore(
            databaseURL: databaseURL,
            namespace: Self.namespace
        )
    }

    init(fileManager: FileManager = .default) {
        store = LocalDatabaseProviderAPIKeyStore(
            fileManager: fileManager,
            namespace: Self.namespace
        )
    }

    var description: String {
        "LocalDatabaseOpenAIAdvisorCredentialStore(redacted)"
    }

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

struct LocalDatabaseDeepSeekAdvisorCredentialStore:
    AdvisorCredentialManaging,
    CustomStringConvertible
{
    static let namespace = "advisor-deepseek-credentials"
    static let account = DeepSeekAdvisorConfiguration.providerID

    private let store: LocalDatabaseProviderAPIKeyStore

    init(databaseURL: URL) {
        store = LocalDatabaseProviderAPIKeyStore(
            databaseURL: databaseURL,
            namespace: Self.namespace
        )
    }

    init(fileManager: FileManager = .default) {
        store = LocalDatabaseProviderAPIKeyStore(
            fileManager: fileManager,
            namespace: Self.namespace
        )
    }

    var description: String {
        "LocalDatabaseDeepSeekAdvisorCredentialStore(redacted)"
    }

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
        } catch ProviderAPIKeyStoreError.accessDenied,
                ProviderAPIKeyStoreError.storageUnavailable,
                ProviderAPIKeyStoreError.database {
            return .unavailable
        } catch {
            return .error
        }
    }
}
