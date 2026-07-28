import Darwin
import CryptoKit
import Foundation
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

    @Test("Cached plaintext is invalidated even when ciphertext metadata is restored")
    func authenticatedCacheFingerprintCannotBeSpoofed() async throws {
        let location = temporaryLocation()
        let repository = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )
        let state = try makeState(revision: 0)
        try await repository.save(state, expectedRevision: nil)
        let fixedModificationDate = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes(
            [.modificationDate: fixedModificationDate],
            ofItemAtPath: location.file.path
        )
        #expect(try await repository.load() == state)

        let originalAttributes = try FileManager.default.attributesOfItem(
            atPath: location.file.path
        )
        let originalModificationDate = try #require(
            originalAttributes[.modificationDate] as? Date
        )
        let originalInode = try #require(
            (originalAttributes[.systemFileNumber] as? NSNumber)?.uint64Value
        )
        let originalSize = try #require(
            (originalAttributes[.size] as? NSNumber)?.intValue
        )
        let handle = try FileHandle(forUpdating: location.file)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(originalSize - 1))
        let originalByte = try #require(try handle.read(upToCount: 1)?.first)
        try handle.seek(toOffset: UInt64(originalSize - 1))
        try handle.write(contentsOf: Data([originalByte ^ 1]))
        try handle.synchronize()
        try FileManager.default.setAttributes(
            [.modificationDate: originalModificationDate],
            ofItemAtPath: location.file.path
        )
        let restoredAttributes = try FileManager.default.attributesOfItem(
            atPath: location.file.path
        )
        #expect((restoredAttributes[.systemFileNumber] as? NSNumber)?.uint64Value == originalInode)
        #expect((restoredAttributes[.size] as? NSNumber)?.intValue == originalSize)
        #expect(restoredAttributes[.modificationDate] as? Date == originalModificationDate)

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

    @Test("A cache removed after atomic write is never published from memory")
    func disappearingWrittenCacheIsNotPublished() async throws {
        let location = temporaryLocation()
        let repository = try EncryptedIntelligenceRepository.openForTesting(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key),
            writer: RemovingIntelligenceWriter()
        )

        try await repository.save(try makeState(revision: 0), expectedRevision: nil)
        #expect(try await repository.load() == nil)
    }

    @Test("Concurrent repositories enforce one cross-instance CAS winner")
    func concurrentRepositoriesHaveOneCASWinner() async throws {
        let location = temporaryLocation()
        let initialRepository = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )
        try await initialRepository.save(makeState(revision: 0), expectedRevision: nil)

        let writer = RendezvousIntelligenceWriter()
        let first = try EncryptedIntelligenceRepository.openForTesting(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key),
            writer: writer
        )
        let second = try EncryptedIntelligenceRepository.openForTesting(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key),
            writer: writer
        )
        let proposed = try makeState(revision: 1)
        let outcomes = await withTaskGroup(of: ConcurrentSaveOutcome.self) { group in
            group.addTask { await saveOutcome(repository: first, state: proposed) }
            group.addTask { await saveOutcome(repository: second, state: proposed) }
            var values: [ConcurrentSaveOutcome] = []
            for await value in group { values.append(value) }
            return values
        }

        #expect(outcomes.filter { $0 == .success }.count == 1)
        #expect(outcomes.filter { $0 == .staleRevision }.count == 1)
        #expect(outcomes.filter { $0 == .otherFailure }.isEmpty)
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
        let advisorHistory = location.directory.appendingPathComponent(
            "advisor-report-history.sqlite3"
        )
        let repository = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )
        try await repository.save(makeState(revision: 0), expectedRevision: nil)
        let reportEvidenceSentinel = Data("independent report news evidence".utf8)
        try reportEvidenceSentinel.write(to: advisorHistory)
        #expect(FileManager.default.fileExists(atPath: location.file.path))

        try await repository.clear()
        #expect(!FileManager.default.fileExists(atPath: location.file.path))
        #expect(try await repository.load() == nil)
        #expect(try Data(contentsOf: advisorHistory) == reportEvidenceSentinel)

        let replacement = try makeState(revision: 0)
        try await repository.save(replacement, expectedRevision: nil)
        #expect(try await repository.load() == replacement)
    }

    @Test("Clear linearizes after an in-flight save and cannot resurrect the cache")
    func clearWaitsForInFlightSave() async throws {
        let location = temporaryLocation()
        let initial = try makeRelatedState(
            revision: 0,
            sourceItemIDs: ["clear-race"]
        )
        let eventID = try #require(initial.snapshot?.items.first?.id)
        let proposed = try makeRelatedState(
            revision: 1,
            sourceItemIDs: ["clear-race"],
            readEventIDs: [eventID]
        )
        let repository = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )
        try await repository.save(initial, expectedRevision: nil)
        let writer = SuspendedIntelligenceWriter()
        let savingRepository = try EncryptedIntelligenceRepository.openForTesting(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key),
            writer: writer
        )

        async let save: Void = savingRepository.save(
            proposed,
            expectedRevision: initial.revision
        )
        await writer.waitUntilEntered()
        async let clear: Void = repository.clear()
        for _ in 0..<20 { await Task.yield() }
        writer.resume()
        _ = try await (save, clear)

        #expect(try await repository.load() == nil)
        #expect(!FileManager.default.fileExists(atPath: location.file.path))
    }

    @Test("Intelligence cache key persists under an independent local database name")
    func independentLocalDatabaseKey() throws {
        let location = temporaryLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let databaseURL = location.directory.appendingPathComponent("prism.sqlite3")
        let expected = Data(repeating: 9, count: 32)
        let provider = LocalDatabaseIntelligenceCacheKeyProvider(
            databaseURL: databaseURL,
            randomBytes: { expected }
        )

        #expect(try provider.key() == expected)
        let vault = LocalDatabaseValueStore(databaseURL: databaseURL)
        #expect(try vault.value(
            namespace: LocalDatabaseKeyMaterialProvider.namespace,
            name: "intelligence-cache"
        ) == expected)
        #expect(try vault.value(
            namespace: LocalDatabaseKeyMaterialProvider.namespace,
            name: "ledger"
        ) == nil)
        #expect(try vault.value(
            namespace: LocalDatabaseKeyMaterialProvider.namespace,
            name: "market-cache"
        ) == nil)

        let reopened = LocalDatabaseIntelligenceCacheKeyProvider(
            databaseURL: databaseURL,
            randomBytes: { Data(repeating: 0xFF, count: 32) }
        )
        #expect(try reopened.key() == expected)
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
            generatedAt: now.addingTimeInterval(-86_400),
            briefRuleVersion: 1
        )
        let state = try IntelligenceState(
            revision: 0, updatedAt: now, sources: [source],
            snapshot: snapshot, briefs: [brief], conditionalStates: [:],
            readEventIDs: [referenced.id, expired.id]
        )

        let pruned = try IntelligenceRetentionPolicy().prune(
            state, asOf: now, proposedRevision: 1
        )
        #expect(pruned.snapshot?.items.map(\.id) == [referenced.id])
        #expect(pruned.snapshot?.relationships == [relationship])
        #expect(pruned.briefs == [brief])
        #expect(pruned.readEventIDs == [referenced.id])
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

    @Test("Legacy encrypted cache without read state opens with no read events")
    func legacyCacheDefaultsReadStateToEmpty() async throws {
        let location = temporaryLocation()
        try FileManager.default.createDirectory(
            at: location.directory,
            withIntermediateDirectories: true
        )
        let state = try makeRelatedState(
            revision: 0,
            sourceItemIDs: ["legacy-read-state"]
        )
        var object = try #require(
            JSONSerialization.jsonObject(
                with: JSONEncoder().encode(state)
            ) as? [String: Any]
        )
        object.removeValue(forKey: "readEventIDs")
        try writeSchemaOnePlaintext(
            JSONSerialization.data(withJSONObject: object),
            key: key,
            to: location.file
        )

        let repository = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )
        let loaded = try #require(try await repository.load())

        #expect(loaded.readEventIDs.isEmpty)
        #expect(loaded.snapshot == state.snapshot)
    }

    @Test("Read events persist in the encrypted cache across repository reopen")
    func readEventsPersistAcrossReopen() async throws {
        let location = temporaryLocation()
        let draft = try makeRelatedState(
            revision: 0,
            sourceItemIDs: ["persisted-read"]
        )
        let eventID = try #require(draft.snapshot?.items.first?.id)
        let state = try makeRelatedState(
            revision: 0,
            sourceItemIDs: ["persisted-read"],
            readEventIDs: [eventID]
        )
        let repository = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )

        try await repository.save(state, expectedRevision: nil)
        let ciphertext = try Data(contentsOf: location.file)
        #expect(!ciphertext.contains(Data(eventID.utf8)))

        let reopened = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )
        let loaded = try #require(try await reopened.load())
        #expect(loaded.readEventIDs == [eventID])
    }

    @Test("Read state rejects event IDs outside the retained snapshot")
    func readStateRejectsUnknownEvents() throws {
        let state = try makeRelatedState(
            revision: 0,
            sourceItemIDs: ["known-event"]
        )
        let unknownEventID = String(repeating: "f", count: 64)

        #expect(throws: IntelligenceStateError.unknownReadEvent) {
            _ = try IntelligenceState(
                revision: state.revision,
                updatedAt: state.updatedAt,
                sources: state.sources,
                snapshot: state.snapshot,
                briefs: state.briefs,
                conditionalStates: state.conditionalStates,
                readEventIDs: [unknownEventID]
            )
        }
    }

    @Test("Read state decoding rejects duplicate IDs and encodes canonically")
    func readStateCodableIsBoundedAndCanonical() throws {
        let draft = try makeRelatedState(
            revision: 0,
            sourceItemIDs: ["canonical-a", "canonical-b"]
        )
        let eventIDs = try #require(draft.snapshot?.items.map(\.id))
        let state = try makeRelatedState(
            revision: 0,
            sourceItemIDs: ["canonical-a", "canonical-b"],
            readEventIDs: Set(eventIDs)
        )
        let encoded = try JSONEncoder().encode(state)
        let object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        #expect(object["readEventIDs"] as? [String] == eventIDs.sorted())

        var duplicated = object
        duplicated["readEventIDs"] = [eventIDs[0], eventIDs[0]]
        let malformed = try JSONSerialization.data(withJSONObject: duplicated)
        #expect(throws: IntelligenceStateError.duplicateReadEvent) {
            _ = try JSONDecoder().decode(IntelligenceState.self, from: malformed)
        }

        var oversized = object
        oversized["readEventIDs"] = Array(
            repeating: eventIDs[0],
            count: NewsSnapshot.maximumItems + 1
        )
        let oversizedData = try JSONSerialization.data(withJSONObject: oversized)
        #expect(throws: IntelligenceStateError.tooManyReadEvents) {
            _ = try JSONDecoder().decode(IntelligenceState.self, from: oversizedData)
        }
    }

    @Test("Schema-one legacy narrative migrates through refresh to facts-only ciphertext")
    func legacyNarrativeMigration() async throws {
        let location = temporaryLocation()
        try FileManager.default.createDirectory(
            at: location.directory,
            withIntermediateDirectories: true
        )
        let source = try makeSource()
        let item = try makeItem(id: "legacy", publishedAt: now.addingTimeInterval(-60))
        let asset = try Asset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "Migration fixture",
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .high,
            instrumentIdentifier: InstrumentIdentifier(venue: .nasdaq, symbol: "TEST"),
            quantity: 1,
            costBasis: Money(1, currency: .usd),
            isArchived: false
        )
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .cny,
            revision: 4,
            updatedAt: now
        )
        let exposures = try ExposureIndex(
            snapshot: ledger,
            confirmedMetadata: [],
            enabledMacroTopics: Set(MacroTopic.allCases)
        )
        let relationship = try NewsRelationship(
            newsItemID: item.id,
            kind: .assetCategory,
            entityID: "category:stock",
            strength: .moderate,
            evidence: "official-category:stock",
            ruleID: "category.official-classification",
            ruleVersion: 1
        )
        let snapshot = try NewsSnapshot(
            revision: 0,
            generatedAt: now,
            sourceResults: [try NewsSourceRefreshResult(
                sourceID: source.sourceID,
                status: .success,
                retrievedAt: now,
                itemCount: 1,
                errorCode: nil,
                retryAfter: nil
            )],
            items: [item],
            deduplicationDecisions: [],
            relationships: [relationship],
            ledgerRevision: exposures.ledgerRevision,
            exposureDigest: exposures.digest
        )
        let fact = try DailyBriefFact(
            newsItemID: item.id,
            relationshipIDs: [relationship.id],
            title: item.title,
            excerpt: item.excerpt,
            sourceID: item.sourceID,
            sourceName: item.sourceName,
            originalURL: item.originalURL,
            publishedAt: item.publishedAt
        )
        let brief = try DailyBrief(
            date: FinancialDate(year: 2026, month: 7, day: 11),
            timeZoneID: "UTC",
            revision: 0,
            ledgerRevision: exposures.ledgerRevision,
            newsSnapshotRevision: snapshot.revision,
            inputDigest: String(repeating: "b", count: 64),
            selectedItemIDs: [item.id],
            relationshipIDs: [relationship.id],
            facts: [fact],
            sourceCoverage: try BriefSourceCoverage(
                successfulSourceCount: 1,
                totalSourceCount: 1,
                failedSourceIDs: [],
                dataGaps: []
            ),
            generatedAt: now,
            briefRuleVersion: 1
        )
        let state = try IntelligenceState(
            revision: 0,
            updatedAt: now,
            sources: [source],
            snapshot: snapshot,
            briefs: [brief],
            conditionalStates: [:]
        )
        let narrative = try ValidatedBriefNarrative(
            sourceReportedFacts: [try NarrativeStatement(
                text: "Legacy fact.", newsItemIDs: [item.id]
            )],
            sourceOpinions: [],
            inferences: [],
            advantages: [],
            risks: [],
            dataGaps: [],
            confidence: 0.5,
            maximumAllowedConfidence: 0.8,
            modelID: "legacy-model",
            providerID: "legacy.provider",
            promptVersion: 1,
            generatedAt: now,
            allowedNewsItemIDs: [item.id],
            allowedExposureIDs: ["category:stock"]
        )
        try writeLegacySchemaOneFixture(
            state: state,
            narrative: narrative,
            key: key,
            to: location.file
        )

        let repository = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )
        let loaded = try #require(try await repository.load())
        #expect(loaded.briefs.first?.narrative?.providerID == "legacy.provider")
        #expect(loaded.briefs.first?.facts == [fact])

        let service = HoldingsIntelligenceService(
            repository: repository,
            provider: NotModifiedMigrationProvider(),
            classifier: StockMigrationClassifier(),
            configuredSources: [source]
        )
        let refreshed = try await service.refresh(
            exposures: exposures,
            timeZone: .gmt,
            now: now.addingTimeInterval(60),
            force: true
        )
        #expect(refreshed.brief.narrative == nil)
        #expect(refreshed.brief.aiPromptVersion == nil)
        #expect(refreshed.brief.facts.map(\.title) == [item.title])

        let reopened = try await EncryptedIntelligenceRepository.open(
            fileURL: location.file,
            keyProvider: FixedIntelligenceCacheKeyProvider(key: key)
        )
        let migrated = try #require(try await reopened.load())
        #expect(migrated.briefs.allSatisfy { $0.narrative == nil && $0.aiPromptVersion == nil })
        #expect(migrated.briefs.allSatisfy { $0.facts == [fact] })
        let plaintext = try decryptSchemaOneFixture(
            try Data(contentsOf: location.file),
            key: key
        )
        let encoded = try #require(String(data: plaintext, encoding: .utf8))
        #expect(!encoded.contains("\"narrative\""))
        #expect(!encoded.contains("\"aiPromptVersion\""))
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

    private func makeRelatedState(
        revision: Int,
        sourceItemIDs: [String],
        readEventIDs: Set<String> = []
    ) throws -> IntelligenceState {
        let source = try makeSource()
        let items = try sourceItemIDs.enumerated().map { index, id in
            try makeItem(
                id: id,
                publishedAt: now.addingTimeInterval(TimeInterval(-60 - index))
            )
        }
        let relationships = try items.map { item in
            try NewsRelationship(
                newsItemID: item.id,
                kind: .assetCategory,
                entityID: "category:stock",
                strength: .moderate,
                evidence: "official-category:stock",
                ruleID: "category.official-classification",
                ruleVersion: 1
            )
        }
        let snapshot = try NewsSnapshot(
            revision: 0,
            generatedAt: now,
            sourceResults: [try NewsSourceRefreshResult(
                sourceID: source.sourceID,
                status: .success,
                retrievedAt: now,
                itemCount: items.count,
                errorCode: nil,
                retryAfter: nil
            )],
            items: items,
            deduplicationDecisions: [],
            relationships: relationships,
            ledgerRevision: 4,
            exposureDigest: String(repeating: "a", count: 64)
        )
        return try IntelligenceState(
            revision: revision,
            updatedAt: now,
            sources: [source],
            snapshot: snapshot,
            briefs: [],
            conditionalStates: [:],
            readEventIDs: readEventIDs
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

    private func writeLegacySchemaOneFixture(
        state: IntelligenceState,
        narrative: ValidatedBriefNarrative,
        key: Data,
        to url: URL
    ) throws {
        var object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any]
        )
        var briefs = try #require(object["briefs"] as? [[String: Any]])
        briefs[0]["narrative"] = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(narrative)
        )
        briefs[0]["aiPromptVersion"] = narrative.promptVersion
        object["briefs"] = briefs
        let plaintext = try JSONSerialization.data(withJSONObject: object)
        let header = Data("PrismIntelligence".utf8) + Data([0, 0, 0, 1])
        let sealed = try ChaChaPoly.seal(
            plaintext,
            using: SymmetricKey(data: key),
            authenticating: header
        )
        try (header + sealed.combined).write(to: url)
    }

    private func writeSchemaOnePlaintext(
        _ plaintext: Data,
        key: Data,
        to url: URL
    ) throws {
        let header = Data("PrismIntelligence".utf8) + Data([0, 0, 0, 1])
        let sealed = try ChaChaPoly.seal(
            plaintext,
            using: SymmetricKey(data: key),
            authenticating: header
        )
        try (header + sealed.combined).write(to: url)
    }

    private func decryptSchemaOneFixture(_ data: Data, key: Data) throws -> Data {
        let header = Data("PrismIntelligence".utf8) + Data([0, 0, 0, 1])
        let box = try ChaChaPoly.SealedBox(combined: data.dropFirst(header.count))
        return try ChaChaPoly.open(
            box,
            using: SymmetricKey(data: key),
            authenticating: header
        )
    }
}

