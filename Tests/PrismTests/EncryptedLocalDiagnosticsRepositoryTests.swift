import Darwin
import Foundation
import Testing
@testable import Prism

@Suite("Encrypted local diagnostics repository")
struct EncryptedLocalDiagnosticsRepositoryTests {
    private let key = Data(repeating: 0x6d, count: 32)
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("Missing history stays absent until save, then reopens without plaintext")
    func saveReopenAndPermissions() async throws {
        let location = temporaryLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let repository = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: location.file,
            keyManager: FixedLocalDiagnosticsKeyManager(key: key)
        )

        #expect(try await repository.load() == nil)
        #expect(!FileManager.default.fileExists(atPath: location.file.path))
        let history = try makeHistory(revision: 0)
        try await repository.save(history, expectedRevision: nil)
        #expect(try await repository.load() == history)

        let ciphertext = try Data(contentsOf: location.file)
        #expect(!ciphertext.contains(Data("backup_created".utf8)))
        #expect(permissions(at: location.file) == 0o600)
        #expect(permissions(at: location.directory) == 0o700)

        let reopened = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: location.file,
            keyManager: FixedLocalDiagnosticsKeyManager(key: key)
        )
        #expect(try await reopened.load() == history)
    }

    @Test("Wrong keys, tampering, and truncation fail closed")
    func authenticationFailures() async throws {
        let location = temporaryLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let repository = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: location.file,
            keyManager: FixedLocalDiagnosticsKeyManager(key: key)
        )
        try await repository.save(makeHistory(revision: 0), expectedRevision: nil)

        let wrongKey = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: location.file,
            keyManager: FixedLocalDiagnosticsKeyManager(
                key: Data(repeating: 0x11, count: 32)
            )
        )
        await #expect(throws: EncryptedLocalDiagnosticsRepositoryError.decryptionFailed) {
            try await wrongKey.load()
        }

        var tampered = try Data(contentsOf: location.file)
        tampered[tampered.index(before: tampered.endIndex)] ^= 1
        try tampered.write(to: location.file)
        await #expect(throws: EncryptedLocalDiagnosticsRepositoryError.decryptionFailed) {
            try await repository.load()
        }

        try Data("short".utf8).write(to: location.file)
        await #expect(throws: EncryptedLocalDiagnosticsRepositoryError.corruptState) {
            try await repository.load()
        }
    }

    @Test("Schema and ciphertext bounds are checked before decoding")
    func schemaAndBounds() async throws {
        let location = temporaryLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let repository = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: location.file,
            keyManager: FixedLocalDiagnosticsKeyManager(key: key),
            maximumCiphertextBytes: 1_024
        )
        try await repository.save(makeHistory(revision: 0), expectedRevision: nil)
        var unsupported = try Data(contentsOf: location.file)
        let versionOffset = Data("PrismDiagnostics".utf8).count
        unsupported[versionOffset + 3] = 2
        try unsupported.write(to: location.file)
        await #expect(
            throws: EncryptedLocalDiagnosticsRepositoryError.unsupportedSchema(2)
        ) {
            try await repository.load()
        }

        try Data(repeating: 0x5a, count: 1_100).write(to: location.file)
        await #expect(
            throws: EncryptedLocalDiagnosticsRepositoryError.stateTooLarge(
                maximumBytes: 1_024
            )
        ) {
            try await repository.load()
        }
    }

    @Test("CAS and failed atomic writes preserve prior authenticated state")
    func revisionAndAtomicity() async throws {
        let location = temporaryLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let initial = try makeHistory(revision: 0)
        let repository = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: location.file,
            keyManager: FixedLocalDiagnosticsKeyManager(key: key)
        )
        try await repository.save(initial, expectedRevision: nil)
        await #expect(
            throws: LocalDiagnosticsRepositoryError.staleRevision(
                current: 0,
                attempted: nil
            )
        ) {
            try await repository.save(initial, expectedRevision: nil)
        }

        let failing = try EncryptedLocalDiagnosticsRepository.openForTesting(
            fileURL: location.file,
            keyManager: FixedLocalDiagnosticsKeyManager(key: key),
            writer: FailingDiagnosticsWriter()
        )
        await #expect(
            throws: EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "injected diagnostics write",
                code: EIO
            )
        ) {
            try await failing.save(try makeHistory(revision: 1), expectedRevision: 0)
        }
        #expect(try await repository.load() == initial)
    }

    @Test("A disappeared atomic write is never published from memory")
    func disappearingWrite() async throws {
        let location = temporaryLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let repository = try EncryptedLocalDiagnosticsRepository.openForTesting(
            fileURL: location.file,
            keyManager: FixedLocalDiagnosticsKeyManager(key: key),
            writer: RemovingDiagnosticsWriter()
        )

        await #expect(
            throws: EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "verify diagnostics write",
                code: EIO
            )
        ) {
            try await repository.save(try makeHistory(revision: 0), expectedRevision: nil)
        }
        #expect(try await repository.load() == nil)
    }

    @Test("Concurrent repositories allow exactly one CAS winner")
    func crossInstanceCAS() async throws {
        let location = temporaryLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let first = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: location.file,
            keyManager: FixedLocalDiagnosticsKeyManager(key: key)
        )
        let second = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: location.file,
            keyManager: FixedLocalDiagnosticsKeyManager(key: key)
        )
        let proposed = try makeHistory(revision: 0)

        async let firstOutcome = saveOutcome(first, proposed)
        async let secondOutcome = saveOutcome(second, proposed)
        let outcomes = await [firstOutcome, secondOutcome]

        #expect(outcomes.filter { $0 == .success }.count == 1)
        #expect(outcomes.filter { $0 == .stale }.count == 1)
    }

    @Test("Clear is exact, idempotent, and repository remains reusable")
    func clearAndReuse() async throws {
        let location = temporaryLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let sibling = location.directory.appendingPathComponent("keep.txt")
        let repository = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: location.file,
            keyManager: FixedLocalDiagnosticsKeyManager(key: key)
        )
        try await repository.save(makeHistory(revision: 0), expectedRevision: nil)
        try Data("safe".utf8).write(to: sibling)

        try await repository.clear()
        try await repository.clear()
        #expect(!FileManager.default.fileExists(atPath: location.file.path))
        #expect(try Data(contentsOf: sibling) == Data("safe".utf8))
        #expect(try await repository.load() == nil)

        let replacement = try makeHistory(revision: 0, event: .ledgerOpened)
        try await repository.save(replacement, expectedRevision: nil)
        #expect(try await repository.load() == replacement)
    }

    @Test("Existing ciphertext with a missing key is never replaced")
    func missingKeyDoesNotReplaceCiphertext() async throws {
        let location = temporaryLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let writer = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: location.file,
            keyManager: FixedLocalDiagnosticsKeyManager(key: key)
        )
        try await writer.save(makeHistory(revision: 0), expectedRevision: nil)
        let original = try Data(contentsOf: location.file)

        await #expect(throws: LocalDiagnosticsKeyProviderError.missing) {
            _ = try await EncryptedLocalDiagnosticsRepository.open(
                fileURL: location.file,
                keyManager: MissingDiagnosticsKeyManager()
            )
        }
        #expect(try Data(contentsOf: location.file) == original)
    }

    @Test("Storage directory symlinks are rejected before any diagnostic write")
    func symlinkDirectoryRejected() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-diagnostics-link-\(UUID().uuidString)")
        let target = root.appendingPathComponent("target", isDirectory: true)
        let linked = root.appendingPathComponent("linked", isDirectory: true)
        try FileManager.default.createDirectory(
            at: target,
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: target)
        defer { try? FileManager.default.removeItem(at: root) }

        await #expect(throws: EncryptedLocalDiagnosticsRepositoryError.unsafeStorage) {
            _ = try await EncryptedLocalDiagnosticsRepository.open(
                fileURL: linked.appendingPathComponent("diagnostics.enc"),
                keyManager: FixedLocalDiagnosticsKeyManager(key: key)
            )
        }
        #expect(!FileManager.default.fileExists(
            atPath: target.appendingPathComponent("diagnostics.enc").path
        ))
    }

    @Test("Key rotation invalidates repositories that cached the previous key")
    func rotationInvalidatesOldInstances() async throws {
        let location = temporaryLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let keys = RotatingDiagnosticsKeyManager(initial: key)
        let clearing = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: location.file,
            keyManager: keys
        )
        let stale = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: location.file,
            keyManager: keys
        )
        try await clearing.save(makeHistory(revision: 0), expectedRevision: nil)

        try await clearing.clearAndDeleteKey { try keys.deleteKey() }
        _ = try keys.key()

        await #expect(throws: LocalDiagnosticsRepositoryError.staleGeneration) {
            try await stale.save(try makeHistory(revision: 0), expectedRevision: nil)
        }
        let replacement = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: location.file,
            keyManager: keys
        )
        try await replacement.save(makeHistory(revision: 0), expectedRevision: nil)
        #expect(try await replacement.load()?.revision == 0)
    }

    @Test("Opening cannot pair an old key with the generation created by rotation")
    func openingAndRotationShareOneCriticalSection() async throws {
        let location = temporaryLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let keys = SignallingRotatingDiagnosticsKeyManager(initial: key)
        let clearing = try await EncryptedLocalDiagnosticsRepository.open(
            fileURL: location.file,
            keyManager: keys
        )
        try await clearing.save(makeHistory(revision: 0), expectedRevision: nil)
        let gate = GatedDiagnosticsKeyManager(base: keys)

        let opening = Task.detached {
            try await EncryptedLocalDiagnosticsRepository.open(
                fileURL: location.file,
                keyManager: gate
            )
        }
        await gate.waitUntilKeyWasRead()
        let rotation = Task {
            try await clearing.clearAndDeleteKey { try keys.deleteKey() }
        }

        let deletedBeforeRelease = await keys.waitForDeletion(timeout: 0.1)
        #expect(!deletedBeforeRelease)
        gate.releaseKeyRead()
        let repositoryOpenedDuringRotation = try await opening.value
        try await rotation.value

        await #expect(throws: LocalDiagnosticsRepositoryError.staleGeneration) {
            try await repositoryOpenedDuringRotation.save(
                try makeHistory(revision: 0),
                expectedRevision: nil
            )
        }
    }

    private func makeHistory(
        revision: Int,
        event: LocalDiagnosticEventCode = .backupCreated
    ) throws -> LocalDiagnosticsHistory {
        try LocalDiagnosticsHistory(
            revision: revision,
            records: [try LocalDiagnosticRecord(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                occurredAt: now,
                eventCode: event,
                result: .succeeded,
                failure: nil,
                appVersion: "1.0.0"
            )]
        )
    }

    private func temporaryLocation() -> (directory: URL, file: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-diagnostics-\(UUID().uuidString)", isDirectory: true)
        return (directory, directory.appendingPathComponent("diagnostics.enc"))
    }

    private func permissions(at url: URL) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    private func saveOutcome(
        _ repository: EncryptedLocalDiagnosticsRepository,
        _ history: LocalDiagnosticsHistory
    ) async -> DiagnosticsSaveOutcome {
        do {
            try await repository.save(history, expectedRevision: nil)
            return .success
        } catch LocalDiagnosticsRepositoryError.staleRevision {
            return .stale
        } catch {
            return .other
        }
    }
}

