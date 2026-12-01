import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ChatHistoryScrollOwnerTests: XCTestCase {
    static let behaviour = [
        "the chat history list (bottom-anchored, every row at the table's exact height) is the only scroller; the legacy table clip is a projection of its offset",
        "a drag selection autoscrolls the visible Loom clip: a pointer inside the viewport never moves the history, a pointer past an edge moves it by a small step toward that edge (AppKit adds a hot zone where a view edge meets a screen edge, as for the legacy table; the fixture window sits in the middle of the screen)",
        "a hidden NSClipView (the table clip under the host) reports an empty visible rect, so autoscroll there moved the history by the pointer's whole document position",
        "a programmatic animated scroll reports completion when it lands, so the table's scroll(to:) completion and focus run at the end of the Loom animation",
        "the open position set before the first display stays put afterwards",
        "older history merged above keeps the visible message at the same place (E-138 anchor on the row key)",
    ]

    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private static func height(_ k: Int) -> Double {
        Double(40 + (k * 37) % 90)
    }

    private func rows(_ keys: ClosedRange<Int>) -> Value {
        .list(keys.map { .record(["k": .int($0), "h": .double(ChatHistoryScrollOwnerTests.height($0))]) })
    }

    private func make(keys: ClosedRange<Int>, show: Bool = true, before: ((LoomView) -> Void)? = nil) throws -> (LoomView, NSWindow) {
        let doc = try LoomCompiler.compile("""
        state rows = []
        ScrollView(anchor: .bottom) {
            List(spacing: 0) {
                for row in rows key row.k { Rect().fill("#3366cc").frame(height: row.h).fillWidth().id("m\\(row.k)") }
            }
        }.fillWidth().fillHeight()
        """)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        view.hostedViewsFollowScroll = true
        view.runtime.rowHeightHint = { _, item in
            guard case let .record(r) = item, let h = r["h"]?.asDouble else { return nil }
            return CGFloat(h)
        }
        let window = NSWindow(contentRect: ChatHistoryScrollOwnerTests.awayFromScreenEdges(NSSize(width: 300, height: 400)), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.runtime.set("rows", rows(keys))
        view.updateNow()
        before?(view)
        if show { window.orderFrontRegardless() }
        CATransaction.flush()
        return (view, window)
    }

    private static func awayFromScreenEdges(_ size: NSSize) -> NSRect {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height)
    }

    private func drag(_ window: NSWindow, _ point: NSPoint) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func requireDisplay() throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "AppKit clip autoscroll and animated scrolling require a display")
    }

    private func drainMainQueue() {
        let done = expectation(description: "drain")
        DispatchQueue.main.async {
            DispatchQueue.main.async { done.fulfill() }
        }
        wait(for: [done], timeout: 5)
    }

    func testADragInsideTheViewportNeverScrolls() throws {
        try requireDisplay()
        let (view, window) = try make(keys: 1...200)
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, toOffset: scroll.maxScrollOffset - 900, animated: false)
        let start = scroll.scrollOffset.y
        for y in [CGFloat(380), 300, 200, 100, 20] {
            view.autoscroll(scroll, with: try drag(window, NSMakePoint(150, y)))
            XCTAssertEqual(scroll.scrollOffset.y, start, "a pointer inside the viewport (window y \(y)) must not move the history")
        }
    }

    func testADragPastAnEdgeScrollsTowardItInSmallSteps() throws {
        try requireDisplay()
        let (view, window) = try make(keys: 1...200)
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, toOffset: scroll.maxScrollOffset - 900, animated: false)
        var previous = scroll.scrollOffset.y
        var steps: [CGFloat] = []
        for _ in 0..<5 {
            view.autoscroll(scroll, with: try drag(window, NSMakePoint(150, 410)))
            steps.append(previous - scroll.scrollOffset.y)
            previous = scroll.scrollOffset.y
        }
        for step in steps {
            XCTAssertGreaterThan(step, 0, "10 pt above the top edge scrolls up, toward older messages: \(steps)")
            XCTAssertLessThanOrEqual(step, 40, "each step is small, not a jump: \(steps)")
        }
        previous = scroll.scrollOffset.y
        steps = []
        for _ in 0..<3 {
            view.autoscroll(scroll, with: try drag(window, NSMakePoint(150, -10)))
            steps.append(scroll.scrollOffset.y - previous)
            previous = scroll.scrollOffset.y
        }
        for step in steps {
            XCTAssertGreaterThan(step, 0, "10 pt below the bottom edge scrolls down: \(steps)")
            XCTAssertLessThanOrEqual(step, 40, "\(steps)")
        }
    }

    func testAHiddenClipAutoscrollsAPointerThatIsInside() throws {
        try requireDisplay()
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 6000))
        scrollView.documentView = document
        let window = NSWindow(contentRect: ChatHistoryScrollOwnerTests.awayFromScreenEdges(scrollView.frame.size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scrollView
        windows.append(window)
        window.orderFrontRegardless()
        scrollView.contentView.scroll(to: NSMakePoint(0, 3000))
        scrollView.contentView.autoscroll(with: try drag(window, NSMakePoint(150, 200)))
        XCTAssertEqual(scrollView.contentView.bounds.minY, 3000, "a visible clip leaves an inside pointer alone")
        scrollView.contentView.isHidden = true
        scrollView.contentView.autoscroll(with: try drag(window, NSMakePoint(150, 200)))
        XCTAssertNotEqual(scrollView.contentView.bounds.minY, 3000, "the same drag on a hidden clip scrolls: why the history host must not autoscroll the table clip")
    }

    func testAnAnimatedScrollReportsWhenItLands() throws {
        try requireDisplay()
        let (view, _) = try make(keys: 1...200)
        var scheduled: (duration: Double, work: () -> Void)?
        view.scheduleScrollCompletion = { duration, work in
            scheduled = (duration, work)
        }
        let scroll = try XCTUnwrap(view.firstScroll())
        let target = scroll.maxScrollOffset - 700
        var landed: Bool?
        view.scroll(scroll, toOffset: target, animated: true, duration: 0.2, completion: { landed = $0 })
        XCTAssertNil(landed, "not before the animation ends")
        let pending = try XCTUnwrap(scheduled)
        XCTAssertEqual(pending.duration, 0.2, accuracy: 1e-9)
        pending.work()
        XCTAssertEqual(landed, true)
        XCTAssertEqual(scroll.scrollOffset.y, target)
        var immediate: Bool?
        view.scroll(scroll, toOffset: 100, animated: false, completion: { immediate = $0 })
        XCTAssertEqual(immediate, true, "a jump completes at once")
        XCTAssertEqual(scroll.scrollOffset.y, 100)
    }

    func testAJumpDuringAnAnimatedScrollStopsIt() throws {
        let (view, _) = try make(keys: 1...200)
        var scheduled: (duration: Double, work: () -> Void)?
        view.scheduleScrollCompletion = { duration, work in
            scheduled = (duration, work)
        }
        let scroll = try XCTUnwrap(view.firstScroll())
        let start = scroll.maxScrollOffset - 2000
        view.scroll(scroll, toOffset: start, animated: false)
        var landed: Bool?
        view.scroll(scroll, toOffset: start + 700, animated: true, duration: 0.4, completion: { landed = $0 })
        let pending = try XCTUnwrap(scheduled)
        XCTAssertEqual(pending.duration, 0.4, accuracy: 1e-9)
        drainMainQueue()
        view.scroll(scroll, toOffset: start - 300, animated: false)
        XCTAssertEqual(scroll.scrollOffset.y, start - 300)
        CATransaction.flush()
        drainMainQueue()
        pending.work()
        XCTAssertEqual(scroll.scrollOffset.y, start - 300, "a jump (a merge adopting the table's position, a cancelled table scroll) stops the running animation instead of being overwritten by its next frame")
        XCTAssertEqual(landed, false, "the interrupted animation reports that it did not land")
    }

    func testAPositionSetBeforeTheFirstDisplayStays() throws {
        var set: CGFloat = 0
        let (view, _) = try make(keys: 1...200, show: false) { view in
            let scroll = view.firstScroll()!
            set = scroll.maxScrollOffset - 1234
            view.scroll(scroll, toOffset: set, animated: false)
        }
        let scroll = try XCTUnwrap(view.firstScroll())
        let window = try XCTUnwrap(view.window)
        window.orderFrontRegardless()
        for _ in 0..<5 {
            view.updateNow()
            window.displayIfNeeded()
            CATransaction.flush()
            drainMainQueue()
            XCTAssertEqual(scroll.scrollOffset.y, set, "no frame after the first moves the open position")
        }
    }

    func testStagedOpenKeepsVisibleEmojiReactionsAndPhotosMounted() throws {
        let doc = try LoomCompiler.compile("""
        state rows = []
        state stagedExpansion = 0
        ScrollView(anchor: .bottom) {
            List(spacing: 0) {
                for row in rows key row.k {
                    ZStack(alignment: .topLeading) {
                        Text { Span("👀").emoji("\\(row.k)") }.id("emoji\\(row.k)")
                        Media("reaction:\\(row.k)").frame(width: 20, height: 20).id("reaction\\(row.k)")
                        Image("photo:\\(row.k)").frame(width: 30, height: 30).id("photo\\(row.k)")
                    }.frame(height: 80 + (row.staged ? stagedExpansion : 0)).fillWidth()
                }
            }
        }.fillWidth().fillHeight()
        """)
        let view = LoomView(document: doc, frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        view.hostedViewsFollowScroll = true
        view.renderMargins = (0, 0)
        view.structuralAnimation = 0
        let images = StagedImages()
        view.images = images
        view.media = { _, _ in StagedReaction() }

        let anchor = LoomView.LoomScrollPosition(key: .int(106), offset: 0)
        var staged = try XCTUnwrap(rows(101...125).asList)
        staged[5] = .record(["k": .int(106), "staged": .bool(true)])
        view.setScrollPosition(anchor, updateImmediately: false)
        view.runtime.set("rows", .list(staged))
        view.updateNow()
        view.setScrollPosition(nil)
        XCTAssertEqual(view.scrollPosition()?.key, anchor.key)

        let emoji = try XCTUnwrap(images.emoji["107"])
        let reaction = try XCTUnwrap(view.nativeControl(for: XCTUnwrap(view.element(id: "reaction107"))))
        let photo = try XCTUnwrap(view.element(id: "photo107")?.renderObject as? CALayer)
        XCTAssertNotNil(photo.contents)
        let photoLoads = images.loads["photo:107"]

        var renderedRowCounts: [Int] = []
        view.onUpdate = { [weak view] _ in
            if let count = view?.runtime.lazyForEaches.first?.rowCount { renderedRowCounts.append(count) }
        }
        view.runtime.set("stagedExpansion", .int(400))
        view.setScrollPosition(anchor, updateImmediately: false)
        view.runtime.set("rows", rows(1...200))
        view.updateNow()
        view.setScrollPosition(nil)

        XCTAssertEqual(renderedRowCounts, [200])
        XCTAssertEqual(view.scrollPosition()?.key, anchor.key)
        XCTAssertTrue(images.emoji["107"] === emoji)
        XCTAssertNotNil(emoji.layer.superlayer)
        XCTAssertTrue(view.nativeControl(for: try XCTUnwrap(view.element(id: "reaction107"))) === reaction)
        XCTAssertTrue(view.element(id: "photo107")?.renderObject === photo)
        XCTAssertNotNil(photo.contents)
        XCTAssertEqual(images.loads["photo:107"], photoLoads)
    }

    private final class StagedEmoji: LoomInlineMedia {
        let layer = CALayer()

        func setPlayable(_ playable: Bool) {}
    }

    private final class StagedReaction: LoomNativeControl {
        let view = NSView()

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private final class StagedImages: LoomImageSource {
        var emoji: [String: StagedEmoji] = [:]
        var loads: [String: Int] = [:]

        func handles(_ name: String) -> Bool { name.hasPrefix("photo:") }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            loads[name, default: 0] += 1
            let bitmap = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            update(bitmap?.makeImage(), false)
            return nil
        }

        func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
            let media = StagedEmoji()
            emoji[id] = media
            return media
        }
    }

    func testOlderHistoryAboveKeepsTheVisibleMessageInPlace() throws {
        let (view, _) = try make(keys: 101...200)
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, toOffset: scroll.maxScrollOffset - 1500, animated: false)
        let before = try XCTUnwrap(view.scrollPosition())
        view.runtime.set("rows", rows(1...200))
        view.updateNow()
        let after = try XCTUnwrap(view.scrollPosition())
        XCTAssertEqual(after.key, before.key, "the same message stays the first visible one")
        XCTAssertEqual(after.offset, before.offset, accuracy: 0.01, "at the same place")
        XCTAssertEqual(scroll.maxScrollOffset - scroll.scrollOffset.y, 1500, accuracy: 0.01, "rows added above don't change the distance from the bottom")
    }
}
