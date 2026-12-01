import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomUI

final class SplitTestPane: LoomSplitPane {
    let view: NSView
    var insets = NSEdgeInsets()
    var slot: (CGFloat, CGFloat) = (0, 0)
    var events: [String] = []
    var overlay = false
    var dismissed = 0

    init(width: CGFloat = 100) {
        view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 300))
    }

    var splitPaneView: NSView { view }
    var splitPaneInsets: NSEdgeInsets { insets }
    func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat) { slot = (leading, trailing) }
    func splitPaneWillAppear(_ animated: Bool) { events.append("willAppear") }
    func splitPaneDidAppear(_ animated: Bool) { events.append("didAppear") }
    func splitPaneWillDisappear(_ animated: Bool) { events.append("willDisappear") }
    func splitPaneDidDisappear(_ animated: Bool) { events.append("didDisappear") }
    func splitPaneSetOverlayMode(_ overlay: Bool) { self.overlay = overlay }
    func splitPaneDismissOverlay() { dismissed += 1 }
}

private final class SplitTestWindow: NSWindow {
    var pointer = NSPoint.zero
    override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
}

private final class DragDelegate: LoomSplitViewDelegate {
    weak var split: LoomSplitView?
    let leading = SplitTestPane(width: 300)
    let trailing = SplitTestPane(width: 400)
    var fullWidth: CGFloat = 300
    var compact = false
    var resizePoints: [CGFloat] = []
    var states: [LoomSplitState] = []

    func splitViewDidNeedSwapToLayout(state: LoomSplitState) {
        guard let split else { return }
        states.append(state)
        compact = state == .minimisize
        split.mustMinimisize = compact
        switch state {
        case .dual, .minimisize:
            let width = compact ? 90 : fullWidth
            if split.contains(pane: leading) {
                split.updateStartSize(size: NSSize(width: width, height: width), pane: leading)
            } else {
                split.insert(pane: leading, proportion: LoomSplitProportion(min: width, max: width), at: split.fixedPaneCount)
            }
        case .single:
            if split.contains(pane: leading) { split.remove(pane: leading) }
        default:
            return
        }
        if !split.contains(pane: trailing) {
            split.insert(pane: trailing, proportion: LoomSplitProportion(min: 380, max: .greatestFiniteMagnitude), at: split.fixedPaneCount + (state == .single ? 0 : 1))
        }
    }

    func splitViewIsCanMinimisize() -> Bool { true }

    func splitViewShouldResize(at point: NSPoint) {
        guard let split else { return }
        resizePoints.append(point.x)
        if !compact {
            let width = round(min(max(point.x - split.fixedLeadingWidth, 300), split.frame.width - 380 - split.fixedLeadingWidth))
            fullWidth = width
            split.updateStartSize(size: NSSize(width: width, height: width), pane: leading)
        }
    }

    func splitResizeCursor(at point: NSPoint) -> NSCursor? { compact ? .resizeRight : .resizeLeftRight }
}

private final class DragFixture {
    let window: SplitTestWindow
    let split: LoomSplitView
    let delegate = DragDelegate()
    var handle: NSRect { split.handleFrame }
    private let sidebar: SplitTestPane?
    private var eventNumber = 0

