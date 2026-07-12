import Darwin
import Foundation
import Security

@_silgen_name("flock")
private func prismDevelopmentKeyFileLock(
    _ descriptor: Int32,
    _ operation: Int32
) -> Int32

enum DevelopmentFileKeyProviderError: Error, Equatable, Sendable {
    case missing
    case malformed
    case insecurePermissions
    case unsafeFile
    case storage(Int32)
    case randomGenerationFailed(Int32)
}

struct DevelopmentFileKeyProvider:
    LedgerKeyProvider,
    MarketCacheKeyProvider,
    IntelligenceCacheKeyProvider,
    Sendable
{
    private let fileURL: URL
    private let createIfMissing: Bool
    private let randomBytes: @Sendable (Int) throws -> Data

    init(
        fileURL: URL,
        createIfMissing: Bool = true,
        randomBytes: @escaping @Sendable (Int) throws -> Data = Self.secureRandomBytes
    ) {
        self.fileURL = fileURL
        self.createIfMissing = createIfMissing
        self.randomBytes = randomBytes
    }

    func key() throws -> Data {
        do {
            return try readKey()
        } catch DevelopmentFileKeyProviderError.missing {
            guard createIfMissing else { throw DevelopmentFileKeyProviderError.missing }
        }

        let storageRoot = fileURL.deletingLastPathComponent().deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: storageRoot.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw DevelopmentFileKeyProviderError.storage(errno)
        }
        try ensureSecureDirectory(storageRoot)
        try ensureSecureDirectory(fileURL.deletingLastPathComponent())
        let lock = try DevelopmentKeyCreationLock(
            path: storageRoot.appendingPathComponent(
                ".development-keys.lock"
            ).path
        )
        return try withExtendedLifetime(lock) {
            do {
                return try readKey()
            } catch DevelopmentFileKeyProviderError.missing {
                let generated = try validated(randomBytes(32))
                do {
                    try createKeyExclusively(generated)
                    return generated
                } catch DevelopmentFileKeyProviderError.storage(let code)
                    where code == EEXIST {
                    return try readKey()
                }
            }
        }
    }

    private func readKey() throws -> Data {
        let descriptor = open(fileURL.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno == ENOENT { throw DevelopmentFileKeyProviderError.missing }
            if errno == ELOOP { throw DevelopmentFileKeyProviderError.unsafeFile }
            throw DevelopmentFileKeyProviderError.storage(errno)
        }
        defer { close(descriptor) }

        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            throw DevelopmentFileKeyProviderError.storage(errno)
        }
        guard status.st_mode & S_IFMT == S_IFREG, status.st_uid == getuid() else {
            throw DevelopmentFileKeyProviderError.unsafeFile
        }
        guard status.st_mode & 0o777 == 0o600 else {
            throw DevelopmentFileKeyProviderError.insecurePermissions
        }
        guard status.st_size == 32 else { throw DevelopmentFileKeyProviderError.malformed }

        var data = Data(count: 32)
        try data.withUnsafeMutableBytes { buffer in
            guard let baseAddress = buffer.baseAddress else {
                throw DevelopmentFileKeyProviderError.malformed
            }
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.read(
                    descriptor,
                    baseAddress.advanced(by: offset),
                    buffer.count - offset
                )
                if count > 0 {
                    offset += count
                } else if count == 0 {
                    throw DevelopmentFileKeyProviderError.malformed
                } else if errno != EINTR {
                    throw DevelopmentFileKeyProviderError.storage(errno)
                }
            }
        }
        return data
    }

    private func ensureSecureDirectory(_ directoryURL: URL) throws {
        if mkdir(directoryURL.path, 0o700) != 0, errno != EEXIST {
            throw DevelopmentFileKeyProviderError.storage(errno)
        }
        var status = stat()
        guard lstat(directoryURL.path, &status) == 0 else {
            throw DevelopmentFileKeyProviderError.storage(errno)
        }
        guard status.st_mode & S_IFMT == S_IFDIR, status.st_uid == getuid() else {
            throw DevelopmentFileKeyProviderError.unsafeFile
        }
        guard status.st_mode & 0o777 == 0o700 else {
            throw DevelopmentFileKeyProviderError.insecurePermissions
        }
    }

    private func createKeyExclusively(_ data: Data) throws {
        let descriptor = open(
            fileURL.path,
            O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
            S_IRUSR | S_IWUSR
        )
        guard descriptor >= 0 else { throw DevelopmentFileKeyProviderError.storage(errno) }
        var shouldRemove = true
        defer {
            close(descriptor)
            if shouldRemove { unlink(fileURL.path) }
        }
        try data.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else {
                throw DevelopmentFileKeyProviderError.malformed
            }
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(
                    descriptor,
                    baseAddress.advanced(by: offset),
                    buffer.count - offset
                )
                if count > 0 {
                    offset += count
                } else if count == 0 {
                    throw DevelopmentFileKeyProviderError.storage(EIO)
                } else if errno != EINTR {
                    throw DevelopmentFileKeyProviderError.storage(errno)
                }
            }
        }
        guard fsync(descriptor) == 0 else {
            throw DevelopmentFileKeyProviderError.storage(errno)
        }
        shouldRemove = false
    }

    private func validated(_ data: Data) throws -> Data {
        guard data.count == 32 else { throw DevelopmentFileKeyProviderError.malformed }
        return data
    }

    private static func secureRandomBytes(count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, baseAddress)
        }
        guard status == errSecSuccess else {
            throw DevelopmentFileKeyProviderError.randomGenerationFailed(status)
        }
        return data
    }
}

private final class DevelopmentKeyCreationLock {
    private let descriptor: Int32

    init(path: String) throws {
        let opened = Darwin.open(
            path,
            O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC,
            S_IRUSR | S_IWUSR
        )
        guard opened >= 0 else {
            throw DevelopmentFileKeyProviderError.storage(errno)
        }
        guard Darwin.fchmod(opened, S_IRUSR | S_IWUSR) == 0 else {
            let code = errno
            Darwin.close(opened)
            throw DevelopmentFileKeyProviderError.storage(code)
        }
        guard prismDevelopmentKeyFileLock(opened, LOCK_EX) == 0 else {
            let code = errno
            Darwin.close(opened)
            throw DevelopmentFileKeyProviderError.storage(code)
        }
        descriptor = opened
    }

    deinit {
        _ = prismDevelopmentKeyFileLock(descriptor, LOCK_UN)
        Darwin.close(descriptor)
    }
}
