import Foundation
import LocalAuthentication
import Security
import Testing
@testable import Prism

@Suite("Advisor report epoch anchor")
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
        let object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any]
        )

        #expect(Set(object.keys) == ["schemaVersion", "current", "previous", "commitPhase", "pending"])
        #expect(!String(data: try JSONEncoder().encode(state), encoding: .utf8)!.contains("metadata"))
        _ = try AdvisorReportEpochState(
            current: nil, previous: nil, commitPhase: .stable, pending: nil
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
            _ = try AdvisorReportEpochToken(generation: 0, ciphertextDigest: Data(repeating: 1, count: 32))
        }
        #expect(throws: AdvisorReportEpochAnchorError.invalidState) {
            _ = try AdvisorReportEpochToken(generation: 2, ciphertextDigest: Data(repeating: 1, count: 31))
        }
    }

    @Test("Keychain anchor atomically loads and stores one isolated item")
    func loadAndStore() throws {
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
        let client = RecordingEpochKeychainClient(initial: try JSONEncoder().encode(initial))
        let anchor = KeychainAdvisorReportEpochAnchor(client: client)

        #expect(try anchor.load() == initial)
        try anchor.store(replacement)
        #expect(try anchor.load() == replacement)
        #expect(client.lastService == "com.wadesheng.Prism.advisor-report-epoch-anchor")
        #expect(client.lastAccount == "primary")
        #expect(client.mutationCount == 1)
    }

    @Test("Supports an explicit isolated history service")
    func isolatedHistoryService() throws {
        let client = RecordingEpochKeychainClient()
        let anchor = KeychainAdvisorReportEpochAnchor(
            historyClient: client,
            service: "com.wadesheng.Prism.advisor-report-epoch-anchor.e2e-test"
        )
        let state = try AdvisorReportEpochState(
            current: first,
            previous: nil,
            commitPhase: .stable,
            pending: nil
        )

        try anchor.store(state)

        #expect(
            client.lastService
                == "com.wadesheng.Prism.advisor-report-epoch-anchor.e2e-test"
        )
        #expect(client.lastAccount == "history-primary")
    }

    @Test("Keychain item is current-Mac-only non-synchronizing and noninteractive")
    func keychainPolicy() {
        let read = SecurityAdvisorReportEpochKeychainClient.readQuery(
            service: KeychainAdvisorReportEpochAnchor.service,
            account: KeychainAdvisorReportEpochAnchor.account
        )
        let context = read[kSecUseAuthenticationContext] as? LAContext
        #expect(read[kSecAttrSynchronizable] as? Bool == false)
        #expect(read[kSecUseDataProtectionKeychain] as? Bool == true)
        #expect(context?.interactionNotAllowed == true)

        let add = SecurityAdvisorReportEpochKeychainClient.addAttributes(
            data: Data(),
            service: KeychainAdvisorReportEpochAnchor.service,
            account: KeychainAdvisorReportEpochAnchor.account
        )
        #expect(
            add[kSecAttrAccessible] as? String
                == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String
        )
        #expect(add[kSecAttrSynchronizable] as? Bool == false)
        #expect(add[kSecUseDataProtectionKeychain] as? Bool == true)
        #expect(KeychainAdvisorReportEpochAnchor.service != KeychainAdvisorReportKeyProvider.defaultService)
    }

    @Test("Explicit E2E history policy omits Data Protection routing")
    func isolatedE2EHistoryPolicy() {
        let read = SecurityAdvisorReportEpochKeychainClient.readQuery(
            service: "com.example.e2e",
            account: "history-primary",
            usesDataProtectionKeychain: false
        )
        let add = SecurityAdvisorReportEpochKeychainClient.addAttributes(
            data: Data(),
            service: "com.example.e2e",
            account: "history-primary",
            usesDataProtectionKeychain: false
        )

        #expect(read[kSecUseDataProtectionKeychain] == nil)
        #expect(add[kSecUseDataProtectionKeychain] == nil)
        #expect(read[kSecAttrSynchronizable] as? Bool == false)
        #expect(add[kSecAttrSynchronizable] as? Bool == false)
    }

    @Test("Malformed state and Keychain failures are typed")
    func typedErrors() throws {
        let malformed = KeychainAdvisorReportEpochAnchor(
            client: RecordingEpochKeychainClient(initial: Data("{}".utf8))
        )
        #expect(throws: AdvisorReportEpochAnchorError.malformed) { try malformed.load() }

        for (status, expected) in [
            (errSecInteractionNotAllowed, AdvisorReportEpochAnchorError.keychainLocked),
            (errSecAuthFailed, .accessDenied),
            (errSecDecode, .malformed),
            (-777 as OSStatus, .osStatus(-777))
        ] {
            let anchor = KeychainAdvisorReportEpochAnchor(
                client: RecordingEpochKeychainClient(readStatus: status)
            )
            #expect(throws: expected) { try anchor.load() }
        }
    }

    @Test("In-memory and fixed anchors support deterministic repository tests")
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
        #expect(throws: AdvisorReportEpochAnchorError.readOnly) { try fixed.store(state) }
    }
}

private final class RecordingEpochKeychainClient: AdvisorReportEpochKeychainClient, @unchecked Sendable {
    private let lock = NSLock()
    private var value: Data?
    private let readStatus: OSStatus
    private(set) var lastService: String?
    private(set) var lastAccount: String?
    private(set) var mutationCount = 0

    init(initial: Data? = nil, readStatus: OSStatus = errSecSuccess) {
        value = initial
        self.readStatus = readStatus
    }

    func read(service: String, account: String) -> AdvisorReportEpochKeychainRead {
        lock.withLock {
            lastService = service
            lastAccount = account
            guard readStatus == errSecSuccess else { return .failure(readStatus) }
            return value.map(AdvisorReportEpochKeychainRead.found) ?? .missing
        }
    }

    func upsert(data: Data, service: String, account: String) -> OSStatus {
        lock.withLock {
            lastService = service
            lastAccount = account
            value = data
            mutationCount += 1
            return errSecSuccess
        }
    }
}