    init(width: CGFloat = 1000, fixedLeadingWidth: CGFloat = 0, savedWidth: CGFloat = 300, compact: Bool = false, side: LoomSplitSidebarSide = .leading, folderCollapsedWidth: CGFloat? = nil, folderSide: LoomSplitSidebarSide = .trailing) throws {
        window = SplitTestWindow(contentRect: NSRect(x: -10000, y: -10000, width: width, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        split = LoomSplitView(frame: NSRect(x: 0, y: 0, width: width, height: 300))
        split.collapseToSingle = true
        split.sidebarSide = side
        split.mustMinimisize = compact
        split.setProportion(LoomSplitProportion(min: 650, max: 1250), state: .dual)
        window.contentView = split
        delegate.split = split
        delegate.fullWidth = savedWidth
        split.delegate = delegate
        if fixedLeadingWidth > 0 {
            let pane = SplitTestPane(width: fixedLeadingWidth)
            sidebar = pane
            split.add(pane: pane, proportion: LoomSplitProportion(min: fixedLeadingWidth, max: fixedLeadingWidth))
            if let folderCollapsedWidth {
                split.userInterfaceLayoutDirection = .leftToRight
                split.setSidebarAccessory(pane: pane, side: folderSide, width: fixedLeadingWidth, collapsedWidth: folderCollapsedWidth)
            } else {
                split.setFixed(pane: pane, fixed: true)
            }
        } else {
            sidebar = nil
        }
        split.layoutSubtreeIfNeeded()
        split.layout()
        XCTAssertEqual(split.handleFrame.width, 10)
        window.pointer = NSPoint(x: split.handleFrame.midX, y: 150)
        window.orderBack(nil)
    }

    var width: CGFloat { delegate.leading.view.frame.width }

    func send(_ type: NSEvent.EventType, x: CGFloat) throws {
        window.pointer = NSPoint(x: x, y: 150)
        eventNumber += 1
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: window.pointer, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: eventNumber, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        window.sendEvent(event)
        split.layoutSubtreeIfNeeded()
        split.layout()
    }

    func begin() throws {
        let x = handle.midX
        try send(.leftMouseDown, x: x)
        try send(.leftMouseDragged, x: x - 10)
    }

    func expandAfterCollapse() throws {
        try begin()
        try send(.leftMouseDragged, x: 80)
        XCTAssertEqual(split.state, .minimisize)
        XCTAssertEqual(width, 90)
        try send(.leftMouseDragged, x: 220)
        XCTAssertEqual(split.state, .dual)
        XCTAssertTrue(split.isHandleActive)
    }

    deinit {
        window.close()
    }
}

final class SplitTests: XCTestCase {
    private var previousCursor: NSCursor!

    override func setUp() {
        super.setUp()
        previousCursor = NSCursor.current
    }

    override func tearDown() {
        previousCursor.set()
        super.tearDown()
    }

    func testDualLayoutFramesAndSlots() {
        let split = LoomSplitView(frame: NSRect(x: 0, y: 0, width: 1000, height: 600))
        let sidebar = SplitTestPane(), left = SplitTestPane(), right = SplitTestPane()
        right.insets = NSEdgeInsets(top: 10, left: 0, bottom: 5, right: 0)
        split.add(pane: sidebar, proportion: LoomSplitProportion(min: 70, max: 70))
        split.setFixed(pane: sidebar, fixed: true)
        split.add(pane: left, proportion: LoomSplitProportion(min: 300, max: 300))
        split.add(pane: right, proportion: LoomSplitProportion(min: 380, max: .greatestFiniteMagnitude))
        split.layout()
        XCTAssertEqual(sidebar.view.frame, NSRect(x: 0, y: 0, width: 70, height: 600))
        XCTAssertEqual(left.view.frame, NSRect(x: 70, y: 0, width: 300, height: 600))
        XCTAssertEqual(right.view.frame, NSRect(x: 0, y: 10, width: 1000, height: 585))
        XCTAssertEqual(right.slot.0, 370)
        XCTAssertEqual(right.slot.1, 0)
        XCTAssertEqual(split.fixedLeadingWidth, 70)
        XCTAssertEqual(split.fixedPaneCount, 1)
        XCTAssertTrue(split.subviews.firstIndex(of: right.view)! < split.subviews.firstIndex(of: left.view)!)
        XCTAssertTrue(split.subviews.firstIndex(of: left.view)! < split.subviews.firstIndex(of: sidebar.view)!)
    }

    func testStateMachineFollowsWidth() {
        let split = LoomSplitView(frame: NSRect(x: 0, y: 0, width: 1000, height: 600))
        split.setProportion(LoomSplitProportion(min: 650, max: 1250), state: .dual)
        split.setProportion(LoomSplitProportion(min: 1250, max: .greatestFiniteMagnitude), state: .triple)
        split.layout()
        XCTAssertEqual(split.state, .dual)
        split.setFrameSize(NSSize(width: 1400, height: 600))
        split.layout()
        XCTAssertEqual(split.state, .triple)
        split.setFrameSize(NSSize(width: 500, height: 600))
        split.layout()
        XCTAssertEqual(split.state, .minimisize)
        XCTAssertTrue(split.isAutoMinimisize)
        split.collapseToSingle = true
        split.layout()
        XCTAssertEqual(split.state, .single)
        XCTAssertFalse(split.isAutoMinimisize)
    }

    func testFolderAccessoryFramesInDualCollapsedAndSingleLayouts() {
        for direction in [NSUserInterfaceLayoutDirection.leftToRight, .rightToLeft] {
            for side in [LoomSplitSidebarSide.leading, .trailing] {
                let split = LoomSplitView(frame: NSRect(x: 0, y: 0, width: 1000, height: 600))
                let delegate = DragDelegate()
                let folders = SplitTestPane(width: 90)
                split.userInterfaceLayoutDirection = direction
                split.collapseToSingle = true
                split.setProportion(.init(min: 650, max: 1250), state: .dual)
                delegate.split = split
                split.delegate = delegate
                split.insert(pane: folders, proportion: .init(min: 90, max: 90), at: 0)
                split.setSidebarAccessory(pane: folders, side: side, width: 90, collapsedWidth: 56)
                let foldersOnRight = (side == .trailing) != (direction == .rightToLeft)
                folders.insets = .init(top: 8, left: foldersOnRight ? 0 : 8, bottom: 8, right: foldersOnRight ? 8 : 0)

                split.layout()
                XCTAssertEqual(split.state, .dual)
                XCTAssertEqual(folders.view.frame, NSRect(x: foldersOnRight ? 300 : 8, y: 8, width: 82, height: 584))
                XCTAssertEqual(delegate.leading.view.frame, NSRect(x: foldersOnRight ? 0 : 90, y: 0, width: 300, height: 600))
                XCTAssertEqual(delegate.trailing.slot.0, 390)
                XCTAssertEqual(split.handleFrame.midX, 390)

                split.needMinimisize()
                split.layout()
                XCTAssertEqual(split.state, .minimisize)
                XCTAssertEqual(folders.view.frame, NSRect(x: foldersOnRight ? 90 : 8, y: 8, width: 48, height: 584))
                XCTAssertEqual(delegate.leading.view.frame, NSRect(x: foldersOnRight ? 0 : 56, y: 0, width: 90, height: 600))
                XCTAssertEqual(delegate.trailing.slot.0, 146)
                XCTAssertEqual(split.handleFrame.midX, 146)

                split.setFrameSize(NSSize(width: 500, height: 600))
                split.needFullsize()
                split.layout()
                XCTAssertEqual(split.state, .single)
                XCTAssertEqual(folders.view.frame, NSRect(x: foldersOnRight ? 410 : 8, y: 8, width: 82, height: 584))
                XCTAssertEqual(delegate.trailing.slot.0, foldersOnRight ? 0 : 90)
                XCTAssertEqual(delegate.trailing.view.frame.width - delegate.trailing.slot.0 - delegate.trailing.slot.1, 410)
                XCTAssertEqual(delegate.trailing.view.frame.width, 500)
                XCTAssertTrue(split.handleFrame.isEmpty)
            }
        }
    }

    func testFolderAccessoryFollowsTrailingChatListAndKeepsTrailingOverlayInChat() {
        let split = LoomSplitView(frame: NSRect(x: 0, y: 0, width: 1200, height: 600))
        let delegate = DragDelegate()
        let folders = SplitTestPane(width: 90)
        let topics = SplitTestPane(width: 300)
        split.userInterfaceLayoutDirection = .leftToRight
        split.sidebarSide = .trailing
        split.setProportion(.init(min: 650, max: 1250), state: .dual)
        delegate.split = split
        split.delegate = delegate
        split.insert(pane: folders, proportion: .init(min: 90, max: 90), at: 0)
        split.setTrailing(pane: topics, width: 300, minimumLeadingWidth: 380)

        for side in [LoomSplitSidebarSide.leading, .trailing] {
            split.setSidebarAccessory(pane: folders, side: side, width: 90, collapsedWidth: 56)
            split.layout()
            XCTAssertEqual(folders.view.frame.minX, side == .leading ? 810 : 1110)
            XCTAssertEqual(delegate.leading.view.frame.minX, side == .leading ? 900 : 810)
            XCTAssertEqual(split.handleFrame.midX, 810)
            XCTAssertEqual(delegate.trailing.view.frame.width, 1200)
            XCTAssertEqual(delegate.trailing.slot.0, 0)
            XCTAssertEqual(delegate.trailing.slot.1, 300 + 390)
            XCTAssertEqual(topics.view.superview?.frame.maxX, 810)
        }
    }

    #if DEBUG
    func testLiveFolderSwitchKeepsPaneSelectionAndScroll() {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1000, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let split = LoomSplitView(frame: NSRect(x: 0, y: 0, width: 1000, height: 300))
        window.contentView = split
        window.orderFront(nil)
        let delegate = DragDelegate()
        let folders = SplitTestPane(width: 90)
        folders.view.wantsLayer = true
        delegate.leading.view.wantsLayer = true
        let scroll = NSScrollView(frame: folders.view.bounds)
        let chatScroll = NSScrollView(frame: delegate.leading.view.bounds)
        let selected = NSButton(checkboxWithTitle: "Work", target: nil, action: nil)
        scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 90, height: 700))
        chatScroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 1000))
        scroll.documentView?.addSubview(selected)
        selected.state = .on
        folders.view.addSubview(scroll)
        delegate.leading.view.addSubview(chatScroll)
        split.userInterfaceLayoutDirection = .leftToRight
        split.setProportion(.init(min: 650, max: 1250), state: .dual)
        delegate.split = split
        split.delegate = delegate
        split.insert(pane: folders, proportion: .init(min: 90, max: 90), at: 0)
        split.setSidebarAccessory(pane: folders, side: .leading, width: 90, collapsedWidth: 56)
        split.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 175))
        chatScroll.contentView.scroll(to: NSPoint(x: 0, y: 204))

        split.updateSidebarLayout(animated: true) {
            split.setSidebarAccessory(pane: folders, side: .trailing, width: 90, collapsedWidth: 56)
        }
        XCTAssertEqual(folders.view.frame.minX, 300)
        if window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            XCTAssertNotNil(folders.view.layer?.animation(forKey: "loomSidebarSide"))
            XCTAssertNotNil(delegate.leading.view.layer?.animation(forKey: "loomSidebarSide"))
        }
        XCTAssertTrue(folders.view.superview === split)
        XCTAssertEqual(folders.events, ["willAppear", "didAppear"])
        XCTAssertEqual(delegate.leading.events, ["willAppear", "didAppear"])
        XCTAssertEqual(selected.state, .on)
        XCTAssertEqual(scroll.contentView.bounds.minY, 175)
        XCTAssertEqual(chatScroll.contentView.bounds.minY, 204)
    }
    #endif

    func testExpansionKeepsReceivingDraggedEventsWithoutAnotherMouseDown() throws {
        let fixture = try DragFixture()
        try fixture.expandAfterCollapse()
        let delivered = fixture.delegate.resizePoints.count
        try fixture.send(.leftMouseDragged, x: 500)
        XCTAssertEqual(fixture.delegate.resizePoints.count, delivered + 1)
        XCTAssertEqual(fixture.width, 500)
        try fixture.send(.leftMouseDragged, x: 350)
        XCTAssertEqual(fixture.width, 350)
        try fixture.send(.leftMouseUp, x: 350)
    }

    func testMultipleCollapseExpansionCyclesWorkInOneGesture() throws {
        let fixture = try DragFixture()
        try fixture.begin()
        for _ in 0 ..< 3 {
            try fixture.send(.leftMouseDragged, x: 80)
            XCTAssertEqual(fixture.split.state, .minimisize)
            try fixture.send(.leftMouseDragged, x: 220)
            XCTAssertEqual(fixture.split.state, .dual)
            try fixture.send(.leftMouseDragged, x: 480)
            XCTAssertEqual(fixture.width, 480)
        }
        try fixture.send(.leftMouseUp, x: 480)
    }

    func testExpandedGestureCanReverseAfterHittingMaximumWidth() throws {
        let fixture = try DragFixture()
        try fixture.expandAfterCollapse()
        try fixture.send(.leftMouseDragged, x: 900)
        XCTAssertEqual(fixture.width, 620)
        try fixture.send(.leftMouseDragged, x: 450)
        XCTAssertEqual(fixture.width, 450)
        try fixture.send(.leftMouseUp, x: 450)
    }

    func testFixedSidebarDoesNotInterruptExpandedGesture() throws {
        let fixture = try DragFixture(fixedLeadingWidth: 70)
        try fixture.expandAfterCollapse()
        try fixture.send(.leftMouseDragged, x: 570)
        XCTAssertEqual(fixture.width, 500)
        try fixture.send(.leftMouseDragged, x: 430)
        XCTAssertEqual(fixture.width, 360)
        XCTAssertEqual(fixture.split.fixedLeadingWidth, 70)
        try fixture.send(.leftMouseUp, x: 430)
    }

    func testDifferentFolderWidthsKeepTheCollapseDragThresholdStable() throws {
        let fixture = try DragFixture(fixedLeadingWidth: 90, folderCollapsedWidth: 56)
        try fixture.begin()
        try fixture.send(.leftMouseDragged, x: 180)
        XCTAssertEqual(fixture.split.state, .minimisize)
        XCTAssertEqual(fixture.handle.midX, 146)
        try fixture.send(.leftMouseDragged, x: 175)
        XCTAssertEqual(fixture.split.state, .minimisize)
        try fixture.send(.leftMouseDragged, x: 200)
        XCTAssertEqual(fixture.split.state, .dual)
        try fixture.send(.leftMouseDragged, x: 205)
        XCTAssertEqual(fixture.split.state, .dual)
        try fixture.send(.leftMouseUp, x: 205)
    }

    func testLeadingFolderDragMatchesTheReleaseDividerThreshold() throws {
        let fixture = try DragFixture(fixedLeadingWidth: 90, folderCollapsedWidth: 90, folderSide: .leading)
        XCTAssertEqual(fixture.handle.midX, 390)
        try fixture.begin()

        for (position, state): (CGFloat, LoomSplitState) in [
            (150, .dual), (101, .dual), (100, .minimisize), (99, .minimisize),
            (100, .dual), (100, .minimisize), (150, .dual)
        ] {
            try fixture.send(.leftMouseDragged, x: position)
            XCTAssertEqual(fixture.split.state, state, "Unexpected state at split x=\(position)")
        }
        try fixture.send(.leftMouseUp, x: 150)
    }

    func testNormalResizeKeepsMinimumAndMaximumLimits() throws {
        let fixture = try DragFixture()
        try fixture.begin()
        try fixture.send(.leftMouseDragged, x: 450)
        XCTAssertEqual(fixture.width, 450)
        try fixture.send(.leftMouseDragged, x: 150)
        XCTAssertEqual(fixture.width, 300)
        try fixture.send(.leftMouseDragged, x: 950)
        XCTAssertEqual(fixture.width, 620)
        try fixture.send(.leftMouseUp, x: 380)
    }

    func testAHandleDragRunsThePanesLoomViewsAsALiveResizeUntilTheMouseIsReleased() throws {
        let fixture = try DragFixture()
        let pane = fixture.delegate.leading.view
        let source = "ScrollView { VStack(spacing: 0) { for i in range(40) { Text(\"Row \\(i) with a line long enough to wrap in a narrow sidebar\").padding(8) } } }.fillWidth().fillHeight()"
        let loom = LoomView(document: try LoomCompiler.compile(source), frame: pane.bounds)
        loom.autoresizingMask = [.width, .height]
        pane.addSubview(loom)
        loom.updateNow()
        try fixture.begin()
        XCTAssertFalse(loom.isLiveResizing, "pressing the handle is not a resize yet")
        try fixture.send(.leftMouseDragged, x: 450)
        XCTAssertEqual(fixture.width, 450)
        XCTAssertEqual(loom.frame.width, 450)
        XCTAssertTrue(loom.isLiveResizing)
        XCTAssertTrue(loom.layoutEngine.visibleResizeOnly)
        try fixture.send(.leftMouseDragged, x: 420)
        XCTAssertEqual(loom.frame.width, 420)
        XCTAssertTrue(loom.isLiveResizing)
        try fixture.send(.leftMouseUp, x: 420)
        XCTAssertFalse(loom.isLiveResizing)
        XCTAssertFalse(loom.layoutEngine.visibleResizeOnly)
        XCTAssertFalse(loom.layoutEngine.hasDeferredResize)
        try fixture.begin()
        try fixture.send(.leftMouseDragged, x: 380)
        XCTAssertTrue(loom.isLiveResizing, "the next drag is another live resize")
        try fixture.send(.leftMouseUp, x: 380)
        XCTAssertFalse(loom.isLiveResizing)
    }

    func testMainWindowResizeAndReopenKeepTheMountedContentAndRestorePreferences() throws {
        final class FocusableView: NSView {
            override var acceptsFirstResponder: Bool { true }
        }

        let fixture = try DragFixture()
        let content = fixture.delegate.trailing
        let sidebarFocus = FocusableView(frame: NSRect(x: 10, y: 10, width: 50, height: 20))
        let contentFocus = FocusableView(frame: sidebarFocus.frame)
        fixture.delegate.leading.view.addSubview(sidebarFocus)
        content.view.addSubview(contentFocus)
        XCTAssertTrue(fixture.window.makeFirstResponder(sidebarFocus))
        XCTAssertTrue(fixture.window.firstResponder === sidebarFocus)
        XCTAssertTrue(fixture.window.makeFirstResponder(contentFocus))

        try fixture.begin()
        try fixture.send(.leftMouseDragged, x: 437)
        try fixture.send(.leftMouseUp, x: 437)
        let restored = try DragFixture(savedWidth: fixture.delegate.fullWidth, compact: fixture.delegate.compact)
        XCTAssertEqual(restored.width, 437)
        XCTAssertEqual(restored.split.state, .dual)

        fixture.split.setFrameSize(NSSize(width: 649, height: 300))
        fixture.split.layout()
        XCTAssertEqual(fixture.split.state, .single)
        XCTAssertEqual(content.slot.0, 0)
        XCTAssertFalse(fixture.split.isHandleActive)
        XCTAssertTrue(fixture.window.firstResponder === contentFocus)
        fixture.split.setFrameSize(NSSize(width: 1000, height: 300))
        fixture.split.layout()
        XCTAssertEqual(fixture.width, 437)
        XCTAssertEqual(content.events, ["willAppear", "didAppear"])

        try fixture.begin()
        try fixture.send(.leftMouseDragged, x: 99)
        try fixture.send(.leftMouseUp, x: 99)
        XCTAssertTrue(fixture.window.firstResponder === contentFocus)
        let compact = try DragFixture(savedWidth: fixture.delegate.fullWidth, compact: fixture.delegate.compact)
        XCTAssertEqual(compact.split.state, .minimisize)
        XCTAssertEqual(compact.width, 90)
        compact.split.needFullsize()
        compact.split.layout()
        XCTAssertEqual(compact.width, fixture.delegate.fullWidth)
    }

    func testTrailingSidebarMirrorsTheHandleAndKeepsTheFolderRailAndOverlayInPlace() throws {
        let fixture = try DragFixture(fixedLeadingWidth: 70, side: .trailing)
        let main = fixture.delegate.trailing
        XCTAssertEqual(fixture.handle.midX, 700)
        XCTAssertEqual(main.view.frame.width, 1000)
        XCTAssertEqual(main.slot.0, 70)
        XCTAssertEqual(main.slot.1, 300)

        try fixture.begin()
        try fixture.send(.leftMouseDragged, x: 548)
        XCTAssertEqual(fixture.width, 452)
        try fixture.send(.leftMouseDragged, x: 974)
        XCTAssertEqual(fixture.split.state, .minimisize)
        XCTAssertEqual(fixture.handle.midX, 910)
        try fixture.send(.leftMouseDragged, x: 880)
        XCTAssertEqual(fixture.split.state, .dual)
        try fixture.send(.leftMouseUp, x: 880)

        let topics = SplitTestPane()
        fixture.split.setTrailing(pane: topics, width: 400, minimumLeadingWidth: 380, overlayWhenNarrow: true)
        fixture.split.layout()
        XCTAssertTrue(topics.overlay)
        XCTAssertEqual(topics.view.superview?.frame.maxX, fixture.handle.midX)
        fixture.split.sidebarSide = .leading
        fixture.split.layout()
        XCTAssertEqual(main.view.frame.width, 1000)
        XCTAssertEqual(main.slot.0, 370)
        XCTAssertEqual(topics.view.superview?.frame.maxX, 1000)
    }

    func testResizeWithNoTrailingPaneDoesNotScheduleAnotherLayout() throws {
        let fixture = try DragFixture()
        fixture.split.layoutSubtreeIfNeeded()
        XCTAssertFalse(fixture.split.needsLayout)
        fixture.split.setTrailing(pane: nil, width: 0, minimumLeadingWidth: 0)
        XCTAssertFalse(fixture.split.needsLayout)
    }

    func testHitsOutsideTheHandleReachThePanes() throws {
        let fixture = try DragFixture()
        XCTAssertTrue(fixture.split.hitTest(NSPoint(x: fixture.handle.midX, y: 150)) === fixture.split)
        XCTAssertTrue(fixture.split.hitTest(NSPoint(x: 50, y: 150)) === fixture.delegate.leading.view)
        XCTAssertTrue(fixture.split.hitTest(NSPoint(x: 700, y: 150)) === fixture.delegate.trailing.view)
        try fixture.send(.leftMouseDown, x: 700)
        try fixture.send(.leftMouseDragged, x: 80)
        XCTAssertEqual(fixture.split.state, .dual)
        try fixture.send(.leftMouseUp, x: 80)
    }

    func testExpansionNotifiesDelegateOnce() throws {
        let fixture = try DragFixture()
        fixture.split.needMinimisize()
        fixture.split.layout()
        fixture.delegate.states.removeAll()
        fixture.split.needFullsize()
        fixture.split.layout()
        XCTAssertEqual(fixture.delegate.states, [.dual])
        XCTAssertEqual(fixture.split.state, .dual)
        XCTAssertTrue(fixture.split.isHandleActive)
    }

    func testExpansionInNarrowWindowChoosesSingleAndTripleRemovesHandle() throws {
        let fixture = try DragFixture()
        fixture.split.needMinimisize()
        fixture.split.layout()
        fixture.split.setFrameSize(NSSize(width: 600, height: 300))
        fixture.split.needFullsize()
        fixture.split.layout()
        XCTAssertEqual(fixture.split.state, .single)
        XCTAssertFalse(fixture.split.isHandleActive)
        fixture.split.setFrameSize(NSSize(width: 1000, height: 300))
        fixture.split.setProportion(LoomSplitProportion(min: 650, max: 800), state: .dual)
        fixture.split.setProportion(LoomSplitProportion(min: 800, max: .greatestFiniteMagnitude), state: .triple)
        fixture.split.needFullsize()
        fixture.split.layout()
        XCTAssertEqual(fixture.split.state, .triple)
        XCTAssertFalse(fixture.split.isHandleActive)
    }

    private func trailingSplit(width: CGFloat) -> (LoomSplitView, SplitTestPane, NSWindow, () -> Void) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 650), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let split = LoomSplitView(frame: window.contentView!.bounds)
        split.canChangeState = false
        let main = SplitTestPane()
        split.add(pane: main, proportion: LoomSplitProportion(min: width, max: .greatestFiniteMagnitude))
        window.contentView = split
        var time: CFTimeInterval = 1000
        split.clockNow = { time }
        return (split, main, window, { time += 1; split.stepAnimations(); split.layoutSubtreeIfNeeded() })
    }

    func testTrailingShowsReservesAndOverlays() {
        let (split, main, window, _) = trailingSplit(width: 1100)
        defer { window.close() }
        let pane = SplitTestPane()
        split.setTrailing(pane: pane, width: 358, minimumLeadingWidth: 380, overlayWhenNarrow: true)
        split.layoutSubtreeIfNeeded()
        XCTAssertEqual(main.slot.1, 358)
        XCTAssertEqual(pane.view.superview?.frame, NSRect(x: 742, y: 0, width: 358, height: 650))
        XCTAssertEqual(pane.view.superview?.layer?.cornerRadius, 20)
        XCTAssertFalse(pane.overlay)
        XCTAssertTrue(split.canShowTrailing(width: 358, minimumLeadingWidth: 380))
        split.setFrameSize(NSSize(width: 500, height: 650))
        split.layoutSubtreeIfNeeded()
        XCTAssertTrue(pane.overlay)
        XCTAssertEqual(main.slot.1, 0)
        XCTAssertEqual(pane.view.superview?.frame, NSRect(x: 142, y: 0, width: 358, height: 650))
        let backdrop = split.subviews.first { $0.layer?.backgroundColor == NSColor.black.withAlphaComponent(0.22).cgColor }
        XCTAssertNotNil(backdrop)
        XCTAssertEqual(split.additionalWidthForTrailing(width: 358, minimumLeadingWidth: 380), 238)
    }

    func testTrailingShowHideFollowsEaseOutOverTwoTenths() {
        let (split, main, window, _) = trailingSplit(width: 1100)
        defer { window.close() }
        var time: CFTimeInterval = 50
        split.clockNow = { time }
        let pane = SplitTestPane()
        split.setTrailing(pane: pane, width: 358, minimumLeadingWidth: 380, animated: true)
        split.layoutSubtreeIfNeeded()
        XCTAssertEqual(main.slot.1, 0)
        time = 50.1
        split.stepAnimations()
        split.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(main.slot.1, 358 * 0.5)
        XCTAssertLessThan(main.slot.1, 358)
        time = 50.2
        split.stepAnimations()
        split.layoutSubtreeIfNeeded()
        XCTAssertEqual(main.slot.1, 358)
        split.setTrailing(pane: nil, width: 0, minimumLeadingWidth: 0, animated: true)
        split.layoutSubtreeIfNeeded()
        XCTAssertNotNil(pane.view.superview)
        time = 50.5
        split.stepAnimations()
        split.layoutSubtreeIfNeeded()
        XCTAssertNil(pane.view.superview)
        XCTAssertEqual(main.slot.1, 0)
        XCTAssertEqual(pane.events, ["willAppear", "didAppear", "willDisappear", "didDisappear"])
    }

    func testSharedTickerRunsTheShowAndStops() {
        let saved = LoomFrameClock.assumeVisible
        LoomFrameClock.assumeVisible = true
        defer { LoomFrameClock.assumeVisible = saved }
        let (split, main, window, _) = trailingSplit(width: 1100)
        defer { window.close() }
        split.clockNow = nil
        window.orderFront(nil)
        let pane = SplitTestPane()
        split.setTrailing(pane: pane, width: 358, minimumLeadingWidth: 380, animated: true)
        split.layoutSubtreeIfNeeded()
        XCTAssertTrue(LoomSplitTicker.shared.isRunning)
        let end = Date().addingTimeInterval(5)
        while Date() < end, main.slot.1 < 358 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            split.layoutSubtreeIfNeeded()
        }
        XCTAssertEqual(main.slot.1, 358)
        XCTAssertFalse(split.isAnimating)
        let tickerEnd = Date().addingTimeInterval(5)
        while Date() < tickerEnd, LoomSplitTicker.shared.isRunning {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        XCTAssertFalse(LoomSplitTicker.shared.isRunning)
    }

    func testReplacementSlidesAndRunsQueuedRequests() {
        let (split, main, window, _) = trailingSplit(width: 1100)
        defer { window.close(); withExtendedLifetime(main) {} }
        var time: CFTimeInterval = 10
        split.clockNow = { time }
        let first = SplitTestPane(), second = SplitTestPane(), third = SplitTestPane()
        split.setTrailing(pane: first, width: 358, minimumLeadingWidth: 380)
        split.layoutSubtreeIfNeeded()
        split.setTrailing(pane: second, width: 358, minimumLeadingWidth: 380, animated: true)
        split.layoutSubtreeIfNeeded()
        XCTAssertEqual(second.view.frame.minX, 358)
        XCTAssertEqual(first.view.frame.minX, 0)
        split.setTrailing(pane: third, width: 358, minimumLeadingWidth: 380, animated: false, replacementIsPop: true)
        time = 10.4
        split.stepAnimations()
        split.layoutSubtreeIfNeeded()
        XCTAssertNil(first.view.superview)
        XCTAssertNil(second.view.superview)
        XCTAssertEqual(third.view.frame.minX, 0)
        XCTAssertNotNil(third.view.superview)
    }

    func testPaneIsReleasedAfterItsViewIsRemoved() {
        for width: CGFloat in [500, 1100] {
            let (split, main, window, settle) = trailingSplit(width: width)
            defer { withExtendedLifetime(main) {} }
            var pane: SplitTestPane? = SplitTestPane()
            weak let retained = pane
            let paneView = pane!.view
            split.setTrailing(pane: pane, width: 358, minimumLeadingWidth: 380, overlayWhenNarrow: true)
            split.layoutSubtreeIfNeeded()
            pane = nil
            XCTAssertNotNil(retained)
            split.setTrailing(pane: nil, width: 0, minimumLeadingWidth: 0, animated: true)
            split.layoutSubtreeIfNeeded()
            settle()
            XCTAssertNil(paneView.superview)
            XCTAssertNil(retained)
            window.close()
        }
    }
}

extension EngineLeakTests {
    func testSplitViewAndTrailingPaneAreFreedWhileAnimating() {
        weak var weakSplit: LoomSplitView?
        weak var weakPane: SplitTestPane?
        autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 650), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let split = LoomSplitView(frame: window.contentView!.bounds)
            let main = SplitTestPane()
            split.add(pane: main, proportion: LoomSplitProportion(min: 1100, max: .greatestFiniteMagnitude))
            split.setProportion(LoomSplitProportion(min: 650, max: 1250), state: .dual)
            window.contentView = split
            let saved = LoomFrameClock.assumeVisible
            LoomFrameClock.assumeVisible = true
            defer { LoomFrameClock.assumeVisible = saved }
            let pane = SplitTestPane()
            split.setTrailing(pane: pane, width: 358, minimumLeadingWidth: 380, animated: true, overlayWhenNarrow: true)
            split.layoutSubtreeIfNeeded()
            weakSplit = split
            weakPane = pane
            window.contentView = nil
            window.close()
        }
        drain { weakSplit == nil && weakPane == nil }
        XCTAssertNil(weakSplit, "LoomSplitView leaked")
        XCTAssertNil(weakPane, "trailing pane leaked")
    }
}