private enum DiagnosticsSaveOutcome: Equatable {
    case success
    case stale
    case other
}

private struct MissingDiagnosticsKeyManager: LocalDiagnosticsKeyManaging {
    func key() throws -> Data { throw LocalDiagnosticsKeyProviderError.missing }
    func deleteKey() throws {}
}

private final class RotatingDiagnosticsKeyManager: LocalDiagnosticsKeyManaging, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Data?

    init(initial: Data) { stored = initial }

    func key() throws -> Data {
        lock.withLock {
            if let stored { return stored }
            let replacement = Data(repeating: 0x7e, count: 32)
            stored = replacement
            return replacement
        }
    }

    func deleteKey() throws { lock.withLock { stored = nil } }
}

private final class SignallingRotatingDiagnosticsKeyManager:
    LocalDiagnosticsKeyManaging, @unchecked Sendable
{
    private let lock = NSLock()
    private var stored: Data?
    private var deleted = false

    init(initial: Data) { stored = initial }

    func key() throws -> Data {
        lock.withLock {
            if let stored { return stored }
            let replacement = Data(repeating: 0x5c, count: 32)
            stored = replacement
            return replacement
        }
    }

    func deleteKey() throws {
        lock.withLock { stored = nil }
        lock.withLock { deleted = true }
    }

    func waitForDeletion(timeout: TimeInterval) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(timeout)
        while ContinuousClock.now < deadline {
            if lock.withLock({ deleted }) { return true }
            await Task.yield()
        }
        return lock.withLock { deleted }
    }
}

