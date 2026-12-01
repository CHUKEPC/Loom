import XCTest
import LoomCore

final class MovePlanningTests: XCTestCase {
    func testMoveHeavyDiffPreservesHintsAndFinalOrder() {
        let left = (0..<5_000).map { Value.int($0) }
        let right = (0..<5_000).reversed().filter { $0 % 17 != 0 }.enumerated().flatMap { index, value -> [Value] in
            index % 19 == 0 ? [.int(5_000 + index), .int(value)] : [.int(value)]
        }
        let transition = LoomListMerge.mergeKeyed(left: left, right: right, id: { $0 }, isEqual: ==)
        let offset = 4
        let ops = LoomListMerge.ops(from: transition, left: left[...], indexOffset: offset, key: { $0 }, record: { $0 })
        var result = [Value](repeating: .null, count: offset) + left + [.null]
        var moves = 0
        for op in ops {
            switch op {
            case let .insert(at, record):
                result.insert(record, at: at)
            case let .remove(key, hint):
                guard let hint, result.indices.contains(hint) else { return XCTFail("Invalid removal hint") }
                XCTAssertEqual(result.remove(at: hint), key)
            case let .move(key, to, hint):
                guard let hint, result.indices.contains(hint) else { return XCTFail("Invalid move hint") }
                let item = result.remove(at: hint)
                XCTAssertEqual(item, key)
                result.insert(item, at: to)
                moves += 1
            default:
                XCTFail("Unexpected update")
            }
        }
        XCTAssertGreaterThan(moves, 4_000)
        XCTAssertEqual(result, [Value](repeating: .null, count: offset) + right + [.null])
    }
}
