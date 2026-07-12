import Darwin
import CryptoKit
import Foundation
import Testing
@testable import Prism

@_silgen_name("flock")
private func prismAdvisorReportTestFlock(_ descriptor: Int32, _ operation: Int32) -> Int32

@Suite("Encrypted latest advisor report repository")
struct EncryptedLatestAdvisorReportRepositoryTests {
    private let key = Data(repeating: 0x61, count: 32)

    @Test("Empty load and clear are idempotent and filename is fixed")
    func emptyAndClear() async throws {
        let root = temporaryRoot("advisor-report-empty")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )

        #expect(try await repository.load() == nil)
        try await repository.clear()
        try await repository.clear()
        #expect(FileManager.default.fileExists(
            atPath: root.appending(path: "advisor-latest.enc").path
        ))
        #expect(try await repository.load() == nil)
    }

    @Test("Encrypted round trip and second save replace capacity one")
    func encryptedReplacement() async throws {
        let root = temporaryRoot("advisor-report-roundtrip")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (firstInput, firstReport) = try latestAdvisorFixture()
        let secondDate = Date(timeIntervalSince1970: 1_700_000_600)
        let (secondInput, secondReport) = try latestAdvisorFixture(generatedAt: secondDate)

        try await repository.save(firstReport)
        #expect(try await repository.load()?.restore(against: firstInput) == firstReport)
        try await repository.save(secondReport)
        #expect(try await repository.load()?.restore(against: secondInput) == secondReport)

        let fileURL = root.appending(path: "advisor-latest.enc")
        let ciphertext = try Data(contentsOf: fileURL)
        let text = String(decoding: ciphertext, as: UTF8.self)
        let recognizable = [
            firstReport.conclusion.text, secondReport.conclusion.text,
            firstInput.canonicalDigest, secondInput.canonicalDigest,
            firstInput.formulaVersion, "gpt-5.6-terra", "openai.responses",
            "sourceLedgerRevision", "reportData", "metadata"
        ]
        #expect(recognizable.allSatisfy { !text.contains($0) })
        let sidecarData = try FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil
        ).reduce(into: Data()) { result, url in
            result.append(try Data(contentsOf: url))
        }
        let allStoredText = String(decoding: sidecarData, as: UTF8.self)
        #expect(recognizable.allSatisfy { !allStoredText.contains($0) })
        #expect(posixPermissions(fileURL) == 0o600)
        #expect(posixPermissions(root) == 0o700)
    }

    @Test("Wrong key tamper unknown schema and size fail closed")
    func cryptoFailures() async throws {
        let root = temporaryRoot("advisor-report-crypto")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (_, report) = try latestAdvisorFixture()
        try await repository.save(report)
        let fileURL = root.appending(path: "advisor-latest.enc")

        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.decryptionFailed) {
            _ = try await EncryptedLatestAdvisorReportRepository.open(
                storageDirectory: root,
                keyProvider: FixedAdvisorReportKeyProvider(
                    key: Data(repeating: 0x62, count: 32)
                ),
                epochAnchor: testEpochAnchor(root)
            )
        }

        var tampered = try Data(contentsOf: fileURL)
        tampered[tampered.index(before: tampered.endIndex)] ^= 0xff
        try tampered.write(to: fileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.decryptionFailed) {
            try await repository.load()
        }

        var unknown = Data("PrismAdvisorReport".utf8)
        unknown.append(contentsOf: [0, 0, 0, 2])
        unknown.append(Data(repeating: 0, count: 32))
        try unknown.write(to: fileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.unsupportedSchema(2)) {
            try await repository.load()
        }

        let boundedRoot = temporaryRoot("advisor-report-size")
        defer { try? FileManager.default.removeItem(at: boundedRoot) }
        let bounded = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: boundedRoot,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(boundedRoot),
            maximumCiphertextBytes: 8
        )
        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.stateTooLarge(maximumBytes: 8)) {
            try await bounded.save(report)
        }
    }

    @Test("Symlinks nonregular files and insecure permissions are rejected")
    func unsafeStorage() async throws {
        let root = temporaryRoot("advisor-report-unsafe")
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appending(path: "target")
        try Data("target".utf8).write(to: target)
        let reportURL = root.appending(path: "advisor-latest.enc")
        try FileManager.default.createSymbolicLink(at: reportURL, withDestinationURL: target)
        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.unsafeStorage) {
            _ = try await EncryptedLatestAdvisorReportRepository.open(
                storageDirectory: root,
                keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
            )
        }

        try FileManager.default.removeItem(at: reportURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.insecurePermissions) {
            _ = try await EncryptedLatestAdvisorReportRepository.open(
                storageDirectory: root,
                keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
            )
        }
    }

    @Test("Lock sidecar symlinks and insecure permissions fail closed")
    func unsafeLock() async throws {
        let root = temporaryRoot("advisor-report-unsafe-lock")
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let lockURL = root.appending(path: ".advisor-latest.lock")
        try Data().write(to: lockURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: lockURL.path)
        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.insecurePermissions) {
            _ = try await EncryptedLatestAdvisorReportRepository.open(
                storageDirectory: root,
                keyProvider: FixedAdvisorReportKeyProvider(key: key),
                epochAnchor: testEpochAnchor(root)
            )
        }

        try FileManager.default.removeItem(at: lockURL)
        let target = root.appending(path: "lock-target")
        try Data().write(to: target)
        try FileManager.default.createSymbolicLink(at: lockURL, withDestinationURL: target)
        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.unsafeStorage) {
            _ = try await EncryptedLatestAdvisorReportRepository.open(
                storageDirectory: root,
                keyProvider: FixedAdvisorReportKeyProvider(key: key),
                epochAnchor: testEpochAnchor(root)
            )
        }
    }

    @Test("Writer failure retains the previous authenticated report")
    func failedWriteRetainsPrior() async throws {
        let root = temporaryRoot("advisor-report-writer")
        defer { try? FileManager.default.removeItem(at: root) }
        let good = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (input, report) = try latestAdvisorFixture()
        try await good.save(report)

        let failing = try await EncryptedLatestAdvisorReportRepository.openForTesting(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root),
            writer: FailingAdvisorReportWriter()
        )
        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.storage(
            operation: "test writer", code: 5
        )) {
            try await failing.save(report)
        }
        #expect(try await good.load()?.restore(against: input) == report)
    }

    @Test("Concurrent saves allow one authenticated CAS winner")
    func concurrentSave() async throws {
        let root = temporaryRoot("advisor-report-concurrent")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let second = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (inputA, reportA) = try latestAdvisorFixture()
        let (inputB, reportB) = try latestAdvisorFixture(
            generatedAt: Date(timeIntervalSince1970: 1_700_001_000)
        )
        let anchorA = try await first.snapshot().anchor
        let anchorB = try await second.snapshot().anchor

        async let saveA = saveResult(first, reportA, expected: anchorA)
        async let saveB = saveResult(second, reportB, expected: anchorB)
        let results = await [saveA, saveB]
        #expect(results.filter(\.success).count == 1)
        #expect(results.filter { $0.error == .conflict }.count == 1)
        let result = try #require(try await first.load())
        let restoredA = try? result.restore(against: inputA)
        let restoredB = try? result.restore(against: inputB)
        #expect(restoredA == reportA || restoredB == reportB)
    }

    @Test("Clear persists an authenticated generation and stale writers cannot revive it")
    func clearGeneration() async throws {
        let root = temporaryRoot("advisor-report-clear-generation")
        defer { try? FileManager.default.removeItem(at: root) }
        let staleWriter = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let clearer = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (_, report) = try latestAdvisorFixture()
        let staleAnchor = try await staleWriter.snapshot().anchor

        try await clearer.clear()
        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.conflict) {
            try await staleWriter.save(
                StoredLatestAdvisorReport(report: report),
                expected: staleAnchor
            )
        }
        #expect(try await clearer.load() == nil)
        try await clearer.clear()
        #expect(try await clearer.load() == nil)
    }

    @Test("Clear rejects replay of an older authenticated ciphertext across reopen")
    func replayAfterClear() async throws {
        let root = temporaryRoot("advisor-report-replay")
        defer { try? FileManager.default.removeItem(at: root) }
        let anchor = testEpochAnchor(root)
        let repository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        let (_, report) = try latestAdvisorFixture()
        try await repository.save(report)
        let fileURL = root.appending(path: "advisor-latest.enc")
        let oldCiphertext = try Data(contentsOf: fileURL)
        try await repository.clear()
        try oldCiphertext.write(to: fileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)

        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.replayDetected) {
            _ = try await EncryptedLatestAdvisorReportRepository.open(
                storageDirectory: root,
                keyProvider: FixedAdvisorReportKeyProvider(key: key),
                epochAnchor: anchor
            )
        }
    }

    @Test("Open recovers an interrupted pending publish from authenticated backup")
    func interruptedPublishRecovery() async throws {
        let root = temporaryRoot("advisor-report-recovery")
        defer { try? FileManager.default.removeItem(at: root) }
        let anchor = testEpochAnchor(root)
        let repository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        let (input, report) = try latestAdvisorFixture()
        try await repository.save(report)
        let fileURL = root.appending(path: "advisor-latest.enc")
        let backupURL = root.appending(path: "advisor-latest.previous.enc")
        let oldCiphertext = try Data(contentsOf: fileURL)
        try oldCiphertext.write(to: backupURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
        let backupText = String(decoding: try Data(contentsOf: backupURL), as: UTF8.self)
        #expect(!backupText.contains(report.conclusion.text))
        #expect(!backupText.contains(input.canonicalDigest))
        #expect(posixPermissions(backupURL) == 0o600)
        let stable = try #require(try anchor.load())
        let pending = try AdvisorReportEpochToken(
            generation: stable.current!.generation + 1,
            ciphertextDigest: Data(repeating: 0x7a, count: 32)
        )
        try anchor.store(try AdvisorReportEpochState(
            current: stable.current,
            previous: stable.previous,
            commitPhase: .pending,
            pending: pending
        ))
        try Data("truncated".utf8).write(to: fileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)

        let reopened = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: anchor
        )
        #expect(try await reopened.load()?.restore(against: input) == report)
    }

    @Test("No-op writer cannot claim success and preserves the prior report")
    func noOpWriterVerification() async throws {
        let root = temporaryRoot("advisor-report-noop")
        defer { try? FileManager.default.removeItem(at: root) }
        let good = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (oldInput, oldReport) = try latestAdvisorFixture()
        try await good.save(oldReport)
        let noOp = try await EncryptedLatestAdvisorReportRepository.openForTesting(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root),
            writer: NoOpAdvisorReportWriter()
        )
        let (_, newReport) = try latestAdvisorFixture(
            generatedAt: Date(timeIntervalSince1970: 1_700_002_000)
        )

        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.writeVerificationFailed) {
            try await noOp.save(newReport)
        }
        #expect(try await good.load()?.restore(against: oldInput) == oldReport)
    }

    @Test("Truncated writer is detected before save returns")
    func truncatedWriterVerification() async throws {
        let root = temporaryRoot("advisor-report-truncate")
        defer { try? FileManager.default.removeItem(at: root) }
        let good = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (oldInput, oldReport) = try latestAdvisorFixture()
        try await good.save(oldReport)
        let repository = try await EncryptedLatestAdvisorReportRepository.openForTesting(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root),
            writer: TruncatingAdvisorReportWriter()
        )
        let (_, report) = try latestAdvisorFixture(
            generatedAt: Date(timeIntervalSince1970: 1_700_004_000)
        )

        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.writeVerificationFailed) {
            try await repository.save(report)
        }
        #expect(try await good.load()?.restore(against: oldInput) == oldReport)
    }

    @Test("Writer post-publish failure rolls back the prior authenticated report")
    func postPublishFailureRollback() async throws {
        let root = temporaryRoot("advisor-report-post-publish")
        defer { try? FileManager.default.removeItem(at: root) }
        let good = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (oldInput, oldReport) = try latestAdvisorFixture()
        try await good.save(oldReport)
        let failing = try await EncryptedLatestAdvisorReportRepository.openForTesting(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root),
            writer: PublishThenFailAdvisorReportWriter()
        )
        let (_, newReport) = try latestAdvisorFixture(
            generatedAt: Date(timeIntervalSince1970: 1_700_005_000)
        )

        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.storage(
            operation: "post publish", code: EIO
        )) { try await failing.save(newReport) }
        #expect(try await good.load()?.restore(against: oldInput) == oldReport)
    }

    @Test("Contended lock times out without modifying the report")
    func lockTimeout() async throws {
        let root = temporaryRoot("advisor-report-lock-timeout")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedLatestAdvisorReportRepository.openForTesting(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root),
            writer: SystemAdvisorReportAtomicWriter(),
            lockPolicy: AdvisorReportLockPolicy(maximumAttempts: 2, retryMicroseconds: 1_000)
        )
        let lock = try HeldAdvisorReportTestLock(root: root)
        _ = lock
        let (_, report) = try latestAdvisorFixture()

        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.lockTimeout) {
            try await repository.save(report)
        }
        #expect(!FileManager.default.fileExists(
            atPath: root.appending(path: "advisor-latest.enc").path
        ))
    }

    @Test("Cancellation interrupts bounded lock waiting without modifying the report")
    func lockCancellation() async throws {
        let root = temporaryRoot("advisor-report-lock-cancel")
        defer { try? FileManager.default.removeItem(at: root) }
        let contention = AdvisorReportLockContentionGate()
        defer { contention.release() }
        let repository = try await EncryptedLatestAdvisorReportRepository.openForTesting(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root),
            writer: SystemAdvisorReportAtomicWriter(),
            lockPolicy: AdvisorReportLockPolicy(
                maximumAttempts: 500,
                retryMicroseconds: 1_000,
                contentionObserver: { _ in contention.reachAndWaitForRelease() }
            )
        )
        let lock = try HeldAdvisorReportTestLock(root: root)
        _ = lock
        let (_, report) = try latestAdvisorFixture()
        let task = Task.detached { try await repository.save(report) }
        await contention.waitUntilReached()
        task.cancel()
        contention.release()

        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(
            atPath: root.appending(path: "advisor-latest.enc").path
        ))
    }

    @Test("Cancelled operations do not create or replace the report")
    func cancellation() async throws {
        let root = temporaryRoot("advisor-report-cancel")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (_, report) = try latestAdvisorFixture()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await repository.save(report)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try await repository.load() == nil)
    }

    @Test("Explicit rollback receipt cannot overwrite a later save on the same repository instance")
    func rollbackConflictsWithLaterSave() async throws {
        let root = temporaryRoot("advisor-report-receipt-save")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (_, reportA) = try latestAdvisorFixture()
        let (_, reportB) = try latestAdvisorFixture(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        let receiptA = try await repository.save(reportA)
        _ = try await repository.save(reportB)

        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.conflict) {
            try await repository.rollback(expected: receiptA, restoring: nil)
        }
        #expect(try await repository.load()?.metadata.reportDigest == StoredLatestAdvisorReport(report: reportB).metadata.reportDigest)
    }

    @Test("Explicit rollback receipt cannot revive a report after a later clear")
    func rollbackConflictsWithLaterClear() async throws {
        let root = temporaryRoot("advisor-report-receipt-clear")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (_, report) = try latestAdvisorFixture()
        let receipt = try await repository.save(report)
        try await repository.clear()

        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.conflict) {
            try await repository.rollback(
                expected: receipt,
                restoring: try StoredLatestAdvisorReport(report: report)
            )
        }
        #expect(try await repository.load() == nil)
    }

    @Test("Matching receipt atomically restores the previous envelope or tombstone")
    func matchingReceiptRollsBack() async throws {
        let root = temporaryRoot("advisor-report-receipt-match")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (_, previousReport) = try latestAdvisorFixture()
        let previous = try StoredLatestAdvisorReport(report: previousReport)
        let (_, invalidReport) = try latestAdvisorFixture(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        _ = try await repository.save(previous)
        let restoreReceipt = try await repository.save(invalidReport)
        try await repository.rollback(expected: restoreReceipt, restoring: previous)
        #expect(try await repository.load()?.metadata.reportDigest == previous.metadata.reportDigest)

        try await repository.clear()
        let clearReceipt = try await repository.save(invalidReport)
        try await repository.rollback(expected: clearReceipt, restoring: nil)
        #expect(try await repository.load() == nil)
    }

    @Test("A forged receipt is rejected by authenticated current-state identity")
    func forgedReceiptFailsClosed() async throws {
        let root = temporaryRoot("advisor-report-receipt-forged")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (_, report) = try latestAdvisorFixture()
        let stored = try StoredLatestAdvisorReport(report: report)
        let receipt = try await repository.save(stored)
        let forged = AdvisorReportWriteReceipt(
            storageIdentity: receipt.storageIdentity,
            beforeGeneration: receipt.beforeGeneration,
            beforeCiphertextDigest: receipt.beforeCiphertextDigest,
            previousEnvelopeDigest: receipt.previousEnvelopeDigest,
            afterGeneration: receipt.afterGeneration,
            afterCiphertextDigest: receipt.afterCiphertextDigest,
            authenticationCode: Data(repeating: 0x41, count: receipt.authenticationCode.count)
        )

        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.conflict) {
            try await repository.rollback(expected: forged, restoring: nil)
        }
        #expect(try await repository.load()?.metadata.reportDigest == stored.metadata.reportDigest)
    }

    @Test("Read anchors and write receipts are bound to one storage namespace")
    func capabilitiesRejectCrossRepositoryReplay() async throws {
        let rootA = temporaryRoot("advisor-capability-a")
        let rootB = temporaryRoot("advisor-capability-b")
        defer {
            try? FileManager.default.removeItem(at: rootA)
            try? FileManager.default.removeItem(at: rootB)
        }
        let repositoryA = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: rootA,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(rootA)
        )
        let repositoryB = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: rootB,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(rootB)
        )
        let (_, report) = try latestAdvisorFixture()
        let stored = try StoredLatestAdvisorReport(report: report)
        let snapshotA = try await repositoryA.snapshot()
        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.conflict) {
            try await repositoryB.save(stored, expected: snapshotA.anchor)
        }

        let receiptA = try await repositoryA.save(stored, expected: snapshotA.anchor)
        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.conflict) {
            try await repositoryB.rollback(expected: receiptA, restoring: nil)
        }
        #expect(try await repositoryB.load() == nil)
    }

    @Test("Write receipt rejects a different previous envelope")
    func receiptBindsPreviousEnvelope() async throws {
        let root = temporaryRoot("advisor-capability-previous")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root,
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (_, previousReport) = try latestAdvisorFixture()
        let previous = try StoredLatestAdvisorReport(report: previousReport)
        let (_, invalidReport) = try latestAdvisorFixture(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        let invalid = try StoredLatestAdvisorReport(report: invalidReport)
        let (_, wrongReport) = try latestAdvisorFixture(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_200)
        )
        let wrong = try StoredLatestAdvisorReport(report: wrongReport)
        _ = try await repository.save(previous)
        let receipt = try await repository.save(invalid)

        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.conflict) {
            try await repository.rollback(expected: receipt, restoring: wrong)
        }
        #expect(try await repository.load()?.metadata.reportDigest == invalid.metadata.reportDigest)
    }

    @Test("Receipt binds the complete previous envelope, not only reportData digest")
    func receiptRejectsMetadataTamper() async throws {
        let root = temporaryRoot("advisor-capability-envelope")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root, keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let (_, previousReport) = try latestAdvisorFixture()
        let previous = try StoredLatestAdvisorReport(report: previousReport)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(previous)) as? [String: Any])
        var metadata = object["metadata"] as! [String: Any]
        metadata["inputDigest"] = String(repeating: "f", count: 64)
        object["metadata"] = metadata
        let tampered = try JSONDecoder().decode(
            StoredLatestAdvisorReport.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
        let (_, invalidReport) = try latestAdvisorFixture(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        let invalid = try StoredLatestAdvisorReport(report: invalidReport)
        _ = try await repository.save(previous)
        let receipt = try await repository.save(invalid)

        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.conflict) {
            try await repository.rollback(expected: receipt, restoring: tampered)
        }
        #expect(try await repository.load()?.metadata.reportDigest == invalid.metadata.reportDigest)
    }

    @Test("Raw encryption key cannot authenticate the capability HMAC domain")
    func capabilityKeyIsDomainSeparated() async throws {
        let root = temporaryRoot("advisor-capability-domain")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: root, keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: testEpochAnchor(root)
        )
        let snapshot = try await repository.snapshot()
        let anchor = snapshot.anchor
        let hex = anchor.ciphertextDigest?.map { String(format: "%02x", $0) }.joined() ?? "-"
        let fields = [
            "prism.advisor.repository.capability.v1", "read", anchor.storageIdentity,
            String(anchor.generation), hex, anchor.previousEnvelopeDigest ?? "-", "-1", "-"
        ]
        let rawKeyMAC = Data(HMAC<SHA256>.authenticationCode(
            for: Data(fields.joined(separator: "\u{1f}").utf8),
            using: SymmetricKey(data: key)
        ))
        let forged = AdvisorReportReadAnchor(
            storageIdentity: anchor.storageIdentity, generation: anchor.generation,
            ciphertextDigest: anchor.ciphertextDigest,
            previousEnvelopeDigest: anchor.previousEnvelopeDigest,
            authenticationCode: rawKeyMAC
        )
        let (_, report) = try latestAdvisorFixture()
        await #expect(throws: EncryptedLatestAdvisorReportRepositoryError.conflict) {
            try await repository.save(
                StoredLatestAdvisorReport(report: report), expected: forged
            )
        }
        #expect(try await repository.load() == nil)
    }
}