private final class GatedDiagnosticsKeyManager: LocalDiagnosticsKeyManaging, @unchecked Sendable {
    private let base: SignallingRotatingDiagnosticsKeyManager
    private let lock = NSLock()
    private var didRead = false
    private let mayReturn = DispatchSemaphore(value: 0)

    init(base: SignallingRotatingDiagnosticsKeyManager) { self.base = base }

    func key() throws -> Data {
        let key = try base.key()
        lock.withLock { didRead = true }
        mayReturn.wait()
        return key
    }

    func deleteKey() throws { try base.deleteKey() }

    func waitUntilKeyWasRead() async {
        while !lock.withLock({ didRead }) { await Task.yield() }
    }

    func releaseKeyRead() { mayReturn.signal() }
}

private struct FailingDiagnosticsWriter: LocalDiagnosticsAtomicWriting {
    func write(_ data: Data, to url: URL) throws {
        throw EncryptedLocalDiagnosticsRepositoryError.storage(
            operation: "injected diagnostics write",
            code: EIO
        )
    }
}

private struct RemovingDiagnosticsWriter: LocalDiagnosticsAtomicWriting {
    func write(_ data: Data, to url: URL) throws {
        try SystemLocalDiagnosticsAtomicWriter().write(data, to: url)
        try FileManager.default.removeItem(at: url)
    }
}
