import Foundation

public enum ProviderAPIKeyStoreError: Error, Equatable, Sendable {
    case invalidProviderID
    case missing
    case malformed
    case accessDenied
    case storageUnavailable
    case database(Int32)
}

public protocol ProviderAPIKeyReading: Sendable {
    func apiKey(for providerID: String) throws -> String
}

public protocol ProviderAPIKeyManaging: ProviderAPIKeyReading {
    func saveAPIKey(_ apiKey: String, for providerID: String) throws
    func deleteAPIKey(for providerID: String) throws
}

enum ProviderAPIKeyBackgroundAccess {
    static func apiKey(
        in store: any ProviderAPIKeyReading,
        for providerID: String
    ) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            try store.apiKey(for: providerID)
        }.value
    }

    static func saveAPIKey(
        _ apiKey: String,
        in store: any ProviderAPIKeyManaging,
        for providerID: String
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            try store.saveAPIKey(apiKey, for: providerID)
        }.value
    }

    static func deleteAPIKey(
        in store: any ProviderAPIKeyManaging,
        for providerID: String
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            try store.deleteAPIKey(for: providerID)
        }.value
    }
}

public struct FixedProviderAPIKeyStore: ProviderAPIKeyReading, CustomStringConvertible {
    private let value: String

    public init(apiKey: String) { value = apiKey }

    public var description: String { "FixedProviderAPIKeyStore(redacted)" }

    public func apiKey(for providerID: String) throws -> String {
        guard Self.validProviderID(providerID) else {
            throw ProviderAPIKeyStoreError.invalidProviderID
        }
        return try Self.validate(value)
    }

    fileprivate static func validProviderID(_ providerID: String) -> Bool {
        let normalized = providerID.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized == providerID
            && (1...256).contains(normalized.utf8.count)
            && normalized.unicodeScalars.allSatisfy({
                $0.isASCII
                    && (CharacterSet.alphanumerics.contains($0)
                        || $0 == "."
                        || $0 == "-"
                        || $0 == "_")
            })
    }

    fileprivate static func validate(_ value: String) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...4_096).contains(normalized.utf8.count),
              normalized.unicodeScalars.allSatisfy({
                  !CharacterSet.controlCharacters.contains($0)
              }) else {
            throw ProviderAPIKeyStoreError.malformed
        }
        return normalized
    }
}

public struct LocalDatabaseProviderAPIKeyStore:
    ProviderAPIKeyManaging,
    CustomStringConvertible
{
    public static let defaultNamespace = "provider-api-keys"

    private let databaseURL: URL?
    private let namespace: String

    public init(
        databaseURL: URL,
        namespace: String = Self.defaultNamespace
    ) {
        self.databaseURL = databaseURL
        self.namespace = namespace
    }

    init(
        fileManager: FileManager = .default,
        namespace: String = Self.defaultNamespace
    ) {
        databaseURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first.map {
            AppBootstrap.databaseURL(applicationSupportURL: $0)
        }
        self.namespace = namespace
    }

    public var description: String {
        "LocalDatabaseProviderAPIKeyStore(namespace: redacted)"
    }

    public func apiKey(for providerID: String) throws -> String {
        guard FixedProviderAPIKeyStore.validProviderID(providerID) else {
            throw ProviderAPIKeyStoreError.invalidProviderID
        }
        do {
            guard let data = try store().value(
                namespace: namespace,
                name: providerID
            ) else {
                throw ProviderAPIKeyStoreError.missing
            }
            guard let key = String(data: data, encoding: .utf8) else {
                throw ProviderAPIKeyStoreError.malformed
            }
            return try FixedProviderAPIKeyStore.validate(key)
        } catch let error as ProviderAPIKeyStoreError {
            throw error
        } catch let error as LocalDatabaseValueStoreError {
            throw Self.map(error)
        }
    }

    public func saveAPIKey(_ apiKey: String, for providerID: String) throws {
        guard FixedProviderAPIKeyStore.validProviderID(providerID) else {
            throw ProviderAPIKeyStoreError.invalidProviderID
        }
        let normalized = try FixedProviderAPIKeyStore.validate(apiKey)
        do {
            try store().upsert(
                Data(normalized.utf8),
                namespace: namespace,
                name: providerID
            )
        } catch let error as ProviderAPIKeyStoreError {
            throw error
        } catch let error as LocalDatabaseValueStoreError {
            throw Self.map(error)
        }
    }

    public func deleteAPIKey(for providerID: String) throws {
        guard FixedProviderAPIKeyStore.validProviderID(providerID) else {
            throw ProviderAPIKeyStoreError.invalidProviderID
        }
        do {
            try store().delete(namespace: namespace, name: providerID)
        } catch let error as ProviderAPIKeyStoreError {
            throw error
        } catch let error as LocalDatabaseValueStoreError {
            throw Self.map(error)
        }
    }

    private func store() throws -> LocalDatabaseValueStore {
        guard let databaseURL else {
            throw ProviderAPIKeyStoreError.storageUnavailable
        }
        return LocalDatabaseValueStore(databaseURL: databaseURL)
    }

    private static func map(
        _ error: LocalDatabaseValueStoreError
    ) -> ProviderAPIKeyStoreError {
        switch error {
        case .invalidIdentifier:
            .invalidProviderID
        case .valueTooLarge, .corruptValue, .cryptographyUnavailable:
            .malformed
        case .unsafeStorage:
            .accessDenied
        case .storage(_, let code):
            .database(code)
        }
    }
}
