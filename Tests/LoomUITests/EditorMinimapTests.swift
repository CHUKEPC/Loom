import AppKit
import XCTest
@testable import LoomTools

final class EditorMinimapTests: XCTestCase {
    func testContentBeyondLineLimitDoesNotAffectTheMinimap() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 68, height: 460)
        let code = LoomCodeTextView(frame: frame)
        let minimap = CodeMinimapView(frame: frame)
        minimap.textView = code
        let visible = String(repeating: "    Text(\"🧑🏽‍💻 Café\")\n\n  state value = 1\r\n", count: 1200)
        let large = visible + String(repeating: "Rectangle()\n", count: 4000)
        XCTAssertEqual(try snapshot(visible, in: code, minimap: minimap), try snapshot(large, in: code, minimap: minimap))
        XCTAssertNotEqual(try snapshot(visible, in: code, minimap: minimap), try snapshot("\n", in: code, minimap: minimap))
    }

    private func snapshot(_ source: String, in code: LoomCodeTextView, minimap: CodeMinimapView) throws -> Data {
        code.string = source
        minimap.scheduleRender(immediate: true)
        let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(minimap.bounds.width),
                                                    pixelsHigh: Int(minimap.bounds.height), bitsPerSample: 8, samplesPerPixel: 4,
                                                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: image))
        minimap.draw(minimap.bounds)
        return try XCTUnwrap(image.representation(using: .png, properties: [:]))
    }
}
