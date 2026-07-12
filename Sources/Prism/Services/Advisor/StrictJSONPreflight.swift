import Foundation

enum StrictJSONPreflightError: Error, Equatable, Sendable {
    case tooLarge
    case invalidJSON
    case duplicateKey
    case excessiveDepth
}

enum StrictJSONPreflight {
    static func validate(_ data: Data, maximumBytes: Int = 131_072, maximumDepth: Int = 32) throws {
        guard maximumBytes > 0, data.count <= maximumBytes else { throw StrictJSONPreflightError.tooLarge }
        guard maximumDepth > 0, let source = String(data: data, encoding: .utf8) else {
            throw StrictJSONPreflightError.invalidJSON
        }
        var parser = Parser(scalars: Array(source.unicodeScalars), maximumDepth: maximumDepth)
        try parser.parseDocument()
    }

    private struct Parser {
        let scalars: [Unicode.Scalar]
        let maximumDepth: Int
        var index = 0

        mutating func parseDocument() throws {
            skipWhitespace(); try parseValue(depth: 0); skipWhitespace()
            guard index == scalars.count else { throw StrictJSONPreflightError.invalidJSON }
        }

        mutating func parseValue(depth: Int) throws {
            guard index < scalars.count else { throw StrictJSONPreflightError.invalidJSON }
            switch scalars[index] {
            case "{": try parseObject(depth: depth + 1)
            case "[": try parseArray(depth: depth + 1)
            case "\"": _ = try parseString()
            case "t": try literal("true")
            case "f": try literal("false")
            case "n": try literal("null")
            case "-", "0"..."9": try parseNumber()
            default: throw StrictJSONPreflightError.invalidJSON
            }
        }

        mutating func parseObject(depth: Int) throws {
            try check(depth); index += 1; skipWhitespace()
            var keys = Set<String>()
            if consume("}") { return }
            while true {
                guard peek == "\"" else { throw StrictJSONPreflightError.invalidJSON }
                let key = try parseString()
                guard keys.insert(key).inserted else { throw StrictJSONPreflightError.duplicateKey }
                skipWhitespace(); guard consume(":") else { throw StrictJSONPreflightError.invalidJSON }
                skipWhitespace(); try parseValue(depth: depth); skipWhitespace()
                if consume("}") { return }
                guard consume(",") else { throw StrictJSONPreflightError.invalidJSON }
                skipWhitespace()
            }
        }

        mutating func parseArray(depth: Int) throws {
            try check(depth); index += 1; skipWhitespace()
            if consume("]") { return }
            while true {
                try parseValue(depth: depth); skipWhitespace()
                if consume("]") { return }
                guard consume(",") else { throw StrictJSONPreflightError.invalidJSON }
                skipWhitespace()
            }
        }

        mutating func parseString() throws -> String {
            guard consume("\"") else { throw StrictJSONPreflightError.invalidJSON }
            var result = ""
            while index < scalars.count {
                let scalar = scalars[index]; index += 1
                if scalar == "\"" { return result }
                if scalar.value < 0x20 { throw StrictJSONPreflightError.invalidJSON }
                if scalar != "\\" { result.unicodeScalars.append(scalar); continue }
                guard index < scalars.count else { throw StrictJSONPreflightError.invalidJSON }
                let escape = scalars[index]; index += 1
                switch escape {
                case "\"": result.append("\"")
                case "\\": result.append("\\")
                case "/": result.append("/")
                case "b": result.append("\u{8}")
                case "f": result.append("\u{c}")
                case "n": result.append("\n")
                case "r": result.append("\r")
                case "t": result.append("\t")
                case "u":
                    let first = try unicodeEscape()
                    if (0xD800...0xDBFF).contains(first) {
                        guard consume("\\"), consume("u") else { throw StrictJSONPreflightError.invalidJSON }
                        let second = try unicodeEscape()
                        guard (0xDC00...0xDFFF).contains(second),
                              let scalar = Unicode.Scalar(0x10000 + ((first - 0xD800) << 10) + second - 0xDC00) else {
                            throw StrictJSONPreflightError.invalidJSON
                        }
                        result.unicodeScalars.append(scalar)
                    } else {
                        guard !(0xDC00...0xDFFF).contains(first), let scalar = Unicode.Scalar(first) else {
                            throw StrictJSONPreflightError.invalidJSON
                        }
                        result.unicodeScalars.append(scalar)
                    }
                default: throw StrictJSONPreflightError.invalidJSON
                }
            }
            throw StrictJSONPreflightError.invalidJSON
        }

        mutating func unicodeEscape() throws -> UInt32 {
            guard index + 4 <= scalars.count else { throw StrictJSONPreflightError.invalidJSON }
            var value: UInt32 = 0
            for _ in 0..<4 {
                let scalar = scalars[index]; index += 1
                guard let digit = scalar.hexDigitValue else { throw StrictJSONPreflightError.invalidJSON }
                value = value * 16 + UInt32(digit)
            }
            return value
        }

        mutating func parseNumber() throws {
            if consume("-") { guard index < scalars.count else { throw StrictJSONPreflightError.invalidJSON } }
            if consume("0") {
                if let peek, ("0"..."9").contains(peek) { throw StrictJSONPreflightError.invalidJSON }
            } else {
                guard consume(in: "1"..."9") else { throw StrictJSONPreflightError.invalidJSON }
                while consume(in: "0"..."9") {}
            }
            if consume(".") { guard consume(in: "0"..."9") else { throw StrictJSONPreflightError.invalidJSON }; while consume(in: "0"..."9") {} }
            if peek == "e" || peek == "E" {
                index += 1; if peek == "+" || peek == "-" { index += 1 }
                guard consume(in: "0"..."9") else { throw StrictJSONPreflightError.invalidJSON }; while consume(in: "0"..."9") {}
            }
        }

        mutating func literal(_ value: String) throws {
            for scalar in value.unicodeScalars { guard consume(scalar) else { throw StrictJSONPreflightError.invalidJSON } }
        }
        func check(_ depth: Int) throws { if depth > maximumDepth { throw StrictJSONPreflightError.excessiveDepth } }
        var peek: Unicode.Scalar? { index < scalars.count ? scalars[index] : nil }
        mutating func consume(_ scalar: Unicode.Scalar) -> Bool { guard peek == scalar else { return false }; index += 1; return true }
        mutating func consume(in range: ClosedRange<Unicode.Scalar>) -> Bool { guard let peek, range.contains(peek) else { return false }; index += 1; return true }
        mutating func skipWhitespace() { while let peek, [" ", "\n", "\r", "\t"].contains(peek) { index += 1 } }
    }
}

private extension Unicode.Scalar {
    var hexDigitValue: Int? {
        switch value {
        case 48...57: Int(value - 48)
        case 65...70: Int(value - 55)
        case 97...102: Int(value - 87)
        default: nil
        }
    }
}
