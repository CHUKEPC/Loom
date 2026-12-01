import AppKit
import XCTest
@testable import LoomUI

final class ModalTests: XCTestCase {
    func waitUntil(_ condition: () -> Bool, timeout: Double = 5, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        return window
    }

    func content(_ size: NSSize = NSSize(width: 300, height: 200)) -> NSView {
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        return view
    }

    let style = LoomModalView.Style(background: CGColor(gray: 1, alpha: 1), border: CGColor(gray: 0.5, alpha: 0.1))

    func testContainerIsCentredWithItsBorderAndContent() {
        let w = window()
        let page = content()
        let modal = LoomModalView.present(page, size: page.frame.size, in: w.contentView!, style: style, animated: false)
        XCTAssertEqual(modal.frame, w.contentView!.bounds)
        XCTAssertEqual(modal.containerFrame, NSRect(x: 99, y: 99, width: 302, height: 202))
        XCTAssertEqual(page.frame, NSRect(x: 0, y: 0, width: 300, height: 200))
        XCTAssertEqual(page.superview?.frame, NSRect(x: 1, y: 1, width: 300, height: 200))
        XCTAssertEqual(modal.layer?.backgroundColor?.alpha ?? 0, 0.6, accuracy: 0.001)
        XCTAssertTrue(modal.container.layer?.shouldRasterize == true)
        modal.close(.noneDelayed(0))
        XCTAssertNil(modal.superview)
        w.close()
    }

    func testBottomToCenterUsesTheModalSprings() {
        let w = window()
        let modal = LoomModalView.present(content(), size: NSSize(width: 300, height: 200), in: w.contentView!, style: style)
        let position = modal.container.layer?.animation(forKey: "position") as? CASpringAnimation
        XCTAssertEqual(position?.mass, 3)
        XCTAssertEqual(position?.stiffness, 1000)
        XCTAssertEqual(position?.damping, 500)
        XCTAssertEqual(Double(position?.duration ?? 0) / Double(position?.speed ?? 1), 0.2, accuracy: 0.0001)
        XCTAssertEqual((position?.fromValue as? NSValue)?.pointValue, NSPoint(x: 99, y: 199))
        let fade = modal.layer?.animation(forKey: "opacity") as? CABasicAnimation
        XCTAssertEqual(fade?.duration ?? 0, 0.15, accuracy: 0.0001)
        modal.close(.noneDelayed(0))
        w.close()
    }

    func testResizeKeepsTheContainerCentred() {
        let w = window()
        let page = content()
        let modal = LoomModalView.present(page, size: page.frame.size, in: w.contentView!, style: style, animated: false)
        modal.resize(NSSize(width: 300, height: 280))
        XCTAssertEqual(modal.containerFrame, NSRect(x: 99, y: 59, width: 302, height: 282))
        XCTAssertEqual(page.frame.size, NSSize(width: 300, height: 280))
        XCTAssertNotNil(modal.container.layer?.animation(forKey: "bounds.size.height"))
        XCTAssertNotNil(modal.container.layer?.animation(forKey: "position"))
        modal.resize(NSSize(width: 360, height: 280))
        XCTAssertNotNil(modal.container.layer?.animation(forKey: "bounds"))
        modal.close(.noneDelayed(0))
        w.close()
    }

    func testStackedModalsShowOneDim() {
        let w = window()
        let first = LoomModalView.present(content(), size: NSSize(width: 300, height: 200), in: w.contentView!, style: style, animated: false)
        let second = LoomModalView.present(content(), size: NSSize(width: 200, height: 100), in: w.contentView!, style: style, animated: false)
        XCTAssertEqual(first.layer?.backgroundColor?.alpha ?? 1, 0, accuracy: 0.001)
        XCTAssertEqual(second.layer?.backgroundColor?.alpha ?? 0, 0.6, accuracy: 0.001)
        second.close()
        XCTAssertEqual(first.layer?.backgroundColor?.alpha ?? 0, 0.6, accuracy: 0.001)
        XCTAssertNotNil(first.layer?.animation(forKey: "backgroundColor"))
        first.close(.noneDelayed(0))
        waitUntil { second.superview == nil }
        XCTAssertNil(second.superview)
        w.close()
    }

    func testSameKeyReplacesTheOpenModal() {
        let w = window()
        let first = LoomModalView.present(content(), size: NSSize(width: 300, height: 200), in: w.contentView!, style: style, animated: false, key: "a")
        let other = LoomModalView.present(content(), size: NSSize(width: 300, height: 200), in: w.contentView!, style: style, animated: false, key: "b")
        let second = LoomModalView.present(content(), size: NSSize(width: 300, height: 200), in: w.contentView!, style: style, animated: false, key: "a")
        XCTAssertTrue(first.isClosing)
        XCTAssertFalse(other.isClosing)
        XCTAssertFalse(second.isClosing)
        second.close(.noneDelayed(0))
        other.close(.noneDelayed(0))
        w.close()
    }

