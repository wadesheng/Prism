import Darwin
import Foundation

enum AdvisorReportEpochAnchorError: Error, Equatable, Sendable {
    case invalidState
    case malformed
    case accessDenied
    case storage(Int32)
    case cryptographyUnavailable
    case readOnly
}

struct AdvisorReportEpochToken: Codable, Equatable, Sendable {
    let generation: Int
    let ciphertextDigest: Data

    init(generation: Int, ciphertextDigest: Data) throws {
        guard generation > 0, ciphertextDigest.count == 32 else {
            throw AdvisorReportEpochAnchorError.invalidState
        }
        self.generation = generation
        self.ciphertextDigest = ciphertextDigest
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case generation, ciphertextDigest
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(generation, forKey: .generation)
        try values.encode(ciphertextDigest, forKey: .ciphertextDigest)
    }

    init(from decoder: Decoder) throws {
        let keys = try decoder.container(keyedBy: EpochAnchorAnyCodingKey.self)
        guard Set(keys.allKeys.map(\.stringValue)) == Set(CodingKeys.allCases.map(\.rawValue)) else {
            throw AdvisorReportEpochAnchorError.invalidState
        }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            generation: values.decode(Int.self, forKey: .generation),
            ciphertextDigest: values.decode(Data.self, forKey: .ciphertextDigest)
        )
    }
}

enum AdvisorReportEpochCommitPhase: String, Codable, Equatable, Sendable {
    case stable
    case pending
}

struct AdvisorReportEpochState: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let current: AdvisorReportEpochToken?
    let previous: AdvisorReportEpochToken?
    let commitPhase: AdvisorReportEpochCommitPhase
    let pending: AdvisorReportEpochToken?

    init(
        current: AdvisorReportEpochToken?,
        previous: AdvisorReportEpochToken?,
        commitPhase: AdvisorReportEpochCommitPhase,
        pending: AdvisorReportEpochToken?
    ) throws {
        try self.init(
            schemaVersion: Self.currentSchemaVersion,
            current: current,
            previous: previous,
            commitPhase: commitPhase,
            pending: pending
        )
    }

    private init(
        schemaVersion: Int,
        current: AdvisorReportEpochToken?,
        previous: AdvisorReportEpochToken?,
        commitPhase: AdvisorReportEpochCommitPhase,
        pending: AdvisorReportEpochToken?
    ) throws {
        guard schemaVersion == Self.currentSchemaVersion,
              previous == nil || current != nil,
              previous == nil || previous!.generation < current!.generation else {
            throw AdvisorReportEpochAnchorError.invalidState
        }
        switch commitPhase {
        case .stable:
            guard pending == nil else {
                throw AdvisorReportEpochAnchorError.invalidState
            }
        case .pending:
            guard let pending, pending.generation > (current?.generation ?? 0) else {
                throw AdvisorReportEpochAnchorError.invalidState
            }
        }
        self.schemaVersion = schemaVersion
        self.current = current
        self.previous = previous
        self.commitPhase = commitPhase
        self.pending = pending
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, current, previous, commitPhase, pending
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(schemaVersion, forKey: .schemaVersion)
        try values.encodeIfPresent(current, forKey: .current)
        if current == nil { try values.encodeNil(forKey: .current) }
        try values.encodeIfPresent(previous, forKey: .previous)
        if previous == nil { try values.encodeNil(forKey: .previous) }
        try values.encode(commitPhase, forKey: .commitPhase)
        try values.encodeIfPresent(pending, forKey: .pending)
        if pending == nil { try values.encodeNil(forKey: .pending) }
    }

    init(from decoder: Decoder) throws {
        let keys = try decoder.container(keyedBy: EpochAnchorAnyCodingKey.self)
        guard Set(keys.allKeys.map(\.stringValue)) == Set(CodingKeys.allCases.map(\.rawValue)) else {
            throw AdvisorReportEpochAnchorError.invalidState
        }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            schemaVersion: values.decode(Int.self, forKey: .schemaVersion),
            current: values.decodeIfPresent(AdvisorReportEpochToken.self, forKey: .current),
            previous: values.decodeIfPresent(AdvisorReportEpochToken.self, forKey: .previous),
            commitPhase: values.decode(AdvisorReportEpochCommitPhase.self, forKey: .commitPhase),
            pending: values.decodeIfPresent(AdvisorReportEpochToken.self, forKey: .pending)
        )
    }
}

