import Foundation
import Testing
@testable import Prism

@Suite("Development file key provider")
struct DevelopmentFileKeyProviderTests {
    @Test("Creates and reopens one owner-only random key")
    func createsAndReopensKey() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileURL = root.appending(path: "DevelopmentKeys/ledger.key")
        let expected = Data(repeating: 0x41, count: 32)
        let provider = DevelopmentFileKeyProvider(
            fileURL: fileURL,
            randomBytes: { _ in expected }
        )

        #expect(try provider.key() == expected)
        #expect(try provider.key() == expected)
        #expect(permissions(at: fileURL) == 0o600)
        #expect(permissions(at: fileURL.deletingLastPathComponent()) == 0o700)
    }

    @Test("Missing existing key fails without generating a replacement")
    func missingDoesNotRegenerate() {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let provider = DevelopmentFileKeyProvider(
            fileURL: root.appending(path: "DevelopmentKeys/ledger.key"),
            createIfMissing: false,
            randomBytes: { _ in Data(repeating: 0x42, count: 32) }
        )

        #expect(throws: DevelopmentFileKeyProviderError.missing) {
            try provider.key()
        }
    }

    @Test("Malformed, writable, and symbolic-link keys fail closed")
    func unsafeFilesFailClosed() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appending(path: "DevelopmentKeys", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let malformed = directory.appending(path: "malformed.key")
        try Data(repeating: 0x43, count: 31).write(to: malformed)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: malformed.path)
        #expect(throws: DevelopmentFileKeyProviderError.malformed) {
            try DevelopmentFileKeyProvider(fileURL: malformed).key()
        }

        let writable = directory.appending(path: "writable.key")
        try Data(repeating: 0x44, count: 32).write(to: writable)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: writable.path)
        #expect(throws: DevelopmentFileKeyProviderError.insecurePermissions) {
            try DevelopmentFileKeyProvider(fileURL: writable).key()
        }

        let target = directory.appending(path: "target.key")
        try Data(repeating: 0x45, count: 32).write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        let link = directory.appending(path: "link.key")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(throws: DevelopmentFileKeyProviderError.unsafeFile) {
            try DevelopmentFileKeyProvider(fileURL: link).key()
        }
    }

    @Test("Concurrent first creation preserves one winning key")
    func concurrentCreationHasOneWinner() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileURL = root.appending(path: "DevelopmentKeys/ledger.key")
        let first = DevelopmentFileKeyProvider(
            fileURL: fileURL,
            randomBytes: { _ in Data(repeating: 0x51, count: 32) }
        )
        let second = DevelopmentFileKeyProvider(
            fileURL: fileURL,
            randomBytes: { _ in Data(repeating: 0x52, count: 32) }
        )

        async let firstKey = Task.detached { try first.key() }.value
        async let secondKey = Task.detached { try second.key() }.value
        let results = try await [firstKey, secondKey]

        #expect(results[0] == results[1])
        #expect(results[0] == Data(repeating: 0x51, count: 32)
            || results[0] == Data(repeating: 0x52, count: 32))
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "prism-development-key-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private func permissions(at url: URL) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }
}
