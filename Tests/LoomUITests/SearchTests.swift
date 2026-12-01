import AppKit
import XCTest
@testable import LoomUI

final class SearchTests: XCTestCase {
    func run(_ seconds: Double) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    func make() -> (NSWindow, LoomSearchView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
        let image = CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let clear = CGContext(data: nil, width: 26, height: 26, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let style = LoomSearchView.Style(background: CGColor(gray: 0.9, alpha: 1), searchImage: image, clearImage: clear, placeholder: "Search", textColor: .black, placeholderColor: .gray)
        let view = LoomSearchView(frame: NSRect(x: 10, y: 10, width: 300, height: 30), style: style)
        window.contentView!.addSubview(view)
        return (window, view)
    }

    func testIdleCentresThePlaceholderAndFocusMovesItLeft() {
        let (w, v) = make()
        let idle = v.holder.frame
        XCTAssertEqual(idle.minX, ((300 - idle.width) / 2).rounded())
        XCTAssertEqual(v.clear.frame, NSRect(x: 277, y: 9, width: 13, height: 13))
        XCTAssertTrue(v.clear.isHidden)
        var states: [LoomSearchView.State] = []
        v.onState = { state, _, _ in states.append(state) }
        v.change(state: .focus, animated: true)
        XCTAssertEqual(v.holder.frame.minX, 10)
        XCTAssertEqual((v.holder.animation(forKey: "position") as? CABasicAnimation)?.duration ?? 0, 0.2, accuracy: 0.0001)
        let fade = v.clear.animation(forKey: "opacity") as? CASpringAnimation
        XCTAssertEqual(fade?.mass, 3)
        XCTAssertEqual(Double(fade?.duration ?? 0) / Double(fade?.speed ?? 1), 0.3, accuracy: 0.0001)
        XCTAssertFalse(v.clear.isHidden)
        XCTAssertEqual(v.scroll?.frame, NSRect(x: 33, y: 7, width: 239, height: 21))
        v.cancel(false)
        XCTAssertEqual(states, [.focus, .none])
        XCTAssertEqual(v.holder.frame, idle)
        w.close()
    }

    func testTextHidesThePlaceholderAndClearSearchEmptiesBeforeClosing() {
        let (w, v) = make()
        var texts: [String] = []
        v.onText = { texts.append($0) }
        v.change(state: .focus, animated: false)
        v.setString("hello\n")
        XCTAssertEqual(v.query, "hello")
        XCTAssertTrue(v.placeholder.isHidden)
        v.cancelSearch()
        XCTAssertEqual(v.query, "")
        XCTAssertEqual(v.state, .focus)
        XCTAssertFalse(v.placeholder.isHidden)
        v.cancelSearch()
        XCTAssertEqual(v.state, .none)
        XCTAssertEqual(texts.last, "")
        w.close()
    }

    func testEscapeClearsAndCloses() {
        let (w, v) = make()
        v.change(state: .focus, animated: false)
        v.setString("x")
        XCTAssertTrue(v.textView(v.input!, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(v.state, .none)
        XCTAssertEqual(v.query, "")
        w.close()
    }

    func testNewlinesAreRejected() {
        let (w, v) = make()
        v.change(state: .focus, animated: false)
        XCTAssertFalse(v.textView(v.input!, shouldChangeTextIn: NSRange(location: 0, length: 0), replacementString: "\n"))
        XCTAssertFalse(v.textView(v.input!, shouldChangeTextIn: NSRange(location: 0, length: 0), replacementString: " "))
        XCTAssertTrue(v.textView(v.input!, shouldChangeTextIn: NSRange(location: 0, length: 0), replacementString: "a"))
        w.close()
    }

    func testTheInputIsATextKit1ViewCreatedHiddenWhenTheFieldJoinsAWindow() {
        let (w, v) = make()
        let field = LoomSearchView(frame: NSRect(x: 0, y: 0, width: 300, height: 30), style: v.style)
        XCTAssertNil(field.input)
        XCTAssertNotNil(v.input)
        XCTAssertTrue(v.scroll?.isHidden == true)
        if #available(macOS 12.0, *) { XCTAssertNil(v.input?.textLayoutManager) }
        w.close()
    }

    func testLoadingShowsTheSpinnerInPlaceOfClearOnlyWhileFocused() {
        let (w, v) = make()
        v.isLoading = true
        XCTAssertTrue(v.spinner.isHidden)
        v.change(state: .focus, animated: false)
        v.setString("abc")
        XCTAssertFalse(v.spinner.isHidden)
        XCTAssertTrue(v.clear.isHidden)
        XCTAssertNotNil(v.spinner.animation(forKey: "spin"))
        XCTAssertEqual(v.spinner.frame, NSRect(x: 274, y: 6, width: 18, height: 18))
        v.isLoading = false
        XCTAssertTrue(v.spinner.isHidden)
        XCTAssertNil(v.spinner.animation(forKey: "spin"))
        XCTAssertFalse(v.clear.isHidden)
        v.isLoading = true
        v.cancel(false)
        XCTAssertTrue(v.spinner.isHidden)
        XCTAssertTrue(v.clear.isHidden)
        w.close()
    }

    func testClickingTheSpinnerClearsTheQuery() {
        let (w, v) = make()
        v.change(state: .focus, animated: false)
        v.setString("abc")
        v.isLoading = true
        let p = v.convert(NSPoint(x: v.spinnerFrame.midX, y: v.spinnerFrame.midY), to: nil)
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        let up = NSEvent.mouseEvent(with: .leftMouseUp, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        v.mouseDown(with: down)
        v.mouseUp(with: up)
        XCTAssertEqual(v.query, "")
        XCTAssertEqual(v.state, .focus)
        w.close()
    }

    func testSnapshotsFollowStateQueryAndResponder() {
        let (w, v) = make()
        var snapshots: [LoomSearchView.Snapshot] = []
        v.onSnapshot = { snapshots.append($0) }
        v.change(state: .focus, animated: false)
        v.setString(" hi ")
        v.setString(" hi ")
        v.cancel(false)
        XCTAssertEqual(snapshots.map(\.state), [.focus, .focus, .none])
        XCTAssertEqual(snapshots.map(\.query), ["", "hi", ""])
        XCTAssertEqual(snapshots.map(\.responder), [true, true, false])
        XCTAssertEqual(v.snapshot, LoomSearchView.Snapshot(state: .none, query: "", responder: false))
        w.close()
    }

    func testResigningAnEmptyFieldClosesItAndReportsTheResponder() {
        let (w, v) = make()
        var responder: [Bool] = []
        v.onResponder = { responder.append($0) }
        w.makeFirstResponder(v.input!)
        XCTAssertEqual(v.state, .focus)
        w.makeFirstResponder(nil)
        XCTAssertEqual(v.state, .none)
        XCTAssertEqual(responder, [true, false])
        w.makeFirstResponder(v.input!)
        v.setString("q")
        w.makeFirstResponder(nil)
        XCTAssertEqual(v.state, .focus)
        w.close()
    }

    func testScrollWheelGoesToTheHostWhenSet() {
        let (w, v) = make()
        var scrolled = 0
        v.onScroll = { _ in scrolled += 1 }
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 3, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:))!
        v.scrollWheel(with: event)
        XCTAssertEqual(scrolled, 1)
        w.close()
    }
}
