import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools

final class FontDesignTests: XCTestCase {
    private func texts(_ source: String) throws -> [Element] {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.updateNow()
        var out: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .text { out.append($0) } }
        return out
    }

    private func legacy(_ base: NSFont, _ design: NSFontDescriptor.SystemDesign) -> NSFont {
        NSFont(descriptor: base.fontDescriptor.withDesign(design)!, size: base.pointSize)!
    }

    private func assertSame(_ a: NSFont, _ b: NSFont, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.fontName, b.fontName, file: file, line: line)
        XCTAssertEqual(a.pointSize, b.pointSize, file: file, line: line)
        func width(_ f: NSFont) -> Double { CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: f])), nil, nil, nil) }
        XCTAssertEqual(width(a), width(b), file: file, line: line)
    }

    func testRoundedFontsMatchTheLegacyFontDesign() throws {
        let t = try texts("""
        VStack {
            Text("500").font(size: 20, weight: .bold, design: .rounded)
            Text("12:59").font(size: 13).fontDesign(.rounded)
            Text("42").font(size: 15, weight: .bold).monospaced().fontDesign(.rounded)
            Text("Serif").font(size: 14).design(.serif)
            Text("plain").font(size: 13)
        }
        """)
        let theme = LoomTheme.light
        assertSame(theme.font(t[0].effectiveFont), legacy(.boldSystemFont(ofSize: 20), .rounded), "500")
        assertSame(theme.font(t[1].effectiveFont), legacy(.systemFont(ofSize: 13), .rounded), "12:59")
        assertSame(theme.font(t[2].effectiveFont), legacy(.monospacedSystemFont(ofSize: 15, weight: .bold), .rounded), "42")
        assertSame(theme.font(t[3].effectiveFont), legacy(.systemFont(ofSize: 14), .serif), "Serif")
        assertSame(theme.font(t[4].effectiveFont), .systemFont(ofSize: 13), "plain")
        XCTAssertNotEqual(theme.font(t[0].effectiveFont).fontName, NSFont.boldSystemFont(ofSize: 20).fontName)
    }

    func testDesignInheritsAndDefaultResets() throws {
        let t = try texts("""
        state round = true
        VStack {
            Text("a").font(size: 13)
            Text("b").font(size: 13).fontDesign(.default)
            Text("c").font(size: 13).monospaced("digits")
        }.fontDesign(round ? "rounded" : "default")
        """)
        let theme = LoomTheme.light
        assertSame(theme.font(t[0].effectiveFont), legacy(.systemFont(ofSize: 13), .rounded), "a")
        assertSame(theme.font(t[1].effectiveFont), .systemFont(ofSize: 13), "b")
        assertSame(theme.font(t[2].effectiveFont), legacy(.monospacedDigitSystemFont(ofSize: 13, weight: .regular), .rounded), "c1")
        XCTAssertEqual(t[0].effectiveFont.designName, "rounded")
        XCTAssertNil(FontSpec().designName)
    }

    func testChangingTheDesignRelaysOutTheText() throws {
        let doc = try Document(data: LoomCompiler.compile("""
        state round = false
        Text("1000000").font(size: 20, weight: .bold).fontDesign(round ? "rounded" : "default").id("t")
        """).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        view.updateNow()
        let e = try XCTUnwrap(view.element(id: "t"))
        let before = try XCTUnwrap(e.textLayout as? TextBox).size.width
        view.runtime.set("round", .bool(true))
        view.updateNow()
        XCTAssertEqual(e.effectiveFont.designName, "rounded")
        let after = try XCTUnwrap(e.textLayout as? TextBox).size.width
        let rounded = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: "1000000", attributes: [.font: legacy(.boldSystemFont(ofSize: 20), .rounded)])), nil, nil, nil)
        XCTAssertEqual(after, ceil(rounded), accuracy: 1)
        XCTAssertNotEqual(before, after)
    }
}
