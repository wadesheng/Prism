import Foundation
import Testing
@testable import Prism

@Suite("Advisor report epoch SQLite anchor")
struct AdvisorReportEpochAnchorTests {
    private let first = try! AdvisorReportEpochToken(
        generation: 1,
        ciphertextDigest: Data(repeating: 0x11, count: 32)
    )
    private let second = try! AdvisorReportEpochToken(
        generation: 2,
        ciphertextDigest: Data(repeating: 0x22, count: 32)
    )

    @Test("State contains only epoch tokens and transaction phase")
    func minimalStateSchema() throws {
        let initialPending = try AdvisorReportEpochState(
            current: nil,
            previous: nil,
            commitPhase: .pending,
            pending: first
        )
        #expect(initialPending.current == nil)

        let state = try AdvisorReportEpochState(
            current: first,
            previous: nil,
            commitPhase: .pending,
            pending: second
        )
        let encoded = try JSONEncoder().encode(state)
        let object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )

        #expect(
            Set(object.keys)
                == [
                    "schemaVersion",
                    "current",
                    "previous",
                    "commitPhase",
                    "pending",
                ]
        )
        #expect(!String(decoding: encoded, as: UTF8.self).contains("metadata"))
        _ = try AdvisorReportEpochState(
            current: nil,
            previous: nil,
            commitPhase: .stable,
            pending: nil
        )
        #expect(throws: AdvisorReportEpochAnchorError.invalidState) {
            _ = try AdvisorReportEpochState(
                current: first,
                previous: nil,
                commitPhase: .stable,
                pending: second
            )
        }
        #expect(throws: AdvisorReportEpochAnchorError.invalidState) {
            _ = try AdvisorReportEpochToken(
                generation: 0,
                ciphertextDigest: Data(repeating: 1, count: 32)
            )
        }
        #expect(throws: AdvisorReportEpochAnchorError.invalidState) {
            _ = try AdvisorReportEpochToken(
                generation: 2,
                ciphertextDigest: Data(repeating: 1, count: 31)
            )
        }
    }

    @Test("Current anchor persists and can be replaced")
    func currentAnchorCRUD() throws {
        let root = sqliteVaultTestRoot("advisor-epoch-current")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let anchor = LocalDatabaseAdvisorReportEpochAnchor(
            databaseURL: databaseURL
        )
        let initial = try AdvisorReportEpochState(
            current: first,
            previous: nil,
            commitPhase: .stable,
            pending: nil
        )
        let replacement = try AdvisorReportEpochState(
            current: second,
            previous: first,
            commitPhase: .stable,
            pending: nil
        )

        #expect(try anchor.load() == nil)
        try anchor.store(initial)
        #expect(try anchor.load() == initial)
        try anchor.store(replacement)
        #expect(
            try LocalDatabaseAdvisorReportEpochAnchor(
                databaseURL: databaseURL
            ).load() == replacement
        )
    }

    @Test("Current and history anchors use isolated records")
    func currentAndHistoryIsolation() throws {
        let root = sqliteVaultTestRoot("advisor-epoch-isolation")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let current = LocalDatabaseAdvisorReportEpochAnchor(
            databaseURL: databaseURL
        )
        let history = LocalDatabaseAdvisorReportEpochAnchor(
            databaseURL: databaseURL,
            history: true
        )
        let currentState = try AdvisorReportEpochState(
            current: first,
            previous: nil,
            commitPhase: .stable,
            pending: nil
        )
        let historyState = try AdvisorReportEpochState(
            current: second,
            previous: first,
            commitPhase: .stable,
            pending: nil
        )

        try current.store(currentState)
        #expect(try current.load() == currentState)
        #expect(try history.load() == nil)

        try history.store(historyState)
        #expect(try current.load() == currentState)
        #expect(try history.load() == historyState)
        #expect(
            LocalDatabaseAdvisorReportEpochAnchor.currentAccount
                != LocalDatabaseAdvisorReportEpochAnchor.historyAccount
        )
    }

    @Test("Malformed vault state maps to a typed anchor error")
    func malformedStoredState() throws {
        let root = sqliteVaultTestRoot("advisor-epoch-malformed")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let store = LocalDatabaseValueStore(databaseURL: databaseURL)
        try store.upsert(
            Data("{}".utf8),
            namespace: LocalDatabaseAdvisorReportEpochAnchor.namespace,
            name: LocalDatabaseAdvisorReportEpochAnchor.currentAccount
        )
        let anchor = LocalDatabaseAdvisorReportEpochAnchor(
            databaseURL: databaseURL
        )

        #expect(throws: AdvisorReportEpochAnchorError.malformed) {
            try anchor.load()
        }
    }

    @Test("In-memory and fixed anchors remain deterministic test seams")
    func testImplementations() throws {
        let state = try AdvisorReportEpochState(
            current: first,
            previous: nil,
            commitPhase: .stable,
            pending: nil
        )
        let memory = InMemoryAdvisorReportEpochAnchor()
        #expect(try memory.load() == nil)
        try memory.store(state)
        #expect(try memory.load() == state)

        let fixed = FixedAdvisorReportEpochAnchor(state)
        #expect(try fixed.load() == state)
        #expect(throws: AdvisorReportEpochAnchorError.readOnly) {
            try fixed.store(state)
        }
    }
}
