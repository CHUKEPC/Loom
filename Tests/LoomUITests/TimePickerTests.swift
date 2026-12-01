import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TimePickerTests: XCTestCase {
    static let legacyBehaviour = [
        "fields: hours and minutes, plus seconds while the time has seconds, two-digit text + 6 x text + 4, grey colons; minutes 30 pt from the trailing edge without seconds, centred with them: testIsANativeFieldInputWithTwoFieldsAndTheLegacyLayout, testSecondsAddAThirdFieldAndCentreTheMinutes",
        "the focused field (window first responder) is filled with accent at radius 4, its digits in underSelectedColor: testFocusFillsTheFieldWithAccentAndEscapeResigns",
        "a typed digit (row or keypad) replaces the value first; a second one appends while the value is 1-9, clamps to 23 or 59 and moves right: testTypedDigitsReplaceThenAppendAndMoveRight, testASecondDigitAfterZeroOrTenReplacesAndStays, testKeypadDigitsAndSecondsAppend",
        "Tab and Right move right, Left moves left, wrapping over two or three fields: testTabRightAndLeftCycleTheFields, testWithoutSecondsLeftFromHoursAndRightFromMinutesWrap",
        "Escape resigns the field: testFocusFillsTheFieldWithAccentAndEscapeResigns",
        "a click focuses the field under the pointer; a click on the pill between fields or on a neighbouring label changes nothing: testAClickFocusesTheFieldUnderThePointer, testClicksOutsideTheFieldsDontFocus",
        "every accepted edit reports the new time (update); the picker shows the screen's time, so an edit the screen doesn't keep is undone: testTypedDigitsReplaceThenAppendAndMoveRight, testThePickerAlwaysShowsTheScreensTime",
        "VoiceOver: a Time group (or its caption) valued HH:MM[:SS] with Hours/Minutes/Seconds incrementors that wrap: testVoiceOverGroupWithWrappingIncrementors",
        "shake: the picker (with its glass) moves 3 pt for 0.04 s x 4 autoreversed: testShakeMovesThePickerLayerAsTheLegacyShake",
        "keyboard focus in a modal: the screen focuses it as a field input, and the host passes Tab, Left and Right to the focused field (TimePickerHost): testTheHostPassesTabAndArrowsToTheFocusedFieldOnly",
    ]

    func make(_ time: String = "[\"hours\": 9, \"minutes\": 5, \"seconds\": nil]", label: String = "", keep: Bool = true) throws -> (NSWindow, LoomView) {
        let accessibility = label.isEmpty ? "" : ".accessibility(\"\(label)\")"
        let doc = try LoomCompiler.compile("""
        state time = \(time)
        state seen = nil
        state changes = 0
        VStack(spacing: 0, alignment: .leading) { Text("Opening").id("label"); TimePicker(time: time).frame(width: 120, height: 30).glass(radius: 16).id("t")\(accessibility).onChange { \(keep ? "time = newValue; " : "")seen = newValue; changes = changes + 1 }; Spacer() }.padding(20)
        """)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 100), trust: .app)
        window.contentView = view
        view.updateNow()
        return (window, view)
    }

    func picker(_ view: LoomView) throws -> LoomTimePickerView {
        let e = try XCTUnwrap(view.element(id: "t"))
        return try XCTUnwrap((view.nativeControl(for: e) as? LoomTimePickerControl)?.picker)
    }

    func key(_ code: UInt16, _ view: NSView) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        view.keyDown(with: event)
    }

    func digit(_ d: Int, _ view: NSView) {
        key([29, 18, 19, 20, 21, 23, 22, 26, 28, 25][d], view)
    }

    func time(_ h: Int, _ m: Int, _ s: Int? = nil) -> Value {
        .record(["hours": .int(h), "minutes": .int(m), "seconds": s.map { .int($0) } ?? .null])
    }

    func testIsANativeFieldInputWithTwoFieldsAndTheLegacyLayout() throws {
        let (w, view) = try make()
        let p = try picker(view)
        XCTAssertEqual(view.element(id: "t")?.kind, .timePicker)
        XCTAssertTrue(p.superview === view)
        XCTAssertEqual(p.frame.size, CGSize(width: 120, height: 30))
        let fields = p.layer?.sublayers?.compactMap { $0 as? LoomTimeTextLayer }.filter { $0.radius == 4 } ?? []
        XCTAssertEqual(fields.count, 2)
        XCTAssertEqual(fields.map(\.string), ["09", "05"])
        let minutes = fields[1].frame
        XCTAssertEqual(minutes.maxX, 120 - 30)
        XCTAssertEqual(minutes.minY, ((30 - minutes.height) / 2).rounded())
        XCTAssertEqual(fields[0].frame.width, fields[0].measure().width)
        XCTAssertTrue(view.hasTextInput)
        XCTAssertTrue(view.firstTextInputResponder() === p)
        w.close()
    }

    func testSecondsAddAThirdFieldAndCentreTheMinutes() throws {
        let (w, view) = try make("[\"hours\": 1, \"minutes\": 2, \"seconds\": 3]")
        let p = try picker(view)
        let fields = p.layer?.sublayers?.compactMap { $0 as? LoomTimeTextLayer }.filter { $0.radius == 4 } ?? []
        XCTAssertEqual(fields.map(\.string), ["01", "02", "03"])
        XCTAssertEqual(fields[1].frame.minX, ((120 - fields[1].frame.width) / 2).rounded())
        let separators = p.layer?.sublayers?.compactMap { $0 as? LoomTimeTextLayer }.filter { $0.radius == 0 } ?? []
        XCTAssertEqual(separators.map(\.isHidden), [false, false])
        XCTAssertEqual(separators[0].frame.maxX, fields[1].frame.minX - 2)
        XCTAssertEqual(separators[1].frame.minX, fields[1].frame.maxX + 3)
        XCTAssertEqual(fields[2].frame.minX, fields[1].frame.maxX + separators[0].frame.width + 5)
        XCTAssertEqual(fields[0].frame.minX, fields[1].frame.minX - fields[0].frame.width - separators[0].frame.width - 5)
        w.close()
    }

    func testFocusFillsTheFieldWithAccentAndEscapeResigns() throws {
        let (w, view) = try make()
        let p = try picker(view)
        let fields = p.layer?.sublayers?.compactMap { $0 as? LoomTimeTextLayer }.filter { $0.radius == 4 } ?? []
        XCTAssertNil(fields[0].fill)
        XCTAssertTrue(view.focusField(id: "t"))
        XCTAssertTrue(w.firstResponder === p)
        XCTAssertTrue(view.focusesKeyField)
        XCTAssertEqual(p.focusedField, 0)
        XCTAssertEqual(fields[0].fill, LoomTheme.light.color(nil, default: "accent"))
        XCTAssertEqual(fields[0].color, LoomTheme.light.color(nil, default: "accentText"))
        XCTAssertNil(fields[1].fill)
        key(53, p)
        XCTAssertFalse(w.firstResponder === p)
        XCTAssertFalse(view.focusesKeyField)
        XCTAssertNil(fields[0].fill)
        XCTAssertEqual(fields[0].color, LoomTheme.light.color(nil, default: "text"))
        w.close()
    }

    func testTypedDigitsReplaceThenAppendAndMoveRight() throws {
        let (w, view) = try make()
        let p = try picker(view)
        XCTAssertTrue(view.focusField(id: "t"))
        digit(1, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(1, 5))
        XCTAssertEqual(p.focusedField, 0)
        digit(7, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(17, 5))
        XCTAssertEqual(p.focusedField, 1)
        digit(3, p)
        digit(9, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(17, 39))
        XCTAssertEqual(p.focusedField, 0)
        digit(2, p)
        digit(9, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(23, 39))
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(6))
        w.close()
    }

    func testASecondDigitAfterZeroOrTenReplacesAndStays() throws {
        let (w, view) = try make()
        let p = try picker(view)
        XCTAssertTrue(view.focusField(id: "t"))
        digit(0, p)
        digit(4, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(4, 5))
        XCTAssertEqual(p.focusedField, 0)
        key(124, p)
        digit(6, p)
        digit(8, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(4, 59))
        XCTAssertEqual(p.focusedField, 0)
        w.close()
    }

    func testTabRightAndLeftCycleTheFields() throws {
        let (w, view) = try make("[\"hours\": 1, \"minutes\": 2, \"seconds\": 3]")
        let p = try picker(view)
        XCTAssertTrue(view.focusField(id: "t"))
        key(48, p)
        XCTAssertEqual(p.focusedField, 1)
        key(124, p)
        XCTAssertEqual(p.focusedField, 2)
        key(48, p)
        XCTAssertEqual(p.focusedField, 0)
        key(123, p)
        XCTAssertEqual(p.focusedField, 2)
        key(123, p)
        XCTAssertEqual(p.focusedField, 1)
        digit(4, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(1, 4, 3))
        w.close()
    }

    func testWithoutSecondsLeftFromHoursAndRightFromMinutesWrap() throws {
        let (w, view) = try make()
        let p = try picker(view)
        XCTAssertTrue(view.focusField(id: "t"))
        key(123, p)
        XCTAssertEqual(p.focusedField, 1)
        key(124, p)
        XCTAssertEqual(p.focusedField, 0)
        w.close()
    }

    func testAClickFocusesTheFieldUnderThePointer() throws {
        let (w, view) = try make()
        let p = try picker(view)
        let minutes = (p.layer?.sublayers?.compactMap { $0 as? LoomTimeTextLayer }.filter { $0.radius == 4 } ?? [])[1].frame
        let point = p.convert(CGPoint(x: minutes.midX, y: minutes.midY), to: nil)
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        XCTAssertTrue(view.hitTest(try XCTUnwrap(view.superview).convert(point, from: nil)) === p)
        XCTAssertFalse(view.hitTest(try XCTUnwrap(view.superview).convert(p.convert(CGPoint(x: 4, y: 15), to: nil), from: nil)) === p)
        p.mouseDown(with: event)
        XCTAssertTrue(w.firstResponder === p)
        XCTAssertEqual(p.focusedField, 1)
        digit(8, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(9, 8))
        w.close()
    }

    func testThePickerAlwaysShowsTheScreensTime() throws {
        let (w, view) = try make(keep: false)
        let p = try picker(view)
        view.runtime.set("time", time(18, 45, 30))
        view.updateNow()
        let fields = p.layer?.sublayers?.compactMap { $0 as? LoomTimeTextLayer }.filter { $0.radius == 4 } ?? []
        XCTAssertEqual(fields.map(\.string), ["18", "45", "30"])
        XCTAssertTrue(view.focusField(id: "t"))
        digit(2, p)
        XCTAssertEqual(p.time, LoomTimeValue(hours: 2, minutes: 45, seconds: 30))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(2, 45, 30))
        XCTAssertEqual(p.time, LoomTimeValue(hours: 18, minutes: 45, seconds: 30))
        XCTAssertEqual(fields.map(\.string), ["18", "45", "30"])
        w.close()
    }

    func testKeypadDigitsAndSecondsAppend() throws {
        let (w, view) = try make("[\"hours\": 1, \"minutes\": 2, \"seconds\": 3]")
        let p = try picker(view)
        XCTAssertTrue(view.focusField(id: "t"))
        key(48, p)
        key(48, p)
        XCTAssertEqual(p.focusedField, 2)
        key(87, p)
        key(92, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(1, 2, 59))
        XCTAssertEqual(p.focusedField, 0)
        key(82, p)
        key(91, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(8, 2, 59))
        XCTAssertEqual(p.focusedField, 0)
        w.close()
    }

    func click(_ point: CGPoint, _ w: NSWindow) {
        w.sendEvent(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        w.sendEvent(NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!)
    }

    func testClicksOutsideTheFieldsDontFocus() throws {
        let (w, view) = try make()
        w.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        w.orderFrontRegardless()
        let p = try picker(view)
        let fields = (p.layer?.sublayers?.compactMap { $0 as? LoomTimeTextLayer }.filter { $0.radius == 4 } ?? []).map(\.frame)
        click(p.convert(CGPoint(x: 4, y: 15), to: nil), w)
        XCTAssertFalse(w.firstResponder === p)
        let label = try XCTUnwrap(view.element(id: "label"))
        let labelFrame = view.absoluteFrame(label)
        click(view.convert(CGPoint(x: labelFrame.midX, y: labelFrame.midY), to: nil), w)
        XCTAssertFalse(w.firstResponder === p)
        click(p.convert(CGPoint(x: fields[1].midX, y: fields[1].midY), to: nil), w)
        XCTAssertTrue(w.firstResponder === p)
        XCTAssertEqual(p.focusedField, 1)
        click(p.convert(CGPoint(x: (fields[0].maxX + fields[1].minX) / 2, y: 15), to: nil), w)
        XCTAssertTrue(w.firstResponder === p)
        XCTAssertEqual(p.focusedField, 1)
        w.close()
    }

    func testVoiceOverGroupWithWrappingIncrementors() throws {
        let (w, view) = try make("[\"hours\": 23, \"minutes\": 0, \"seconds\": nil]")
        let p = try picker(view)
        XCTAssertTrue(view.accessibilityChildren()?.contains { $0 as AnyObject === p } ?? false)
        XCTAssertEqual(p.accessibilityRole(), .group)
        XCTAssertEqual(p.accessibilityLabel(), "Time")
        XCTAssertEqual(p.accessibilityValue() as? String, "23:00")
        let fields = (p.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        XCTAssertEqual(fields.map { $0.accessibilityLabel() }, ["Hours", "Minutes"])
        XCTAssertTrue(fields.allSatisfy { $0.accessibilityRole() == .incrementor })
        XCTAssertTrue(fields[0].accessibilityPerformIncrement())
        XCTAssertTrue(fields[1].accessibilityPerformDecrement())
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(0, 59))
        XCTAssertEqual(p.accessibilityValue() as? String, "00:59")
        XCTAssertEqual(fields.map { $0.accessibilityValue() as? String }, ["0", "59"])
        w.close()

        let (w2, labelled) = try make(label: "Opening Time")
        XCTAssertEqual(try picker(labelled).accessibilityLabel(), "Opening Time")
        w2.close()
    }

    func testTheHostPassesTabAndArrowsToTheFocusedFieldOnly() throws {
        let (w, view) = try make()
        XCTAssertTrue(view.runtime.document.hasKeyFields)
        XCTAssertFalse(view.keyFieldTakes(48))
        XCTAssertTrue(view.focusField(id: "t"))
        XCTAssertEqual([48, 123, 124, 36, 53, 18, 125].map { view.keyFieldTakes($0) }, [true, true, true, false, false, false, false])
        w.makeFirstResponder(nil)
        XCTAssertFalse(view.keyFieldTakes(48))
        w.close()
    }

    func testShakeMovesThePickerLayerAsTheLegacyShake() throws {
        let (w, view) = try make()
        let p = try picker(view)
        view.shake(id: "t", silent: true)
        let shake = try XCTUnwrap(p.layer?.animation(forKey: "position") as? CABasicAnimation)
        XCTAssertEqual(shake.duration, 0.04)
        XCTAssertEqual(shake.repeatCount, 4)
        XCTAssertTrue(shake.autoreverses)
        w.close()
    }

    func testThemeChangeRecolours() throws {
        let (w, view) = try make()
        let p = try picker(view)
        view.theme = .dark
        view.updateNow()
        let fields = p.layer?.sublayers?.compactMap { $0 as? LoomTimeTextLayer }.filter { $0.radius == 4 } ?? []
        XCTAssertEqual(fields[0].color, LoomTheme.dark.color(nil, default: "text"))
        w.close()
    }
}
