import Darwin
import Foundation
import Security
import Testing
@testable import Prism

@Suite("Encrypted holdings intelligence repository")
struct EncryptedIntelligenceRepositoryTests {
    private let key = Data(repeating: 0x61, count: 32)
    private let now = Date(timeIntervalSince1970: 1_783_737_600)

    @Test("Saves and reopens without plaintext using owner-only permissions")
    func saveReopenAndPermissions() async throws {
        let location = temporaryLocation()
        let repository = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )
        let state = try makeState(revision: 0)
        #expect(try await repository.load() == nil)
        try await repository.save(state, expectedRevision: nil)
        #expect(try await repository.load() == state)

        let stored = try Data(contentsOf: location.file)
        #expect(!stored.contains(Data("Private Official Source".utf8)))
        let fileAttributes = try FileManager.default.attributesOfItem(atPath: location.file.path)
        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: location.directory.path)
        #expect((fileAttributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect((directoryAttributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)

        let reopened = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )
        #expect(try await reopened.load() == state)
    }

    @Test("Wrong keys and modified ciphertext fail closed")
    func authenticationFailure() async throws {
        let location = temporaryLocation()
        let repository = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )
        try await repository.save(makeState(revision: 0), expectedRevision: nil)

        let wrongKey = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: Data(repeating: 7, count: 32))
        )
        await #expect(throws: EncryptedIntelligenceRepositoryError.decryptionFailed) {
            try await wrongKey.load()
        }

        var bytes = try Data(contentsOf: location.file)
        bytes[bytes.index(before: bytes.endIndex)] ^= 1
        try bytes.write(to: location.file)
        await #expect(throws: EncryptedIntelligenceRepositoryError.decryptionFailed) {
            try await repository.load()
        }
    }

    @Test("CAS and atomic writer failure preserve the prior state")
    func revisionAndAtomicity() async throws {
        let location = temporaryLocation()
        let initial = try makeState(revision: 0)
        let repository = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )
        try await repository.save(initial, expectedRevision: nil)
        await #expect(
            throws: IntelligenceRepositoryError.staleRevision(current: 0, attempted: nil)
        ) {
            try await repository.save(try makeState(revision: 0), expectedRevision: nil)
        }

        let failing = try EncryptedIntelligenceRepository.openForTesting(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key),
            writer: FailingIntelligenceWriter()
        )
        await #expect(
            throws: EncryptedIntelligenceRepositoryError.storage(
                operation: "injected intelligence write", code: EIO
            )
        ) {
            try await failing.save(try makeState(revision: 1), expectedRevision: 0)
        }
        #expect(try await repository.load() == initial)
    }

    @Test("Corrupt state must be surfaced before explicit reset")
    func resetAfterCorruption() async throws {
        let location = temporaryLocation()
        let repository = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )
        try await repository.save(makeState(revision: 0), expectedRevision: nil)
        await #expect(throws: EncryptedIntelligenceRepositoryError.resetNotAllowed) {
            try await repository.resetAfterCorruption()
        }
        var bytes = try Data(contentsOf: location.file)
        bytes[bytes.index(before: bytes.endIndex)] ^= 1
        try bytes.write(to: location.file)
        await #expect(throws: EncryptedIntelligenceRepositoryError.decryptionFailed) {
            try await repository.load()
        }
        try await repository.resetAfterCorruption()
        #expect(try await repository.load() == nil)
    }

    @Test("User clear removes only the intelligence ciphertext and repository remains reusable")
    func userClear() async throws {
        let location = temporaryLocation()
        let repository = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )
        try await repository.save(makeState(revision: 0), expectedRevision: nil)
        #expect(FileManager.default.fileExists(atPath: location.file.path))

        try await repository.clear()
        #expect(!FileManager.default.fileExists(atPath: location.file.path))
        #expect(try await repository.load() == nil)

        let replacement = try makeState(revision: 0)
        try await repository.save(replacement, expectedRevision: nil)
        #expect(try await repository.load() == replacement)
    }

    @Test("Intelligence cache uses a third independent Keychain service")
    func independentKeychainService() throws {
        let client = IntelligenceKeychainClient()
        let provider = KeychainIntelligenceCacheKeyProvider(
            client: client,
            randomBytes: { _ in Data(repeating: 9, count: 32) }
        )
        #expect(try provider.key() == Data(repeating: 9, count: 32))
        #expect(client.lastService == "com.wadesheng.Prism.intelligence-cache-key")
        #expect(client.lastService != KeychainLedgerKeyProvider.defaultService)
        #expect(client.lastService != KeychainMarketCacheKeyProvider.defaultService)
    }

    @Test("Retention removes expired metadata but preserves evidence referenced by retained briefs")
    func retentionPreservesAuditEvidence() throws {
        let source = try makeSource()
        let oldDate = now.addingTimeInterval(-240 * 86_400)
        let referenced = try makeItem(id: "referenced", publishedAt: oldDate)
        let expired = try makeItem(id: "expired", publishedAt: oldDate.addingTimeInterval(-60))
        let relationship = try NewsRelationship(
            newsItemID: referenced.id,
            kind: .directHolding,
            entityID: "asset:00000000-0000-0000-0000-000000000001",
            strength: .strong,
            evidence: "cik:0000320193",
            ruleID: "direct.provider-id",
            ruleVersion: 1
        )
        let snapshot = try NewsSnapshot(
            revision: 0,
            generatedAt: now,
            sourceResults: [try NewsSourceRefreshResult(
                sourceID: source.sourceID, status: .success,
                retrievedAt: now, itemCount: 2, errorCode: nil, retryAfter: nil
            )],
            items: [referenced, expired],
            deduplicationDecisions: [],
            relationships: [relationship],
            ledgerRevision: 4,
            exposureDigest: String(repeating: "a", count: 64)
        )
        let fact = try DailyBriefFact(
            newsItemID: referenced.id,
            relationshipIDs: [relationship.id],
            title: referenced.title,
            excerpt: referenced.excerpt,
            sourceID: referenced.sourceID,
            sourceName: referenced.sourceName,
            originalURL: referenced.originalURL,
            publishedAt: referenced.publishedAt
        )
        let brief = try DailyBrief(
            date: FinancialDate(year: 2026, month: 7, day: 10),
            timeZoneID: "Asia/Shanghai",
            revision: 0,
            ledgerRevision: 4,
            newsSnapshotRevision: 0,
            inputDigest: String(repeating: "b", count: 64),
            selectedItemIDs: [referenced.id],
            relationshipIDs: [relationship.id],
            facts: [fact],
            sourceCoverage: try BriefSourceCoverage(
                successfulSourceCount: 1, totalSourceCount: 1,
                failedSourceIDs: [], dataGaps: []
            ),
            narrative: nil,
            generatedAt: now.addingTimeInterval(-86_400),
            briefRuleVersion: 1,
            aiPromptVersion: nil
        )
        let state = try IntelligenceState(
            revision: 0, updatedAt: now, sources: [source],
            snapshot: snapshot, briefs: [brief], conditionalStates: [:]
        )

        let pruned = try IntelligenceRetentionPolicy().prune(
            state, asOf: now, proposedRevision: 1
        )
        #expect(pruned.snapshot?.items.map(\.id) == [referenced.id])
        #expect(pruned.snapshot?.relationships == [relationship])
        #expect(pruned.briefs == [brief])
        #expect(pruned.revision == 1)
    }

    @Test("Ciphertext bounds fail before replacing state")
    func ciphertextBounds() async throws {
        let location = temporaryLocation()
        let repository = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key),
            maximumCiphertextBytes: 128
        )
        await #expect(
            throws: EncryptedIntelligenceRepositoryError.stateTooLarge(maximumBytes: 128)
        ) {
            try await repository.save(try makeState(revision: 0), expectedRevision: nil)
        }
        try Data(repeating: 0, count: 256).write(to: location.file)
        await #expect(
            throws: EncryptedIntelligenceRepositoryError.stateTooLarge(maximumBytes: 128)
        ) {
            try await repository.load()
        }
    }

    @Test("Conditional request state revalidates during Codable decoding")
    func conditionalStateCodableValidation() throws {
        let state = try NewsConditionalState(eTag: "v1", lastModified: nil)
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        var object = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(state)) as? [String: Any]
        )
        object["eTag"] = " "
        let tampered = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: NewsProviderError.malformedResponse) {
            try decoder.decode(NewsConditionalState.self, from: tampered)
        }
    }

    private func makeState(revision: Int) throws -> IntelligenceState {
        let source = try makeSource()
        return try IntelligenceState(
            revision: revision,
            updatedAt: now,
            sources: [source],
            snapshot: nil,
            briefs: [],
            conditionalStates: [:]
        )
    }

    private func makeSource() throws -> NewsSourceDescriptor {
        try NewsSourceDescriptor(
            sourceID: "official.private", displayName: "Private Official Source",
            feedURL: URL(string: "https://example.gov/feed.xml")!,
            homepageURL: URL(string: "https://example.gov")!,
            termsURL: URL(string: "https://example.gov/terms")!,
            sourceKind: .officialBuiltIn, languages: ["en-US"],
            licenseID: "official-public", permittedUse: .commercialDisplay,
            attributionText: "Official Source", minimumRefreshSeconds: 3_600,
            maximumEntriesPerResponse: 100, isEnabled: true
        )
    }

    private func makeItem(id: String, publishedAt: Date) throws -> NewsItem {
        try NewsItem(
            sourceID: "official.private",
            sourceItemID: id,
            canonicalURL: URL(string: "https://example.gov/\(id)")!,
            originalURL: URL(string: "https://example.gov/\(id)")!,
            title: "Private \(id) title",
            excerpt: "Source evidence",
            publishedAt: publishedAt,
            updatedAt: nil,
            retrievedAt: now,
            language: "en-US",
            authors: ["Official Source"],
            sourceName: "Private Official Source",
            licenseID: "official-public",
            permittedUse: .commercialDisplay,
            termsURL: URL(string: "https://example.gov/terms")!
        )
    }

    private func temporaryLocation() -> (directory: URL, file: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-intelligence-\(UUID().uuidString)", isDirectory: true)
        return (directory, directory.appendingPathComponent("intelligence-cache.enc"))
    }
}

private struct FailingIntelligenceWriter: IntelligenceAtomicWriting {
    func write(_ data: Data, to url: URL) throws {
        throw EncryptedIntelligenceRepositoryError.storage(
            operation: "injected intelligence write", code: EIO
        )
    }
}

private final class IntelligenceKeychainClient: LedgerKeychainClient, @unchecked Sendable {
    private let lock = NSLock()
    private var didAdd = false
    private(set) var lastService: String?

    func read(service: String, account: String) -> LedgerKeychainRead {
        lock.withLock { didAdd ? .found(Data(repeating: 9, count: 32)) : .missing }
    }

    func add(
        key: Data,
        service: String,
        account: String,
        accessibility: LedgerKeyAccessibility
    ) -> OSStatus {
        lock.withLock {
            didAdd = true
            lastService = service
            return errSecSuccess
        }
    }
}