private struct NotModifiedMigrationProvider: NewsProvider {
    func fetch(_ request: NewsProviderRequest) async throws -> NewsProviderResponse {
        NewsProviderResponse(
            status: .notModified,
            entries: [],
            conditionalState: request.conditionalState,
            retrievedAt: request.requestedAt
        )
    }
}

private struct StockMigrationClassifier: NewsClassifying {
    func classify(_ items: [NewsItem]) throws -> [NewsClassificationEvidence] {
        try items.map {
            try NewsClassificationEvidence(
                newsItemID: $0.id,
                entityNames: [],
                providerIdentifiers: [:],
                categoryKeys: [AssetCategory.stock.rawValue],
                currencyCodes: [],
                macroTopics: []
            )
        }
    }
}

private struct FailingIntelligenceWriter: IntelligenceAtomicWriting {
    func write(_ data: Data, to url: URL) throws {
        throw EncryptedIntelligenceRepositoryError.storage(
            operation: "injected intelligence write", code: EIO
        )
    }
}

private struct RemovingIntelligenceWriter: IntelligenceAtomicWriting {
    func write(_ data: Data, to url: URL) throws {
        try SystemIntelligenceAtomicWriter().write(data, to: url)
        try FileManager.default.removeItem(at: url)
    }
}

private final class SuspendedIntelligenceWriter: IntelligenceAtomicWriting, @unchecked Sendable {
    private let condition = NSCondition()
    private var entered = false
    private var released = false

