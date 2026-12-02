import XCTest
import LoomCompiler
@testable import LoomCore

final class BinaryShapeEncodingTests: XCTestCase {
    func testScalarDoublesKeepTheirLittleEndianBitPatterns() throws {
        let patterns: [UInt64] = [0x4009_21fb_5444_2d18, 0x8000_0000_0000_0000, 1, 0x7ff8_0000_0000_0042]
        var document = try LoomCompiler.compile("state values = []\nText(count(values))")
        document.state[0].initial = .list(patterns.map { .double(Double(bitPattern: $0)) })
        let bytes = document.encoded()
        XCTAssertNotNil(bytes.range(of: Data([4, 0x18, 0x2d, 0x44, 0x54, 0xfb, 0x21, 0x09, 0x40])))
        let decoded = try Document(data: bytes)
        XCTAssertEqual(decoded.state[0].initial.asList?.compactMap { $0.asDouble?.bitPattern }, patterns)
        XCTAssertEqual(decoded.encoded(), bytes)
    }

    func testStringTablePreservesUTF8AndEmbeddedSeparators() throws {
        let labels = ["item", "café", "e\u{301}", "line\nnext", "before\0after"]
        var document = try LoomCompiler.compile("state labels = []\nText(count(labels))")
        document.state[0].initial = .list(labels.map(Value.string))
        let bytes = document.encoded()
        let decoded = try Document(data: bytes)
        XCTAssertEqual(decoded.state[0].initial.asList?.compactMap { $0.asString.map { Array($0.utf8) } }, labels.map { Array($0.utf8) })
        XCTAssertEqual(decoded.encoded(), bytes)
    }

    func testShapedRecordsRoundTripDeterministicallyThroughBinaryEncoding() throws {
        let source = """
        state a = ["z": 1, "a": "first", "m": true]
        state b = ["nested": ["y": 2, "x": 3], "tag": "ok", "items": [["id": 1, "label": "one"], ["id": 2, "label": "two"]]]
        VStack {
            Text(a.a)
            Text(b.tag)
        }
        """
        let compiled = try LoomCompiler.compile(source)
        let encoded = compiled.encoded()
        let decoded = try Document(data: encoded, limits: .bundled)
        XCTAssertEqual(decoded.state.count, compiled.state.count)
        XCTAssertEqual(decoded.state[0].initial, compiled.state[0].initial)
        XCTAssertEqual(decoded.state[1].initial, compiled.state[1].initial)
        XCTAssertEqual(decoded.encoded(), encoded)

        guard case let .record(firstRec) = decoded.state[0].initial else {
            return XCTFail("Expected decoded record for state a")
        }
        XCTAssertEqual(firstRec.shape.keys, ["a", "m", "z"])
        XCTAssertEqual(firstRec["a"], .string("first"))
        XCTAssertEqual(firstRec["m"], .bool(true))
        XCTAssertEqual(firstRec["z"], .int(1))
    }
}
