import AppKit
import QuartzCore
import XCTest
import LoomCompiler
import LoomCore
@testable import LoomUI

final class LayerHelpersTests: XCTestCase {
    private func assertSuppressesActions(_ delegate: CALayerDelegate?, file: StaticString = #filePath, line: UInt = #line) throws {
        let resolved = try XCTUnwrap(delegate, file: file, line: line)
        let probe = CALayer()
        for key in ["position", "bounds", "contents", "opacity", "sublayers"] {
            let action = resolved.action?(for: probe, forKey: key)
            XCTAssertTrue(action is NSNull, "expected NSNull for \(key)", file: file, line: line)
        }
    }

    func testQuietAndActionlessLayerDelegatesSuppressImplicitActions() throws {
        let lens = LoomLensLayers.plain()
        let linear = LoomLinearBar.plain()
        let chart = ChartLayer()
        let legend = ChartLegendLayer()
        let preview = ChartPreviewLayer()
        let slice = PieChartLayer.Section()
        try assertSuppressesActions(lens.delegate)
        try assertSuppressesActions(linear.delegate)
        try assertSuppressesActions(chart.delegate)
        try assertSuppressesActions(legend.delegate)
        try assertSuppressesActions(preview.delegate)
        try assertSuppressesActions(slice.delegate)
        if let blur = LoomVariableBlur(radius: 12) {
            try assertSuppressesActions(blur.layer.delegate)
        }

        let codeDoc = try LoomCompiler.compile("""
        state code = ""
        CodeField(count: 4, code: $code).frame(width: 204, height: 40).id("c")
        """)
        let view = LoomView(document: codeDoc, frame: CGRect(x: 0, y: 0, width: 240, height: 60))
        view.updateNow()
        let control = try XCTUnwrap(view.element(id: "c").flatMap { view.nativeControl(for: $0) })
        let boxSublayer = try XCTUnwrap(control.view.layer?.sublayers?.first)
        try assertSuppressesActions(boxSublayer.delegate)

        XCTAssertTrue(lens.delegate === LoomActionlessDelegate.shared)
        XCTAssertTrue(linear.delegate === LoomActionlessDelegate.shared)
        XCTAssertTrue(chart.delegate === LoomActionlessDelegate.shared)
        XCTAssertTrue(legend.delegate === LoomActionlessDelegate.shared)
        XCTAssertTrue(preview.delegate === LoomActionlessDelegate.shared)
        XCTAssertTrue(slice.delegate === LoomActionlessDelegate.shared)
        XCTAssertTrue(boxSublayer.delegate === LoomActionlessDelegate.shared)
    }

    func testLoomFloorPixelsHelperEdgeCases() {
        XCTAssertEqual(loomFloorPixels(10.9, scale: 1), 10)
        XCTAssertEqual(loomFloorPixels(10.9, scale: 2), 10.5)
        XCTAssertEqual(loomFloorPixels(10.9, scale: 3), 32.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(loomFloorPixels(-0.1, scale: 2), -0.5)
        XCTAssertEqual(loomFloorPixels(0, scale: 2), 0)
        XCTAssertEqual(loomFloorPixels(10.9, scale: 0), 10)
        XCTAssertEqual(loomFloorPixels(10.9, scale: -2), 10)
    }

    func testTabGroupLayoutFloorsPixelCoordinatesAcrossScales() {
        let layout1x = LoomTabGroupLayout(size: CGSize(width: 109, height: 40), count: 3, scale: 1)
        XCTAssertEqual(layout1x.itemFrames, [
            CGRect(x: 4, y: 4, width: 33, height: 32),
            CGRect(x: 37, y: 4, width: 34, height: 32),
            CGRect(x: 71, y: 4, width: 34, height: 32)
        ])

        let layout2x = LoomTabGroupLayout(size: CGSize(width: 109, height: 40), count: 3, scale: 2)
        XCTAssertEqual(layout2x.itemFrames, [
            CGRect(x: 4, y: 4, width: 33.5, height: 32),
            CGRect(x: 37.5, y: 4, width: 33.5, height: 32),
            CGRect(x: 71, y: 4, width: 34, height: 32)
        ])

        let layoutZeroScale = LoomTabGroupLayout(size: CGSize(width: 109, height: 40), count: 3, scale: 0)
        XCTAssertEqual(layoutZeroScale.itemFrames, layout1x.itemFrames)

        let layoutNegativeScale = LoomTabGroupLayout(size: CGSize(width: 109, height: 40), count: 3, scale: -3)
        XCTAssertEqual(layoutNegativeScale.itemFrames, layout1x.itemFrames)
    }

    func testMagnifyViewFloorsMagnifiedSizeToBackingPixels() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let magnify = LoomMagnifyView(content, contentSize: NSSize(width: 101.3, height: 79.7))
        magnify.frame = NSRect(x: 0, y: 0, width: 200, height: 200)
        magnify.add(magnify: 0.33, for: NSPoint(x: 100, y: 100), animated: false)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let expectedWidth = floor(101.3 * 1.33 * scale) / scale
        let expectedHeight = floor(79.7 * 1.33 * scale) / scale
        XCTAssertEqual(content.frame.width, expectedWidth, accuracy: 1e-6)
        XCTAssertEqual(content.frame.height, expectedHeight, accuracy: 1e-6)
    }
}
