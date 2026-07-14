import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Prism

@Suite("Backup settings workflow")
struct BackupWorkflowTests {
    @Test("Export requires a loaded ledger and matching valid passphrases")
    func exportValidation() {
        #expect(
            BackupPassphraseRules.exportError(
                hasSnapshot: false,
                passphrase: "correct horse battery staple",
                confirmation: "correct horse battery staple"
            ) == .ledgerUnavailable
        )
        #expect(
            BackupPassphraseRules.exportError(
                hasSnapshot: true,
                passphrase: "too short",
                confirmation: "too short"
            ) == .invalidPassphrase
        )
        #expect(
            BackupPassphraseRules.exportError(
                hasSnapshot: true,
                passphrase: "correct horse battery staple",
                confirmation: "correct horse battery staples"
            ) == .passphraseMismatch
        )
        #expect(
            BackupPassphraseRules.exportError(
                hasSnapshot: true,
                passphrase: "correct horse battery staple",
                confirmation: "correct horse battery staple"
            ) == nil
        )
    }

    @Test("Only the exported Prism backup type is accepted")
    func contentType() {
        #expect(UTType.prismBackup.identifier == "com.wadesheng.prism.backup")
        #expect(PrismBackupDocument.readableContentTypes == [.prismBackup])
    }

    @Test("Decrypted payload is unavailable until explicit restore confirmation")
    func explicitConfirmation() throws {
        let payload = PrismBackupPayload(
            version: 1,
            exportedAt: Date(timeIntervalSince1970: 1_800_000_000),
            snapshot: try snapshot()
        )
        var pending = PendingBackupRestore(payload: payload)

        #expect(pending.confirmedSnapshot == nil)
        pending.confirm()
        #expect(pending.confirmedSnapshot == payload.snapshot)
    }

    @Test("Scope and error copy are explicit and never reveal secrets")
    func copyAndErrors() {
        #expect(BackupWorkflowCopy.scope.contains("账本"))
        #expect(BackupWorkflowCopy.scope.contains("周期报告历史"))
        #expect(BackupWorkflowCopy.scope.contains("行动计划历史"))
        #expect(BackupWorkflowCopy.scope.contains("账户与机构"))
        #expect(BackupWorkflowCopy.scope.contains("转账历史"))
        #expect(BackupWorkflowCopy.scope.contains("不含缓存"))
        #expect(BackupWorkflowCopy.scope.contains("API Key"))
        #expect(BackupWorkflowCopy.passphraseWarning.contains("无法找回"))
        let secret = "correct horse battery staple"
        let message = BackupWorkflowCopy.message(for: PrismBackupError.authenticationFailed)
        #expect(message.contains("口令"))
        #expect(!message.contains(secret))
    }

    @Test("Import reader accepts one regular bounded file and rejects unsafe nodes")
    func boundedFileReader() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "prism-backup-reader-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let reader = PrismBackupFileReader(maximumBytes: 16)

        let valid = root.appending(path: "valid.prismbackup")
        let validData = Data(repeating: 0x41, count: 16)
        try validData.write(to: valid)
        #expect(try reader.read(from: valid) == validData)

        let oversized = root.appending(path: "large.prismbackup")
        FileManager.default.createFile(atPath: oversized.path, contents: Data())
        let handle = try FileHandle(forWritingTo: oversized)
        try handle.truncate(atOffset: 17)
        try handle.close()
        #expect(throws: PrismBackupError.payloadTooLarge) {
            try reader.read(from: oversized)
        }

        #expect(throws: PrismBackupError.invalidEnvelope) {
            try reader.read(from: root)
        }
        let link = root.appending(path: "link.prismbackup")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: valid)
        #expect(throws: PrismBackupError.invalidEnvelope) {
            try reader.read(from: link)
        }
    }

    private func snapshot() throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: Date(timeIntervalSince1970: 1_700_000_000)
            ),
            reportingCurrency: .cny,
            revision: 1,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }
}
