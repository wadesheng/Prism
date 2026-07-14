import Foundation
import Testing
@testable import Prism

@Suite("Asset import file workflow")
struct AssetImportWorkflowTests {
    @Test("Reader decodes UTF-8 and UTF-16 BOM files without retaining paths")
    func supportedEncodings() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let text = "name,currency\n现金,CNY"
        let utf16LittleEndian = try #require(text.data(using: .utf16LittleEndian))
        let utf16BigEndian = try #require(text.data(using: .utf16BigEndian))
        let fixtures: [(String, Data, CSVImportTextEncoding)] = [
            ("utf8.csv", Data(text.utf8), .utf8),
            ("utf8-bom.csv", Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8), .utf8),
            ("utf16le.csv", Data([0xFF, 0xFE]) + utf16LittleEndian, .utf16LittleEndian),
            ("utf16be.csv", Data([0xFE, 0xFF]) + utf16BigEndian, .utf16BigEndian)
        ]

        for (name, bytes, encoding) in fixtures {
            let url = directory.appendingPathComponent(name)
            try bytes.write(to: url)
            let file = try CSVImportFileReader().read(url: url)
            #expect(file.fileName == name)
            #expect(file.text == text)
            #expect(file.encoding == encoding)
            #expect(file.fingerprint.count == 64)
        }
    }

    @Test("Reader rejects oversized, invalid, NUL-bearing and symbolic-link inputs")
    func rejectsUnsafeFiles() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("target.csv")
        try Data("ok".utf8).write(to: target)
        let link = directory.appendingPathComponent("linked.csv")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(throws: CSVImportFileError.symbolicLink) {
            try CSVImportFileReader().read(url: link)
        }

        let oversized = directory.appendingPathComponent("large.csv")
        try Data(repeating: 0x61, count: 5).write(to: oversized)
        #expect(throws: CSVImportFileError.fileTooLarge(maximum: 4, actual: 5)) {
            try CSVImportFileReader(maximumByteCount: 4).read(url: oversized)
        }

        let invalid = directory.appendingPathComponent("invalid.csv")
        try Data([0xFF, 0xFF, 0x00]).write(to: invalid)
        #expect(throws: CSVImportFileError.unsupportedEncoding) {
            try CSVImportFileReader().read(url: invalid)
        }

        let nul = directory.appendingPathComponent("nul.csv")
        try Data([0x61, 0x00, 0x62]).write(to: nul)
        #expect(throws: CSVImportFileError.containsNUL) {
            try CSVImportFileReader().read(url: nul)
        }
    }

    @Test("Error export uses UTF-8 CSV escaping and stable labels")
    func errorExportEscapesCSV() throws {
        let document = ImportErrorDocument(rows: [
            InvalidImportRow(
                sourceRow: 2,
                rawFields: ["Fund, A", "said \"hello\""],
                errors: [.missingValue(field: "currency")]
            )
        ])
        let text = try #require(String(data: document.data, encoding: .utf8))

        #expect(text.hasPrefix("sourceRow,errors,rawFields\r\n"))
        #expect(text.contains("\"2\",\"缺少 currency\",\"Fund, A | said \"\"hello\"\"\""))
    }

    @Test("Account matching errors remain explicit in the exported row list")
    func accountErrorsExport() throws {
        let document = ImportErrorDocument(rows: [
            InvalidImportRow(
                sourceRow: 3,
                rawFields: ["Cash", "Unknown Account"],
                errors: [.unknownAccountName("Unknown Account")]
            ),
            InvalidImportRow(
                sourceRow: 4,
                rawFields: ["Cash", "Duplicate"],
                errors: [.ambiguousAccountName("Duplicate")]
            )
        ])
        let text = try #require(String(data: document.data, encoding: .utf8))

        #expect(text.contains("找不到活跃账户：Unknown Account"))
        #expect(text.contains("活跃账户名称不唯一：Duplicate"))
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrismImportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }
}
