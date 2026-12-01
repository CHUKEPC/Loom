import AppKit
@testable import LoomCore
import LoomCompiler
@testable import LoomTools
import LoomUI
import XCTest

final class EngineGapsFlowTests: XCTestCase {
    private func run(_ name: String, _ screen: String, _ tests: String, mock: String? = nil) throws -> LoomTestReport {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-gaps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        try screen.write(to: folder.appendingPathComponent("\(name).loom"), atomically: true, encoding: .utf8)
        if let mock { try mock.write(to: folder.appendingPathComponent("\(name).mock.json"), atomically: true, encoding: .utf8) }
        let fixture = folder.appendingPathComponent("\(name).test.loom")
        try tests.write(to: fixture, atomically: true, encoding: .utf8)
        return try LoomDeveloperTools().test(fixture)
    }

    func testHeader() throws {
        let report = try run("header", """
        state y = 0
        state g = ["width": 0, "height": 0]
        state rows = map(range(60), i => ["id": i + 1])
        func p(v) = clamp(v / 140, 0, 1)
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Circle().fill(.accent).frame(width: 96 - 64 * p(y), height: 96 - 64 * p(y)).id("avatar")
                Text("Alex Morgan").opacity(1 - p(y))
            }.frame(height: 200 - 144 * p(y)).fillWidth().id("header")
            ScrollView(offset: $y) {
                List { for r in rows key r.id { Text("Row \\(r.id)").padding(h: 16, v: 12).fillWidth().id("r-\\(r.id)") } }
            }.grow().geometry($g).id("scroll")
            Text("w \\(g.width) h \\(g.height) y \\(y)").id("info")
        }
        """, """
        test "header follows the real scroll offset" {
            expect(element("header").frame.height == 200 && element("avatar").frame.width == 96)
            scroll(70, id: "scroll")
            expect(state("y") == 70)
            expect(element("header").frame.height == 128 && element("avatar").frame.width == 64)
            scroll(500, id: "scroll")
            expect(element("header").frame.height == 56 && element("avatar").frame.width == 32)
        }
        test "geometry publishes the scroll size" {
            expect(state("g").width > 0 && state("g").contentHeight > 1000)
        }
        """)
        XCTAssertEqual(report.failed, 0, report.tests.compactMap(\.error).joined(separator: "\n"))
        XCTAssertGreaterThan(report.passed, 0)
    }

    func testChat() throws {
        let report = try run("chat", """
        import scroll
        state rows = map(range(300), i => ["id": i + 1])
        state g = ["fromBottom": 0]
        state unread = 0
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                ScrollView(anchor: .bottom) {
                    List { for r in rows key r.id { Text("Row \\(r.id)").frame(height: 30).fillWidth().id("r-\\(r.id)") } }
                }.grow().geometry($g).id("s")
                Button("add") {
                    rows.append(["id": count(rows) + 1])
                    if g.fromBottom > 40 { unread += 1 } else { scroll.to("s", "bottom") }
                }.id("add")
            }
            if g.fromBottom > 40 {
                Button("Jump \\(unread)") { unread = 0; scroll.to("s", "bottom") }.padding(12).id("jump")
            }
        }
        on go() { scroll.to("r-5", "top", false) }
        """, """
        test "opens at the bottom, no jump button" {
            expect(element("r-300").visible && !element("r-1").exists)
            expect(!element("jump").exists)
        }
        test "scrolled up shows the jump button; jump returns to the bottom" {
            scroll(-3000, id: "s")
            expect(element("jump").exists && !element("r-300").visible)
            tap("add")
            expect(element("jump").text == "Jump 1" || state("unread") == 1)
            tap("jump")
            expect(element("r-301").visible && !element("jump").exists)
        }
        test "scroll.to a row far above realises it" {
            handle("go")
            expect(element("r-5").visible)
        }
        """)
        XCTAssertEqual(report.failed, 0, report.tests.compactMap(\.error).joined(separator: "\n"))
        XCTAssertGreaterThan(report.passed, 0)
    }

