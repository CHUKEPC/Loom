import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class CodeFieldTests: XCTestCase {
    static let legacyBehaviour = [
        "cells: count x 40x40, 8 pt apart, 10 pt padding, centred in the frame, radius 10, grayBackground fill; digits in the 24 pt monospaced medium font at y 7, centred: testCellsUseTheLegacyGeometry",
        "the focused cell (window first responder, not locked) has a 1 pt accent border: testFocusBordersTheFirstEmptyCellAndLockingClearsIt",
        "a digit fills the focused cell and moves right; from the last cell to the first empty one; each typed digit reports an edit (takeError): testTypingFillsCellsMovesRightAndSubmitsOnTheLastCell",
        "a full code typed in the last cell submits (takeNext) once: testTypingFillsCellsMovesRightAndSubmitsOnTheLastCell",
        "Delete clears the focused cell and moves left without wrapping, and reports no edit to the screen: testDeleteClearsAndMovesLeft",
        "Tab and Right move right, Left moves left, both wrapping; Tab from the last cell of a full code submits: testTabAndArrowsWrapAndTabFromTheLastFullCellSubmits",
        "Return submits a full code, or focuses and shakes the first empty cell without a beep (invoke): testReturnSubmitsOrShakesTheFirstEmptyCell",
        "a non-digit key shakes the focused cell: testNonDigitShakesTheCell",
        "locked: keys are ignored, digits turn grayText, no border: testFocusBordersTheFirstEmptyCellAndLockingClearsIt, testLockedIgnoresKeys",
        "paste of exactly count digits fills every cell, focuses the last and submits once (legacy submitted twice); other lengths do nothing: testPasteFillsAndSubmitsOnce",
        "the screen clears or fills the code through the binding (moveToStart, insertAll): testTheBindingClearsAndFillsTheCells",
        "shake: the whole field moves 3 pt for 0.04 s x 4 autoreversed and beeps (View.shake): testShakeMovesTheWholeField",
        "VoiceOver: each cell is a text field \"Digit n of m\" valued with its digit: testVoiceOverCells",
    ]

    func make(count: Int = 5, code: String = "", locked: Bool = false) throws -> (NSWindow, LoomView) {
        let doc = try LoomCompiler.compile("""
        state code = "\(code)"
        state locked = \(locked)
        state edits = []
        state submits = []
        VStack(spacing: 0) { CodeField(count: \(count), code: $code).frame(width: \(count * 48 + 12), height: 40).disabled(locked).id("code").accessibility("Code").onChange { edits = edits + [newValue] }.onTap { submits = submits + [code] } }.padding(20)
        """)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 100), trust: .app)
        window.contentView = view
        view.updateNow()
        return (window, view)
    }

    func field(_ view: LoomView) throws -> LoomCodeFieldView {
        let e = try XCTUnwrap(view.element(id: "code"))
        return try XCTUnwrap((view.nativeControl(for: e) as? LoomCodeFieldControl)?.field)
    }

    func key(_ code: UInt16, _ view: NSView, _ characters: String = "") {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        view.keyDown(with: event)
    }

    func digit(_ d: Int, _ view: NSView) {
        key([29, 18, 19, 20, 21, 23, 22, 26, 28, 25][d], view, "\(d)")
    }

    func slot(_ view: LoomView, _ name: String) -> Value {
        view.runtime.value(of: name) ?? .null
    }

    func kinds(_ view: LoomView) -> [String] {
        guard case let .list(items) = slot(view, "edits") else { return [] }
        return items.map { item in
            guard case let .record(r) = item else { return "" }
            return r["kind"]?.text ?? ""
        }
    }

    func submits(_ view: LoomView) -> [String] {
        guard case let .list(items) = slot(view, "submits") else { return [] }
        return items.map(\.text)
    }

    func cells(_ f: LoomCodeFieldView) -> [CALayer] {
        f.layer?.sublayers ?? []
    }

    func testCellsUseTheLegacyGeometry() throws {
        let (w, view) = try make(count: 6, code: "12")
        let f = try field(view)
        XCTAssertEqual(view.element(id: "code")?.kind, .codeField)
        XCTAssertEqual(f.frame.size, CGSize(width: 300, height: 40))
        let c = cells(f)
        XCTAssertEqual(c.count, 6)
        XCTAssertEqual(c.map(\.frame.minX), [10, 58, 106, 154, 202, 250])
        XCTAssertEqual(c[0].frame.size, CGSize(width: 40, height: 40))
        XCTAssertEqual(c[0].cornerRadius, 10)
        XCTAssertEqual(c[0].backgroundColor, LoomTheme.light.color(nil, default: "surface"))
        let digit = try XCTUnwrap(c[0].sublayers?.first as? LoomTimeTextLayer)
        XCTAssertEqual(digit.string, "1")
        XCTAssertEqual(digit.frame.minY, 7)
        XCTAssertEqual(digit.frame.minX, ((40 - digit.frame.width) / 2).rounded())
        XCTAssertNil(c[2].sublayers?.first)
        XCTAssertTrue(view.hasTextInput)
        XCTAssertTrue(view.firstTextInputResponder() === f)
        w.close()
    }

    func testFocusBordersTheFirstEmptyCellAndLockingClearsIt() throws {
        let (w, view) = try make(code: "12")
        let f = try field(view)
        XCTAssertTrue(view.focusField(id: "code"))
        XCTAssertEqual(f.focusedCell, 2)
        let accent = LoomTheme.light.color(nil, default: "accent")
        XCTAssertEqual(cells(f).map { $0.borderColor == accent }, [false, false, true, false, false])
        view.runtime.set("locked", .bool(true))
        view.updateNow()
        XCTAssertTrue(cells(f).allSatisfy { $0.borderColor != accent })
        let digit = try XCTUnwrap(cells(f)[0].sublayers?.first as? LoomTimeTextLayer)
        XCTAssertEqual(digit.color, LoomTheme.light.color(nil, default: "secondary"))
        w.close()
    }

    func testTypingFillsCellsMovesRightAndSubmitsOnTheLastCell() throws {
        let (w, view) = try make(count: 4)
        let f = try field(view)
        XCTAssertTrue(view.focusField(id: "code"))
        digit(1, f)
        XCTAssertEqual(f.focusedCell, 1)
        digit(2, f)
        digit(3, f)
        XCTAssertEqual(submits(view), [])
        digit(4, f)
        view.updateNow()
        XCTAssertEqual(slot(view, "code"), .string("1234"))
        XCTAssertEqual(kinds(view), ["type", "type", "type", "type"])
        XCTAssertEqual(submits(view), ["1234"])
        XCTAssertEqual(f.focusedCell, 3)
        f.focus(1)
        digit(7, f)
        XCTAssertEqual(f.focusedCell, 2)
        XCTAssertEqual(submits(view), ["1234"])
        w.close()
    }

    func testLastCellMovesToTheFirstEmptyCell() throws {
        let (w, view) = try make(count: 4)
        let f = try field(view)
        f.focus(3)
        digit(9, f)
        XCTAssertEqual(f.focusedCell, 0)
        XCTAssertEqual(submits(view), [])
        w.close()
    }

    func testDeleteClearsAndMovesLeft() throws {
        let (w, view) = try make(count: 4, code: "123")
        let f = try field(view)
        f.focus(2)
        key(51, f)
        view.updateNow()
        XCTAssertEqual(slot(view, "code"), .string("12"))
        XCTAssertEqual(f.focusedCell, 1)
        XCTAssertEqual(kinds(view), ["delete"])
        f.focus(0)
        key(51, f)
        key(51, f)
        XCTAssertEqual(f.focusedCell, 0)
        view.updateNow()
        XCTAssertEqual(slot(view, "code"), .string("2"))
        w.close()
    }

    func testTabAndArrowsWrapAndTabFromTheLastFullCellSubmits() throws {
        let (w, view) = try make(count: 3, code: "12")
        let f = try field(view)
        f.focus(0)
        key(123, f)
        XCTAssertEqual(f.focusedCell, 2)
        key(124, f)
        XCTAssertEqual(f.focusedCell, 0)
        key(48, f)
        XCTAssertEqual(f.focusedCell, 1)
        XCTAssertEqual(submits(view), [])
        f.focus(2)
        digit(3, f)
        XCTAssertEqual(submits(view), ["123"])
        f.focus(2)
        key(48, f)
        XCTAssertEqual(f.focusedCell, 0)
        XCTAssertEqual(submits(view), ["123", "123"])
        w.close()
    }

    func testReturnSubmitsOrShakesTheFirstEmptyCell() throws {
        let (w, view) = try make(count: 4, code: "12")
        let f = try field(view)
        f.focus(0)
        key(36, f)
        XCTAssertEqual(submits(view), [])
        XCTAssertEqual(f.focusedCell, 2)
        XCTAssertNotNil(cells(f)[2].animation(forKey: "position"))
        XCTAssertNil(f.layer?.animation(forKey: "position"))
        view.runtime.set("code", .string("1234"))
        view.updateNow()
        key(36, f)
        XCTAssertEqual(submits(view), ["1234"])
        w.close()
    }

    func testNonDigitShakesTheCell() throws {
        let (w, view) = try make()
        let f = try field(view)
        f.focus(0)
        key(0, f, "a")
        XCTAssertNotNil(cells(f)[0].animation(forKey: "position"))
        XCTAssertEqual(kinds(view), [])
        w.close()
    }

    func testLockedIgnoresKeys() throws {
        let (w, view) = try make(locked: true)
        let f = try field(view)
        f.focus(0)
        digit(5, f)
        key(36, f)
        view.updateNow()
        XCTAssertEqual(slot(view, "code"), .string(""))
        XCTAssertEqual(submits(view), [])
        w.close()
    }

    func testPasteFillsAndSubmitsOnce() throws {
        let (w, view) = try make(count: 5)
        let f = try field(view)
        f.focus(0)
        f.insert([1, 2, 3])
        XCTAssertEqual(f.code, "")
        f.insert([5, 4, 3, 2, 1])
        view.updateNow()
        XCTAssertEqual(slot(view, "code"), .string("54321"))
        XCTAssertEqual(kinds(view), ["paste"])
        XCTAssertEqual(submits(view), ["54321"])
        XCTAssertEqual(f.focusedCell, 4)
        w.close()
    }

    func testTheBindingClearsAndFillsTheCells() throws {
        let (w, view) = try make(count: 4, code: "1234")
        let f = try field(view)
        XCTAssertTrue(view.focusField(id: "code"))
        XCTAssertEqual(f.focusedCell, 3)
        view.runtime.set("code", .string(""))
        view.updateNow()
        XCTAssertEqual(f.code, "")
        XCTAssertEqual(f.focusedCell, 0)
        view.runtime.set("code", .string("98"))
        view.updateNow()
        XCTAssertEqual(f.code, "98")
        XCTAssertEqual(f.focusedCell, 2)
        XCTAssertEqual(kinds(view), [])
        w.close()
    }

    func testShakeMovesTheWholeField() throws {
        let (w, view) = try make()
        let f = try field(view)
        view.shake(id: "code", silent: false)
        let a = try XCTUnwrap(f.layer?.animation(forKey: "position") as? CABasicAnimation)
        XCTAssertEqual(a.duration, 0.04)
        XCTAssertEqual(a.repeatCount, 4)
        XCTAssertTrue(a.autoreverses)
        view.shake(id: "code", silent: true)
        XCTAssertEqual(f.focusedCell, 0)
        XCTAssertNotNil(cells(f)[0].animation(forKey: "position"))
        w.close()
    }

    func testVoiceOverCells() throws {
        let (w, view) = try make(count: 3, code: "7")
        let f = try field(view)
        XCTAssertEqual(f.accessibilityLabel(), "Code")
        let children = try XCTUnwrap(f.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(children.count, 3)
        XCTAssertEqual(children[0].accessibilityRole(), .textField)
        XCTAssertEqual(children[0].accessibilityLabel(), "Digit 1 of 3")
        XCTAssertEqual(children[0].accessibilityValue() as? String, "7")
        XCTAssertEqual(children[1].accessibilityValue() as? String, "")
        w.close()
    }
}
