import AppKit
import XCTest
@testable import LoomUI

final class MediaScrollDocumentOrderTests: XCTestCase {
    private func assertStack(_ document: LoomMediaScrollContainer.Document, overlay: NSView, raised: NSView, top: NSView, media: [NSView], file: StaticString = #filePath, line: UInt = #line) {
        let views = document.subviews
        guard let o = views.firstIndex(of: overlay), let r = views.firstIndex(of: raised), let t = views.firstIndex(of: top) else {
            return XCTFail("overlay, raised and top views stay in the document", file: file, line: line)
        }
        XCTAssertEqual(r, o - 1, "the raised content sits directly under the overlay", file: file, line: line)
        XCTAssertEqual(o, t - 1, "the overlay sits directly under the lifted view", file: file, line: line)
        for view in media {
            let index = views.firstIndex(of: view)
            XCTAssertNotNil(index, file: file, line: line)
            XCTAssertLessThan(index ?? .max, r, "media stays under the raised content", file: file, line: line)
        }
    }

    func testMediaAddedThroughAddMediaKeepsTheRaisedOverlayOrder() {
        let document = LoomMediaScrollContainer.Document(frame: NSRect(x: 0, y: 0, width: 100, height: 400))
        let overlay = NSView()
        document.overlay = overlay
        document.addSubview(overlay)
        let raised = LoomScrollRaisedView(frame: document.bounds)
        document.raised = raised
        document.addSubview(raised, positioned: .below, relativeTo: overlay)
        let top = LoomRaisedView(frame: document.bounds)
        document.addSubview(top)

        var media: [NSView] = []
        for _ in 0..<24 {
            let view = NSView()
            document.addMedia(view)
            media.append(view)
            assertStack(document, overlay: overlay, raised: raised, top: top, media: media)
        }
        media[3].removeFromSuperview()
        media.remove(at: 3)
        let view = NSView()
        document.addMedia(view)
        media.append(view)
        assertStack(document, overlay: overlay, raised: raised, top: top, media: media)
    }

    func testAnOverlayInstalledOverALiftedViewMovesUnderIt() {
        let document = LoomMediaScrollContainer.Document(frame: NSRect(x: 0, y: 0, width: 100, height: 400))
        let raised = LoomScrollRaisedView(frame: document.bounds)
        document.raised = raised
        document.addSubview(raised)
        let top = LoomRaisedView(frame: document.bounds)
        document.addSubview(top)
        let first = NSView()
        document.addMedia(first)

        let overlay = NSView()
        document.overlay = overlay
        document.addSubview(overlay)
        assertStack(document, overlay: overlay, raised: raised, top: top, media: [first])

        let second = NSView()
        document.addMedia(second)
        assertStack(document, overlay: overlay, raised: raised, top: top, media: [first, second])
    }
}
