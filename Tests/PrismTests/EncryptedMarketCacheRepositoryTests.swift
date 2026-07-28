import Foundation
import Testing
@testable import Prism

@Suite("Encrypted market cache repository")
struct EncryptedMarketCacheRepositoryTests {
    private let key = Data(repeating: 0x42, count: 32)
    private let now = Date(timeIntervalSince1970: 1_767_312_000)

    @Test("Cache saves and reopens without plaintext and with owner-only permissions")
    func saveReopenAndPermissions() async throws {
        let location = try temporaryLocation()
        let snapshot = try makeSnapshot(revision: 0)
        let repository = try await EncryptedMarketCacheRepository.open(
            fileURL: location.file,
            keyProvider: FixedMarketCacheKeyProvider(key: key)
        )

        #expect(try await repository.load() == nil)
        try await repository.save(snapshot, expectedRevision: nil)
        #expect(try await repository.load() == snapshot)

        let stored = try Data(contentsOf: location.file)
        #expect(!stored.contains(Data("fake-provider".utf8)))
        let fileAttributes = try FileManager.default.attributesOfItem(atPath: location.file.path)
        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: location.directory.path)
        #expect((fileAttributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect((directoryAttributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)

        let reopened = try await EncryptedMarketCacheRepository.open(
            fileURL: location.file,
            keyProvider: FixedMarketCacheKeyProvider(key: key)
        )
        #expect(try await reopened.load() == snapshot)
    }

    @Test("Wrong key and ciphertext tampering fail closed")
    func authenticationFailure() async throws {
        let location = try temporaryLocation()
        let repository = try await EncryptedMarketCacheRepository.open(
            fileURL: location.file,
            keyProvider: FixedMarketCacheKeyProvider(key: key)
        )
        try await repository.save(makeSnapshot(revision: 0), expectedRevision: nil)

        let wrongKey = try await EncryptedMarketCacheRepository.open(
            fileURL: location.file,
            keyProvider: FixedMarketCacheKeyProvider(key: Data(repeating: 7, count: 32))
        )
        await #expect(throws: EncryptedMarketCacheRepositoryError.decryptionFailed) {
            try await wrongKey.load()
        }

        var data = try Data(contentsOf: location.file)
        data[data.index(before: data.endIndex)] ^= 0x01
        try data.write(to: location.file)
        await #expect(throws: EncryptedMarketCacheRepositoryError.decryptionFailed) {
            try await repository.load()
        }
    }

    @Test("CAS and revision transition failures keep the prior cache readable")
    func revisionAndAtomicity() async throws {
        let location = try temporaryLocation()
        let repository = try await EncryptedMarketCacheRepository.open(
            fileURL: location.file,
            keyProvider: FixedMarketCacheKeyProvider(key: key)
        )
        let initial = try makeSnapshot(revision: 0)
        try await repository.save(initial, expectedRevision: nil)

        await #expect(
            throws: MarketCacheRepositoryError.staleRevision(current: 0, attempted: nil)
        ) {
            try await repository.save(makeSnapshot(revision: 0), expectedRevision: nil)
        }
        await #expect(
            throws: MarketCacheRepositoryError.invalidRevisionTransition(
                expected: 0,
                proposed: 2
            )
        ) {
            try await repository.save(makeSnapshot(revision: 2), expectedRevision: 0)
        }
        #expect(try await repository.load() == initial)
    }

    @Test("A failed atomic writer leaves the prior encrypted snapshot intact")
    func writerFailurePreservesPriorState() async throws {
        let location = try temporaryLocation()
        let initial = try makeSnapshot(revision: 0)
        let repository = try await EncryptedMarketCacheRepository.open(
            fileURL: location.file,
            keyProvider: FixedMarketCacheKeyProvider(key: key)
        )
        try await repository.save(initial, expectedRevision: nil)

        let failing = try EncryptedMarketCacheRepository.openForTesting(
            fileURL: location.file,
            keyProvider: FixedMarketCacheKeyProvider(key: key),
            writer: FailingMarketCacheWriter()
        )
        await #expect(
            throws: EncryptedMarketCacheRepositoryError.storage(
                operation: "injected atomic write",
                code: EIO
            )
        ) {
            try await failing.save(makeSnapshot(revision: 1), expectedRevision: 0)
        }

        let reopened = try await EncryptedMarketCacheRepository.open(
            fileURL: location.file,
            keyProvider: FixedMarketCacheKeyProvider(key: key)
        )
        #expect(try await reopened.load() == initial)
    }

    @Test("Ciphertext and collection limits fail before replacing valid state")
    func boundedState() async throws {
        let location = try temporaryLocation()
        let repository = try await EncryptedMarketCacheRepository.open(
            fileURL: location.file,
            keyProvider: FixedMarketCacheKeyProvider(key: key),
            maximumCiphertextBytes: 128
        )
        await #expect(
            throws: EncryptedMarketCacheRepositoryError.stateTooLarge(maximumBytes: 128)
        ) {
            try await repository.save(makeSnapshot(revision: 0), expectedRevision: nil)
        }
        try Data(repeating: 0, count: 256).write(to: location.file)
        await #expect(
            throws: EncryptedMarketCacheRepositoryError.stateTooLarge(maximumBytes: 128)
        ) {
            try await repository.load()
        }

        let quote = try makeQuote(symbol: "AAPL")
        #expect(throws: MarketCacheSnapshotError.tooManyQuotes) {
            try MarketCacheSnapshot(
                quotes: Array(repeating: quote, count: MarketCacheSnapshot.maximumQuoteCount + 1),
                fxRates: [],
                revision: 0,
                updatedAt: now
            )
        }
    }

    @Test("Corrupt cache reset is allowed only after the error is surfaced")
    func resetAfterCorruption() async throws {
        let location = try temporaryLocation()
        let repository = try await EncryptedMarketCacheRepository.open(
            fileURL: location.file,
            keyProvider: FixedMarketCacheKeyProvider(key: key)
        )
        try await repository.save(makeSnapshot(revision: 0), expectedRevision: nil)

        await #expect(throws: EncryptedMarketCacheRepositoryError.resetNotAllowed) {
            try await repository.resetAfterCorruption()
        }
        var data = try Data(contentsOf: location.file)
        data[data.index(before: data.endIndex)] ^= 0x01
        try data.write(to: location.file)
        await #expect(throws: EncryptedMarketCacheRepositoryError.decryptionFailed) {
            try await repository.load()
        }
        try await repository.resetAfterCorruption()
        #expect(try await repository.load() == nil)
    }

    @Test("Market cache key persists under an independent local database name")
    func distinctLocalDatabaseKey() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-market-key-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appendingPathComponent("prism.sqlite3")
        let expected = Data(repeating: 9, count: 32)
        let provider = LocalDatabaseMarketCacheKeyProvider(
            databaseURL: databaseURL,
            randomBytes: { expected }
        )

        #expect(try provider.key() == expected)
        let vault = LocalDatabaseValueStore(databaseURL: databaseURL)
        #expect(try vault.value(
            namespace: LocalDatabaseKeyMaterialProvider.namespace,
            name: "market-cache"
        ) == expected)
        #expect(try vault.value(
            namespace: LocalDatabaseKeyMaterialProvider.namespace,
            name: "ledger"
        ) == nil)

        let reopened = LocalDatabaseMarketCacheKeyProvider(
            databaseURL: databaseURL,
            randomBytes: { Data(repeating: 0xFF, count: 32) }
        )
        #expect(try reopened.key() == expected)
    }

    private func makeSnapshot(revision: Int) throws -> MarketCacheSnapshot {
        try MarketCacheSnapshot(
            quotes: [makeQuote(symbol: "AAPL")],
            fxRates: [makeFXRate()],
            revision: revision,
            updatedAt: now
        )
    }

    private func makeQuote(symbol: String) throws -> MarketQuote {
        let provenance = try makeProvenance()
        return try MarketQuote(
            instrument: InstrumentIdentifier(venue: .nasdaq, symbol: symbol),
            price: Money(210, currency: .usd),
            marketTime: provenance.marketTime,
            provenance: provenance
        )
    }

    private func makeFXRate() throws -> ExternalFXRate {
        let provenance = try makeProvenance()
        return try ExternalFXRate(
            base: .usd,
            quote: .cny,
            rate: 7.2,
            marketTime: provenance.marketTime,
            provenance: provenance
        )
    }

    private func makeProvenance() throws -> ExternalDataProvenance {
        try ExternalDataProvenance(
            providerID: "fake-provider",
            sourceName: "Fake Provider",
            sourceURL: URL(string: "https://example.com/data")!,
            retrievedAt: now,
            marketTime: now.addingTimeInterval(-60),
            isDelayed: true,
            delaySeconds: 60,
            licenseID: "commercial-test",
            permittedUse: .commercialDisplay,
            termsURL: URL(string: "https://example.com/terms")!
        )
    }

    private func temporaryLocation() throws -> (directory: URL, file: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-market-cache-\(UUID().uuidString)", isDirectory: true)
        return (directory, directory.appendingPathComponent("market-cache.enc"))
    }
}

private struct FailingMarketCacheWriter: MarketCacheAtomicWriting {
    func write(_ data: Data, to url: URL) throws {
        throw EncryptedMarketCacheRepositoryError.storage(
            operation: "injected atomic write",
            code: EIO
        )
    }
}
