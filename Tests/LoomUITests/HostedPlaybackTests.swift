import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class TestPlayer: LoomHostedLayer {
    let layer = CALayer()
    let key: String
    let playbackVisibleAncestorID: String?
    var playable: [Bool] = []
    static var live = 0

    init(key: String, playbackVisibleAncestorID: String? = nil) {
        self.key = key
        self.playbackVisibleAncestorID = playbackVisibleAncestorID
        TestPlayer.live += 1
    }

    deinit { TestPlayer.live -= 1 }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
    var playsMedia: Bool { true }
    func setPlayable(_ playable: Bool) { self.playable.append(playable) }
}

private final class TestNativePlayer: LoomNativePlaybackControl {
    let view = NSView(frame: .zero)
    var playable: [Bool] = []

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    func setPlayable(_ playable: Bool) { self.playable.append(playable) }
}

final class HostedPlaybackTests: XCTestCase {
    func testHostedPlayersFollowTheVisibleRectAndStopWhenReplaced() throws {
        var made: [TestPlayer] = []
        weak var weakView: LoomView?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("state k = \"peerStatus:1\"\nVStack(spacing: 0) { Spacer().frame(height: 100); Media(k).frame(width: 16, height: 16) }").encoded())
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 200), rendersInitially: false)
            view.hostedLayers = { element in
                let player = TestPlayer(key: element.style.image)
                made.append(player)
                return player
            }
            let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.updateNow()
            let first = try XCTUnwrap(made.first)
            XCTAssertEqual(view.renderer.playingHosts.count, 1)
            XCTAssertTrue(view.renderer.hasPlayableMedia)
            XCTAssertEqual(first.playable, [], "a window that is not key never starts playback")
            view.renderer.updateInlinePlayback(visible: view.bounds)
            XCTAssertEqual(first.playable, [true])
            view.renderer.updateInlinePlayback(visible: view.bounds)
            XCTAssertEqual(first.playable, [true], "unchanged playback is not re-applied")
            view.renderer.updateInlinePlayback(visible: CGRect(x: 0, y: 40, width: 400, height: 50))
            XCTAssertEqual(first.playable, [true], "a layer just outside the visible rect keeps playing (hysteresis)")
            view.renderer.updateInlinePlayback(visible: CGRect(x: 0, y: 1000, width: 400, height: 50))
            XCTAssertEqual(first.playable, [true, false], "a layer far outside the visible rect pauses")
            view.renderer.updateInlinePlayback(visible: view.bounds)
            view.renderer.updateInlinePlayback(visible: nil)
            XCTAssertEqual(first.playable, [true, false, true, false], "no visible rect (hidden, not key) pauses")
            view.renderer.updateInlinePlayback(visible: view.bounds)
            view.runtime.set("k", .string("peerStatus:2"))
            view.updateNow()
            XCTAssertEqual(made.count, 2)
            XCTAssertEqual(first.playable.last, false, "the replaced player is paused")
            XCTAssertNil(first.layer.superlayer)
            XCTAssertEqual(view.renderer.playingHosts.count, 1)
            weakView = view
            let replacement = try XCTUnwrap(made.last)
            view.renderer.updateInlinePlayback(visible: view.bounds)
            XCTAssertEqual(replacement.playable.last, true)
            window.contentView = nil
            XCTAssertEqual(replacement.playable.last, false)
            window.close()
        }
        made.removeAll()
        let end = Date().addingTimeInterval(5)
        while Date() < end, weakView != nil || TestPlayer.live > 0 {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(weakView)
        XCTAssertEqual(TestPlayer.live, 0, "hosted players end with their view")
    }


    func testVisibleAncestorPlaybackUsesTheRowEdgeWithoutKeyFocusOrHysteresis() throws {
        let source = """
        ScrollView {
            VStack(spacing: 0) {
                Spacer().frame(height: 126)
                ZStack(alignment: .leading) {
                    Spacer().frame(width: 360, height: 42)
                    Media("preview").frame(width: 30, height: 30).id("thumbnail")
                }.id("row")
                Spacer().frame(height: 200)
            }.fillWidth()
        }.fillHeight()
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let frame = CGRect(x: 0, y: 0, width: 360, height: 100)
        let view = LoomView(document: document, frame: frame, rendersInitially: false)
        view.hostedViewsFollowScroll = true
        var player: TestPlayer?
        view.hostedLayers = { element in
            let next = TestPlayer(key: element.style.image, playbackVisibleAncestorID: "row")
            player = next
            return next
        }
        view.updateNow()
        view.refreshInlinePlayback()
        XCTAssertEqual(player?.playable, [])
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        XCTAssertFalse(window.isKeyWindow)
        let scroller = try XCTUnwrap(view.firstScroll())

        func scroll(to y: CGFloat) {
            view.scroll(scroller, by: y - scroller.scrollOffset.y)
            view.refreshInlinePlayback()
        }

        scroll(to: 26)
        let mounted = try XCTUnwrap(player)
        XCTAssertEqual(mounted.playable, [])
        scroll(to: 27)
        let thumbnail = try XCTUnwrap(view.element(id: "thumbnail"))
        XCTAssertGreaterThan(view.rect(of: thumbnail).minY, frame.maxY)
        XCTAssertEqual(mounted.playable.last, true)
        let updates = mounted.playable.count
        view.refreshInlinePlayback()
        XCTAssertGreaterThan(mounted.playable.count, updates)

        scroll(to: 26)
        XCTAssertEqual(mounted.playable.last, false)
        scroll(to: 27)
        XCTAssertEqual(mounted.playable.last, true)
        window.contentView = nil
        XCTAssertEqual(mounted.playable.last, false)
    }

    func testVisibleAncestorPlaybackClipsThroughNestedScrollViews() throws {
        let source = """
        VStack {
            ScrollView(.horizontal) {
                Spacer().frame(width: 60)
                ZStack {
                    Spacer().frame(width: 42, height: 40)
                    Media("first").frame(width: 20, height: 20)
                }.id("row")
            }.frame(width: 60, height: 40).id("strip")
        }
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let frame = CGRect(x: 0, y: 0, width: 360, height: 100)
        let view = LoomView(document: document, frame: frame, rendersInitially: false)
        let player = TestPlayer(key: "first", playbackVisibleAncestorID: "row")
        view.hostedLayers = { _ in player }
        view.updateNow()
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let strip = try XCTUnwrap(view.element(id: "strip"))
        view.refreshInlinePlayback()
        XCTAssertTrue(player.playable.isEmpty)
        view.scroll(strip, byX: 1)
        view.refreshInlinePlayback()
        XCTAssertEqual(player.playable.last, true)
        view.scroll(strip, byX: -1)
        view.refreshInlinePlayback()
        XCTAssertEqual(player.playable.last, false)
    }

    func testHostedPlayersStartWhileScrollingWithinTheStartBudget() throws {
        let rows = (0 ..< 60).map { "Media(\"cell\($0)\").frame(width: 30, height: 30).id(\"cell\($0)\")" }.joined(separator: "\n")
        let source = "ScrollView { VStack(spacing: 10) {\n\(rows)\n}.fillWidth() }.fillHeight()"
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let view = LoomView(document: document, frame: frame, rendersInitially: false)
        view.pacesHostedStartsWhileScrolling = true
        var players: [String: TestPlayer] = [:]
        view.hostedLayers = { element in
            let player = TestPlayer(key: element.style.image)
            players[element.style.image] = player
            return player
        }
        var now: CFTimeInterval = 1000
        view.renderer.hostedStartClock = { now }
        let assumed = LoomFrameClock.assumeVisible
        LoomFrameClock.assumeVisible = true
        defer { LoomFrameClock.assumeVisible = assumed }
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()
        view.refreshInlinePlayback()
        let scroller = try XCTUnwrap(view.firstScroll())
        var maxStartsPerPass = 0
        var firstVisible: [String: CFTimeInterval] = [:]
        for _ in 0 ..< 82 {
            now += 1.0 / 120
            let before = players.values.reduce(0) { $0 + $1.playable.filter { $0 }.count }
            view.scroll(scroller, by: 2)
            view.refreshInlinePlayback()
            let after = players.values.reduce(0) { $0 + $1.playable.filter { $0 }.count }
            maxStartsPerPass = max(maxStartsPerPass, after - before)
            for i in 0 ..< 60 {
                guard let element = view.element(id: "cell\(i)") else { continue }
                if view.rect(of: element).intersects(view.visibleRect) {
                    if firstVisible["cell\(i)"] == nil { firstVisible["cell\(i)"] = now }
                } else {
                    firstVisible["cell\(i)"] = nil
                }
            }
        }
        let settled = firstVisible.filter { now - $0.value > LoomView.hostedStartDwell + 0.05 }.map { $0.key }
        XCTAssertFalse(settled.isEmpty)
        for key in settled {
            XCTAssertEqual(players[key]?.playable.last, true, "\(key) stayed visible while scrolling and starts before the scroll ends")
        }
        XCTAssertLessThanOrEqual(maxStartsPerPass, LoomView.hostedStartsPerScrollPass, "starts while scrolling stay within the per-pass budget")
        let fresh = firstVisible.filter { now - $0.value < LoomView.hostedStartDwell * 0.5 }.map { $0.key }
        XCTAssertFalse(fresh.isEmpty)
        for key in fresh {
            XCTAssertNotEqual(players[key]?.playable.last, true, "\(key) just scrolled in and waits for the dwell")
        }
        now += LoomView.hostedStartHold + 0.2
        view.refreshInlinePlayback()
        for key in firstVisible.keys {
            XCTAssertEqual(players[key]?.playable.last, true, "\(key) plays once scrolling stops")
        }
    }

    func testHostedPlayersWaitWhileTheScrollOutrunsAStart() throws {
        let rows = (0 ..< 200).map { "Media(\"cell\($0)\").frame(width: 30, height: 30).id(\"cell\($0)\")" }.joined(separator: "\n")
        let source = "ScrollView { VStack(spacing: 10) {\n\(rows)\n}.fillWidth() }.fillHeight()"
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let view = LoomView(document: document, frame: frame, rendersInitially: false)
        view.pacesHostedStartsWhileScrolling = true
        var players: [String: TestPlayer] = [:]
        view.hostedLayers = { element in
            let player = TestPlayer(key: element.style.image)
            players[element.style.image] = player
            return player
        }
        var now: CFTimeInterval = 1000
        view.renderer.hostedStartClock = { now }
        let assumed = LoomFrameClock.assumeVisible
        LoomFrameClock.assumeVisible = true
        defer { LoomFrameClock.assumeVisible = assumed }
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()
        view.refreshInlinePlayback()
        let scroller = try XCTUnwrap(view.firstScroll())
        let initial = Set(players.filter { $0.value.playable.last == true }.map { $0.key })
        var startsWhileFast = 0
        for _ in 0 ..< 72 {
            now += 1.0 / 120
            view.scroll(scroller, by: 12)
            view.refreshInlinePlayback()
            startsWhileFast += players.filter { !initial.contains($0.key) && $0.value.playable.last == true }.count
            RunLoop.current.run(until: Date())
        }
        XCTAssertEqual(startsWhileFast, 0, "a scroll that carries a cell out before it could start starts nothing")
        now += LoomView.hostedStartHold + 0.2
        view.refreshInlinePlayback()
        var visible = 0
        for i in 0 ..< 200 {
            guard let element = view.element(id: "cell\(i)"), view.rect(of: element).intersects(view.visibleRect) else { continue }
            visible += 1
            XCTAssertEqual(players["cell\(i)"]?.playable.last, true, "cell\(i) plays once scrolling stops")
        }
        XCTAssertGreaterThan(visible, 0)
    }

    func testNativePlaybackControlsPlayOnlyInTheViewportAndPaceStartsWhileScrolling() throws {
        let rows = (0 ..< 60).map { "Media(\"cell\($0)\").frame(width: 30, height: 30).id(\"cell\($0)\")" }.joined(separator: "\n")
        let source = "ScrollView { VStack(spacing: 10) {\n\(rows)\n}.fillWidth() }.fillHeight()"
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let view = LoomView(document: document, frame: frame, rendersInitially: false)
        view.pacesHostedStartsWhileScrolling = true
        var players: [String: TestNativePlayer] = [:]
        view.media = { element, _ in
            let player = TestNativePlayer()
            players[element.style.image] = player
            return player
        }
        var now: CFTimeInterval = 1000
        view.renderer.hostedStartClock = { now }
        let assumed = LoomFrameClock.assumeVisible
        LoomFrameClock.assumeVisible = true
        defer { LoomFrameClock.assumeVisible = assumed }
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()
        view.refreshInlinePlayback()
        XCTAssertGreaterThan(players.count, 10)

        func visible(_ key: String) -> Bool {
            guard let element = view.element(id: key) else { return false }
            return view.rect(of: element).intersects(view.visibleRect)
        }
        let shown = players.keys.filter(visible)
        XCTAssertFalse(shown.isEmpty)
        for key in shown {
            XCTAssertEqual(players[key]?.playable.last, true, "\(key) is visible and starts at once without scrolling")
        }
        for (key, player) in players where !visible(key) && !shown.contains(key) {
            XCTAssertNotEqual(player.playable.last, true, "\(key) is mounted below the viewport and does not play")
        }

        let scroller = try XCTUnwrap(view.firstScroll())
        var maxStartsPerPass = 0
        var firstVisible: [String: CFTimeInterval] = [:]
        for _ in 0 ..< 82 {
            now += 1.0 / 120
            let before = players.values.reduce(0) { $0 + $1.playable.filter { $0 }.count }
            view.scroll(scroller, by: 2)
            view.refreshInlinePlayback()
            let after = players.values.reduce(0) { $0 + $1.playable.filter { $0 }.count }
            maxStartsPerPass = max(maxStartsPerPass, after - before)
            for key in players.keys {
                if visible(key) {
                    if firstVisible[key] == nil { firstVisible[key] = now }
                } else {
                    firstVisible[key] = nil
                }
            }
        }
        XCTAssertLessThanOrEqual(maxStartsPerPass, LoomView.hostedStartsPerScrollPass, "native starts while scrolling stay within the per-pass budget")
        let leftViewport = shown.filter { !visible($0) }
        XCTAssertFalse(leftViewport.isEmpty)
        for key in leftViewport {
            XCTAssertEqual(players[key]?.playable.last, false, "\(key) left the viewport and stops")
        }
        now += LoomView.hostedStartHold + 0.2
        view.refreshInlinePlayback()
        for key in firstVisible.keys {
            XCTAssertEqual(players[key]?.playable.last, true, "\(key) plays once scrolling stops")
        }
        window.contentView = nil
        view.refreshInlinePlayback()
        for key in firstVisible.keys {
            XCTAssertEqual(players[key]?.playable.last, false, "\(key) stops when its view leaves the window")
        }
    }

    func testHostedStartsSkipCellsThatLeaveBeforeTheirFirstFrame() {
        let renderer = Renderer(theme: .light, root: CALayer())
        let visible = CGRect(x: 0, y: 0, width: 200, height: 400)
        let top = CGRect(x: 0, y: 10, width: 30, height: 30)
        let bottom = CGRect(x: 0, y: 340, width: 30, height: 30)
        renderer.hostedScrollVelocity = .zero
        XCTAssertFalse(renderer.leavesBeforeFirstFrame(top, visible: visible))
        renderer.hostedScrollVelocity = CGPoint(x: 0, y: 400)
        XCTAssertTrue(renderer.leavesBeforeFirstFrame(top, visible: visible), "a cell about to scroll out at the top is not started")
        XCTAssertFalse(renderer.leavesBeforeFirstFrame(bottom, visible: visible), "a cell that just entered at the bottom starts")
        renderer.hostedScrollVelocity = CGPoint(x: 0, y: -400)
        XCTAssertFalse(renderer.leavesBeforeFirstFrame(top, visible: visible))
        XCTAssertTrue(renderer.leavesBeforeFirstFrame(bottom, visible: visible), "scrolling up, a cell at the bottom edge is about to leave")
    }

    func testHostedPlayersInAnAboveNativesSubtreePlayWhileTheirRaisedFrameIsVisible() throws {
        var made: [TestPlayer] = []
        let doc = try Document(data: LoomCompiler.compile("VStack(spacing: 0) { Spacer().frame(height: 100); ZStack(alignment: .topLeading) { Media(\"x\").frame(width: 16, height: 16) }.frame(width: 16, height: 16).aboveNatives() }").encoded())
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 200), rendersInitially: false)
        view.hostedLayers = { element in
            let player = TestPlayer(key: element.style.image)
            made.append(player)
            return player
        }
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        let player = try XCTUnwrap(made.first)
        view.renderer.updateInlinePlayback(visible: view.bounds)
        XCTAssertEqual(player.playable, [true])
        view.renderer.updateInlinePlayback(visible: CGRect(x: 0, y: 1000, width: 400, height: 50))
        XCTAssertEqual(player.playable, [true, false])
        window.contentView = nil
        window.close()
    }

    func testStillHostedLayersRegisterNoPlayback() throws {
        final class Still: LoomHostedLayer {
            let layer = CALayer()
            func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
        }
        let doc = try Document(data: LoomCompiler.compile("VStack { Media(\"x\").frame(width: 16, height: 16) }").encoded())
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        view.hostedLayers = { _ in Still() }
        view.updateNow()
        XCTAssertEqual(view.renderer.playingHosts.count, 0)
        XCTAssertFalse(view.renderer.hasPlayableMedia)
    }
}
