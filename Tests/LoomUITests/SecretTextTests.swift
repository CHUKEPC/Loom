import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

final class SecretTextTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    private let source = """
    state shown = ""
    state pasted = []
    VStack(alignment: .leading) {
        Text("").secretText("phrase.0").id("word")
        Text("plain").id("plain")
        TextField("Secret").secretField("field").id("secretField").frame(width: 200, height: 20)
        TextField("Open").id("openField").frame(width: 200, height: 20)
    }.padding(20)
    on paste(id, text) { pasted = pasted + [text] }
    """

    private func make(_ source: String) throws -> (NSWindow, LoomView) {
        let doc = try LoomCompiler.compile(source)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 200), trust: .app)
        window.contentView = view
        return (window, view)
    }

    private func box(_ view: LoomView, _ id: String) throws -> TextBox? {
        try XCTUnwrap(view.element(id: id)).textLayout as? TextBox
    }

    func testTheHostTextLaysOutAndRedrawsWithoutEnteringTheDocument() throws {
        let (w, view) = try make(source)
        view.setSecretText("abandon", for: "phrase.0")
        view.updateNow()
        XCTAssertEqual(try box(view, "word")?.string as String?, "abandon")
        let width = try XCTUnwrap(view.element(id: "word")).frame.width
        XCTAssertGreaterThan(width, 0)
        view.setSecretText("ability", for: "phrase.0")
        view.updateNow()
        XCTAssertEqual(try box(view, "word")?.string as String?, "ability")
        view.setSecretText(nil, for: "phrase.0")
        view.updateNow()
        XCTAssertEqual(try box(view, "word")?.string as String?, "")
        XCTAssertLessThan(try XCTUnwrap(view.element(id: "word")).frame.width, width)
        w.close()
    }

    func testTheTextSetAfterTheViewShowedReplacesAnEmptyOne() throws {
        let (w, view) = try make(source)
        view.updateNow()
        let empty = try XCTUnwrap(view.element(id: "word")).frame.width
        view.setSecretText("zoo", for: "phrase.0")
        view.updateNow()
        XCTAssertEqual(try box(view, "word")?.string as String?, "zoo")
        XCTAssertGreaterThan(try XCTUnwrap(view.element(id: "word")).frame.width, empty)
        w.close()
    }

    func testNoStateValueNorTheEncodedDocumentHoldsTheText() throws {
        let (w, view) = try make(source)
        view.setSecretText("abandon", for: "phrase.0")
        view.updateNow()
        let state = view.runtime.document.state.map { "\($0.name)=\(String(describing: view.runtime.value(of: $0.name)))" }.joined(separator: "\n")
        XCTAssertFalse(state.contains("abandon"))
        XCTAssertEqual(try XCTUnwrap(view.element(id: "word")).style.text, "")
        XCTAssertNil(view.runtime.document.encoded().range(of: Data("abandon".utf8)))
        w.close()
    }

    func testTheAgentTreeShowsASecureViewWithoutText() throws {
        let (w, view) = try make(source)
        view.setSecretText("abandon", for: "phrase.0")
        view.updateNow()
        let items = view.agentTree(limit: 40)
        let word = items.first { ($0["id"] as? String) == "word" }
        XCTAssertEqual(word?["secure"] as? Bool, true)
        XCTAssertNil(word?["text"])
        XCTAssertFalse(items.contains { ($0["text"] as? String)?.contains("abandon") == true })
        XCTAssertNil(view.findTappable("abandon"))
        w.close()
    }

    func testAViewsWithoutTheModifierKeepTheirText() throws {
        let (w, view) = try make(source)
        view.setSecretText("abandon", for: "phrase.0")
        view.updateNow()
        XCTAssertEqual(try box(view, "plain")?.string as String?, "plain")
        XCTAssertEqual(try XCTUnwrap(view.element(id: "plain")).style.secretText, "")
        XCTAssertEqual(try XCTUnwrap(view.element(id: "word")).style.secretText, "phrase.0")
        w.close()
    }

    func testTheSecretTextIsKeptOutOfTheSharedTextCache() throws {
        let (w, view) = try make("Text(\"\").secretText(\"phrase.0\").id(\"word\")")
        let before = LoomSharedTextBoxes.shared.count
        view.setSecretText("abandon-secret-word", for: "phrase.0")
        view.updateNow()
        XCTAssertEqual(try box(view, "word")?.key.secret, true)
        XCTAssertEqual(LoomSharedTextBoxes.shared.count, before)
        w.close()
    }

    func testThePasteHandlerGetsNoTextWhileASecretFieldHasTheKeyboard() throws {
        let (w, view) = try make(source)
        view.updateNow()
        XCTAssertTrue(view.focusField(id: "secretField"))
        XCTAssertTrue(view.paste("abandon ability"))
        XCTAssertTrue(view.focusField(id: "openField"))
        XCTAssertTrue(view.paste("able"))
        XCTAssertEqual(view.runtime.value(of: "pasted"), .list([.string(""), .string("able")]))
        w.close()
    }

    func testASecretTextNeverFlattensNorReachesTheFlatImageCache() throws {
        let (w, view) = try make("""
        VStack(alignment: .leading) {
            VStack { Text("").secretText("phrase.0").id("word") }.id("secretRow")
            VStack { Text("plain").id("plain") }.id("plainRow")
        }
        """)
        view.setSecretText("abandon", for: "phrase.0")
        view.updateNow()
        XCTAssertTrue(Flattener.isFlattenable(try XCTUnwrap(view.element(id: "plainRow"))))
        XCTAssertFalse(Flattener.isFlattenable(try XCTUnwrap(view.element(id: "secretRow"))))
        let secretBox = try XCTUnwrap(try box(view, "word"))
        let ops: [DrawOp] = [.text(CGRect(x: 0, y: 0, width: 80, height: 20), secretBox, CGColor(gray: 0, alpha: 1), Insets(), .start)]
        XCTAssertNil(FlatImageKey(ops, size: CGSize(width: 80, height: 20), scale: 2, space: CGColorSpaceCreateDeviceRGB()))
        w.close()
    }

    func testTheCompilerRejectsSecretTextWithSelectionMarkdownOrSpans() throws {
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"\").secretText(\"a\").selectable()"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"\").secretText(\"a\").markdown()"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text { Span(\"x\") }.secretText(\"a\")"))
        XCTAssertNoThrow(try LoomCompiler.compile("Text(\"\").secretText(\"a\").font(size: 17)"))
    }

    func testTheCompilerRejectsSecretTextOnAnotherView() throws {
        XCTAssertThrowsError(try LoomCompiler.compile("TextField(\"x\").secretText(\"a\")"))
        XCTAssertThrowsError(try LoomCompiler.compile("Rect().secretText(\"a\")"))
        XCTAssertNoThrow(try LoomCompiler.compile("Text(\"\").secretText(\"a\")"))
    }
}
