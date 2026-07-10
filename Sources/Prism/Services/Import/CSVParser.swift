import Foundation

public enum CSVParseError: Error, Equatable, Sendable {
    case fileTooLarge(limit: Int, actual: Int)
    case tooManyRecords(limit: Int, logicalRow: Int, physicalRow: Int)
    case tooManyColumns(limit: Int, logicalRow: Int, physicalRow: Int, column: Int)
    case fieldTooLong(limit: Int, logicalRow: Int, physicalRow: Int, column: Int)
    case unclosedQuote(logicalRow: Int, physicalRow: Int)
    case invalidQuote(logicalRow: Int, physicalRow: Int, column: Int)
    case unexpectedCharacterAfterQuote(logicalRow: Int, physicalRow: Int, column: Int)
}

/// Resource limits applied before and during CSV parsing.
public struct CSVLimits: Equatable, Sendable {
    public let maxUTF8Bytes: Int
    public let maxRecords: Int
    public let maxColumns: Int
    public let maxFieldCharacters: Int

    public init(
        maxUTF8Bytes: Int = 25 * 1024 * 1024,
        maxRecords: Int = 100_000,
        maxColumns: Int = 64,
        maxFieldCharacters: Int = 65_536
    ) {
        self.maxUTF8Bytes = maxUTF8Bytes
        self.maxRecords = maxRecords
        self.maxColumns = maxColumns
        self.maxFieldCharacters = maxFieldCharacters
    }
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
    private let limits: CSVLimits

    public init(limits: CSVLimits = CSVLimits()) {
        self.limits = limits
    }

    public func parse(_ source: String, limits overrideLimits: CSVLimits? = nil) throws(CSVParseError) -> [CSVRecord] {
        let limits = overrideLimits ?? self.limits
        let utf8ByteCount = source.utf8.count
        guard utf8ByteCount <= limits.maxUTF8Bytes else {
            throw CSVParseError.fileTooLarge(limit: limits.maxUTF8Bytes, actual: utf8ByteCount)
        }
        var characters = Array(source)
        if characters.first == "\u{FEFF}" {
            characters.removeFirst()
        }
        guard !characters.isEmpty else { return [] }

        var records: [CSVRecord] = []
        var fields: [String] = []
        var field = ""
        var fieldCharacterCount = 0
        var logicalRow = 1
        var physicalRow = 1
        var physicalColumn = 1
        var recordStartRow = 1
        var state = CSVParserState.unquoted
        var index = 0
        var recordHasContent = false

        func appendRecord(endingAt endRow: Int) throws(CSVParseError) {
            guard records.count < limits.maxRecords else {
                throw CSVParseError.tooManyRecords(
                    limit: limits.maxRecords,
                    logicalRow: logicalRow,
                    physicalRow: physicalRow
                )
            }
            guard fields.count < limits.maxColumns else {
                throw CSVParseError.tooManyColumns(
                    limit: limits.maxColumns,
                    logicalRow: logicalRow,
                    physicalRow: physicalRow,
                    column: physicalColumn
                )
            }
            fields.append(field)
            records.append(CSVRecord(
                fields: fields,
                logicalRow: logicalRow,
                physicalStartRow: recordStartRow,
                physicalEndRow: endRow
            ))
            fields.removeAll(keepingCapacity: true)
            field.removeAll(keepingCapacity: true)
            fieldCharacterCount = 0
            logicalRow += 1
            recordHasContent = false
        }

        while index < characters.count {
            let character = characters[index]

            switch state {
            case .quoted:
                if character == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" {
                        guard fieldCharacterCount < limits.maxFieldCharacters else {
                            throw CSVParseError.fieldTooLong(
                                limit: limits.maxFieldCharacters,
                                logicalRow: logicalRow,
                                physicalRow: physicalRow,
                                column: physicalColumn
                            )
                        }
                        field.append("\"")
                        fieldCharacterCount += 1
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
                    guard fieldCharacterCount < limits.maxFieldCharacters else {
                        throw CSVParseError.fieldTooLong(
                            limit: limits.maxFieldCharacters,
                            logicalRow: logicalRow,
                            physicalRow: physicalRow,
                            column: physicalColumn
                        )
                    }
                    field.append(character)
                    fieldCharacterCount += 1
                    physicalRow += 1
                    physicalColumn = 1
                    index += 1
                    continue
                }
                if character == "\r" {
                    guard fieldCharacterCount < limits.maxFieldCharacters else {
                        throw CSVParseError.fieldTooLong(
                            limit: limits.maxFieldCharacters,
                            logicalRow: logicalRow,
                            physicalRow: physicalRow,
                            column: physicalColumn
                        )
                    }
                    field.append(character)
                    fieldCharacterCount += 1
                    physicalRow += 1
                    physicalColumn = 1
                    index += 1
                    continue
                }
                if character == "\n" {
                    guard fieldCharacterCount < limits.maxFieldCharacters else {
                        throw CSVParseError.fieldTooLong(
                            limit: limits.maxFieldCharacters,
                            logicalRow: logicalRow,
                            physicalRow: physicalRow,
                            column: physicalColumn
                        )
                    }
                    field.append(character)
                    fieldCharacterCount += 1
                    physicalRow += 1
                    physicalColumn = 1
                    index += 1
                    continue
                }

                guard fieldCharacterCount < limits.maxFieldCharacters else {
                    throw CSVParseError.fieldTooLong(
                        limit: limits.maxFieldCharacters,
                        logicalRow: logicalRow,
                        physicalRow: physicalRow,
                        column: physicalColumn
                    )
                }
                field.append(character)
                fieldCharacterCount += 1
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
                    guard fields.count + 1 < limits.maxColumns else {
                        throw CSVParseError.tooManyColumns(
                            limit: limits.maxColumns,
                            logicalRow: logicalRow,
                            physicalRow: physicalRow,
                            column: physicalColumn
                        )
                    }
                    fields.append(field)
                    field.removeAll(keepingCapacity: true)
                    fieldCharacterCount = 0
                    recordHasContent = true
                    index += 1
                    physicalColumn += 1
                } else if Self.isNewline(character) {
                    try appendRecord(endingAt: physicalRow)
                    index += 1
                    physicalRow += 1
                    physicalColumn = 1
                    recordStartRow = physicalRow
                } else {
                    guard fieldCharacterCount < limits.maxFieldCharacters else {
                        throw CSVParseError.fieldTooLong(
                            limit: limits.maxFieldCharacters,
                            logicalRow: logicalRow,
                            physicalRow: physicalRow,
                            column: physicalColumn
                        )
                    }
                    field.append(character)
                    fieldCharacterCount += 1
                    recordHasContent = true
                    index += 1
                    physicalColumn += 1
                }

            case .afterClosingQuote:
                if character == "," {
                    guard fields.count + 1 < limits.maxColumns else {
                        throw CSVParseError.tooManyColumns(
                            limit: limits.maxColumns,
                            logicalRow: logicalRow,
                            physicalRow: physicalRow,
                            column: physicalColumn
                        )
                    }
                    fields.append(field)
                    field.removeAll(keepingCapacity: true)
                    fieldCharacterCount = 0
                    state = .unquoted
                    index += 1
                    physicalColumn += 1
                } else if Self.isNewline(character) {
                    try appendRecord(endingAt: physicalRow)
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
            try appendRecord(endingAt: physicalRow)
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
