import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class StoryRingTests: XCTestCase {
    static let behaviors = [
        "1. StoryRing takes only labelled values from its vocabulary, once each, and stores them as one storyRing record",
        "2. The line is the active width when the ring is active (default: unseen > 0), else the seen width",
        "3. 2 to 49 stories draw one segment each, unless live, rounded or the gap (3 pt x spacing) is under 2 pt; the seen ones first from the top, clockwise",
        "4. Seen segments take the seen colours, unseen ones the active colours: live, else close friends, else the basic colours",
        "5. One ring draws the active colours when active or live, else the seen colours",
        "6. Every gradient runs from the first colour at the top to the last at the bottom",
        "7. The seen colours default to #D8D8E1, or secondary at 50 % in a dark theme",
        "8. Loading cross-fades the ring into the opening dashes and back; the dashes ignore custom colours (green/blue, close friends green, seen when inactive)",
        "9. An upload draws the arc in the basic colours, at least 2.8 %",
        "10. Only a change of the drawing redraws the ring; loading never does",
        "11. A recycled layer forgets its ring",
        "12. The ring fills its frame: a 120 pt element strokes a 120 pt circle",
        "13. The story viewer opens from the avatar inside the ring, never the ring: interactionView(id:) on the avatar gives the inset photo rect, and holding it hides the avatar while the ring stays",
    ]

    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private static let source = """
    state ring = ["count": 2, "unseen": 1, "loading": false]
    ZStack(alignment: .topLeading) {
        StoryRing(count: ring.count, unseen: ring.unseen, colors: ["#00ff00", "#00ff00"], seen: ["#ff0000", "#ff0000"], loading: ring.loading).frame(width: 120, height: 120).id("ring")
    }
    """

    private func makeView() throws -> (LoomView, StoryRingLayer) {
        let doc = try LoomCompiler.compile(Self.source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 120, height: 120))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        CATransaction.flush()
        let element = try XCTUnwrap(view.element(withId: "ring"))
        let layer = try XCTUnwrap(element.renderObject as? StoryRingLayer)
        return (view, layer)
    }

    private func model(_ fields: [String: Value], dark: Bool = false) -> LoomStoryRingModel {
        LoomStoryRingModel(.record(fields), theme: dark ? .dark : .light)
    }

    private func render(_ model: LoomStoryRingModel, size: CGFloat = 120) -> (CGFloat, CGFloat) -> [UInt8] {
        let scale: CGFloat = 2
        let w = Int(size * scale)
        var data = [UInt8](repeating: 0, count: w * w * 4)
        let ctx = CGContext(data: &data, width: w, height: w, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: size)
        ctx.scaleBy(x: 1, y: -1)
        model.draw(in: ctx, size: CGSize(width: size, height: size))
        let snapshot = data
        return { x, y in
            let px = Int(x * scale), row = Int(y * scale)
            let i = (row * w + px) * 4
            return Array(snapshot[i ..< i + 4])
        }
    }

    private func assertColor(_ pixel: [UInt8], _ rgb: [Int], _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(pixel[3], 250, message, file: file, line: line)
        for (channel, expected) in zip(pixel.prefix(3), rgb) {
            XCTAssertLessThanOrEqual(abs(Int(channel) - expected), 16, message, file: file, line: line)
        }
    }

    func testVocabulary() throws {
        XCTAssertEqual(NodeKind.named("StoryRing"), .storyRing, Self.behaviors[0])
        XCTAssertTrue(LoomSyntax.views.contains("StoryRing"), Self.behaviors[0])
        XCTAssertThrowsError(try LoomCompiler.compile("ZStack { StoryRing(count: 2, bogus: 1) }"), Self.behaviors[0])
        XCTAssertThrowsError(try LoomCompiler.compile("ZStack { StoryRing(2) }"), Self.behaviors[0])
        XCTAssertThrowsError(try LoomCompiler.compile("ZStack { StoryRing(count: 2, count: 3) }"), Self.behaviors[0])
        let doc = try LoomCompiler.compile("ZStack { StoryRing(count: 3, unseen: 1, live: true) }")
        let node = try XCTUnwrap(doc.nodes.first { $0.kind == .storyRing })
        XCTAssertEqual(node.props.map(\.key), [.storyRing], Self.behaviors[0])
    }

    func testLineWidthFollowsActive() {
        XCTAssertEqual(model(["count": .int(3), "unseen": .int(1)]).ringWidth, 2, Self.behaviors[1])
        XCTAssertEqual(model(["count": .int(3), "unseen": .int(0)]).ringWidth, 1, Self.behaviors[1])
        XCTAssertEqual(model(["count": .int(3), "unseen": .int(0), "active": .bool(true)]).ringWidth, 2, Self.behaviors[1])
        XCTAssertEqual(model(["count": .int(3), "unseen": .int(2), "lineWidth": .int(3), "seenWidth": .double(1.5)]).ringWidth, 3, Self.behaviors[1])
        XCTAssertEqual(model(["count": .int(3), "unseen": .int(9)]).unseen, 3, Self.behaviors[1])
    }

    func testSegmentationRules() {
        XCTAssertFalse(model(["count": .int(1)]).segmented, Self.behaviors[2])
        XCTAssertTrue(model(["count": .int(2)]).segmented, Self.behaviors[2])
        XCTAssertTrue(model(["count": .int(49)]).segmented, Self.behaviors[2])
        XCTAssertFalse(model(["count": .int(50)]).segmented, Self.behaviors[2])
        XCTAssertFalse(model(["count": .int(5), "live": .bool(true)]).segmented, Self.behaviors[2])
        XCTAssertFalse(model(["count": .int(5), "rounded": .bool(true)]).segmented, Self.behaviors[2])
        XCTAssertFalse(model(["count": .int(5), "spacing": .double(0.6)]).segmented, Self.behaviors[2])
        XCTAssertTrue(model(["count": .int(5), "spacing": .double(0.7)]).segmented, Self.behaviors[2])
        XCTAssertNil(model(["count": .int(49)]).segments(size: CGSize(width: 20, height: 20)), Self.behaviors[2])
    }

    func testSeenAndUnseenSegments() {
        let pixel = render(model(["count": .int(2), "unseen": .int(1), "colors": .list([.string("#00ff00"), .string("#00ff00")]), "seen": .list([.string("#ff0000"), .string("#ff0000")])]))
        assertColor(pixel(119.25, 60), [255, 0, 0], Self.behaviors[3])
        assertColor(pixel(0.75, 60), [0, 255, 0], Self.behaviors[3])
        XCTAssertEqual(pixel(60, 60)[3], 0, Self.behaviors[11])
        XCTAssertEqual(pixel(3, 60)[3], 0, Self.behaviors[11])
    }

    func testActiveColourChoice() {
        var m = model(["count": .int(1), "unseen": .int(1), "colors": .string("#0000ff"), "closeColors": .string("#00ff00"), "liveColors": .string("#ff0000")])
        XCTAssertEqual(m.activeColors, [LoomTheme.rgb(0x0000ff), LoomTheme.rgb(0x0000ff)], Self.behaviors[3])
        m.close = true
        XCTAssertEqual(m.activeColors, [LoomTheme.rgb(0x00ff00), LoomTheme.rgb(0x00ff00)], Self.behaviors[3])
        m.live = true
        XCTAssertEqual(m.activeColors, [LoomTheme.rgb(0xff0000), LoomTheme.rgb(0xff0000)], Self.behaviors[3])
        XCTAssertEqual(model([:]).colors, LoomStoryRingModel.basicColors, Self.behaviors[3])
        XCTAssertEqual(model([:]).closeColors, LoomStoryRingModel.closeColors, Self.behaviors[3])
        XCTAssertEqual(model([:]).liveColors, LoomStoryRingModel.liveColors, Self.behaviors[3])
    }

    func testSingleRingColours() {
        let fields: [String: Value] = ["count": .int(1), "colors": .string("#00ff00"), "liveColors": .string("#0000ff"), "seen": .string("#ff0000")]
        var seen = fields
        seen["unseen"] = .int(0)
        assertColor(render(model(seen))(0.25, 60), [255, 0, 0], Self.behaviors[4])
        var active = fields
        active["unseen"] = .int(1)
        assertColor(render(model(active))(0.75, 60), [0, 255, 0], Self.behaviors[4])
        var live = seen
        live["live"] = .bool(true)
        assertColor(render(model(live))(0.25, 60), [0, 0, 255], Self.behaviors[4])
        XCTAssertEqual(render(model(live))(60, 60)[3], 0, Self.behaviors[11])
    }

    func testGradientRunsTopToBottom() {
        let pixel = render(model(["count": .int(1), "unseen": .int(1), "colors": .list([.string("#ff0000"), .string("#0000ff")])]))
        let top = pixel(60, 0.25), bottom = pixel(60, 119.75)
        XCTAssertGreaterThan(top[0], 240, Self.behaviors[5])
        XCTAssertLessThan(top[2], 15, Self.behaviors[5])
        XCTAssertGreaterThan(bottom[2], 240, Self.behaviors[5])
        XCTAssertLessThan(bottom[0], 15, Self.behaviors[5])
    }

    func testSeenDefaults() {
        XCTAssertEqual(model([:]).seen, LoomStoryRingModel.seenLight, Self.behaviors[6])
        let dark = model([:], dark: true).seen
        XCTAssertEqual(dark.count, 2, Self.behaviors[6])
        XCTAssertEqual(dark.first?.alpha ?? 0, 0.5, accuracy: 0.001, Self.behaviors[6])
    }

    func testLoadingColoursIgnoreCustomColours() {
        var m = model(["count": .int(3), "unseen": .int(1), "colors": .string("#123456"), "loading": .bool(true)])
        XCTAssertTrue(m.showsProgress, Self.behaviors[7])
        XCTAssertEqual(m.progressColors, LoomStoryRingModel.basicColors, Self.behaviors[7])
        m.close = true
        XCTAssertEqual(m.progressColors, LoomStoryRingModel.closeColors, Self.behaviors[7])
        m.active = false
        XCTAssertEqual(m.progressColors, m.seen, Self.behaviors[7])
        XCTAssertEqual(m.progressWidth, 1, Self.behaviors[7])
    }

    func testUploadArc() {
        let m = model(["count": .int(3), "unseen": .int(0), "colors": .string("#123456"), "upload": .double(0.01)])
        XCTAssertTrue(m.showsProgress, Self.behaviors[8])
        XCTAssertEqual(m.progressColors, [LoomTheme.rgb(0x123456), LoomTheme.rgb(0x123456)], Self.behaviors[8])
        XCTAssertEqual(m.progressValue, 0.028, Self.behaviors[8])
        XCTAssertEqual(m.progressWidth, 2, Self.behaviors[8])
    }

    func testLoadingCrossFadeAndRedraws() throws {
        let (view, layer) = try makeView()
        let draws = layer.draws
        XCTAssertFalse(layer.showsProgress, Self.behaviors[7])
        view.runtime.set("ring", .record(["count": .int(2), "unseen": .int(1), "loading": .bool(true)]))
        view.updateNow()
        XCTAssertTrue(layer.showsProgress, Self.behaviors[7])
        XCTAssertEqual(layer.ringLayer.opacity, 0, Self.behaviors[7])
        XCTAssertNotNil(layer.ringLayer.animation(forKey: "storyRingOpacity"), Self.behaviors[7])
        XCTAssertEqual(layer.draws, draws, Self.behaviors[9])
        view.runtime.set("ring", .record(["count": .int(2), "unseen": .int(1), "loading": .bool(false)]))
        view.updateNow()
        XCTAssertFalse(layer.showsProgress, Self.behaviors[7])
        XCTAssertEqual(layer.ringLayer.opacity, 1, Self.behaviors[7])
        XCTAssertEqual(layer.draws, draws, Self.behaviors[9])
        view.runtime.set("ring", .record(["count": .int(3), "unseen": .int(1), "loading": .bool(false)]))
        view.updateNow()
        XCTAssertEqual(layer.draws, draws + 1, Self.behaviors[9])
    }

    func testOpenAnimationSourceIsTheAvatar() throws {
        let doc = try LoomCompiler.compile("""
        ZStack(alignment: .topLeading) {
            StoryRing(count: 3, unseen: 1).frame(width: 120, height: 120).id("ring")
            Rect().fill("#336699").frame(width: 114, height: 114).margin(leading: 3, top: 3).cornerRadius(57).id("avatar")
        }
        """)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 120, height: 120))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 120), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        CATransaction.flush()
        let proxy = try XCTUnwrap(view.interactionView(id: "avatar") as? LoomInteractionView, Self.behaviors[12])
        XCTAssertEqual(proxy.frame, NSRect(x: 3, y: 3, width: 114, height: 114), Self.behaviors[12])
        let avatar = try XCTUnwrap(view.element(withId: "avatar")?.renderObject as? CALayer)
        let ring = try XCTUnwrap(view.element(withId: "ring")?.renderObject as? StoryRingLayer)
        proxy.isHidden = true
        XCTAssertTrue(avatar.isHidden, Self.behaviors[12])
        XCTAssertFalse(ring.isHidden, Self.behaviors[12])
        proxy.isHidden = false
        XCTAssertFalse(avatar.isHidden, Self.behaviors[12])
    }

    func testFrameAndRecycle() throws {
        let (_, layer) = try makeView()
        XCTAssertEqual(layer.bounds.size, CGSize(width: 120, height: 120), Self.behaviors[11])
        XCTAssertEqual(layer.ringLayer.frame, layer.bounds, Self.behaviors[11])
        XCTAssertNotNil(layer.model, Self.behaviors[10])
        layer.reset()
        XCTAssertNil(layer.model, Self.behaviors[10])
        XCTAssertFalse(layer.showsProgress, Self.behaviors[10])
    }
}
