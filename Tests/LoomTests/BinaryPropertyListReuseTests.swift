import Foundation
import LoomCore
import XCTest

final class BinaryPropertyListReuseTests: XCTestCase {
    private func document(leaves: [Node]) -> Document {
        let root = Node(kind: .vstack, children: leaves.indices.map(Int32.init))
        return Document(nodes: leaves + [root], root: Int32(leaves.count))
    }

    func testReuseChecksTheCompleteEncodedList() throws {
        let first = Node(kind: .rect, props: [Prop(.width, .constant(.int(10))), Prop(.height, .constant(.int(20))), Prop(.cornerRadius, .constant(.int(2)))])
        let second = Node(kind: .rect, props: [Prop(.width, .constant(.int(10))), Prop(.height, .constant(.int(20))), Prop(.cornerRadius, .constant(.int(3)))])
        let original = document(leaves: (0..<300).map { $0 == 200 ? second : first })
        let bytes = original.encoded()
        let decoded = try Document(data: bytes)
        XCTAssertEqual(decoded.nodes, original.nodes)
        XCTAssertEqual(decoded.encoded(), bytes)
    }

    func testReusedListsStillChargeTheirNestedValues() throws {
        let value = Value.list(Array(repeating: .int(1), count: 15))
        let leaf = Node(kind: .rect, props: [Prop(.width, .constant(value))])
        let count = LoomRuntimeLimits.valueNodes / 16
        let limit = document(leaves: Array(repeating: leaf, count: count - 1)).encoded()
        XCTAssertNoThrow(try Document(data: limit))
        let tooMany = document(leaves: Array(repeating: leaf, count: count + 1)).encoded()
        XCTAssertThrowsError(try Document(data: tooMany)) { error in
            XCTAssertEqual((error as? DecodeError)?.message, "too many constant values")
        }
    }
}
