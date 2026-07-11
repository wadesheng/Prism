import CryptoKit
import Foundation

public enum CSVImportTextEncoding: String, Equatable, Sendable {
    case utf8
    case utf16LittleEndian
    case utf16BigEndian
}

public enum CSVImportFileError: Error, Equatable, Sendable {
    case symbolicLink
    case notRegularFile
    case fileTooLarge(maximum: Int, actual: Int)
    case unsupportedEncoding
    case containsNUL
    case readFailed
}

public struct CSVImportFile: Equatable, Sendable {
    public let text: String
    public let fileName: String
    public let fingerprint: String
    public let encoding: CSVImportTextEncoding
    public let byteCount: Int
}

public struct CSVImportFileReader: Sendable {
    public static let defaultMaximumByteCount = 25 * 1024 * 1024

    private let maximumByteCount: Int

    public init(maximumByteCount: Int = Self.defaultMaximumByteCount) {
        self.maximumByteCount = min(
            max(0, maximumByteCount),
            Self.defaultMaximumByteCount
        )
    }

    public func read(url: URL) throws -> CSVImportFile {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .fileSizeKey
            ])
        } catch {
            throw CSVImportFileError.readFailed
        }
        guard values.isSymbolicLink != true else {
            throw CSVImportFileError.symbolicLink
        }
        guard values.isRegularFile == true else {
            throw CSVImportFileError.notRegularFile
        }
        if let size = values.fileSize, size > maximumByteCount {
            throw CSVImportFileError.fileTooLarge(
                maximum: maximumByteCount,
                actual: size
            )
        }

        let data: Data
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            data = try handle.read(upToCount: maximumByteCount + 1) ?? Data()
        } catch let error as CSVImportFileError {
            throw error
        } catch {
            throw CSVImportFileError.readFailed
        }
        guard data.count <= maximumByteCount else {
            throw CSVImportFileError.fileTooLarge(
                maximum: maximumByteCount,
                actual: data.count
            )
        }

        let decoded = try Self.decode(data)
        guard !decoded.text.unicodeScalars.contains(where: { $0.value == 0 }) else {
            throw CSVImportFileError.containsNUL
        }
        let digest = SHA256.hash(data: data)
        return CSVImportFile(
            text: decoded.text,
            fileName: url.lastPathComponent,
            fingerprint: digest.map { String(format: "%02x", $0) }.joined(),
            encoding: decoded.encoding,
            byteCount: data.count
        )
    }

    private static func decode(
        _ data: Data
    ) throws -> (text: String, encoding: CSVImportTextEncoding) {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            guard let text = String(data: data.dropFirst(3), encoding: .utf8) else {
                throw CSVImportFileError.unsupportedEncoding
            }
            return (text, .utf8)
        }
        if data.starts(with: [0xFF, 0xFE]) {
            guard let text = String(
                data: data.dropFirst(2),
                encoding: .utf16LittleEndian
            ) else {
                throw CSVImportFileError.unsupportedEncoding
            }
            return (text, .utf16LittleEndian)
        }
        if data.starts(with: [0xFE, 0xFF]) {
            guard let text = String(
                data: data.dropFirst(2),
                encoding: .utf16BigEndian
            ) else {
                throw CSVImportFileError.unsupportedEncoding
            }
            return (text, .utf16BigEndian)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw CSVImportFileError.unsupportedEncoding
        }
        return (text, .utf8)
    }
}