private struct EpochAnchorAnyCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?
    init?(stringValue: String) { self.stringValue = stringValue; intValue = nil }
    init?(intValue: Int) { stringValue = String(intValue); self.intValue = intValue }
}

protocol AdvisorReportEpochAnchor: Sendable {
    func load() throws -> AdvisorReportEpochState?
    func store(_ state: AdvisorReportEpochState) throws
}

struct LocalDatabaseAdvisorReportEpochAnchor: AdvisorReportEpochAnchor {
    static let namespace = "advisor-report-epochs"
    static let currentAccount = "primary"
    static let historyAccount = "history-primary"

    private let store: LocalDatabaseValueStore
    private let account: String

    init(databaseURL: URL, history: Bool = false) {
        store = LocalDatabaseValueStore(databaseURL: databaseURL)
        account = history ? Self.historyAccount : Self.currentAccount
    }

    init(fileManager: FileManager = .default, history: Bool = false) throws {
        guard let applicationSupportURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw AdvisorReportEpochAnchorError.storage(ENOENT)
        }
        self.init(
            databaseURL: AppBootstrap.databaseURL(
                applicationSupportURL: applicationSupportURL
            ),
            history: history
        )
    }

    func load() throws -> AdvisorReportEpochState? {
        do {
            guard let data = try store.value(
                namespace: Self.namespace,
                name: account
            ) else {
                return nil
            }
            do {
                return try JSONDecoder().decode(AdvisorReportEpochState.self, from: data)
            } catch {
                throw AdvisorReportEpochAnchorError.malformed
            }
        } catch let error as AdvisorReportEpochAnchorError {
            throw error
        } catch let error as LocalDatabaseValueStoreError {
            throw Self.map(error)
        }
    }

    func store(_ state: AdvisorReportEpochState) throws {
        let data: Data
        do {
            data = try JSONEncoder().encode(state)
        } catch {
            throw AdvisorReportEpochAnchorError.invalidState
        }
        do {
            try store.upsert(
                data,
                namespace: Self.namespace,
                name: account
            )
        } catch let error as LocalDatabaseValueStoreError {
            throw Self.map(error)
        }
    }

    private static func map(
        _ error: LocalDatabaseValueStoreError
    ) -> AdvisorReportEpochAnchorError {
        switch error {
        case .invalidIdentifier, .valueTooLarge, .corruptValue:
            .malformed
        case .cryptographyUnavailable:
            .cryptographyUnavailable
        case .unsafeStorage:
            .accessDenied
        case .storage(_, let code):
            .storage(code)
        }
    }
}

struct FixedAdvisorReportEpochAnchor: AdvisorReportEpochAnchor {
    private let state: AdvisorReportEpochState?
    init(_ state: AdvisorReportEpochState?) { self.state = state }
    func load() throws -> AdvisorReportEpochState? { state }
    func store(_ state: AdvisorReportEpochState) throws {
        throw AdvisorReportEpochAnchorError.readOnly
    }
}

final class InMemoryAdvisorReportEpochAnchor: AdvisorReportEpochAnchor, @unchecked Sendable {
    private let lock = NSLock()
    private var state: AdvisorReportEpochState?

    init(_ state: AdvisorReportEpochState? = nil) { self.state = state }
    func load() throws -> AdvisorReportEpochState? { lock.withLock { state } }
    func store(_ state: AdvisorReportEpochState) throws { lock.withLock { self.state = state } }
}
