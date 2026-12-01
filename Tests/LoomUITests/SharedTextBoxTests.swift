import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class SharedTextBoxTests: XCTestCase {
    private let source = """
    VStack(spacing: 0) {
        Text("A shared title that wraps across the width of the card").frame(width: 120)
        Text("Second line of text")
    }
    """

    private func view(_ theme: LoomTheme = .light) throws -> LoomView {
        LoomView(document: try Document(data: LoomCompiler.compile(source).encoded()), theme: theme, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    }

    private func boxes(_ view: LoomView) -> [TextBox] {
        var found: [TextBox] = []
        view.runtime.root.forEachDescendant { if let b = $0.textLayout as? TextBox { found.append(b) } }
        return found
    }

    override func setUp() {
        super.setUp()
        LoomSharedTextBoxes.shared.removeAll()
    }

    func testASecondViewReusesTheShapedBoxesWithoutShaping() throws {
        let first = try view()
        let second = try view()
        XCTAssertEqual(boxes(first).count, 2)
        XCTAssertEqual(second.textSystem.layouts, 0, "the second view shapes nothing")
        for (a, b) in zip(boxes(first), boxes(second)) { XCTAssertTrue(a === b) }
        XCTAssertEqual(boxes(first).map(\.size), boxes(second).map(\.size))
    }

    func testAnotherPaletteShapesItsOwnBoxes() throws {
        let light = try view(.light)
        let dark = try view(.dark)
        XCTAssertGreaterThan(dark.textSystem.layouts, 0)
        for (a, b) in zip(boxes(light), boxes(dark)) { XCTAssertFalse(a === b) }
    }

    func testThePaletteKeyFollowsColoursFontsAndAppearance() {
        let light = LoomSharedTextBoxes.palette(.light)
        XCTAssertEqual(LoomSharedTextBoxes.palette(.light), light)
        XCTAssertNotEqual(LoomSharedTextBoxes.palette(.dark), light)
        var recoloured = LoomTheme.light
        recoloured.colors["text"] = LoomTheme.rgb(0x123456)
        XCTAssertNotEqual(LoomSharedTextBoxes.palette(recoloured), light)
        var resized = LoomTheme.light
        resized.fontSizes["body"] = (21, "regular")
        XCTAssertNotEqual(LoomSharedTextBoxes.palette(resized), light)
        XCTAssertEqual(LoomSharedTextBoxes.palette(.light), light)
    }

    func testThePoolIsBoundedAndPurged() throws {
        let pool = LoomSharedTextBoxes(limit: 3)
        let box = TextBox(key: TextKey(text: "x", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false), width: 10, lines: [], origins: [], size: .zero)
        for i in 0..<5 {
            pool.set(LoomSharedTextBoxes.Key(palette: 1, text: TextKey(text: "\(i)", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false), width: 10), box)
        }
        XCTAssertEqual(pool.count, 3)
        _ = try view()
        XCTAssertGreaterThan(LoomSharedTextBoxes.shared.count, 0)
        LoomCaches.purge()
        XCTAssertEqual(LoomSharedTextBoxes.shared.count, 0)
    }

    func testThePoolDoesNotKeepReleasedBoxes() {
        let pool = LoomSharedTextBoxes(limit: 8)
        let key = LoomSharedTextBoxes.Key(palette: 1, text: TextKey(text: "gone", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false), width: 10)
        var box: TextBox? = TextBox(key: key.text, width: 10, lines: [], origins: [], size: .zero)
        pool.set(key, box!)
        XCTAssertTrue(pool.get(key) === box)
        box = nil
        XCTAssertNil(pool.get(key))
    }
}