    func testGrid() throws {
        let report = try run("grid", """
        state items = map(range(300), i => ["id": i + 1])
        state size = ["width": 0, "height": 0]
        func columns(w) = w >= 800 ? 5 : (w >= 500 ? 4 : 3)
        ScrollView {
            LazyGrid(columns: columns(size.width), spacing: 2, rowSpacing: 2) {
                for it in items key it.id { Rect().fill(.accent).frame(width: "100%").aspect(1).id("tile-\\(it.id)") }
            }.fillWidth().id("grid")
        }.geometry($size).id("s")
        """, """
        test "three columns at 400 pt, lazy" {
            expect(element("tile-3").frame.y == element("tile-1").frame.y && element("tile-4").frame.y > element("tile-1").frame.y)
            expect(!element("tile-300").exists)
            expect(element("tile-1").frame.width == element("tile-1").frame.height)
        }
        """)
        XCTAssertEqual(report.failed, 0, report.tests.compactMap(\.error).joined(separator: "\n"))
        XCTAssertGreaterThan(report.passed, 0)
    }

    func testMenu() throws {
        let report = try run("menu", """
        state menu = ["open": false, "x": 0, "y": 0, "id": ""]
        state x = 7
        ZStack(alignment: .topLeading) {
            VStack(spacing: 8) {
                for i in range(5) {
                    Text("Message \\(i)").padding(12).fillWidth().background(.card)
                        .onMenu { menu = ["open": true, "x": rootX, "y": rootY, "id": "m\\(i)", "lx": x, "ly": y] }.id("m\\(i)")
                }
                Text("other").onMenu { x = x + 1 }.id("other")
            }.padding(16)
            if menu.open {
                Rect().fill(.clear).onTap { menu = ["open": false, "x": 0, "y": 0, "id": ""] }.id("scrim")
                VStack(spacing: 0) {
                    Button("Reply") { menu.open = false }.id("reply")
                    Button("Copy") { menu.open = false }.id("copy")
                }.padding(6).background(.surface).cornerRadius(8).shadow().offset(x: menu.x, y: menu.y).id("popup")
            }
        }
        """, """
        test "the menu opens at the pointer" {
            menu("m2", x: 30, y: 10)
            expect(state("menu").open && state("menu").id == "m2")
            expect(state("menu").ly == 10 && state("menu").lx == 7)
            expect(state("menu").x == element("m2").frame.x + 30 && state("menu").y == element("m2").frame.y + 10)
        }
        test "an onMenu that uses a state named x keeps the state" {
            menu("other")
            expect(state("x") == 8)
        }
        """)
        XCTAssertEqual(report.failed, 0, report.tests.compactMap(\.error).joined(separator: "\n"))
        XCTAssertGreaterThan(report.passed, 0)
    }

    func testViewer() throws {
        let report = try run("viewer", """
        state open = true
        state index = 3
        state last = ""
        VStack {
            if open {
                Text("Photo \\(index)").font(.title).id("photo")
            } else {
                Text("Grid").id("grid")
            }
            Text(last).id("last")
        }
        on key(name, mods) {
            last = name + (count(mods) > 0 ? "+" + mods[0] : "")
            if name == "left" { index = max(0, index - 1) }
            else if name == "right" { index = min(9, index + 1) }
            else if name == "escape" { open = false }
            else if name == "end" { index = 9 }
        }
        """, """
        test "arrows step and Escape closes" {
            key("right")
            key("right")
            expect(state("index") == 5)
            key("left")
            expect(state("index") == 4 && element("photo").text == "Photo 4")
            key("shift+left")
            expect(state("last") == "left+shift")
            key("end")
            expect(state("index") == 9)
            key("escape")
            expect(!state("open") && element("grid").exists)
        }
        """)
        XCTAssertEqual(report.failed, 0, report.tests.compactMap(\.error).joined(separator: "\n"))
        XCTAssertGreaterThan(report.passed, 0)
    }
}
