import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ColorPickerTests: XCTestCase {
    static let legacyBehaviour = [
        "the hue/saturation plane fills the width and height - 40; hue runs left to right, saturation from 1 at the top to 0 at the bottom: testIsANativeControlWithTheLegacyLayout, testAPressInThePlanePicksHueAndSaturation",
        "the brightness bar is 42 pt in from both sides, 29 pt tall, 40 pt from the bottom; brightness runs from 1 at its left to 0 at its right: testAPressOnTheBarPicksBrightnessAndKeepsTheHue",
        "the 45 pt knob centres on the colour, kept inside the plane; the 12x42 pointer sits at the brightness, 46 pt from the bottom: testIsANativeControlWithTheLegacyLayout",
        "a press on the bar or the pointer drags brightness, anywhere else drags the colour, for the whole gesture: testAPressOnTheBarPicksBrightnessAndKeepsTheHue, testAGestureStaysOnThePartItStartedOn",
        "drags clamp to the plane and the bar; a drag's x never goes below 1 pt: testDragsClampToThePlane",
        "every press, changed drag step and release reports the colour (onChange, #rrggbb): testPressDragAndReleaseReportTheColour",
        "the screen's colour sets the picker; a colour equal to the picker's own (8-bit hex) keeps its hue and saturation, as at brightness 0: testTheScreensColourSetsThePickerButItsOwnEchoDoesNot",
        "no animations, no work at rest: testNoAnimationsAndNothingRedrawsAtRest",
    ]

    func make(_ color: String = "#2481cc", keep: Bool = true, width: CGFloat = 350, height: CGFloat = 122) throws -> (NSWindow, LoomView) {
        let doc = try LoomCompiler.compile("""
        state color = "\(color)"
        state seen = []
        VStack(spacing: 0, alignment: .leading) { ColorPicker(color: color).frame(width: \(Int(width)), height: \(Int(height))).id("p").onChange { \(keep ? "color = newValue; " : "")seen = seen + [newValue] } }
        """)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: width, height: height), trust: .app)
        window.contentView = view
        view.updateNow()
        return (window, view)
    }

    func picker(_ view: LoomView) throws -> LoomColorPickerView {
        let e = try XCTUnwrap(view.element(id: "p"))
        let p = try XCTUnwrap((view.nativeControl(for: e) as? LoomColorPickerControl)?.picker)
        p.flush()
        return p
    }

    func mouse(_ type: NSEvent.EventType, _ view: NSView, _ p: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func gesture(_ view: NSView, _ points: [CGPoint], release: Bool = true) {
        view.mouseDown(with: mouse(.leftMouseDown, view, points[0]))
        for p in points.dropFirst() { view.mouseDragged(with: mouse(.leftMouseDragged, view, p)) }
        if release { view.mouseUp(with: mouse(.leftMouseUp, view, points.last!)) }
    }

    func seen(_ view: LoomView) -> [String] {
        view.runtime.value(of: "seen")?.asList?.compactMap(\.asString) ?? []
    }

    func sublayers(_ p: LoomColorPickerView) -> [CALayer] { p.layer?.sublayers ?? [] }

    func testIsANativeControlWithTheLegacyLayout() throws {
        let (w, view) = try make()
        let p = try picker(view)
        XCTAssertEqual(view.element(id: "p")?.kind, .colorPicker)
        XCTAssertTrue(p.superview === view)
        XCTAssertEqual(p.frame.size, CGSize(width: 350, height: 122))
        let layers = sublayers(p)
        XCTAssertEqual(layers.count, 4)
        XCTAssertEqual(layers[0].frame, CGRect(x: 0, y: 0, width: 350, height: 82))
        XCTAssertEqual(layers[1].frame, CGRect(x: 42, y: 82, width: 266, height: 29))
        let hsv = try XCTUnwrap(LoomHSV(hex: "#2481cc"))
        let knobX = 350 * hsv.hue - 22.5
        XCTAssertEqual(layers[2].frame.minX, (knobX * 2).rounded(.down) / 2, accuracy: 0.001)
        XCTAssertEqual(layers[2].frame.width, 46)
        XCTAssertEqual(layers[3].frame.minX, 42 - 6 + 266 * (1 - hsv.brightness), accuracy: 0.001)
        XCTAssertEqual(layers[3].frame.minY, 122 - 46)
        XCTAssertEqual(layers[3].frame.size, CGSize(width: 12, height: 42))
        XCTAssertNotNil(layers[0].contents)
        XCTAssertNotNil(layers[1].contents)
        XCTAssertNotNil(layers[2].contents)
        w.close()
    }

    func testAPressInThePlanePicksHueAndSaturation() throws {
        let (w, view) = try make("#ff0000")
        let p = try picker(view)
        gesture(p, [CGPoint(x: 175, y: 41)])
        XCTAssertEqual(p.hsv.hue, 0.5, accuracy: 0.0001)
        XCTAssertEqual(p.hsv.saturation, 0.5, accuracy: 0.0001)
        XCTAssertEqual(p.hsv.brightness, 1, accuracy: 0.0001)
        XCTAssertEqual(view.runtime.value(of: "color")?.asString, "#80ffff")
        w.close()
    }

    func testAPressOnTheBarPicksBrightnessAndKeepsTheHue() throws {
        let (w, view) = try make("#2481cc")
        let p = try picker(view)
        let before = p.hsv
        gesture(p, [CGPoint(x: 42 + 266 * 0.75, y: 97)])
        XCTAssertEqual(p.hsv.hue, before.hue)
        XCTAssertEqual(p.hsv.saturation, before.saturation)
        XCTAssertEqual(p.hsv.brightness, 0.25, accuracy: 0.0001)
        gesture(p, [CGPoint(x: 100, y: 97), CGPoint(x: 500, y: 97)])
        XCTAssertEqual(p.hsv.brightness, 0)
        XCTAssertEqual(p.hsv.hue, before.hue, "black keeps the picked hue")
        XCTAssertEqual(view.runtime.value(of: "color")?.asString, "#000000")
        view.updateNow()
        XCTAssertEqual(p.hsv.hue, before.hue, "the screen echoing #000000 back doesn't reset the hue")
        w.close()
    }

    func testAGestureStaysOnThePartItStartedOn() throws {
        let (w, view) = try make("#2481cc")
        let p = try picker(view)
        let before = p.hsv
        gesture(p, [CGPoint(x: 100, y: 97), CGPoint(x: 150, y: 10)])
        XCTAssertEqual(p.hsv.hue, before.hue)
        XCTAssertEqual(p.hsv.saturation, before.saturation)
        XCTAssertEqual(p.hsv.brightness, 1 - (150 - 42) / 266, accuracy: 0.0001)
        let pointer = sublayers(p)[3].frame
        gesture(p, [CGPoint(x: pointer.midX, y: pointer.minY + 2), CGPoint(x: 42, y: 30)])
        XCTAssertEqual(p.hsv.brightness, 1, "a press on the pointer above the bar drags brightness")
        gesture(p, [CGPoint(x: 70, y: 30), CGPoint(x: 140, y: 100)])
        XCTAssertEqual(p.hsv.hue, 0.4, accuracy: 0.0001)
        XCTAssertEqual(p.hsv.saturation, 0)
        XCTAssertEqual(p.hsv.brightness, 1)
        w.close()
    }

    func testDragsClampToThePlane() throws {
        let (w, view) = try make("#2481cc")
        let p = try picker(view)
        gesture(p, [CGPoint(x: 100, y: 30), CGPoint(x: -40, y: -10)])
        XCTAssertEqual(p.hsv.hue, 1 / 350, accuracy: 0.0001)
        XCTAssertEqual(p.hsv.saturation, 1)
        gesture(p, [CGPoint(x: 100, y: 30), CGPoint(x: 900, y: 300)])
        XCTAssertEqual(p.hsv.hue, 1)
        XCTAssertEqual(p.hsv.saturation, 0)
        let knob = sublayers(p)[2].frame
        p.flush()
        XCTAssertEqual(sublayers(p)[2].frame.minX, 350 - 45)
        XCTAssertEqual(sublayers(p)[2].frame.minY, 82 - 45)
        XCTAssertNotEqual(knob, sublayers(p)[2].frame)
        gesture(p, [CGPoint(x: -20, y: 30)], release: false)
        XCTAssertEqual(p.hsv.hue, 0, "a press is not clamped to 1 pt, only drags are")
        p.mouseUp(with: mouse(.leftMouseUp, p, CGPoint(x: -20, y: 30)))
        w.close()
    }

    func testPressDragAndReleaseReportTheColour() throws {
        let (w, view) = try make("#2481cc")
        let p = try picker(view)
        gesture(p, [CGPoint(x: 60, y: 20), CGPoint(x: 60, y: 20), CGPoint(x: 120, y: 40), CGPoint(x: 210, y: 55)])
        let reported = seen(view)
        XCTAssertEqual(reported.count, 4, "press, two changed drag steps, release")
        XCTAssertEqual(reported.first, LoomHSV(hue: 60.0 / 350, saturation: 1 - 20.0 / 82, brightness: p.hsv.brightness).hex)
        XCTAssertEqual(reported.last, p.hsv.hex)
        XCTAssertEqual(reported.last, view.runtime.value(of: "color")?.asString)
        w.close()
    }

    func testTheScreensColourSetsThePickerButItsOwnEchoDoesNot() throws {
        let (w, view) = try make("#2481cc", keep: false)
        let p = try picker(view)
        XCTAssertEqual(p.hsv.hex, "#2481cc")
        gesture(p, [CGPoint(x: 175, y: 41)])
        let picked = p.hsv
        view.updateNow()
        XCTAssertEqual(p.hsv, picked, "a screen that ignores the pick doesn't snap the knob back until its colour changes")
        view.runtime.set("color", .string("#ff6a00"))
        view.updateNow()
        XCTAssertEqual(p.hsv.hex, "#ff6a00")
        view.runtime.set("color", .string("not a colour"))
        view.updateNow()
        XCTAssertEqual(p.hsv.hex, "#ff6a00")
        w.close()
    }

    func testHexMatchesNSColor() {
        for h in stride(from: 0.0, through: 1.0, by: 0.07) {
            for s in stride(from: 0.0, through: 1.0, by: 0.13) {
                for v in stride(from: 0.0, through: 1.0, by: 0.11) {
                    let hsv = LoomHSV(hue: h, saturation: s, brightness: v)
                    let c = NSColor(hue: h, saturation: s, brightness: v, alpha: 1).usingColorSpace(.deviceRGB)!
                    let expected = String(format: "#%02x%02x%02x", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
                    XCTAssertEqual(hsv.hex, expected)
                }
            }
        }
    }

    func testNoAnimationsAndNothingRedrawsAtRest() throws {
        let (w, view) = try make("#2481cc")
        let p = try picker(view)
        gesture(p, [CGPoint(x: 60, y: 20), CGPoint(x: 200, y: 50)])
        p.flush()
        for l in sublayers(p) { XCTAssertNil(l.animationKeys(), "\(l)") }
        let contents = sublayers(p).map { $0.contents.map { $0 as AnyObject } }
        p.flush()
        view.updateNow()
        let after = sublayers(p).map { $0.contents.map { $0 as AnyObject } }
        for (a, b) in zip(contents, after) { XCTAssertTrue(a === b) }
        w.close()
    }

    func testColorPickerIsFreed() throws {
        weak var weakView: LoomView?
        weak var weakPicker: LoomColorPickerView?
        try autoreleasepool {
            let (w, view) = try make()
            let p = try picker(view)
            gesture(p, [CGPoint(x: 60, y: 20), CGPoint(x: 200, y: 50)])
            weakView = view
            weakPicker = p
            w.contentView = nil
            w.close()
        }
        let deadline = Date().addingTimeInterval(1.5)
        while (weakView != nil || weakPicker != nil) && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakPicker, "LoomColorPickerView leaked")
    }
}
