import Foundation

public struct CashReconciliationErrorCSVExporter: Sendable {
    public init() {}

    public func export(
        _ rows: [CashReconciliationCSVInvalidRow]
    ) throws -> Data {
        let header = [
            "sourceRow",
            ReconciliationColumn.reconciliationDate.rawValue,
            ReconciliationColumn.currency.rawValue,
            ReconciliationColumn.balance.rawValue,
            ReconciliationColumn.source.rawValue,
            "errors",
        ]
        let body = rows.map { row in
            [
                String(row.sourceRow),
                row.retainedMappedFields[
                    ReconciliationColumn.reconciliationDate.rawValue,
                    default: ""
                ],
                row.retainedMappedFields[
                    ReconciliationColumn.currency.rawValue,
                    default: ""
                ],
                row.retainedMappedFields[
                    ReconciliationColumn.balance.rawValue,
                    default: ""
                ],
                row.retainedMappedFields[
                    ReconciliationColumn.source.rawValue,
                    default: ""
                ],
                row.errors.map(\.localizedDescription).joined(separator: "；"),
            ]
        }
        let csv = ([header] + body)
            .map { $0.map(Self.escapedFormulaSafeCell).joined(separator: ",") }
            .joined(separator: "\r\n") + "\r\n"
        guard let data = csv.data(using: .utf8) else {
            throw CashReconciliationErrorCSVExportError.encodingFailed
        }
        return data
    }

    private static func escapedFormulaSafeCell(_ value: String) -> String {
        let safe: String
        if let first = value.first, ["=", "+", "-", "@"].contains(first) {
            safe = "'" + value
        } else {
            safe = value
        }
        if safe.contains(",") || safe.contains("\"")
            || safe.contains("\n") || safe.contains("\r") {
            return "\"\(safe.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return safe
    }
}

public enum CashReconciliationErrorCSVExportError: Error, Equatable, Sendable {
    case encodingFailed
}

public extension CashReconciliationCSVError {
    var localizedDescription: String {
        switch self {
        case .invalidFileFingerprint:
            "文件指纹无效"
        case .invalidTargetAccount:
            "目标账户不支持现金核对"
        case .invalidSourceLabel:
            "来源标签无效"
        case .emptyFile:
            "CSV 为空"
        case let .parseFailure(error):
            error.cashReconciliationDescription
        case let .mappedColumnOutOfRange(column, index):
            "\(column.rawValue) 映射列 \(index + 1) 超出范围"
        case let .fieldCount(expected, actual):
            "列数不一致（预期 \(expected)，实际 \(actual)）"
        case let .missingValue(column):
            "\(column.rawValue) 缺少值"
        case .invalidDate:
            "核对日期格式无效"
        case .invalidCurrency:
            "币种无效"
        case .invalidBalance:
            "余额格式无效"
        case .negativeBalance:
            "余额不能为负数"
        case .invalidSourceValue:
            "来源值无效"
        }
    }
}

private extension CSVParseError {
    var cashReconciliationDescription: String {
        switch self {
        case let .fileTooLarge(limit, _):
            "CSV 内容超过 \(limit) 字节上限"
        case let .tooManyRecords(limit, _, physicalRow):
            "CSV 超过 \(limit) 行上限（第 \(physicalRow) 行）"
        case let .tooManyColumns(limit, _, physicalRow, _):
            "CSV 超过 \(limit) 列上限（第 \(physicalRow) 行）"
        case let .fieldTooLong(limit, _, physicalRow, column):
            "CSV 字段超过 \(limit) 字符上限（第 \(physicalRow) 行，第 \(column) 列）"
        case let .unclosedQuote(_, physicalRow):
            "CSV 第 \(physicalRow) 行存在未闭合引号"
        case let .invalidQuote(_, physicalRow, column):
            "CSV 第 \(physicalRow) 行第 \(column) 列的引号位置无效"
        case let .unexpectedCharacterAfterQuote(_, physicalRow, column):
            "CSV 第 \(physicalRow) 行第 \(column) 列在闭合引号后含有非法字符"
        }
    }
}
