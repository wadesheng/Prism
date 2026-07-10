import Foundation

public enum CSVParseError: Error, Equatable, Sendable {
    case unclosedQuote(logicalRow: Int, physicalRow: Int)
    case invalidQuote(logicalRow: Int, physicalRow: Int, column: Int)
    case unexpectedCharacterAfterQuote(logicalRow: Int, physicalRow: Int, column: Int)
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
        var physicalColumn = 1
        var recordStartRow = 1
        var state = CSVParserState.unquoted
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

            switch state {
            case .quoted:
                if character == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" {
                        field.append("\"")
                        index += 2
                        physicalColumn += 2
                        continue
                    }
                    state = .afterClosingQuote
                    index += 1
                    physicalColumn += 1
                    continue
                }

                if character == "\r\n" {
                    field.append("\r\n")
                    physicalRow += 1
                    physicalColumn = 1
                    index += 1
                    continue
                }
                if character == "\r" {
                    field.append("\r")
                    physicalRow += 1
                    physicalColumn = 1
                    index += 1
                    continue
                }
                if character == "\n" {
                    field.append("\n")
                    physicalRow += 1
                    physicalColumn = 1
                    index += 1
                    continue
                }

                field.append(character)
                index += 1
                physicalColumn += 1

            case .unquoted:
                if character == "\"" {
                    guard field.isEmpty else {
                        throw CSVParseError.invalidQuote(
                            logicalRow: logicalRow,
                            physicalRow: physicalRow,
                            column: physicalColumn
                        )
                    }
                    state = .quoted
                    recordHasContent = true
                    index += 1
                    physicalColumn += 1
                } else if character == "," {
                    fields.append(field)
                    field.removeAll(keepingCapacity: true)
                    recordHasContent = true
                    index += 1
                    physicalColumn += 1
                } else if Self.isNewline(character) {
                    appendRecord(endingAt: physicalRow)
                    index += 1
                    physicalRow += 1
                    physicalColumn = 1
                    recordStartRow = physicalRow
                } else {
                    field.append(character)
                    recordHasContent = true
                    index += 1
                    physicalColumn += 1
                }

            case .afterClosingQuote:
                if character == "," {
                    fields.append(field)
                    field.removeAll(keepingCapacity: true)
                    state = .unquoted
                    index += 1
                    physicalColumn += 1
                } else if Self.isNewline(character) {
                    appendRecord(endingAt: physicalRow)
                    state = .unquoted
                    index += 1
                    physicalRow += 1
                    physicalColumn = 1
                    recordStartRow = physicalRow
                } else {
                    throw CSVParseError.unexpectedCharacterAfterQuote(
                        logicalRow: logicalRow,
                        physicalRow: physicalRow,
                        column: physicalColumn
                    )
                }
            }
        }

        guard state != .quoted else {
            throw CSVParseError.unclosedQuote(logicalRow: logicalRow, physicalRow: physicalRow)
        }
        if recordHasContent || !field.isEmpty || !fields.isEmpty {
            appendRecord(endingAt: physicalRow)
        }
        return records
    }

    private static func isNewline(_ character: Character) -> Bool {
        character == "\r\n" || character == "\r" || character == "\n"
    }
}

private enum CSVParserState {
    case unquoted
    case quoted
    case afterClosingQuote
}
