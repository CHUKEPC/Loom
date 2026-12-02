import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class RichSpanTests: XCTestCase {
    func render(_ source: String, width: CGFloat = 400) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, theme: .light, frame: NSRect(x: 0, y: 0, width: width, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    func texts(_ view: LoomView) -> [Element] {
        var out: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .text { out.append($0) } }
        return out
    }

    func testUnterminatedLinkRunsRemainLiteral() {
        let text = String(repeating: "[", count: 50_000)
        let result = LoomRichMarkdown.parse(text)
        XCTAssertEqual(result.string, text)
        XCTAssertTrue(result.links.isEmpty)
    }

    func testMarkdownLinkWeightGivesLinksTheirOwnFont() throws {
        let (view, window) = try render("""
        VStack(alignment: .leading) {
            Text("Subscribe to [Premium Plan]() to see who viewed").markdown(true)
            Text("Subscribe to [Premium Plan]() to see who viewed").markdown(["weight": "semibold", "link": "medium"])
            Text("Subscribe to **Premium Plan** to see who viewed").markdown(["weight": "semibold", "link": "medium"])
        }
        """, width: 600)
        let t = texts(view)
        func fonts(_ e: Element) -> [String: String] {
            guard let box = e.textLayout as? TextBox, let line = box.lines.first, let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return [:] }
            var out: [String: String] = [:]
            for run in runs {
                let range = CTRunGetStringRange(run)
                let text = box.string.substring(with: NSRange(location: range.location, length: range.length))
                let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
                out[text.trimmingCharacters(in: .whitespaces)] = CTFontCopyPostScriptName(font) as String
            }
            return out
        }
        let plain = fonts(t[0]), weighted = fonts(t[1]), bold = fonts(t[2])
        XCTAssertEqual(plain["Premium Plan"], plain["Subscribe to"])
        XCTAssertNotEqual(weighted["Premium Plan"], weighted["Subscribe to"])
        XCTAssertEqual(weighted["Subscribe to"], plain["Subscribe to"])
        XCTAssertGreaterThan(t[1].frame.width, t[0].frame.width)
        XCTAssertNotEqual(bold["Premium Plan"], weighted["Premium Plan"])
        XCTAssertEqual((t[1].textLayout as? TextBox)?.links.count, 1)
        _ = window
    }

    func testPlainRichMarkdownPreservesUTF16RangesAndText() {
        XCTAssertTrue(LoomRichMarkdown.parse("").runs.isEmpty)
        for text in ["Plain label", "Cafe\u{301} 👩🏽‍💻", "line one\n行二", "left\u{0}right"] {
            let rich = LoomRichMarkdown.parse(text)
            XCTAssertEqual(Array(rich.string.utf8), Array(text.utf8))
            XCTAssertEqual(rich.runs, [LoomRun(location: 0, length: text.utf16.count)])
        }
    }

    func testRichMarkdownParsesCodeStrikeItalicBoldAndLinks() {
        let r = LoomRichMarkdown.parse("Use `a*b` and ~~old~~ *new* **bold** [x](y) \\*not\\* * lone")
        XCTAssertEqual(r.string, "Use a*b and old new bold x *not* * lone")
        let code = r.runs.first { $0.code }
        XCTAssertEqual(code?.range, NSRange(location: 4, length: 3))
        XCTAssertEqual(code?.mono, true)
        XCTAssertEqual(code?.background, LoomRichMarkdown.codeFill)
        XCTAssertEqual(r.runs.first { $0.strike }?.range, NSRange(location: 12, length: 3))
        XCTAssertEqual(r.runs.first { $0.italic }?.range, NSRange(location: 16, length: 3))
        XCTAssertEqual(r.runs.first { $0.weight == "bold" }?.range, NSRange(location: 20, length: 4))
        XCTAssertEqual(r.links.map { $0.target }, ["y"])
        XCTAssertEqual(r.links.first?.range, NSRange(location: 25, length: 1))
        XCTAssertEqual(LoomRichMarkdown.parse("a ** b ~~ c ` d").string, "a ** b ~~ c ` d")
    }

    func testSpansCompileToOneConstantProperty() throws {
        let doc = try LoomCompiler.compile("Text { Span(\"a\"); Span(\"b\").bold().color(.red, opacity: 0.5); Span(\"c\").code(); Span(\"d\").link(\"u\") }")
        let spans = doc.nodes.lazy.compactMap { $0.props.first { $0.key == .spans }?.value }.first
        guard case let .constant(.list(items))? = spans else { return XCTFail("spans fold to a constant list") }
        XCTAssertEqual(items.count, 4)
        XCTAssertEqual(items[1], .record(["text": "b", "weight": "bold", "color": "red@0.5"]))
        XCTAssertEqual(doc.nodes.count, 1, "spans are not nodes")
        XCTAssertThrowsError(try LoomCompiler.compile("Text { Text(\"a\") }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text { Span(\"a\").padding(4) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text { Span(\"a\", \"b\") }"))
    }

    func testSpansLayOutAsOneParagraphWithBackgroundsAndLinks() throws {
        let (view, window) = try render("""
        state n = 2
        VStack(alignment: .leading) {
            Text { Span("Run "); Span("npm i").code(); Span(" \\(n) times").bold(); Span(" docs").link("https://x") }.onLink { emit("link", url) }
            Text("Run npm i 2 times docs")
        }
        """)
        let t = texts(view)
        XCTAssertEqual(t[0].style.text, "Run npm i 2 times docs")
        let box = try XCTUnwrap(t[0].textLayout as? TextBox)
        XCTAssertEqual(box.lines.count, 1)
        XCTAssertEqual(box.backgrounds.count, 1)
        XCTAssertEqual(box.backgrounds.first?.range, NSRange(location: 4, length: 5))
        XCTAssertEqual(box.links.map { $0.target }, ["https://x"])
        XCTAssertGreaterThan(t[0].frame.width, t[1].frame.width, "code padding and bold make the span text wider")
        XCTAssertNil(t[0].renderObject.flatMap { ($0 as? CALayer)?.sublayers?.first { $0.name == "span" } })
        var emitted: [String] = []
        view.onEmit = { name, args in emitted.append(name + ":" + (args.first?.text ?? "")) }
        view.runtime.set("n", .int(3))
        view.updateNow()
        XCTAssertEqual(t[0].style.text, "Run npm i 3 times docs")
        _ = window
    }

    func testBadgeSpanFillsItsLineWithoutPaddingTheLayout() throws {
        let (view, window) = try render("""
        VStack(alignment: .leading) {
            Text { Span("This tag "); Span(" Design").badge(.accent); Span(" is yours.") }
            Text { Span("This tag "); Span(" Design"); Span(" is yours.") }
            Text { Span("This tag "); Span(" Design").background(.accent); Span(" is yours.") }
        }
        """)
        let t = texts(view)
        let badge = try XCTUnwrap(t[0].textLayout as? TextBox)
        XCTAssertEqual(badge.backgrounds.count, 1)
        XCTAssertEqual(badge.backgrounds.first?.range, NSRange(location: 9, length: 7))
        XCTAssertEqual(badge.backgrounds.first?.badge, true)
        XCTAssertEqual(t[0].frame.width, t[1].frame.width, "a badge does not kern the run")
        XCTAssertGreaterThan(t[2].frame.width, t[1].frame.width, "a background pads the run")
        _ = window
    }

    func testRichMarkdownIsOptInAndPlainMarkdownStaysLegacy() throws {
        let (view, window) = try render("""
        VStack {
            Text("a `b` ~~c~~ *d*").markdown()
            Text("a `b` ~~c~~ *d*").markdown(.rich)
        }
        """)
        let t = texts(view)
        XCTAssertEqual((t[0].textLayout as? TextBox)?.string, "a `b` ~~c~~ *d*")
        XCTAssertEqual((t[1].textLayout as? TextBox)?.string, "a b c d")
        XCTAssertEqual((t[1].textLayout as? TextBox)?.backgrounds.count, 1)
        _ = window
    }

    func testTextsWithoutSpansKeepTheOldLayout() throws {
        let (view, window) = try render("VStack { Text(\"Hello **x**\").markdown(); Text(\"plain\") }")
        let t = texts(view)
        XCTAssertEqual((t[0].textLayout as? TextBox)?.backgrounds.isEmpty, true)
        XCTAssertEqual((t[1].textLayout as? TextBox)?.key.spans, .null)
        _ = window
    }
    func testMarkdownAppliesInsideSpans() throws {
        let plain = TextSystem.spanText(.list([.record(["text": "Title\n", "size": 18]), .record(["text": "a **b** [c](u) d", "size": 13])]), markdown: "medium", boldInk: nil)
        XCTAssertEqual(plain.string, "Title\na b c d")
        XCTAssertEqual(plain.runs.first { $0.weight == "medium" }?.range, NSRange(location: 8, length: 1))
        XCTAssertEqual(plain.runs.first { $0.weight == "medium" }?.size, 13)
        XCTAssertEqual(plain.links.map { $0.target }, ["u"])
        XCTAssertEqual(plain.links.first?.range, NSRange(location: 10, length: 1))
        XCTAssertEqual(plain.runs.first?.size, 18)
        let untouched = TextSystem.spanText(.list([.record(["text": "a **b**"])]), markdown: "", boldInk: nil)
        XCTAssertEqual(untouched.string, "a **b**")
        let links = TextSystem.spanText(.list([.record(["text": "t***@g.com [x](y)"])]), markdown: LoomMarkdown.linksOnly, boldInk: nil)
        XCTAssertEqual(links.string, "t***@g.com x")
        let rich = TextSystem.spanText(.list([.record(["text": "a `b` ~~c~~", "color": "red"])]), markdown: LoomRichMarkdown.mode, boldInk: nil)
        XCTAssertEqual(rich.string, "a b c")
        XCTAssertEqual(rich.runs.first { $0.code }?.color, ColorRef(Value.string("red")))
        XCTAssertEqual(rich.runs.first { $0.strike }?.range, NSRange(location: 4, length: 1))

        let (view, window) = try render("""
        VStack { Text(spans: [["text": "Head\\n"], ["text": "x **y** z", "size": 13]]).markdown("medium") }
        """)
        let box = try XCTUnwrap(texts(view).first?.textLayout as? TextBox)
        XCTAssertEqual(box.string, "Head\nx y z")
        _ = window
    }
    func testLineBreakMiddleKeepsBothEnds() throws {
        let long = String(repeating: "abcdefghij", count: 20) + "END"
        let (view, window) = try render("""
        VStack(alignment: .leading) {
            Text("\(long)").lineLimit(1)
            Text("\(long)").lineLimit(1).lineBreak(.middle)
            Text("\(long)").truncation(.head)
            Text("short").lineBreak(.middle)
        }
        """, width: 200)
        let t = texts(view)
        func edges(_ e: Element) -> (first: CGGlyph, last: CGGlyph, d: CGGlyph, a: CGGlyph) {
            guard let box = e.textLayout as? TextBox, let line = box.lines.first, let runs = CTLineGetGlyphRuns(line) as? [CTRun], let firstRun = runs.first, let lastRun = runs.last else { return (0, 0, 1, 1) }
            func glyphs(_ run: CTRun) -> [CGGlyph] {
                var g = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &g)
                return g
            }
            let font = (CTRunGetAttributes(firstRun) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var chars: [UniChar] = [68, 97]
            var out: [CGGlyph] = [0, 0]
            CTFontGetGlyphsForCharacters(font, &chars, &out, 2)
            return (glyphs(firstRun).first ?? 0, glyphs(lastRun).last ?? 0, out[0], out[1])
        }
        XCTAssertEqual((t[0].textLayout as? TextBox)?.lines.count, 1)
        XCTAssertNotEqual(edges(t[0]).last, edges(t[0]).d)
        XCTAssertEqual(edges(t[0]).first, edges(t[0]).a)
        XCTAssertEqual(edges(t[1]).last, edges(t[1]).d)
        XCTAssertEqual(edges(t[1]).first, edges(t[1]).a)
        XCTAssertNotEqual(edges(t[2]).first, edges(t[2]).a)
        XCTAssertEqual((t[2].textLayout as? TextBox)?.lines.count, 1)
        XCTAssertEqual(edges(t[2]).last, edges(t[2]).d)
        XCTAssertEqual((t[3].textLayout as? TextBox)?.string, "short")
        XCTAssertEqual(t[1].frame.height, t[0].frame.height)
        _ = window
    }

    func testLineBreakBalanceKeepsTheLineCountAndEvensTheLines() throws {
        let text = "Allow this app to connect to your wallet and see your address and balance"
        let (view, window) = try render("""
        VStack(alignment: .center) {
            Text("\(text)").textAlign(.center)
            Text("\(text)").textAlign(.center).lineBreak(.balance)
            Text("short").lineBreak(.balance)
            Text("\(text)").lineLimit(1).lineBreak(.balance)
        }
        """, width: 220)
        let t = texts(view)
        let plain = try XCTUnwrap(t[0].textLayout as? TextBox)
        let balanced = try XCTUnwrap(t[1].textLayout as? TextBox)
        func widths(_ box: TextBox) -> [CGFloat] {
            box.lines.map { CGFloat(CTLineGetTypographicBounds($0, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth($0)) }
        }
        XCTAssertGreaterThan(plain.lines.count, 1)
        XCTAssertEqual(balanced.lines.count, plain.lines.count)
        XCTAssertFalse(balanced.truncated)
        XCTAssertLessThan(t[1].frame.width, t[0].frame.width)
        XCTAssertEqual(t[1].frame.height, t[0].frame.height)
        let plainSpread = widths(plain).max()! - widths(plain).min()!
        let balancedSpread = widths(balanced).max()! - widths(balanced).min()!
        XCTAssertLessThan(balancedSpread, plainSpread)
        let ranges = balanced.lines.map { CTLineGetStringRange($0).length }
        XCTAssertEqual(ranges.reduce(0, +), (text as NSString).length)
        XCTAssertEqual(TextSystem.balancedWidth(CTTypesetterCreateWithAttributedString(NSAttributedString(string: "one line", attributes: [.font: NSFont.systemFont(ofSize: 13)])), length: 8, width: 300), 300)
        XCTAssertEqual((t[2].textLayout as? TextBox)?.string, "short")
        XCTAssertEqual((t[3].textLayout as? TextBox)?.lines.count, 1)
        _ = window
    }

    func testParsedSpansMatchListSpansAndKeepValueLayoutCompact() throws {
        XCTAssertLessThanOrEqual(MemoryLayout<Value>.size, 17)
        XCTAssertLessThanOrEqual(MemoryLayout<Value>.stride, 24)
        XCTAssertLessThanOrEqual(MemoryLayout<LoomRun>.stride, 32)
        var inlineStyled = LoomRun(location: 0, length: 5)
        inlineStyled.weight = "semibold"
        inlineStyled.size = 11
        inlineStyled.color = .rgba(0x112233ff)
        XCTAssertNil(inlineStyled.rare)
        XCTAssertEqual(inlineStyled.weight, "semibold")
        XCTAssertEqual(inlineStyled.size, 11)
        XCTAssertEqual(inlineStyled.color, .rgba(0x112233ff))
        XCTAssertFalse(inlineStyled.isPlain)
        let plainA = LoomParsedSpans(plain: "Hello world")
        let plainB = LoomParsedSpans(LoomRichText(string: "Hello world", runs: [LoomRun(location: 0, length: 11)]))
        XCTAssertTrue(plainA.isPlain)
        XCTAssertTrue(plainB.isPlain)
        XCTAssertEqual(plainA, plainB)
        XCTAssertEqual(plainA.cachedHash, plainB.cachedHash)
        XCTAssertEqual(plainA.count, 1)
        let list: Value = .list([
            .record(["text": "Hi 👋 ", "weight": "bold", "color": "#ff2233ff"]),
            .record(["text": "code", "mono": true, "code": true, "background": "secondary@0.12"]),
            .record(["text": " secret", "spoiler": true, "underline": true, "strike": true, "italic": true, "size": 15.0]),
            .record(["text": " link", "link": "https://example.com", "emoji": "42", "badge": true]),
        ])
        let richFromList = LoomSpans.parse(list)
        let parsed = LoomParsedSpans(richFromList)
        let spansValue: Value = .spans(parsed)
        XCTAssertEqual(LoomSpans.parse(spansValue), richFromList)
        XCTAssertEqual(LoomSpans.plainText(spansValue), LoomSpans.plainText(list))
        XCTAssertEqual(LoomSpans.hasEmoji(spansValue), true)
        XCTAssertEqual(LoomSpans.hasSpoiler(spansValue), true)
        XCTAssertEqual(LoomSpans.hasUnderline(spansValue), true)
        XCTAssertEqual(spansValue.isTruthy, true)
        XCTAssertEqual(Value.spans(.empty).isTruthy, false)
        XCTAssertEqual(LoomSpans.parse(parsed.asValueList()), richFromList)
        XCTAssertEqual(richFromList.runs[0].range, NSRange(location: 0, length: ("Hi 👋 " as NSString).length))

        let doc = try Document(data: LoomCompiler.compile("""
        state s = []
        VStack {
            if count(s) > 0 {
                Text(spans: s).font(size: 13)
            }
        }
        """).encoded())
        let listView = LoomView(document: doc, theme: .light, frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        listView.runtime.set("s", list)
        listView.updateNow()
        let parsedView = LoomView(document: doc, theme: .light, frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        parsedView.runtime.set("s", spansValue)
        parsedView.updateNow()
        let listText = try XCTUnwrap(texts(listView).first)
        let parsedText = try XCTUnwrap(texts(parsedView).first)
        XCTAssertEqual(parsedText.style.rawText, "")
        XCTAssertEqual(parsedText.style.text, listText.style.text)
        XCTAssertEqual(parsedText.frame, listText.frame)
        let boxA = try XCTUnwrap(listText.textLayout as? TextBox)
        let boxB = try XCTUnwrap(parsedText.textLayout as? TextBox)
        XCTAssertEqual(boxA.string, boxB.string)
        XCTAssertEqual(boxA.size, boxB.size)
        XCTAssertEqual(boxA.links.map(\.target), boxB.links.map(\.target))
        XCTAssertEqual(boxA.spoilers, boxB.spoilers)
        XCTAssertEqual(boxA.emojis.map(\.id), boxB.emojis.map(\.id))
        XCTAssertEqual(boxA.underlined, boxB.underlined)

        let second = LoomParsedSpans(LoomRichText(string: "Other", runs: [LoomRun(location: 0, length: 5)]))
        parsedView.runtime.set("s", .spans(second))
        parsedView.updateNow()
        let updatedBox = try XCTUnwrap(texts(parsedView).first?.textLayout as? TextBox)
        XCTAssertEqual(updatedBox.string, "Other")
        XCTAssertNotEqual(updatedBox.key, boxB.key)
    }

    func testLoomRunRoundTripsStyleAndCopiesRareOnWrite() {
        var a = LoomRun(location: 3, length: 4)
        a.size = 12.3
        a.weight = "500"
        a.link = "https://example.com/a"
        a.emoji = "77"
        a.background = .token("accent")
        a.color = .token("secondary")
        a.strike = true
        a.underline = true
        a.spoiler = true
        XCTAssertEqual(a.size, 12.3)
        XCTAssertEqual(a.weight, "500")
        XCTAssertEqual(a.color, .token("secondary"))
        a.color = .rgba(0x01020304)
        XCTAssertEqual(a.color, .rgba(0x01020304))
        XCTAssertTrue(a.strike && a.underline && a.spoiler)
        var b = a
        XCTAssertTrue(a.rare === b.rare)
        b.link = "https://example.com/b"
        b.weight = "bold"
        XCTAssertFalse(a.rare === b.rare)
        XCTAssertEqual(a.link, "https://example.com/a")
        XCTAssertEqual(a.weight, "500")
        XCTAssertEqual(b.link, "https://example.com/b")
        XCTAssertEqual(b.weight, "bold")
        XCTAssertEqual(b.emoji, "77")
        XCTAssertNotEqual(a, b)
        b.link = "https://example.com/a"
        b.weight = "500"
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashValue, b.hashValue)
        var c = LoomRun(location: 3, length: 4)
        c.link = "x"
        c.link = nil
        XCTAssertEqual(c, LoomRun(location: 3, length: 4))
        XCTAssertEqual(c.hashValue, LoomRun(location: 3, length: 4).hashValue)
    }

    func testParseOffsetsMatchNSStringForSurrogatePairs() {
        let pieces = ["👨‍👩‍👧 a", "𝒳", "link", "🇺🇦é\u{301}", "z"]
        let list: Value = .list(pieces.enumerated().map { i, t in
            i == 2 ? .record(["text": .string(t), "link": "https://example.com"]) : .record(["text": .string(t), "emoji": i == 1 ? "5" : .null])
        })
        let rich = LoomSpans.parse(list)
        var location = 0
        for (run, piece) in zip(rich.runs, pieces) {
            let n = (piece as NSString).length
            XCTAssertEqual(run.range, NSRange(location: location, length: n))
            XCTAssertEqual((rich.string as NSString).substring(with: run.range), piece)
            location += n
        }
        XCTAssertEqual(rich.runs[2].link, "https://example.com")
        XCTAssertEqual(rich.runs[1].emoji, "5")
        XCTAssertEqual(LoomParsedSpans(rich).rich, rich)
    }
}
