import Foundation
import Security
import Testing
@testable import Prism

@Suite("KeychainLedgerKeyProviderTests")
struct KeychainLedgerKeyProviderTests {
    @Test("Existing key is returned without adding a replacement")
    func readsExistingKey() throws {
        let key = Data(repeating: 7, count: 32)
        let client = FakeLedgerKeychainClient(reads: [.found(key)])
        let provider = KeychainLedgerKeyProvider(client: client)

        #expect(try provider.key() == key)
        #expect(client.addCount == 0)
    }

    @Test("Missing key is generated and stored with device-only after-first-unlock access")
    func generatesMissingKey() throws {
        let client = FakeLedgerKeychainClient(reads: [.missing], addStatus: errSecSuccess)
        let generated = Data(repeating: 3, count: 32)
        let provider = KeychainLedgerKeyProvider(client: client, randomBytes: { _ in generated })

        #expect(try provider.key() == generated)
        #expect(client.lastAdd?.service == "com.wadesheng.Prism.ledger-key")
        #expect(client.lastAdd?.account == "primary")
        #expect(client.lastAdd?.key == generated)
    }

    @Test("Concurrent duplicate creation re-reads the winning key")
    func duplicateAddRereads() throws {
        let winner = Data(repeating: 8, count: 32)
        let client = FakeLedgerKeychainClient(
            reads: [.missing, .found(winner)],
            addStatus: errSecDuplicateItem
        )
        let provider = KeychainLedgerKeyProvider(client: client, randomBytes: { _ in Data(repeating: 4, count: 32) })

        #expect(try provider.key() == winner)
    }

    @Test("Malformed and denied keychain results map to typed errors")
    func typedErrors() {
        let malformed = KeychainLedgerKeyProvider(
            client: FakeLedgerKeychainClient(reads: [.found(Data(repeating: 0, count: 31))])
        )
        #expect(throws: LedgerKeyProviderError.malformed) { try malformed.key() }

        let denied = KeychainLedgerKeyProvider(
            client: FakeLedgerKeychainClient(reads: [.failure(errSecAuthFailed)])
        )
        #expect(throws: LedgerKeyProviderError.accessDenied) { try denied.key() }

        let missingAfterDuplicate = KeychainLedgerKeyProvider(
            client: FakeLedgerKeychainClient(reads: [.missing, .missing], addStatus: errSecDuplicateItem)
        )
        #expect(throws: LedgerKeyProviderError.missing) { try missingAfterDuplicate.key() }

        let unexpected = KeychainLedgerKeyProvider(
            client: FakeLedgerKeychainClient(reads: [.failure(errSecNotAvailable)])
        )
        #expect(throws: LedgerKeyProviderError.osStatus(errSecNotAvailable)) {
            try unexpected.key()
        }
    }
}

private final class FakeLedgerKeychainClient: LedgerKeychainClient, @unchecked Sendable {
    private let lock = NSLock()
    private var reads: [LedgerKeychainRead]
    private let addStatus: OSStatus
    private(set) var addCount = 0
    private(set) var lastAdd: (service: String, account: String, key: Data)?

    init(reads: [LedgerKeychainRead], addStatus: OSStatus = errSecSuccess) {
        self.reads = reads
        self.addStatus = addStatus
    }

    func read(service: String, account: String) -> LedgerKeychainRead {
        lock.withLock { reads.isEmpty ? .missing : reads.removeFirst() }
    }

    func add(key: Data, service: String, account: String) -> OSStatus {
        lock.withLock {
            addCount += 1
            lastAdd = (service, account, key)
            return addStatus
        }
    }
}
