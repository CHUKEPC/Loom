import Foundation
import XCTest
@testable import LoomCore

final class RuntimeParserTests: XCTestCase {
    func testMetadataJSONRejectsDuplicateKeysAtEveryLevel() {
        func decode(_ text: String, unique: Bool) -> Value? {
            LoomJSON.decodeUTF8(Data(text.utf8), maxBytes: 4096, maxNodes: 64, uniqueKeys: unique)
        }
        for text in [#"{"a":1,"a":2}"#, #"{"a":1,"\u0061":2}"#, #"{"x":{"b":[],"b":null}}"#, #"[{"k":1,"k":1}]"#] {
            XCTAssertNil(decode(text, unique: true), text)
        }
        XCTAssertEqual(decode(#"{"a":1,"a":2}"#, unique: false), .record(LoomRecord(["a": .int(1)])))
        XCTAssertNotNil(decode(#"{"a":{"a":1},"b":[{"a":1},{"a":2}]}"#, unique: true))
    }

    func testJSONKeepsExactIntegersAndDecodesUnicode() {
        let json = #"{"n":9223372036854775807.0,"values":[-9.223372036854775808e18,1e-9,1.0002e4],"value":"A\u0000\uD83D\uDE42\\\t"}"#
        let value = LoomJSON.parse(json)
        let expected = Value.record([
            "n": .int(Int.max),
            "values": .list([.int(Int.min), .double(1e-9), .int(10002)]),
            "value": .string("A\0🙂\\\t")
        ])
        XCTAssertEqual(value, expected)
        XCTAssertEqual(LoomJSON.parse("\u{feff}" + json), expected)
        XCTAssertEqual(LoomJSON.parse(#"{"a":1,"a":2,}"#), .record(["a": .int(1)]))
    }

    func testJSONIntegerTokensAtTheNativeRangeAndInDecimalForms() {
        let integers = ["0", "-0", "-9", "42", "1234567890123456789", "-9223372036854775808", "9223372036854775807"]
        for token in integers {
            XCTAssertEqual(LoomJSON.parse(token), Int(token).map(Value.int), token)
        }
        let doubles = ["-9223372036854775809", "9223372036854775808", "18446744073709551615", "18446744073709551616", "1.25", "10e-3"]
        for token in doubles {
            XCTAssertEqual(LoomJSON.parse(token), Double(token).map(Value.double), token)
        }
        XCTAssertEqual(LoomJSON.parse("18446744073709551610e-1"), .int(1_844_674_407_370_955_161))
        XCTAssertEqual(LoomJSON.parse("-0.0e-5"), .int(0))
        XCTAssertEqual(LoomJSON.parse("000"), nil)
        XCTAssertEqual(LoomJSON.parse("-01"), nil)
        XCTAssertEqual(LoomJSON.parse("9223372036854775807e"), nil)
        XCTAssertEqual(LoomJSON.parse("9223372036854775807."), nil)
    }

    func testJSONRejectsIncompleteBytesAndKeepsRuntimeBudget() {
        let valid = Data(#"["\uFEFF","å",true,null,-1.25e4,{"a":"\n"}]"#.utf8)
        for size in 0..<valid.count {
            guard let text = String(data: valid.prefix(size), encoding: .utf8) else { continue }
            XCTAssertNil(LoomJSON.parse(text), text)
        }
        for text in [#"01"#, #"-"#, #"1."#, #"1e-"#, #""\uD83D\u0023""#, #""\uDC00""#, #"[0,,]"#, #"[0]{}"#, #"1e999"#] {
            XCTAssertNil(LoomJSON.parse(text), text)
        }
        for index in valid.indices {
            for byte: UInt8 in 0...255 {
                var mutation = valid
                mutation[index] = byte
                if let text = String(data: mutation, encoding: .utf8) {
                    XCTAssertEqual(LoomJSON.parse(text), LoomJSON.parse(text))
                }
            }
        }
    }

    func testGIDsRefuseMalformedAndOverBudgetRuns() {
        func decode(_ bytes: [UInt8], count: Int = 1) -> [UInt32]? {
            LoomGIDPayload.decode(Data(bytes).base64EncodedString(), count: count)
        }
        XCTAssertEqual(decode([2, 255, 255, 255, 255, 15], count: 2), [UInt32.max, UInt32.max])
        XCTAssertEqual(decode([1, 0, 2, 12], count: 3), [0, 12, 12])
        for bytes: [UInt8] in [[], [0, 1], [2, 1], [1, 128], [1, 128, 128, 128, 128, 16], [1, 3, 1, 4], [1, 0, 0]] {
            XCTAssertNil(decode(bytes))
        }
        XCTAssertNil(LoomGIDPayload.decode("AAA=", count: Int.max))
    }

    func testTextFilterAcceptsOnlyCompleteRepeats() {
        XCTAssertTrue(LoomTextFilter.allows("ab|c", "abcab"))
        XCTAssertFalse(LoomTextFilter.allows("ab|c", "abca"))
        XCTAssertFalse(LoomTextFilter.allows("[0-9]*", "a"))
        XCTAssertTrue(LoomTextFilter.allows("[", "unchanged"))
        XCTAssertTrue(LoomTextFilter.allows("[0-9]", "42\n"))
        XCTAssertTrue(LoomTextFilter.allows("[#0-9a-fA-F]", "#a1F"))
        XCTAssertFalse(LoomTextFilter.allows("[#0-9a-fA-F]", "#g"))
        XCTAssertTrue(LoomTextFilter.allows("[^\\n\\r]", "one line"))
        XCTAssertFalse(LoomTextFilter.allows("[^\\n\\r]", "two\nlines"))
        XCTAssertTrue(LoomTextFilter.allows("[0-9.,]", "1,5.0"))
        XCTAssertFalse(LoomTextFilter.allows("[0-9.]", "1,5"))
    }
}
