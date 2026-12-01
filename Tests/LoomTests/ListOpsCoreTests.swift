import XCTest
import LoomCompiler
@testable import LoomCore

final class ListOpsCoreTests: XCTestCase {
    func testRealizeRowFindsRenderedIDsInTheActiveBranch() throws {
        let document = try LoomCompiler.compile(#"""
        state rows = range(16)
        List {
            for i in rows key i {
                if i % 2 == 0 {
                    Text("Even").id("even-\(i)")
                } else {
                    Text("Odd").id(i)
                }
            }
        }
        """#)
        let runtime = LoomRuntime(document: document, trust: .app)
        let stringRow = try XCTUnwrap(runtime.realizeRow(withId: "even-12"))
        XCTAssertEqual(runtime.rowKey(of: stringRow), 12)

        let numericRow = try XCTUnwrap(runtime.realizeRow(withId: "11"))
        XCTAssertEqual(runtime.rowKey(of: numericRow), 11)
        XCTAssertNil(runtime.realizeRow(withId: "even-11"))
    }

    func testMissingRowEvaluatesEachDynamicIDOnce() throws {
        let library = LoomLibrary(name: "probe", summary: "Test row IDs.", functions: [
            LoomFunction("rowId", ["index"], kind: .pure, access: .public, summary: "Get the row ID.")
        ])
        let libraries = LoomLibraries([library])
        var reads = 0
        libraries.implement("probe.rowId") { args in
            reads += 1
            return .string("item-\(args[0].text)")
        }
        let document = try LoomCompiler.compile("""
        import probe
        state rows = range(40)
        List { for i in rows key i { Text("Item").id(probe.rowId(i)) } }
        """, libraries: libraries)
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        reads = 0

        XCTAssertNil(runtime.realizeRow(withId: "missing"))
        XCTAssertEqual(reads, 40)
    }

    func testChunkedKeyIndexEmptyAndMultiBlockOperations() {
        let empty = ChunkedKeyIndex([])
        XCTAssertFalse(empty.hasDuplicates)
        XCTAssertNil(empty.index(of: .int(1)))
        empty.remove(at: 0)
        empty.move(from: 0, to: 0)
        empty.replace(at: 0, with: .int(1))
        empty.insert(.int(10), at: 0)
        XCTAssertEqual(empty.index(of: .int(10)), 0)
        empty.remove(at: 0)
        XCTAssertNil(empty.index(of: .int(10)))

        let initialCount = ChunkedKeyIndex.blockSize * 2 + 15
        var mirror = (0..<initialCount).map { Value.int($0) }
        let index = ChunkedKeyIndex(mirror)
        XCTAssertFalse(index.hasDuplicates)

        func verifyMatchesMirror(line: UInt = #line) {
            for (pos, key) in mirror.enumerated() {
                XCTAssertEqual(index.index(of: key), pos, "mismatch for \(key)", line: line)
            }
        }

        verifyMatchesMirror()

        for extra in 0..<(ChunkedKeyIndex.blockSize + 10) {
            let key = Value.int(10_000 + extra)
            let pos = (extra * 37) % (mirror.count + 1)
            mirror.insert(key, at: pos)
            index.insert(key, at: pos)
        }
        verifyMatchesMirror()

        let movePairs: [(Int, Int)] = [
            (0, mirror.count - 1),
            (mirror.count - 1, 0),
            (130, 5),
            (10, 260),
            (128, 128),
            (255, 127),
        ]
        for (from, to) in movePairs {
            let moved = mirror.remove(at: from)
            mirror.insert(moved, at: to)
            index.move(from: from, to: to)
        }
        verifyMatchesMirror()

        let replacePos = ChunkedKeyIndex.blockSize + 3
        let unchangedKey = mirror[replacePos]
        index.replace(at: replacePos, with: unchangedKey)
        verifyMatchesMirror()

        let replacedKey = Value.int(999_999)
        let oldReplaced = mirror[replacePos]
        mirror[replacePos] = replacedKey
        index.replace(at: replacePos, with: replacedKey)
        XCTAssertNil(index.index(of: oldReplaced))
        verifyMatchesMirror()

        let removeStart = ChunkedKeyIndex.blockSize
        let removeCount = ChunkedKeyIndex.blockSize
        for _ in 0..<removeCount {
            let removed = mirror.remove(at: removeStart)
            index.remove(at: removeStart)
            XCTAssertNil(index.index(of: removed))
        }
        verifyMatchesMirror()

        index.remove(at: mirror.count + 5)
        index.move(from: mirror.count + 5, to: 0)
        index.replace(at: mirror.count + 5, with: .int(777_777))
        verifyMatchesMirror()
    }

    func testChunkedKeyIndexDuplicateDetection() {
        let dupInit = ChunkedKeyIndex([.int(1), .int(2), .int(1)])
        XCTAssertTrue(dupInit.hasDuplicates)
        XCTAssertNil(dupInit.index(of: .int(1)))
        XCTAssertNil(dupInit.index(of: .int(2)))

        let dupInsert = ChunkedKeyIndex([.int(1), .int(2)])
        XCTAssertFalse(dupInsert.hasDuplicates)
        dupInsert.insert(.int(2), at: 1)
        XCTAssertTrue(dupInsert.hasDuplicates)
        XCTAssertNil(dupInsert.index(of: .int(1)))

        let dupReplace = ChunkedKeyIndex([.int(1), .int(2), .int(3)])
        dupReplace.replace(at: 2, with: .int(1))
        XCTAssertTrue(dupReplace.hasDuplicates)
        XCTAssertNil(dupReplace.index(of: .int(2)))
    }

    func testListKeyExtractorModesAndPureKeyParity() {
        let innerShape = LoomShape.of(sorted: ["id", "title"])
        let outerShape = LoomShape.of(sorted: ["meta", "value"])
        let rec: Value = .record(LoomRecord(shape: outerShape, values: [
            .record(LoomRecord(shape: innerShape, values: [.string("row-7"), .string("Hello")])),
            .int(7),
        ]))
        let plain: Value = .int(42)
        let exprs = [Expr(code: [.local(1), .field("value")])]
        var evalLocals: [Value] = []

        let evalClosure: (Int32, [Value]) -> Value = { idx, locals in
            var work = 0
            return VM.eval(exprs[Int(idx)], slots: [], locals: locals, env: nil, program: exprs, work: &work)
        }

        let cases: [(ListKeyExtractor, Value, Value)] = [
            (.identity, rec, rec),
            (.identity, plain, plain),
            (.field(LoomFieldSite.make("value")), rec, .int(7)),
            (.field(LoomFieldSite.make("value")), plain, .null),
            (.fieldPath([LoomFieldSite.make("meta"), LoomFieldSite.make("id")]), rec, .string("row-7")),
            (.fieldPath([LoomFieldSite.make("meta"), LoomFieldSite.make("id")]), plain, .null),
            (.expr(0, 1), rec, .int(7)),
            (.constant(.string("fixed")), rec, .string("fixed")),
        ]
        for (extractor, item, expected) in cases {
            XCTAssertEqual(extractor.key(of: item, index: 3, eval: evalClosure), expected)
            XCTAssertEqual(extractor.pureKey(of: item, exprs: exprs, locals: &evalLocals), expected)
        }
    }

    func testLongestIncreasingSubsequenceEdgeCases() {
        XCTAssertEqual(LoomListMerge.longestIncreasingSubsequence([]), [])
        XCTAssertEqual(LoomListMerge.longestIncreasingSubsequence([5]), [5])
        XCTAssertEqual(LoomListMerge.longestIncreasingSubsequence([1, 2, 3, 4]), [1, 2, 3, 4])
        XCTAssertEqual(LoomListMerge.longestIncreasingSubsequence([4, 3, 2, 1]).count, 1)
        XCTAssertEqual(LoomListMerge.longestIncreasingSubsequence([2, 2, 2]).count, 1)

        let input = [10, 9, 2, 5, 3, 7, 101, 18]
        let lis = LoomListMerge.longestIncreasingSubsequence(input)
        XCTAssertEqual(lis.count, 4)
        for i in 1..<lis.count {
            XCTAssertLessThan(lis[i - 1], lis[i])
        }
        var cursor = 0
        for value in lis {
            while cursor < input.count && input[cursor] != value { cursor += 1 }
            XCTAssertLessThan(cursor, input.count)
            cursor += 1
        }
    }

    func testMergeSortedMergeKeyedOpsAndDiffUpdateOp() {
        struct Item: Equatable {
            let id: Int
            let order: Int
            let text: String
        }

        let left = [
            Item(id: 1, order: 1, text: "a"),
            Item(id: 2, order: 2, text: "b"),
            Item(id: 3, order: 3, text: "c"),
            Item(id: 4, order: 4, text: "d"),
        ]
        let right = [
            Item(id: 1, order: 1, text: "a"),
            Item(id: 3, order: 3, text: "c2"),
            Item(id: 4, order: 4, text: "d"),
            Item(id: 5, order: 5, text: "e"),
        ]
        let sorted = LoomListMerge.mergeSorted(
            left: left, right: right, id: \.id, isEqual: ==, comesBefore: { $0.order < $1.order }
        )
        XCTAssertNotNil(sorted)
        XCTAssertEqual(sorted?.removed, [1])
        XCTAssertEqual(sorted?.inserted.map(\.newIndex), [3])
        XCTAssertEqual(sorted?.updated.map(\.newIndex), [1])

        let unsortedLeft = [Item(id: 2, order: 2, text: "b"), Item(id: 1, order: 1, text: "a")]
        XCTAssertNil(LoomListMerge.mergeSorted(
            left: unsortedLeft, right: right, id: \.id, isEqual: ==, comesBefore: { $0.order < $1.order }
        ))
        XCTAssertNil(LoomListMerge.mergeSorted(
            left: left, right: unsortedLeft, id: \.id, isEqual: ==, comesBefore: { $0.order < $1.order }
        ))

        let reordered = [
            Item(id: 4, order: 0, text: "d-moved"),
            Item(id: 1, order: 1, text: "a-edited"),
            Item(id: 5, order: 2, text: "e"),
            Item(id: 2, order: 3, text: "b"),
        ]
        let shape = LoomShape.of(sorted: ["a", "b", "id", "text"])
        func rec(_ item: Item) -> Value {
            .record(LoomRecord(shape: shape, values: [.int(1), .int(2), .int(item.id), .string(item.text)]))
        }
        let ops = LoomListMerge.diff(
            left: left,
            right: reordered,
            id: \.id,
            isEqual: ==,
            key: { .int($0.id) },
            record: rec
        )
        XCTAssertTrue(ops.contains(.remove(key: .int(3), at: 2)))
        XCTAssertTrue(ops.contains(.patch(key: .int(4), fields: ["text": .string("d-moved")], at: 0)))
        XCTAssertTrue(ops.contains(.patch(key: .int(1), fields: ["text": .string("a-edited")], at: 1)))
        XCTAssertTrue(ops.contains(.insert(at: 2, record: rec(Item(id: 5, order: 2, text: "e")))))

        let baseRec = rec(left[0])
        XCTAssertNil(LoomListMerge.diffUpdateOp(key: .int(1), old: baseRec, new: baseRec, at: 0))
        let oneFieldChanged: Value = .record(LoomRecord(shape: shape, values: [.int(1), .int(2), .int(1), .string("z")]))
        XCTAssertEqual(
            LoomListMerge.diffUpdateOp(key: .int(1), old: baseRec, new: oneFieldChanged, at: 0),
            .patch(key: .int(1), fields: ["text": .string("z")], at: 0)
        )
        let halfChanged: Value = .record(LoomRecord(shape: shape, values: [.int(9), .int(2), .int(1), .string("z")]))
        XCTAssertEqual(
            LoomListMerge.diffUpdateOp(key: .int(1), old: baseRec, new: halfChanged, at: 0),
            .update(key: .int(1), record: halfChanged, at: 0)
        )
        let smallerShape = LoomShape.of(sorted: ["id", "text"])
        let shrunk: Value = .record(LoomRecord(shape: smallerShape, values: [.int(1), .string("a")]))
        XCTAssertEqual(
            LoomListMerge.diffUpdateOp(key: .int(1), old: baseRec, new: shrunk, at: 0),
            .update(key: .int(1), record: shrunk, at: 0)
        )
    }

    func testDiffValuesAndOffMainListDifferOutcomes() {
        let rowShape = LoomShape.of(sorted: ["a", "b", "id", "text"])
        let altShape = LoomShape.of(sorted: ["id", "text"])
        let extractor = ListKeyExtractor.field(LoomFieldSite.make("id"))

        func makeRow(_ id: Int, _ text: String = "v") -> Value {
            .record(LoomRecord(shape: rowShape, values: [.int(0), .int(1), .int(id), .string(text)]))
        }

        let rows = (0..<10).map { makeRow($0, "t\($0)") }

        if case .unchanged = LoomListMerge.diffValues(old: rows, new: rows, extractor: extractor, exprs: []) {} else {
            XCTFail("expected unchanged for same storage")
        }
        if case .unchanged = LoomListMerge.diffValues(old: [], new: [], extractor: extractor, exprs: []) {} else {
            XCTFail("expected unchanged for both empty")
        }
        if case .fallbackFull = LoomListMerge.diffValues(old: [], new: rows, extractor: extractor, exprs: []) {} else {
            XCTFail("expected fallbackFull when old is empty")
        }

        var inserted = rows
        inserted.insert(makeRow(100, "new"), at: 4)
        if case let .ops(ops) = LoomListMerge.diffValues(old: rows, new: inserted, extractor: extractor, exprs: []) {
            XCTAssertEqual(ops, [.insert(at: 4, record: makeRow(100, "new"))])
        } else {
            XCTFail("expected pure insert ops")
        }

        var removed = rows
        removed.remove(at: 5)
        if case let .ops(ops) = LoomListMerge.diffValues(old: rows, new: removed, extractor: extractor, exprs: []) {
            XCTAssertEqual(ops, [.remove(key: .int(5), at: 5)])
        } else {
            XCTFail("expected pure remove ops")
        }

        var inPlace = rows
        inPlace[3] = makeRow(3, "updated")
        if case let .ops(ops) = LoomListMerge.diffValues(old: rows, new: inPlace, extractor: extractor, exprs: []) {
            XCTAssertEqual(ops, [.patch(key: .int(3), fields: ["text": .string("updated")], at: 3)])
        } else {
            XCTFail("expected in-place patch op")
        }

        var shapeMismatch = rows
        shapeMismatch[3] = .record(LoomRecord(shape: altShape, values: [.int(3), .string("alt")]))
        if case .fallbackFull = LoomListMerge.diffValues(old: rows, new: shapeMismatch, extractor: extractor, exprs: []) {} else {
            XCTFail("expected fallbackFull on shape mismatch")
        }

        var reordered = rows
        let movedItem = reordered.remove(at: 7)
        reordered.insert(movedItem, at: 2)
        if case let .ops(ops) = LoomListMerge.diffValues(old: rows, new: reordered, extractor: extractor, exprs: []) {
            XCTAssertEqual(ops, [.move(key: .int(7), to: 2, from: 7)])
        } else {
            XCTFail("expected move op")
        }

        var duplicateNew = rows
        duplicateNew[2] = makeRow(3, "dup-a")
        duplicateNew[3] = makeRow(3, "dup-b")
        if case .fallbackFull = LoomListMerge.diffValues(old: rows, new: duplicateNew, extractor: extractor, exprs: []) {} else {
            XCTFail("expected fallbackFull on duplicate new keys in middle")
        }

        var duplicateOld = rows
        duplicateOld[2] = makeRow(3, "dup-old-a")
        duplicateOld[3] = makeRow(3, "dup-old-b")
        if case .fallbackFull = LoomListMerge.diffValues(old: duplicateOld, new: rows, extractor: extractor, exprs: []) {} else {
            XCTFail("expected fallbackFull on duplicate old keys in middle")
        }

        let manyInserted = [rows[0]] + (100..<120).map { makeRow($0, "extra") } + Array(rows.dropFirst())
        if case .fallbackFull = LoomListMerge.diffValues(old: rows, new: manyInserted, extractor: extractor, exprs: []) {} else {
            XCTFail("expected fallbackFull when >50% inserted")
        }

        let manyRemoved = [rows[0], rows[9]]
        if case .fallbackFull = LoomListMerge.diffValues(old: rows, new: manyRemoved, extractor: extractor, exprs: []) {} else {
            XCTFail("expected fallbackFull when >50% removed")
        }

        let manyChanged = rows.enumerated().map { idx, row in idx < 6 ? makeRow(idx, "changed") : row }
        if case .fallbackFull = LoomListMerge.diffValues(old: rows, new: manyChanged, extractor: extractor, exprs: []) {} else {
            XCTFail("expected fallbackFull when >50% changed in place")
        }

        let slotShape = LoomShape.of(sorted: ["rows", "title"])
        let oldSlot: Value = .record(LoomRecord(shape: slotShape, values: [.list(rows), .string("A")]))
        let newSlot: Value = .record(LoomRecord(shape: slotShape, values: [.list(inPlace), .string("B")]))
        let target = LoomKeyedListSlot(slot: 0, slotName: "data", field: "rows", keyPath: ["id"], isLazy: true, extractor: extractor)
        if case let .delta(delta) = LoomOffMainListDiffer.diffSlot(old: oldSlot, new: newSlot, targets: [target], exprs: []) {
            XCTAssertEqual(delta.fieldPatches.count, 1)
            XCTAssertEqual(delta.fieldPatches[0].field, "title")
            XCTAssertEqual(delta.fieldPatches[0].value, .string("B"))
            XCTAssertEqual(delta.listOps.count, 1)
            XCTAssertEqual(delta.listOps[0].field, "rows")
            XCTAssertEqual(delta.listOps[0].ops, [.patch(key: .int(3), fields: ["text": .string("updated")], at: 3)])
        } else {
            XCTFail("expected delta delivery")
        }

        let fullSlot: Value = .record(LoomRecord(shape: slotShape, values: [.list([]), .string("B")]))
        if case .full = LoomOffMainListDiffer.diffSlot(old: oldSlot, new: fullSlot, targets: [target], exprs: []) {} else {
            XCTFail("expected full delivery when keyed list falls back")
        }
    }

    func testDocumentKeyedListSlotsDiscoveryAndFiltering() throws {
        let source = """
        state identityRows: [string] = []
        state fieldRows: [any] = []
        state pathRows: [any] = []
        state exprRows: [any] = []
        state box = ["rows": []]
        state wrappedRows: [any] = []
        state nonLazyRows: [any] = []
        state constRows: [any] = []
        state impureSlotRows: [any] = []
        state indexRows: [any] = []
        state conflictRows: [any] = []
        state sharedRows: [any] = []
        state prefix: string = "p"
        state show: bool = true

        VStack {
            List {
                for x in identityRows key x { Text(x) }
            }
            List {
                for x in fieldRows key x.id { Text(x.id) }
            }
            List {
                for x in pathRows key x.meta.inner.id { Text(x.meta.inner.id) }
            }
            List {
                for x in exprRows key x.a + ":" + x.b { Text(x.a) }
            }
            List {
                for x in box.rows key x.id { Text(x.id) }
            }
            List {
                if show {
                    for x in wrappedRows key x.id { Text(x.id) }
                }
            }
            VStack {
                for x in nonLazyRows key x.id { Text(x.id) }
            }
            List {
                for x in constRows key "fixed" { Text(x.id) }
            }
            List {
                for x in impureSlotRows key prefix + x.id { Text(x.id) }
            }
            List {
                for x, i in indexRows key i { Text(x.id) }
            }
            List {
                for x in conflictRows key x.id { Text(x.id) }
            }
            List {
                for x in conflictRows key x.other { Text(x.id) }
            }
            VStack {
                for x in sharedRows key x.id { Text(x.id) }
            }
            List {
                for x in sharedRows key x.id { Text(x.id) }
            }
        }
        """
        let doc = try Document(data: LoomCompiler.compile(source, trust: .app).encoded())
        let discovered = doc.keyedListSlots
        let byKey = Dictionary(uniqueKeysWithValues: discovered.map { ("\($0.slotName).\($0.field ?? "")", $0) })

        XCTAssertEqual(discovered.count, 7)
        XCTAssertEqual(byKey["identityRows."]?.keyPath, [])
        XCTAssertEqual(byKey["identityRows."]?.extractor, .identity)
        XCTAssertEqual(byKey["fieldRows."]?.keyPath, ["id"])
        XCTAssertEqual(byKey["pathRows."]?.keyPath, ["meta", "inner", "id"])
        XCTAssertNil(byKey["exprRows."]?.keyPath)
        if case .expr? = byKey["exprRows."]?.extractor {} else {
            XCTFail("expected expr extractor for exprRows")
        }
        XCTAssertEqual(byKey["box.rows"]?.field, "rows")
        XCTAssertEqual(byKey["box.rows"]?.keyPath, ["id"])
        XCTAssertEqual(byKey["wrappedRows."]?.keyPath, ["id"])
        XCTAssertEqual(byKey["sharedRows."]?.keyPath, ["id"])
        XCTAssertNil(byKey["nonLazyRows."])
        XCTAssertNil(byKey["constRows."])
        XCTAssertNil(byKey["impureSlotRows."])
        XCTAssertNil(byKey["indexRows."])
        XCTAssertNil(byKey["conflictRows."])
    }

    func testRuntimeKeyExtractorModesAndFieldSelectiveInvalidation() throws {
        let source = """
        state names: [string] = ["a", "b"]
        state nested: [any] = []
        state composed: [any] = []
        state panel = ["title": "one", "rows": []]

        VStack {
            List {
                for x in names key x { Text(x) }
            }
            List {
                for x in nested key x.meta.id { Text(x.label) }
            }
            List {
                for x in composed key x.a + ":" + x.b { Text(x.label) }
            }
            List {
                for x in panel.rows key x.id { Text(x.label) }
            }
        }
        """
        let doc = try Document(data: LoomCompiler.compile(source, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, trust: .app)
        _ = runtime.flush()

        XCTAssertTrue(runtime.applyListOps("names", [.remove(key: .string("a")), .insert(at: 1, record: .string("c"))]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "names"), .list([.string("b"), .string("c")]))

        let nested1: Value = .record(["meta": .record(["id": .string("k1")]), "label": .string("L1")])
        let nested2: Value = .record(["meta": .record(["id": .string("k2")]), "label": .string("L2")])
        let nested2Updated: Value = .record(["meta": .record(["id": .string("k2")]), "label": .string("L2-new")])
        runtime.set("nested", .list([nested1, nested2]))
        _ = runtime.flush()
        XCTAssertTrue(runtime.applyListOps("nested", [.update(key: .string("k2"), record: nested2Updated)]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "nested"), .list([nested1, nested2Updated]))

        let comp1: Value = .record(["a": .string("x"), "b": .string("1"), "label": .string("C1")])
        let comp2: Value = .record(["a": .string("y"), "b": .string("2"), "label": .string("C2")])
        runtime.set("composed", .list([comp1, comp2]))
        _ = runtime.flush()
        XCTAssertTrue(runtime.applyListOps("composed", [.remove(key: .string("x:1"))]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "composed"), .list([comp2]))

        let row1: Value = .record(["id": .int(1), "label": .string("R1")])
        let row2: Value = .record(["id": .int(2), "label": .string("R2")])
        let row3: Value = .record(["id": .int(3), "label": .string("R3")])
        let panelShape = LoomShape.of(sorted: ["rows", "title"])
        runtime.set("panel", .record(LoomRecord(shape: panelShape, values: [.list([row1, row2]), .string("one")])))
        _ = runtime.flush()

        XCTAssertTrue(runtime.applyListOps("panel", field: "rows", [.insert(at: 2, record: row3)]))
        runtime.set("panel", .record(LoomRecord(shape: panelShape, values: [.list([row1, row2, row3]), .string("two")])))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "panel"), .record(LoomRecord(shape: panelShape, values: [.list([row1, row2, row3]), .string("two")])))

        XCTAssertTrue(runtime.applyListOps("panel", field: "rows", [.remove(key: .int(2))]))
        runtime.set("panel", .record(LoomRecord(shape: panelShape, values: [.list([row1]), .string("three")])))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "panel"), .record(LoomRecord(shape: panelShape, values: [.list([row1]), .string("three")])))

        let slotTarget = ListTarget(slot: 2, field: nil)
        XCTAssertTrue(slotTarget.matches(slot: 2, fields: nil))
        XCTAssertTrue(slotTarget.matches(slot: 2, fields: ["other"]))
        XCTAssertFalse(slotTarget.matches(slot: 3, fields: nil))

        let fieldTarget = ListTarget(slot: 2, field: "rows")
        XCTAssertTrue(fieldTarget.matches(slot: 2, fields: nil))
        XCTAssertTrue(fieldTarget.matches(slot: 2, fields: ["rows"]))
        XCTAssertFalse(fieldTarget.matches(slot: 2, fields: ["title"]))
        XCTAssertFalse(fieldTarget.matches(slot: 3, fields: ["rows"]))

        XCTAssertEqual(ListKeyExtractor.identity.keyPath, [])
        XCTAssertEqual(ListKeyExtractor.field(LoomFieldSite.make("id")).keyPath, ["id"])
        XCTAssertEqual(ListKeyExtractor.fieldPath([LoomFieldSite.make("a"), LoomFieldSite.make("b")]).keyPath, ["a", "b"])
        XCTAssertNil(ListKeyExtractor.expr(0, 0).keyPath)
        XCTAssertNil(ListKeyExtractor.constant(.int(1)).keyPath)
    }
}