private final class AdvisorReportLockContentionGate: @unchecked Sendable {
    private let condition = NSCondition()
    private var reached = false
    private var released = false
    private var reachedContinuation: CheckedContinuation<Void, Never>?

    func reachAndWaitForRelease() {
        condition.lock()
        reached = true
        let continuation = reachedContinuation
        reachedContinuation = nil
        condition.unlock()
        continuation?.resume()

        condition.lock()
        while !released { condition.wait() }
        condition.unlock()
    }

    func waitUntilReached() async {
        await withCheckedContinuation { continuation in
            condition.lock()
            if reached {
                condition.unlock()
                continuation.resume()
            } else {
                reachedContinuation = continuation
                condition.unlock()
            }
        }
    }

    func release() {
        condition.lock()
        released = true
        condition.broadcast()
        condition.unlock()
    }
}

private struct AdvisorSaveResult: Sendable {
    let success: Bool
    let error: EncryptedLatestAdvisorReportRepositoryError?
}

private func saveResult(
    _ repository: EncryptedLatestAdvisorReportRepository,
    _ report: AdvisorReport,
    expected anchor: AdvisorReportReadAnchor? = nil
) async -> AdvisorSaveResult {
    do {
        if let anchor {
            try await repository.save(
                StoredLatestAdvisorReport(report: report),
                expected: anchor
            )
        } else {
            try await repository.save(report)
        }
        return AdvisorSaveResult(success: true, error: nil)
    } catch let error as EncryptedLatestAdvisorReportRepositoryError {
        return AdvisorSaveResult(success: false, error: error)
    } catch {
        return AdvisorSaveResult(success: false, error: nil)
    }
}

