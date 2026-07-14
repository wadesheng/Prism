import SwiftUI
import UniformTypeIdentifiers

struct ImportErrorDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }

    let data: Data

    init(rows: [InvalidImportRow]) {
        var lines = ["sourceRow,errors,rawFields"]
        lines += rows.map { row in
            [
                String(row.sourceRow),
                row.errors.map(\.exportLabel).joined(separator: "; "),
                row.rawFields.joined(separator: " | ")
            ].map(Self.escape).joined(separator: ",")
        }
        data = Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }

    private static func escape(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

private extension ImportValidationError {
    var exportLabel: String {
        switch self {
        case .emptyFile: "文件为空"
        case .invalidSourceID: "来源标识无效"
        case .invalidSourceDisplayName: "来源名称无效"
        case .parseFailure: "CSV 格式错误"
        case .missingRequiredHeaders: "缺少必填列"
        case .duplicateHeader: "列名重复"
        case let .fieldCount(expected, actual): "列数不符（应为 \(expected)，实际 \(actual)）"
        case let .missingValue(field): "缺少 \(field)"
        case let .invalidValue(field, _): "\(field) 值无效"
        case let .negativeValue(field): "\(field) 不能为负数"
        case .duplicateFingerprint: "确定重复"
        case let .unknownAccountName(name): "找不到活跃账户：\(name)"
        case let .ambiguousAccountName(name): "活跃账户名称不唯一：\(name)"
        case .mappedColumnOutOfRange: "映射列不存在"
        }
    }
}
