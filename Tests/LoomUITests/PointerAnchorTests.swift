import AppKit
@testable import LoomCore
@testable import LoomCompiler
@testable import LoomTools
import LoomUI
import XCTest

final class PointerAnchorTests: XCTestCase {
    private func run(_ screen: String, _ tests: String, trust: LoomTrust = .app) throws -> LoomTestReport {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-anchor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try screen.write(to: url.appendingPathComponent("s.loom"), atomically: true, encoding: .utf8)
        try tests.write(to: url.appendingPathComponent("s.test.loom"), atomically: true, encoding: .utf8)
        return try LoomDeveloperTools(trust: trust).test(url.appendingPathComponent("s.loom"))
    }

    func testOnTapBindsThePointerOnlyWhenItIsUsed() throws {
        let screen = """
        state menu = ["open": false, "x": 0, "y": 0]
        state g = ["width": 0, "height": 0]
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Header").frame(height: 40)
                HStack(spacing: 0) {
                    Spacer().frame(width: 30)
                    Text("Sound").frame(width: 100, height: 30).onTap { menu = ["open": true, "x": rootX - x, "y": rootY - y + 30, "px": x, "py": y] }.geometry($g).id("sound")
                }
                Spacer()
            }
            if menu.open { Text("Menu").offset(x: menu.x, y: menu.y).id("menu") }
        }.frame(width: 300, height: 300)
        """
        let tests = """
        test "centre" {
            tap("sound")
            expect(state("menu").x == 30 && state("menu").y == 70)
            expect(state("menu").px == 50 && state("menu").py == 15)
            expect(state("g").rootX == 30 && state("g").rootY == 40 && state("g").width == 100)
            expect(element("menu").exists)
        }
        test "point" {
            tap("sound", x: 10, y: 4)
            expect(state("menu").px == 10 && state("menu").py == 4 && state("menu").x == 30)
        }
        """
        for trust in [LoomTrust.app, .user, .untrusted] {
            let report = try run(screen, tests, trust: trust)
            XCTAssertEqual(report.failed, 0, "\(trust): \(report.tests.compactMap(\.error))")
            XCTAssertEqual(report.passed, 2)
        }
        let shadowed = try run("state taps = 0\nstate x = 5\nText(\"Plain\").frame(width: 60, height: 30).onTap { taps += x + rootY }.id(\"plain\")",
                               "test \"slot x keeps its meaning\" {\n    tap(\"plain\")\n    expect(state(\"taps\") - 5 == element(\"plain\").frame.y + element(\"plain\").frame.height / 2)\n}\n")
        XCTAssertEqual(shadowed.failed, 0, "\(shadowed.tests.compactMap(\.error))")
    }

    func testTapPointNeedsAViewWithAPointer() {
        XCTAssertThrowsError(try LoomCompiler.compile("state s = \"\"\nTextField(\"a\", text: $s).onTap { emit(\"at\", rootX) }")) { error in
            XCTAssertEqual((error as? CompileError)?.message.hasPrefix("the .onTap of a textField gets no pointer position"), true, "\(error)")
        }
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"a\").onLongPress { emit(\"at\", rootX) }"))
        let plain = try? LoomCompiler.compile("Text(\"a\").onTap { emit(\"tap\") }")
        XCTAssertEqual(plain?.nodes.contains { $0.props.contains { $0.key == .tapPoint } }, false)
    }

    func testSpanBackgroundPaddingZeroKeepsTheWordTogether() throws {
        let screen = """
        VStack(alignment: .leading) {
            Text { Span("Sakura "); Span("Fox").background(.accent); Span("es") }.id("padded")
            Text { Span("Sakura "); Span("Fox").background(.accent, padding: 0); Span("es") }.id("tight")
            Text { Span("Sakura "); Span("Fox").background(.accent, opacity: 0.3, padding: 2); Span("es") }.id("two")
            Text { Span("Sakura "); Span("Fox"); Span("es") }.id("plain")
            Text(spans: [["text": "Sakura "], ["text": "Fox", "background": "accent", "backgroundPadding": 0], ["text": "es"]]).id("data")
        }
        """
        let tests = """
        test "widths" {
            expect(element("tight").frame.width == element("plain").frame.width)
            expect(element("data").frame.width == element("plain").frame.width)
            expect(element("padded").frame.width == element("plain").frame.width + 8)
            expect(element("two").frame.width == element("plain").frame.width + 4)
        }
        """
        let report = try run(screen, tests)
        XCTAssertEqual(report.failed, 0, "\(report.tests.compactMap(\.error))")
    }
}
