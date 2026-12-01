import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class ImageNameLayoutTests: XCTestCase {
    func testImageNameChangeInFixedFrameRepaintsWithoutLayout() throws {
        let doc = try LoomCompiler.compile("""
        state fixed = "a"
        state free = "a"
        VStack {
            Image(fixed).frame(width: 40, height: 30)
            Image(free).frame(width: 40)
        }
        """)
        let rt = LoomRuntime(document: doc)
        _ = rt.flush()
        rt.root.dirty = []
        rt.root.forEachDescendant { $0.dirty = [] }
        rt.set("fixed", .string("b"))
        let fixed = rt.flush()
        XCTAssertFalse(fixed.needsLayout)
        XCTAssertEqual(fixed.changed.map(\.style.image), ["b"])
        rt.set("free", .string("b"))
        XCTAssertTrue(rt.flush().needsLayout)
    }
}
