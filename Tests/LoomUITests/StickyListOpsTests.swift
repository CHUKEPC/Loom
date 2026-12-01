import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomUI

final class StickyListOpsTests: XCTestCase {
    func testStickyBatchTracksIndicesFixedHeadersAndDependencies() throws {
        let doc = try LoomCompiler.compile("""
        state rows = []
        state settings = ["enabled": true, "label": ""]
        state showAlternate = false
        ScrollView {
            List {
                for row in rows key row.id {
                    if settings.enabled && row.header {
                        Text(row.title + settings.label).frame(height: 40).sticky(row.fixed ? "fixed" : true)
                    } else if showAlternate && row.alternate {
                        Text(row.title).frame(height: 40).section()
                    } else {
                        Text(row.title + settings.label).frame(height: 40).fillWidth()
                    }
                }
            }
        }.fillHeight()
        """)
        func row(_ id: Int, header: Bool = false, fixed: Bool = false, alternate: Bool = false) -> Value {
            .record(["id": .int(id), "title": .string(String(id)), "header": .bool(header),
                     "fixed": .bool(fixed), "alternate": .bool(alternate)])
        }
        let initial = (0..<10_000).map { row($0, header: $0 == 4 || $0 == 9_000, fixed: $0 == 4, alternate: $0 == 9_500) }
        let view = LoomView(document: doc, initialState: ["rows": .list(initial)],
                            frame: NSRect(x: 0, y: 0, width: 360, height: 240), trust: .app)
        view.updateNow()
        let runtime = view.runtime
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        XCTAssertEqual(list.stickyRows, [4, 9_000])
        XCTAssertTrue(list.stickyFixed)

        let before = runtime.stats.evaluations
        XCTAssertTrue(runtime.applyListOps("rows", [
            .remove(key: .int(4), at: 4),
            .insert(at: 2, record: row(10_000, header: true)),
            .move(key: .int(9_000), to: 50, from: 9_000),
            .patch(key: .int(9_500), fields: ["title": .string("changed")], at: 9_500),
        ]))
        runtime.set("settings", .record(["enabled": .bool(true), "label": .string("!")]))
        view.updateNow()
        XCTAssertEqual(list.stickyRows, [2, 50])
        XCTAssertEqual(list.sectionRows, [2, 50])
        XCTAssertFalse(list.stickyFixed)
        XCTAssertLessThan(runtime.stats.evaluations - before, 1_000)

        runtime.set("showAlternate", .bool(true))
        view.updateNow()
        XCTAssertEqual(list.sectionRows, [2, 50, 9_500])
        runtime.set("settings", .record(["enabled": .bool(false), "label": .string("!")]))
        view.updateNow()
        XCTAssertNil(list.stickyRows)
        XCTAssertEqual(list.sectionRows, [9_500])
        runtime.set("settings", .record(["enabled": .bool(true), "label": .string("!")]))
        view.updateNow()
        XCTAssertEqual(list.stickyRows, [2, 50])
    }

    func testWholeListReplacementPatchesHeadersOfChangedRowsOutsideTheEditSpan() throws {
        let doc = try LoomCompiler.compile("""
        state rows = []
        ScrollView {
            List {
                for row in rows key row.id {
                    if row.header {
                        Text(row.title).frame(height: 40).sticky("fixed")
                    } else {
                        Text(row.title).frame(height: 40).fillWidth()
                    }
                }
            }
        }.fillHeight()
        """)
        func row(_ id: Int, header: Bool, title: String = "") -> Value {
            .record(["id": .int(id), "header": .bool(header), "title": .string(title.isEmpty ? String(id) : title)])
        }
        var items = (0..<5_000).map { row($0, header: $0 % 12 == 0) }
        let view = LoomView(document: doc, initialState: ["rows": .list(items)],
                            frame: NSRect(x: 0, y: 0, width: 360, height: 240), trust: .app)
        view.updateNow()
        let runtime = view.runtime
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        XCTAssertEqual(list.stickyRows, Array(stride(from: 0, to: 5_000, by: 12)))

        items[3] = row(3, header: false, title: "changed")
        items[40] = row(40, header: true)
        items[4_800] = row(4_800, header: false)
        items.remove(at: 2_000)
        runtime.set("rows", .list(items))
        view.updateNow()
        var expected = stride(from: 0, to: 5_000, by: 12).filter { $0 != 4_800 }.map { $0 > 2_000 ? $0 - 1 : $0 }
        expected.append(40)
        XCTAssertEqual(list.stickyRows, expected.sorted())
        XCTAssertTrue(list.stickyFixed)

        items = (0..<4_999).map { row($0, header: $0 % 12 == 0) }
        runtime.set("rows", .list(items))
        view.updateNow()
        XCTAssertEqual(list.stickyRows, Array(stride(from: 0, to: 4_999, by: 12)))
    }

    func testIndexDependentStickyPredicateUsesNewPositions() throws {
        let doc = try LoomCompiler.compile("""
        state rows = []
        ScrollView {
            List {
                for row, index in rows key row {
                    Text(str(row)).frame(height: 40).sticky(index % 3 == 0 && row % 2 == 0)
                }
            }
        }.fillHeight()
        """)
        let view = LoomView(document: doc, initialState: ["rows": .list((0..<40).map(Value.int))],
                            frame: NSRect(x: 0, y: 0, width: 360, height: 240), trust: .app)
        view.updateNow()
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertEqual(list.stickyRows, [0, 6, 12, 18, 24, 30, 36])
        XCTAssertTrue(view.runtime.applyListOps("rows", [.insert(at: 0, record: .int(41))]))
        view.updateNow()
        XCTAssertEqual(list.stickyRows, [3, 9, 15, 21, 27, 33, 39])
    }
}
