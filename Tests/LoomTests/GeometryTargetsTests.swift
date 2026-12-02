import LoomCompiler
import LoomCore
import XCTest

final class GeometryTargetsTests: XCTestCase {
    func testScrollAndGeometryBindingsShareOneTarget() throws {
        let document = try LoomCompiler.compile("""
        state offset = 0
        state geometry = nil
        ScrollView(offset: $offset) {
            Text("Content")
        }.geometry($geometry)
        """)
        let runtime = LoomRuntime(document: document)

        XCTAssertEqual(runtime.geometryTargets.count, 1)
        let element = try XCTUnwrap(runtime.geometryTargets.first?.element)
        XCTAssertNotNil(element.style.scrollBinding)
        XCTAssertNotNil(element.style.geometryBinding)
    }

    func testLazyRowsRegisterInOrderAndPruneAfterUnrealization() throws {
        let document = try LoomCompiler.compile(#"""
        state geometry = nil
        ScrollView {
            List {
                for i in range(10) key i {
                    Text("Item \(i)").geometry($geometry).id("item-\(i)")
                }
            }
        }
        """#)
        let runtime = LoomRuntime(document: document, trust: .app)
        let list = try XCTUnwrap(runtime.lazyForEaches.first)

        XCTAssertTrue(runtime.geometryTargets.isEmpty)
        XCTAssertNotNil(runtime.realize(list, row: 3))
        XCTAssertNotNil(runtime.realize(list, row: 8))
        XCTAssertEqual(runtime.geometryTargets.compactMap { $0.element?.style.id }, ["item-3", "item-8"])
        _ = runtime.flush()

        runtime.unrealize(list, row: 3)
        _ = runtime.flush()
        runtime.pruneGeometryTargets()
        XCTAssertEqual(runtime.geometryTargets.compactMap { $0.element?.style.id }, ["item-8"])

        XCTAssertNotNil(runtime.realize(list, row: 3))
        XCTAssertEqual(runtime.geometryTargets.compactMap { $0.element?.style.id }, ["item-8", "item-3"])
    }
}
