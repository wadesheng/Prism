import Foundation

public enum CSVParseError: Error, Equatable, Sendable {
    case unclosedQuote(logicalRow: Int, physicalRow: Int)
}

public struct CSVRecord: Equatable, Sendable {
    public let fields: [String]
    public let logicalRow: Int
    public let physicalStartRow: Int
    public let physicalEndRow: Int

    public init(fields: [String], logicalRow: Int, physicalStartRow: Int, physicalEndRow: Int) {
        self.fields = fields
        self.logicalRow = logicalRow
        self.physicalStartRow = physicalStartRow
        self.physicalEndRow = physicalEndRow
    }
}

public struct CSVParser: Sendable {
    public init() {}

    public func parse(_ source: String) throws -> [CSVRecord] {
        var characters = Array(source)
        if characters.first == "\u{FEFF}" {
            characters.removeFirst()
        }
        guard !characters.isEmpty else { return [] }

        var records: [CSVRecord] = []
        var fields: [String] = []
        var field = ""
        var logicalRow = 1
        var physicalRow = 1
        var recordStartRow = 1
        var isQuoted = false
        var index = 0
        var recordHasContent = false

        func appendRecord(endingAt endRow: Int) {
            fields.append(field)
            records.append(CSVRecord(
                fields: fields,
                logicalRow: logicalRow,
                physicalStartRow: recordStartRow,
                physicalEndRow: endRow
            ))
            fields.removeAll(keepingCapacity: true)
            field.removeAll(keepingCapacity: true)
            logicalRow += 1
            recordHasContent = false
        }

        while index < characters.count {
            let character = characters[index]

            if isQuoted {
                if character == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" {
                        field.append("\"")
                        index += 2
                        continue
                    }
                    isQuoted = false
                    index += 1
                    continue
                }

                if character == "\r\n" {
                    field.append("\r\n")
                    physicalRow += 1
                    index += 1
                    continue
                }
                if character == "\r" {
                    if index + 1 < characters.count, characters[index + 1] == "\n" {
                        field.append("\r\n")
                        index += 2
                    } else {
                        field.append("\r")
                        index += 1
                    }
                    physicalRow += 1
                    continue
                }
                if character == "\n" {
                    field.append("\n")
                    physicalRow += 1
                    index += 1
                    continue
                }

                field.append(character)
                index += 1
                continue
            }

            if character == "\"", field.isEmpty {
                isQuoted = true
                recordHasContent = true
                index += 1
                continue
            }

            switch character {
            case ",":
                fields.append(field)
                field.removeAll(keepingCapacity: true)
                recordHasContent = true
                index += 1
            case "\r":
                appendRecord(endingAt: physicalRow)
                if index + 1 < characters.count, characters[index + 1] == "\n" {
                    index += 2
                } else {
                    index += 1
                }
                physicalRow += 1
                recordStartRow = physicalRow
            case "\r\n":
                appendRecord(endingAt: physicalRow)
                index += 1
                physicalRow += 1
                recordStartRow = physicalRow
            case "\n":
                appendRecord(endingAt: physicalRow)
                index += 1
                physicalRow += 1
                recordStartRow = physicalRow
            default:
                field.append(character)
                recordHasContent = true
                index += 1
            }
        }

        guard !isQuoted else {
            throw CSVParseError.unclosedQuote(logicalRow: logicalRow, physicalRow: physicalRow)
        }
        if recordHasContent || !field.isEmpty || !fields.isEmpty {
            appendRecord(endingAt: physicalRow)
        }
        return records
    }
}