    func testBackgroundClickClosesOnlyOutsideTheContainer() {
        let w = window()
        let modal = LoomModalView.present(content(), size: NSSize(width: 300, height: 200), in: w.contentView!, style: style, animated: false)
        var clicks = 0
        modal.onBackgroundClick = { clicks += 1 }
        func click(_ p: NSPoint) {
            let at = modal.convert(p, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                type == .leftMouseDown ? modal.mouseDown(with: e) : modal.mouseUp(with: e)
            }
        }
        click(NSPoint(x: 200, y: 200))
        XCTAssertEqual(clicks, 0)
        click(NSPoint(x: 20, y: 20))
        XCTAssertEqual(clicks, 1)
        modal.onBackgroundClick = nil
        click(NSPoint(x: 20, y: 20))
        XCTAssertTrue(modal.isClosing)
        w.close()
    }

    func testClosedModalAndContentAreFreed() {
        weak var weakModal: LoomModalView?
        weak var weakContent: NSView?
        let w = window()
        autoreleasepool {
            let page = content()
            let modal = LoomModalView.present(page, size: page.frame.size, in: w.contentView!, style: style)
            modal.onAppear = { [weak modal] in _ = modal }
            modal.resize(NSSize(width: 320, height: 240))
            modal.close()
            weakModal = modal
            weakContent = page
        }
        waitUntil { weakModal == nil && weakContent == nil }
        XCTAssertNil(weakModal, "LoomModalView leaked")
        XCTAssertNil(weakContent, "modal content leaked")
        w.close()
    }

    func testMorphHoldsTheSourceAndLandsBackOnIt() {
        let w = window()
        w.orderFrontRegardless()
        let source = NSView(frame: NSRect(x: 40, y: 340, width: 120, height: 40))
        source.wantsLayer = true
        source.layer?.cornerRadius = 10
        w.contentView!.addSubview(source)
        let modal = LoomModalView.present(content(), size: NSSize(width: 300, height: 200), in: w.contentView!, style: style, morphFrom: { [weak source] in source })
        XCTAssertEqual(source.layer?.opacity, 0, "the source is held while the modal is open")
        XCTAssertNil(modal.container.layer?.animation(forKey: "position"), "a morph replaces the bottom-to-centre motion")
        XCTAssertTrue(modal.subviews.contains { $0.layer?.animation(forKey: "modalMorph.position") != nil })
        waitUntil { !modal.container.isHidden && modal.subviews.allSatisfy { $0.layer?.animation(forKey: "modalMorph.position") == nil } }
        XCTAssertTrue(modal.subviews.allSatisfy { $0.layer?.animation(forKey: "modalMorph.position") == nil })
        XCTAssertFalse(modal.container.isHidden)
        var closed = false
        modal.close(completion: { closed = true })
        XCTAssertEqual(modal.layer?.animation(forKey: "modalMorph.dim")?.duration ?? 0, 0.4, accuracy: 0.0001)
        let landing = modal.subviews.compactMap { ($0.layer?.animation(forKey: "modalMorph.position") as? CAKeyframeAnimation)?.values?.last as? NSValue }.first
        XCTAssertEqual(landing?.pointValue, NSPoint(x: 40, y: 20), "the source in the unflipped content view, in the flipped backdrop")
        waitUntil { closed && modal.superview == nil }
        XCTAssertTrue(closed)
        XCTAssertEqual(source.layer?.opacity, 1, "the source is released after the close morph")
        XCTAssertNil(modal.superview)
        w.close()
    }

    func testNoMorphClosesWithAFade() {
        let w = window()
        w.orderFrontRegardless()
        let source = NSView(frame: NSRect(x: 40, y: 340, width: 120, height: 40))
        source.wantsLayer = true
        w.contentView!.addSubview(source)
        let modal = LoomModalView.present(content(), size: NSSize(width: 300, height: 200), in: w.contentView!, style: style, morphFrom: { [weak source] in source })
        waitUntil { !modal.container.isHidden && modal.subviews.allSatisfy { $0.layer?.animation(forKey: "modalMorph.position") == nil } }
        modal.close(.noMorph)
        XCTAssertNil(modal.layer?.animation(forKey: "modalMorph.dim"))
        XCTAssertEqual(source.layer?.opacity, 1)
        w.close()
    }
}
