import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class WaveformTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private static let source = """
    state peaks = []
    state lo = 0
    state hi = 0
    state progress = 0
    ZStack(alignment: .topLeading) {
        Waveform(peaks, from: lo, to: hi, progress: progress, color: "#0000ffff", outside: "#ff0000ff", played: "#00ff00ff").frame(width: 30, height: 20).id("wave")
    }
    """

    private func makeView() throws -> (LoomView, WaveformLayer) {
        let doc = try LoomCompiler.compile(Self.source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 30, height: 20))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 30, height: 20), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.runtime.set("peaks", .list((0 ..< 10).map { .double($0 % 2 == 0 ? 1 : 0.5) }))
        view.runtime.set("lo", .double(6))
        view.runtime.set("hi", .double(24))
        view.updateNow()
        CATransaction.flush()
        let element = try XCTUnwrap(view.element(withId: "wave"))
        let layer = try XCTUnwrap(element.renderObject as? WaveformLayer)
        return (view, layer)
    }

    private func pixel(_ layer: CALayer, _ x: CGFloat, _ y: CGFloat) -> [UInt8] {
        let scale: CGFloat = 2
        let w = Int(layer.bounds.width * scale), h = Int(layer.bounds.height * scale)
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        layer.layoutIfNeeded()
        layer.render(in: ctx)
        let px = Int(x * scale), row = h - 1 - Int(y * scale)
        let i = (row * w + px) * 4
        return Array(data[i ..< i + 3])
    }

    func testBarsTakeTheirRangeColours() throws {
        let (_, layer) = try makeView()
        XCTAssertEqual(layer.drawing.peaks.count, 10)
        XCTAssertEqual(layer.drawing.trim, 6 ..< 24)
        XCTAssertEqual(pixel(layer, 1, 10), [255, 0, 0])
        XCTAssertEqual(pixel(layer, 7, 10), [0, 0, 255])
        XCTAssertEqual(pixel(layer, 25, 10), [255, 0, 0])
        XCTAssertEqual(pixel(layer, 1, 2), [0, 0, 0])
    }

    func testProgressRedrawsThePlayedPartOnly() throws {
        let (view, layer) = try makeView()
        view.runtime.set("progress", .double(10))
        view.updateNow()
        XCTAssertEqual(layer.drawing.progress, 10)
        XCTAssertEqual(pixel(layer, 7, 10), [0, 255, 0])
        XCTAssertEqual(pixel(layer, 9.5, 10), [0, 255, 0])
        XCTAssertEqual(pixel(layer, 10.5, 10), [0, 0, 255])
        XCTAssertEqual(pixel(layer, 13, 10), [0, 0, 255])
        XCTAssertEqual(pixel(layer, 1, 10), [255, 0, 0])
    }

    func testOnlyChangesInvalidateTheDrawing() throws {
        let (view, layer) = try makeView()
        layer.displayIfNeeded()
        let draws = layer.draws
        let before = layer.drawing
        view.runtime.set("lo", .double(6))
        view.updateNow()
        layer.displayIfNeeded()
        XCTAssertEqual(layer.drawing, before)
        XCTAssertEqual(layer.draws, draws)
        view.runtime.set("progress", .double(15))
        view.updateNow()
        layer.displayIfNeeded()
        XCTAssertEqual(layer.draws, draws, "the playhead only moves the played clip")
        XCTAssertEqual(layer.playedWidth, 9)
        view.runtime.set("hi", .double(12))
        view.updateNow()
        layer.displayIfNeeded()
        XCTAssertEqual(layer.draws, draws + 1)
        XCTAssertEqual(layer.drawing.trim, 6 ..< 12)
        XCTAssertEqual(layer.playedWidth, 6)
    }

    func testPeaksAndBarsSurviveTheBinaryRoundTrip() throws {
        let decoded = try Document(data: try LoomCompiler.compile("Waveform([0.5, 1], bars: [\"width\": 3]).frame(width: 10, height: 10)").encoded())
        XCTAssertTrue(decoded.nodes.contains { $0.kind == .waveform && $0.prop(.peaks) != nil && $0.prop(.bars) != nil })
    }
}
