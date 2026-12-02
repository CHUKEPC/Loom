import XCTest
import LoomCompiler
import LoomCore

final class ReplaceTests: XCTestCase {
    private var source: String {
        #"""
        state output = ""
        on run(body, delimiter, replacement) { output = replace(body, delimiter, replacement) }
        Text("x")
        """#
    }

    private func replace(_ input: Value, _ delimiter: Value, _ replacement: Value) throws -> Value? {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source), trust: .app)
        XCTAssertTrue(runtime.handle("run", [input, delimiter, replacement]))
        return runtime.value(of: "output")
    }

    func testASCIIReplacementPreservesCaseAndLineEndings() throws {
        let text = String(repeating: "rain,Rain,RAIN\r\n", count: 16) + "rain,Rain\n"
        let expected = String(repeating: "xain,Rain,RAIN\r\n", count: 16) + "xain,Rain\n"
        XCTAssertEqual(try replace(.string(text), "r", "x"), .string(expected))
        let removed = String(repeating: "rainRainRAIN\r\n", count: 16) + "rainRain\n"
        XCTAssertEqual(try replace(.string(text), ",", ""), .string(removed))
        let expanded = String(repeating: "rain🌧️Rain🌧️RAIN\r\n", count: 16) + "rain🌧️Rain\n"
        XCTAssertEqual(try replace(.string(text), ",", "🌧️"), .string(expanded))
    }

    func testUnicodeInputAndMultipleByteNeedlesStayLiteral() throws {
        let prefix = String(repeating: "data,", count: 33)
        let text = prefix + "cafe\u{301},Café,é\r\n"
        let expected = prefix + "cafe\u{301},CafX,X\r\n"
        let unicodeResult = try replace(.string(text), "é", "X")?.asString
        XCTAssertEqual(unicodeResult.map { Data($0.utf8) }, Data(expected.utf8))
        let base = String(repeating: "data\t", count: 33) + "cafe\u{301}\tCafé\té\r\n"
        let commaResult = try replace(.string(text), ",", "\t")?.asString
        XCTAssertEqual(commaResult.map { Data($0.utf8) }, Data(base.utf8))
        XCTAssertEqual(try replace(.string(text), "", "ignored"), .string(text))
        XCTAssertEqual(try replace(.string(text), "does not occur", "ignored"), .string(text))
        XCTAssertEqual(try replace(.string(text), .int(1), "ignored"), .null)
    }

    func testOutputByteLimitIsExactForExpansionAndDeletion() throws {
        let prefix = String(repeating: "a", count: 128)
        let text = prefix + ","
        let replacement = String(repeating: "b", count: VM.stringLimit - prefix.utf8.count)
        XCTAssertEqual(try replace(.string(text), ",", .string(replacement)), .string(prefix + replacement))
        XCTAssertEqual(try replace(.string(text), ",", .string(replacement + "b")), .null)
        let nearLimit = String(repeating: "a", count: VM.stringLimit - 1) + ","
        XCTAssertEqual(try replace(.string(nearLimit), ",", ""), .string(String(nearLimit.dropLast())))
        XCTAssertEqual(try replace(.string(nearLimit + ","), ",", ""), .null)
    }
}
