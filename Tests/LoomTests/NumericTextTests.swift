import XCTest
import LoomCompiler
import LoomCore

final class NumericTextTests: XCTestCase {
    private func parse(_ values: [Value]) throws -> [Value]? {
        let source = #"""
        state output = []
        on run(values) { output = map(values, value => [parseInt(value), parseDouble(value)]) }
        Text("x")
        """#
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source), trust: .app)
        XCTAssertTrue(runtime.handle("run", [.list(values)]))
        return runtime.value(of: "output")?.asList
    }

    func testNumericTextKeepsDecimalExponentsAndWhitespace() throws {
        let output = try parse(["12", " 12\t\n", "\u{a0}12\u{2003}", " +12 ", "12.5", "1.25e2", "1\u{2003}2", "１２", "", "NaN", "inf"])
        let expected: [Value] = [
            [.int(12), .double(12)], [.int(12), .double(12)], [.int(12), .double(12)], [.int(12), .double(12)],
            [.null, .double(12.5)], [.null, .double(125)], [.null, .null], [.null, .null], [.null, .null], [.null, .null], [.null, .null]
        ]
        XCTAssertEqual(output, expected)
    }

    func testNumericTextKeepsLengthAndIntBounds() throws {
        let limit32 = String(repeating: "0", count: 31) + "1"
        let limit64 = String(repeating: "0", count: 63) + "1"
        let output = try parse([.string(limit32), .string(limit32 + "0"), .string(limit64), .string(limit64 + "0"),
                                .string(String(Int.min)), .string(String(Int.max)), "-9223372036854775809", "-0.0"])
        let expected: [Value] = [
            [.int(1), .double(1)], [.null, .double(10)], [.null, .double(1)], [.null, .null],
            [.int(Int.min), .double(Double(Int.min))], [.int(Int.max), .double(Double(Int.max))],
            [.null, .double(-9_223_372_036_854_775_809.0)], [.null, .double(-0.0)]
        ]
        XCTAssertEqual(output, expected)
        XCTAssertEqual(output?.last?.asList?.last?.asDouble?.bitPattern, (-0.0).bitPattern)
    }

    func testNumericValuesKeepTheirDirectConversions() throws {
        let output = try parse([.int(7), .double(2.5), .double(.nan), .double(.infinity), .bool(true)])
        let expected: [Value] = [[.int(7), .double(7)], [.int(2), .double(2.5)], [.null, .null], [.null, .null], [.null, .null]]
        XCTAssertEqual(output, expected)
    }
}
