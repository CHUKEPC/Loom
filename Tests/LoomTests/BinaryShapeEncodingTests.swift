import XCTest
import LoomCompiler
@testable import LoomCore

final class BinaryShapeEncodingTests: XCTestCase {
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
