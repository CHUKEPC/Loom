import AppKit
@testable import LoomTools
import XCTest

final class SegmentsWidthTests: XCTestCase {
    func testDefaultWidthFitsLongTitlesAndKeepsExplicitWidths() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-segments-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try """
        state t = 0
        VStack(alignment: .leading, spacing: 8) {
            Segments(titles: ["All", "Missed", "Channels"], selected: t).id("long")
            Segments(titles: ["A", "B"], selected: t).id("short")
            Segments(titles: ["All", "Missed", "Channels"], selected: t).fillWidth().id("fill")
            Segments(titles: ["All", "Missed", "Channels"], selected: t).frame(width: 150).id("fixed")
            Segments(titles: ["Themes & Wallpapers", "Zones & Account", "Localization"], selected: t, compact: true).id("wide")
        }
        """.write(to: url.appendingPathComponent("s.loom"), atomically: true, encoding: .utf8)
        try """
        test "widths" {
            expect(element("long").frame.width > 210 && element("long").frame.width < 400)
            expect(element("short").frame.width == 142)
            expect(element("fill").frame.width == 400)
            expect(element("fixed").frame.width == 150)
            expect(element("wide").frame.width == 400)
        }
        """.write(to: url.appendingPathComponent("s.test.loom"), atomically: true, encoding: .utf8)
        let report = try LoomDeveloperTools().test(url.appendingPathComponent("s.loom"))
        XCTAssertEqual(report.passed, 1, "\(report.tests.compactMap(\.error))")
    }
}
