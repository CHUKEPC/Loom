import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class RecordTests: XCTestCase {
    func testEveryConstructionPathSharesOneShapeAndCompares() {
        let a: Value = .record(["b": 2, "a": 1])
        let b: Value = ["a": 1, "b": 2]
        let c = LoomShape.builder(["b", "a"]).make(2, 1)
        let d = LoomShape.builder(["a", "b"]).make(1, 2)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a, c)
        XCTAssertEqual(a, d)
        XCTAssertEqual(Set([a, b, c, d]).count, 1)
        guard case let .record(ra) = a, case let .record(rc) = c else { return XCTFail() }
        XCTAssertTrue(ra.shape === rc.shape)
        XCTAssertEqual(ra.keys, ["a", "b"])
        XCTAssertEqual(ra.values, [1, 2])
        XCTAssertEqual(a.text, "{a: 1, b: 2}")
        XCTAssertNotEqual(a, .record(["a": 1, "b": 3]))
        XCTAssertNotEqual(a, .record(["a": 1, "c": 2]))
        XCTAssertEqual(Value.record(["x": 1, "x2": 2]), ["x2": 2, "x": 1])
    }

    func testDuplicateLiteralKeysKeepTheLastValue() {
        let v: Value = ["a": 1, "a": 2]
        XCTAssertEqual(v, .record(["a": 2]))
        let literal = LoomRecordLiteral(["z", "a", "z", "m", "a"])
        XCTAssertFalse(literal.isPlain)
        XCTAssertEqual(literal.shape.keys, ["a", "m", "z"])
        let built = literal.make([.int(10), .int(20), .int(30), .int(40), .int(50)], from: 0)
        XCTAssertEqual(built.values, [.int(50), .int(40), .int(30)])
        let offset = literal.make([.int(0), .int(10), .int(20), .int(30), .int(40), .int(50)], from: 1)
        XCTAssertEqual(offset.values, [.int(50), .int(40), .int(30)])
        let short = literal.make([.int(10), .int(20)], from: 0)
        XCTAssertEqual(short.values, [.null, .null, .null])
        let plain = LoomRecordLiteral(["a", "b", "c"])
        XCTAssertTrue(plain.isPlain)
        XCTAssertEqual(plain.make([.int(1), .int(2), .int(3)], from: 0).values, [.int(1), .int(2), .int(3)])
    }

    func testMutationMovesBetweenShapes() {
        var r = LoomRecord(["b": 1])
        r["a"] = 0
        r["c"] = 2
        XCTAssertEqual(r.keys, ["a", "b", "c"])
        XCTAssertEqual(r.values, [0, 1, 2])
        r["b"] = nil
        XCTAssertEqual(r.dictionary, ["a": 0, "c": 2])
        XCTAssertTrue(r.shape === LoomRecord(["c": 9, "a": 9]).shape)
        r["a"] = 5
        XCTAssertEqual(r["a"], 5)
        XCTAssertNil(r["zz"])
    }

    func testFieldSiteCacheFollowsShapeChanges() {
        let site = LoomFieldSite.make("name")
        let p = LoomRecord(["name": "p", "id": 1])
        let q = LoomRecord(["name": "q", "title": "t", "id": 2])
        let none = LoomRecord(["id": 3])
        for _ in 0..<3 {
            XCTAssertEqual(site.read(p), "p")
            XCTAssertEqual(site.read(q), "q")
            XCTAssertEqual(site.read(none), .null)
            XCTAssertEqual(site.read(p), "p")
        }
    }

    func testFieldSiteIsSharedAcrossThreads() {
        let site = LoomFieldSite.make("name")
        let shapes = [LoomRecord(["name": "p", "id": 1]), LoomRecord(["name": "q", "title": "t", "id": 2]), LoomRecord(["id": 3]), LoomRecord(["a": 0, "name": "r"])]
        let expected: [Value] = ["p", "q", .null, "r"]
        let wrong = UnsafeMutablePointer<Int>.allocate(capacity: 8)
        wrong.initialize(repeating: 0, count: 8)
        defer { wrong.deallocate() }
        DispatchQueue.concurrentPerform(iterations: 8) { t in
            for i in 0..<20_000 {
                let k = (i + t) & 3
                if site.read(shapes[k]) != expected[k] { wrong[t] += 1 }
            }
        }
        XCTAssertEqual((0..<8).reduce(0) { $0 + wrong[$1] }, 0)
    }

    func testSlotsByNameInLargeAndSmallDocuments() throws {
        for count in [3, 40] {
            let source = (0..<count).map { "state s\($0) = \($0)" }.joined(separator: "\n") + "\nText(\"x\")"
            var doc = try LoomCompiler.compile(source)
            for i in 0..<count { XCTAssertEqual(doc.slot(named: "s\(i)"), doc.state.firstIndex { $0.name == "s\(i)" }) }
            XCTAssertNil(doc.slot(named: "missing"))
            doc.state.append(StateSlot(name: "added", initial: .int(1)))
            XCTAssertEqual(doc.slot(named: "added"), doc.state.count - 1)
            let decoded = try Document(data: doc.encoded())
            XCTAssertEqual(decoded, doc)
            XCTAssertEqual(decoded.slot(named: "s1"), doc.slot(named: "s1"))
        }
    }

    func testFieldAccessInDocuments() throws {
        let doc = try LoomCompiler.compile("""
        state items = [["id": 1, "name": "a", "n": 2], ["name": "b", "id": 2, "n": 3, "extra": true]]
        state total = 0
        on calc() { total = sum(items, "n") * 100 + items[1].n * 10 + count(filter(items, it => it.extra ?? false)) }
        VStack {
            for it in items key it.id { Text("\\(it.name) \\(it.n * 2) \\(it.extra ?? false)") }
            Text("\\(total) \\(count(items[0])) \\(keys(items[1]))")
        }
        """)
        let back = try Document(data: doc.encoded())
        XCTAssertEqual(back, doc)
        for d in [doc, back] {
            let runtime = LoomRuntime(document: d)
            _ = runtime.root
            XCTAssertTrue(runtime.handle("calc"))
            XCTAssertEqual(runtime.value(of: "total"), 531)
            let host = LoomShape.builder(["name", "id", "n"])
            runtime.set("items", .list([host.make("x", 7, 1), host.make("y", 8, 4)]))
            _ = runtime.flush()
            XCTAssertTrue(runtime.handle("calc"))
            XCTAssertEqual(runtime.value(of: "total"), 540)
        }
    }

    func testRecordLiteralsAndSetFieldUseShapes() throws {
        let doc = try LoomCompiler.compile("""
        state rows = [["id": 1, "on": false]]
        state last = ["k": 0]
        Text("\\(last)")
        on flip(i) { rows[i].on = true; last = ["k": rows[i].id, "j": i]; last["z"] = 3 }
        """)
        let runtime = LoomRuntime(document: try Document(data: doc.encoded()))
        _ = runtime.root
        XCTAssertTrue(runtime.handle("flip", [0]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "last"), ["k": 1, "j": 0, "z": 3])
        XCTAssertEqual(runtime.value(of: "rows"), [["id": 1, "on": true]])
    }

    func testOldFormatVersionsStillDecode() throws {
        let doc = try LoomCompiler.compile("""
        meta presentation = "modal"
        state items = [["id": 1, "name": "a"], ["id": 2, "name": "b"]]
        VStack { for it in items key it.id { Text(it.name) } }
        """)
        let v6 = doc.encoded()
        XCTAssertEqual(v6[4], 6)
        for version: UInt16 in [4, 5] {
            let old = doc.encoded(formatVersion: version)
            XCTAssertEqual(old[4], UInt8(version))
            let back = try Document(data: old)
            XCTAssertEqual(back, doc)
            XCTAssertEqual(back.meta["presentation"], "modal")
            XCTAssertEqual(back.encoded(), v6)
        }
    }

    func testCorruptShapeTablesAreRejected() throws {
        let doc = try LoomCompiler.compile("""
        state items = [["b": 1, "a": 2]]
        Text("\\(items[0].a)")
        """)
        let valid = [UInt8](doc.encoded())
        XCTAssertNoThrow(try Document(data: Data(valid)))
        var r = Reader(valid, limits: DecodeLimits())
        r.pos = 6
        let strings = try r.uint()
        for _ in 0..<strings { r.pos += try r.uint() }
        let table = r.pos
        XCTAssertEqual(valid[table], 1)
        XCTAssertEqual(valid[table + 1], 2)
        var unsorted = valid
        unsorted.swapAt(table + 2, table + 3)
        XCTAssertThrowsError(try Document(data: Data(unsorted)))
        var empty = valid
        empty[table + 1] = 0
        XCTAssertThrowsError(try Document(data: Data(empty)))
        var outOfRange = valid
        outOfRange[table + 2] = 0x7f
        XCTAssertThrowsError(try Document(data: Data(outOfRange)))
        var huge = valid
        huge[table] = 0x7f
        XCTAssertThrowsError(try Document(data: Data(huge)))
    }

    func testCOWStorageIdentityAndSingleRowUpdateTouchOnlyChangedRow() throws {
        var baseFields: [String: Value] = [:]
        for i in 0..<50 { baseFields["f\(i)"] = .string("value-\(i)") }
        baseFields["spans"] = .list([.record(["text": .string("hello")]), .record(["text": .string("world")])])
        baseFields["id"] = .int(0)
        let original = LoomRecord(baseFields)
        let copy = original
        XCTAssertTrue(original.sameStorage(as: copy))
        XCTAssertEqual(original, copy)

        var mutated = copy
        mutated["f0"] = .string("changed")
        XCTAssertFalse(original.sameStorage(as: mutated))
        XCTAssertNotEqual(original, mutated)

        let scope = LocalScope.make([.record(original), .int(0)])
        XCTAssertFalse(scope.adopt([.record(copy), .int(0)]))
        XCTAssertTrue(scope.adopt([.record(mutated), .int(0)]))

        let doc = try LoomCompiler.compile("""
        state data = ["rows": []]
        ScrollView {
            List(spacing: 0) {
                for row in data.rows key row.id {
                    HStack { Text(row.f0); Text(row.f1) }
                }
            }
        }
        """)
        let runtime = LoomRuntime(document: try Document(data: doc.encoded()))
        let list: [Value] = (0..<2000).map { i in
            var f = baseFields
            f["id"] = .int(i)
            f["f0"] = .string("row-\(i)")
            return .record(f)
        }
        let initialData: Value = .record(["rows": .list(list)])
        XCTAssertTrue(runtime.set(slot: 0, initialData))
        _ = runtime.flush()
        let fe = try XCTUnwrap(runtime.lazyForEaches.first)
        for i in 0..<30 { _ = runtime.realize(fe, row: i) }
        _ = runtime.flush()
        runtime.clearDirty(runtime.root)
        runtime.root.forEachDescendant { runtime.clearDirty($0) }
        fe.rowOffsets = (0..<2000).map { CGFloat($0) * 44 }
        fe.rowHeights = [CGFloat](repeating: 44, count: 2000)
        fe.offsetsValid = true

        XCTAssertFalse(runtime.set(slot: 0, initialData))
        XCTAssertFalse(runtime.set(slot: 0, .record(["rows": .list(list)])))

        var nextList = list
        if case var .record(rec) = nextList[5] {
            rec["f0"] = .string("updated-5")
            nextList[5] = .record(rec)
        }
        XCTAssertTrue(runtime.set(slot: 0, .record(["rows": .list(nextList)])))
        let evalsBefore = runtime.stats.evaluations
        let result = runtime.flush()
        let evalsAfter = runtime.stats.evaluations
        let changedTexts = result.changed.filter { $0.kind == .text }
        XCTAssertEqual(changedTexts.count, 1)
        XCTAssertEqual(changedTexts.first?.style.text, "updated-5")
        XCTAssertLessThanOrEqual(result.changed.count, 4)
        XCTAssertLessThan(evalsAfter - evalsBefore, 20)
    }
}
