#if DEBUG
import Foundation
import LoomTools
import LoomUI
import XCTest

final class MockupImageAdmissionTests: XCTestCase {
    func testImageUsesTheInjectedDecoderAndPropagatesCancellation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = directory.appendingPathComponent("sample.png")
        try Data([0xff]).write(to: fixture)
        var decoded: URL?
        var cancelled = false
        let images = LoomMockupImages(folder: LoomMockupFolder(directory: directory), fallback: nil) { url, update in
            decoded = url
            update(nil, false)
            return LoomImageRequest { cancelled = true }
        }
        var replies = 0
        let request = try XCTUnwrap(images.loadImage("mockup:sample.png", size: CGSize(width: 16, height: 16), scale: 1) { image, more in
            XCTAssertNil(image)
            XCTAssertFalse(more)
            replies += 1
        })
        XCTAssertEqual(decoded?.standardizedFileURL, fixture.standardizedFileURL)
        XCTAssertEqual(replies, 1)
        request.cancel()
        XCTAssertTrue(cancelled)
    }
}
#endif