private struct FailingAdvisorReportWriter: AdvisorReportAtomicWriting {
    func write(_ data: Data, to url: URL) throws {
        throw EncryptedLatestAdvisorReportRepositoryError.storage(operation: "test writer", code: 5)
    }
}

private struct NoOpAdvisorReportWriter: AdvisorReportAtomicWriting {
    func write(_ data: Data, to url: URL) throws {}
}

private struct TruncatingAdvisorReportWriter: AdvisorReportAtomicWriting {
    func write(_ data: Data, to url: URL) throws {
        try data.prefix(8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

private struct PublishThenFailAdvisorReportWriter: AdvisorReportAtomicWriting {
    func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        throw EncryptedLatestAdvisorReportRepositoryError.storage(operation: "post publish", code: EIO)
    }
}

private final class HeldAdvisorReportTestLock {
    private let descriptor: Int32
    init(root: URL) throws {
        let path = root.appending(path: ".advisor-latest.lock").path
        descriptor = Darwin.open(path, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard descriptor >= 0, prismAdvisorReportTestFlock(descriptor, LOCK_EX) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
    deinit {
        _ = prismAdvisorReportTestFlock(descriptor, LOCK_UN)
        Darwin.close(descriptor)
    }
}

private final class AdvisorReportTestAnchorRegistry: @unchecked Sendable {
    static let shared = AdvisorReportTestAnchorRegistry()
    private let lock = NSLock()
    private var anchors: [String: InMemoryAdvisorReportEpochAnchor] = [:]
    func anchor(for root: URL) -> InMemoryAdvisorReportEpochAnchor {
        lock.withLock {
            if let value = anchors[root.path] { return value }
            let value = InMemoryAdvisorReportEpochAnchor()
            anchors[root.path] = value
            return value
        }
    }
}

private func testEpochAnchor(_ root: URL) -> InMemoryAdvisorReportEpochAnchor {
    AdvisorReportTestAnchorRegistry.shared.anchor(for: root)
}
