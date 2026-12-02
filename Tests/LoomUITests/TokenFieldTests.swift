import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TokenFieldTests: XCTestCase {
    func make(_ source: String, theme: LoomTheme = .light) throws -> (NSWindow, LoomView) {
        let doc = try LoomCompiler.compile(source)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: theme, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 200), trust: .app)
        window.contentView = view
        view.updateNow()
        return (window, view)
    }

    func field(_ view: LoomView) -> LoomTokenizedView? {
        guard let e = view.element(id: "t") else { return nil }
        return (view.nativeControl(for: e) as? LoomTokenFieldControl)?.field
    }

    static let source = """
    state toks = [["id": 1, "title": "Alice"], ["id": 2, "title": "Bob Smith"], ["id": 3, "title": "Charlie Brown"]]
    state q = ""
    state seen = ""
    state removed = 0
    VStack(spacing: 0, alignment: .leading) { TokenField("Find", text: $q, tokens: toks, failed: [2]).id("t").frame(width: 340).onChange { seen = newValue }.onRemove { removed = id }; Spacer() }
    """

    func testCompilesToANativeTokenizedViewSizedByItsRows() throws {
        let (w, view) = try make(TokenFieldTests.source)
        let f = try XCTUnwrap(field(view))
        XCTAssertEqual(f.style.placeholder, "Find")
        XCTAssertEqual(f.tokens.map(\.title), ["Alice", "Bob Smith", "Charlie Brown"])
        XCTAssertEqual(f.frame.width, 340)
        XCTAssertEqual(f.frame.height, LoomTokenizedView.height(titles: ["Alice", "Bob Smith", "Charlie Brown"], width: 340))
        XCTAssertTrue(f.frame.height > 30)
        XCTAssertEqual(view.element(id: "t")?.frame.height, f.frame.height)
        XCTAssertTrue(f.superview === view)
        w.close()
    }

    func testNativeTokenTitleFontParticipatesInMeasurementAndRendering() throws {
        var theme = LoomTheme.light
        let font = NSFont.monospacedDigitSystemFont(ofSize: 19, weight: .regular)
        theme.nativeFonts["tokenTitle"] = font
        let (w, view) = try make(TokenFieldTests.source, theme: theme)
        let field = try XCTUnwrap(field(view))
        let expectedHeight = LoomTokenizedView.height(titles: field.tokens.map(\.title), width: 340, font: font)
        XCTAssertEqual(field.style.font, font)
        XCTAssertEqual(field.frame.height, expectedHeight)
        XCTAssertEqual(view.element(id: "t")?.frame.height, expectedHeight)
        w.close()
    }

    func testTypingWritesTheBindingAndBackspaceRunsOnRemove() throws {
        let (w, view) = try make(TokenFieldTests.source)
        let f = try XCTUnwrap(field(view))
        f.setString("hello")
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "q"), .string("hello"))
        XCTAssertEqual(view.runtime.value(of: "seen"), .string("hello"))
        f.setString("")
        view.updateNow()
        XCTAssertTrue(f.perform(command: #selector(NSResponder.deleteBackward(_:))))
        XCTAssertTrue(f.perform(command: #selector(NSResponder.deleteBackward(_:))))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "removed"), .int(3))
        w.close()
    }

    func testSlotChangesAddAndRemoveTokensAndResizeTheElement() throws {
        let (w, view) = try make(TokenFieldTests.source)
        let f = try XCTUnwrap(field(view))
        view.runtime.set("toks", .list([.record(["id": .int(1), "title": .string("Alice")])]))
        view.updateNow()
        XCTAssertEqual(f.tokens.map(\.id), [1])
        XCTAssertEqual(f.frame.height, 30)
        XCTAssertEqual(view.element(id: "t")?.frame.height, 30)
        view.runtime.set("q", .string("abc"))
        view.updateNow()
        XCTAssertEqual(f.query, "abc")
        w.close()
    }

    func testResizingReusesFittingTitlesAndRedrawsForTruncationThemeAndScale() throws {
        final class BackingWindow: NSWindow {
            var scale: CGFloat = 1
            override var backingScaleFactor: CGFloat { scale }
        }

        let source = """
        state q = ""
        state toks = []
        TokenField("Find", text: $q, tokens: toks).fillWidth().id("t")
        """
        let document = try LoomCompiler.compile(source)
        let frame = CGRect(x: 0, y: 0, width: 520, height: 220)
        let window = BackingWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let titles: [Value] = [.string("Plans"), .string(String(repeating: "Draft for review ", count: 5))]
        let view = LoomView(document: document, theme: .light, initialState: ["toks": .list(titles)], frame: frame)
        window.contentView = view
        view.updateNow()
        let control = try XCTUnwrap(field(view))
        let layers = (control.container.sublayers ?? []).compactMap { $0 as? LoomTokenizedView.TokenLayer }
        let short = try XCTUnwrap(layers.first)
        let long = try XCTUnwrap(layers.last)
        let shortRaster = try XCTUnwrap(short.title.contents as AnyObject?)
        let longRaster = try XCTUnwrap(long.title.contents as AnyObject?)
        let longWidth = long.bounds.width

        view.setFrameSize(CGSize(width: 145, height: frame.height))
        view.updateNow()
        XCTAssertTrue(short.title.contents as AnyObject? === shortRaster)
        XCTAssertFalse(long.title.contents as AnyObject? === longRaster)
        XCTAssertLessThan(long.bounds.width, longWidth)

        view.setFrameSize(frame.size)
        view.updateNow()
        XCTAssertTrue(short.title.contents as AnyObject? === shortRaster)
        XCTAssertEqual(long.bounds.width, longWidth)

        window.scale = 2
        control.viewDidChangeBackingProperties()
        XCTAssertEqual(short.title.contentsScale, 2)
        let scaledRaster = try XCTUnwrap(short.title.contents as AnyObject?)
        XCTAssertFalse(scaledRaster === shortRaster)

        view.theme = .dark
        view.updateNow()
        XCTAssertFalse(short.title.contents as AnyObject? === scaledRaster)
    }

    func testFailedTokensAreMarked() throws {
        let (w, view) = try make(TokenFieldTests.source)
        let f = try XCTUnwrap(field(view))
        let failed = (f.container.sublayers ?? []).compactMap { $0 as? LoomTokenizedView.TokenLayer }.filter(\.isFailed).map(\.token.id)
        XCTAssertEqual(failed, [2])
        w.close()
    }
}
