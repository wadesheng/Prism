import Foundation
import Security
import Testing
@testable import Prism

@Suite("Advisor report key provider")
struct AdvisorReportKeyProviderTests {
    @Test("Keychain key is independent device-only and non-synchronizable")
    func keychainPolicy() throws {
        let expected = Data(repeating: 0x71, count: 32)
        let client = AdvisorReportTestKeychainClient(reads: [.missing])
        let provider = KeychainAdvisorReportKeyProvider(
            client: client,
            randomBytes: { _ in expected }
        )

        #expect(try provider.key() == expected)
        #expect(client.lastService == "com.wadesheng.Prism.advisor-report-key")
        #expect(client.lastAccount == "primary")
        #expect(client.lastAccessibility == .whenUnlockedThisDeviceOnly)
        #expect(KeychainAdvisorReportKeyProvider.defaultService != KeychainLedgerKeyProvider.defaultService)
        #expect(KeychainAdvisorReportKeyProvider.defaultService != KeychainIntelligenceCacheKeyProvider.defaultService)
    }

    @Test("Missing and malformed Keychain values fail with typed errors")
    func keychainErrors() {
        for (read, expected) in [
            (LedgerKeychainRead.missing, AdvisorReportKeyProviderError.missing),
            (.found(Data(repeating: 1, count: 31)), .malformed),
            (.failure(errSecInteractionNotAllowed), .keychainLocked),
            (.failure(errSecAuthFailed), .accessDenied)
        ] {
            let provider = KeychainAdvisorReportKeyProvider(
                client: AdvisorReportTestKeychainClient(reads: [read]),
                randomBytes: { _ in Data(repeating: 2, count: 32) },
                createIfMissing: false
            )
            #expect(throws: expected) { try provider.key() }
        }
    }

    @Test("Development key uses the exact owner-only advisor-report key file")
    func developmentKey() throws {
        let root = temporaryRoot("advisor-report-dev-key")
        defer { try? FileManager.default.removeItem(at: root) }
        let expectedURL = root.appending(path: "DevelopmentKeys/advisor-report.key")
        let expected = Data(repeating: 0x72, count: 32)
        let provider = DevelopmentAdvisorReportKeyProvider(
            storageRoot: root,
            randomBytes: { _ in expected }
        )

        #expect(try provider.key() == expected)
        #expect(try Data(contentsOf: expectedURL) == expected)
        #expect(posixPermissions(expectedURL) == 0o600)
        #expect(posixPermissions(expectedURL.deletingLastPathComponent()) == 0o700)
    }
}

private final class AdvisorReportTestKeychainClient: LedgerKeychainClient, @unchecked Sendable {
    private let lock = NSLock()
    private var reads: [LedgerKeychainRead]
    private(set) var lastService: String?
    private(set) var lastAccount: String?
    private(set) var lastAccessibility: LedgerKeyAccessibility?

    init(reads: [LedgerKeychainRead]) { self.reads = reads }

    func read(service: String, account: String) -> LedgerKeychainRead {
        lock.withLock {
            lastService = service
            lastAccount = account
            return reads.isEmpty ? .missing : reads.removeFirst()
        }
    }

    func add(
        key: Data,
        service: String,
        account: String,
        accessibility: LedgerKeyAccessibility
    ) -> OSStatus {
        lock.withLock {
            lastService = service
            lastAccount = account
            lastAccessibility = accessibility
            return errSecSuccess
        }
    }
}

func temporaryRoot(_ prefix: String) -> URL {
    FileManager.default.temporaryDirectory
        .appending(path: "\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
}

func posixPermissions(_ url: URL) -> Int {
    let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes?[.posixPermissions] as? NSNumber)?.intValue ?? -1
}
