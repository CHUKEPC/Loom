import XCTest
import LoomCompiler
import LoomCore

final class SlotSetOverflowTests: XCTestCase {
    func testSparseUnionsAndIntersectionsAcrossStateWords() {
        let groups: [[Int]] = [[], [0], [63, 64], [127], [64, 190, 4095], [2047, 3002], [2048, 4094], [63, 127, 4095]]
        func slotSet(_ values: [Int]) -> SlotSet {
            var result = SlotSet()
            for value in values { result.insert(value) }
            return result
        }
        for left in groups {
            for right in groups {
                let a = slotSet(left)
                let b = slotSet(right)
                let expected = Set(left).union(right).sorted()
                XCTAssertEqual(a.intersects(b), !Set(left).isDisjoint(with: right))
                var union = a
                union.formUnion(b)
                XCTAssertEqual(union.slots, expected)
                XCTAssertEqual(union.isEmpty, expected.isEmpty)
                XCTAssertEqual(union, slotSet(expected.reversed()))
                XCTAssertFalse(union.isOnly(-1))
                for slot in expected { XCTAssertEqual(union.isOnly(slot), expected.count == 1) }
            }
        }
    }

    func testRepeatedRowsOnlyUpdateForTheirOwnHighStateSlot() throws {
        let declarations = (0..<254).map { "state unused\($0) = 0" }.joined(separator: "\n")
        let source = declarations + "\n" + #"""
        state archived = 0
        state current = 0
        VStack {
            for i in range(8) key i {
                if i % 2 == 0 { Text("C\(current)") }
                else { Text("A\(archived)") }
            }
        }
        """#
        let document = try Document(data: LoomCompiler.compile(source, trust: .untrusted).encoded())
        let runtime = LoomRuntime(document: document)
        func lines() -> [String] {
            var result: [String] = []
            runtime.root.forEachDescendant { if $0.kind == .text { result.append($0.style.text) } }
            return result
        }
        XCTAssertEqual(lines(), Array(repeating: ["C0", "A0"], count: 4).flatMap { $0 })
        _ = runtime.flush()
        runtime.set("current", .int(3))
        XCTAssertTrue(runtime.flush().needsLayout)
        XCTAssertEqual(lines(), Array(repeating: ["C3", "A0"], count: 4).flatMap { $0 })
        runtime.set("archived", .int(8))
        runtime.set("current", .int(4))
        XCTAssertTrue(runtime.flush().needsLayout)
        XCTAssertEqual(lines(), Array(repeating: ["C4", "A8"], count: 4).flatMap { $0 })
        XCTAssertNil(runtime.exceeded)
    }
}
