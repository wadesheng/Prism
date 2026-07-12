import Foundation
import Testing
@testable import Prism

@Suite("Strict JSON preflight")
struct StrictJSONPreflightTests {
    @Test("accepts bounded canonical JSON and rejects semantic duplicate keys")
    func duplicateKeys() throws {
        try StrictJSONPreflight.validate(Data(#"{"id":1,"nested":{"ok":true}}"#.utf8))
        for json in [#"{"id":1,"id":2}"#, #"{"id":1,"\u0069d":2}"#] {
            #expect(throws: StrictJSONPreflightError.self) {
                try StrictJSONPreflight.validate(Data(json.utf8))
            }
        }
    }

    @Test("rejects invalid UTF8 malformed escapes trailing bytes and excessive depth")
    func syntaxLimits() {
        let invalid: [Data] = [
            Data([0xFF]), Data(#"{"x":"\q"}"#.utf8), Data(#"{} trailing"#.utf8),
            Data((String(repeating: "[", count: 33) + "0" + String(repeating: "]", count: 33)).utf8)
        ]
        for data in invalid {
            #expect(throws: StrictJSONPreflightError.self) { try StrictJSONPreflight.validate(data) }
        }
    }

    @Test("enforces exact byte ceiling")
    func byteCeiling() throws {
        try StrictJSONPreflight.validate(Data("[]".utf8), maximumBytes: 2)
        #expect(throws: StrictJSONPreflightError.tooLarge) {
            try StrictJSONPreflight.validate(Data("[] ".utf8), maximumBytes: 2)
        }
        let exact = Data(("{}" + String(repeating: " ", count: 131_070)).utf8)
        try StrictJSONPreflight.validate(exact)
        #expect(throws: StrictJSONPreflightError.tooLarge) {
            try StrictJSONPreflight.validate(exact + Data([0x20]))
        }
    }
}