    func write(_ data: Data, to url: URL) throws {
        condition.lock()
        entered = true
        condition.broadcast()
        while !released { condition.wait() }
        condition.unlock()
        try SystemIntelligenceAtomicWriter().write(data, to: url)
    }

    func waitUntilEntered() async {
        while true {
            let hasEntered = condition.withLock { entered }
            if hasEntered { return }
            await Task.yield()
        }
    }

    func resume() {
        condition.withLock {
            released = true
            condition.broadcast()
        }
    }
}

private final class RendezvousIntelligenceWriter: IntelligenceAtomicWriting, @unchecked Sendable {
    private let condition = NSCondition()
    private var arrivals = 0

    func write(_ data: Data, to url: URL) throws {
        condition.lock()
        arrivals += 1
        if arrivals == 2 {
            condition.broadcast()
        } else {
            _ = condition.wait(until: Date().addingTimeInterval(0.25))
        }
        condition.unlock()
        try SystemIntelligenceAtomicWriter().write(data, to: url)
    }
}

private enum ConcurrentSaveOutcome: Equatable, Sendable {
    case success
    case staleRevision
    case otherFailure
}

private func saveOutcome(
    repository: EncryptedIntelligenceRepository,
    state: IntelligenceState
) async -> ConcurrentSaveOutcome {
    do {
        try await repository.save(state, expectedRevision: 0)
        return .success
    } catch is IntelligenceRepositoryError {
        return .staleRevision
    } catch {
        return .otherFailure
    }
}
