import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class OffMainLayoutTests: XCTestCase {
    static let messages = [
        "Short one",
        "A message that is long enough to wrap onto a second line in a narrow column of a chat list",
        "Hi",
        "This is a much longer message that keeps going and going so that it wraps over three or even four lines when the list is about four hundred points wide, which is typical",
        "Meeting at 5?",
        "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat.",
        "ok",
    ]

    static var chatList: String {
        let list = messages.map { "\"\($0)\"" }.joined(separator: ", ")
        return """
        state count = 10000
        state messages = [\(list)]
        ScrollView {
            List {
                for i in range(count) {
                    HStack(spacing: 10, alignment: .top) {
                        Circle().frame(width: 36, height: 36).fill(.accent)
                        VStack(spacing: 2, alignment: .leading) {
                            HStack { Text("Sender number \\(i)").font(.headline); Spacer(); Text("12:\\(i % 60)").color(.secondary) }
                            Text("\\(messages[i % 7]) #\\(i)")
                        }
                    }.padding(h: 14, v: 7)
                }
            }
        }
        """
    }

    func makeChat() throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(Self.chatList).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 420, height: 720))
        view.updateNow()
        return view
    }

    func settle(_ view: LoomView) {
        for _ in 0..<12 {
            view.waitForTextWarming()
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002))
        }
        view.waitForTextWarming()
    }

    func rowFrames(_ view: LoomView) -> [Int: CGFloat] {
        let scroll = view.firstScroll()!
        let visible = CGRect(origin: scroll.scrollOffset, size: scroll.frame.size)
        var out: [Int: CGFloat] = [:]
        func visit(_ e: Element) {
            if e.kind == .hstack, e.layoutParent?.kind == .list, e.frame.intersects(visible), let row = e.parent?.locals.last?.asInt {
                out[row] = e.frame.minY - scroll.scrollOffset.y
            }
            e.children.forEach(visit)
        }
        visit(view.runtime.root)
        return out
    }

    func lazyRows(_ view: LoomView) -> Element {
        var found: Element?
        view.runtime.root.forEachDescendant { if $0.isLazy { found = $0 } }
        return found!
    }

    func testScrollingWrappedRowsShapesNothingOnMainAndNeverWalksTheList() throws {
        let view = try makeChat()
        view.textSystem.cacheLimit = 1000
        settle(view)
        let scroll = view.firstScroll()!
        let layouts = view.textSystem.mainLayouts
        let walks = view.layoutEngine.listWalks
        for _ in 0..<120 {
            view.scroll(scroll, by: 37)
            settle(view)
        }
        for _ in 0..<30 {
            view.scroll(scroll, by: 700)
            settle(view)
        }
        XCTAssertGreaterThan(scroll.scrollOffset.y, 25000)
        XCTAssertEqual(view.textSystem.mainLayouts - layouts, 0, "rows reached by scrolling find their text shaped by the background warm")
        XCTAssertEqual(view.layoutEngine.listWalks - walks, 0, "a realised row with a new height reflows offsets instead of walking every row")
        XCTAssertGreaterThan(view.textSystem.evictions, 50, "the text cache evicted while scrolling")
    }

    func testIncrementalOffsetsEqualAFullWalk() throws {
        let view = try makeChat()
        let scroll = view.firstScroll()!
        for step in [37.0, 900, 4000, -2500, 30000, -700, 120] {
            view.scroll(scroll, by: CGFloat(step))
            settle(view)
        }
        let rows = lazyRows(view)
        let incremental = rows.rowOffsets
        let total = rows.totalHeight
        rows.offsetsValid = false
        rows.invalidateLayout()
        view.layoutEngine.layout(view.runtime.root, in: view.bounds.size)
        XCTAssertEqual(rows.rowOffsets, incremental)
        XCTAssertEqual(rows.totalHeight, total)
    }

    func testRowsRealisedAboveTheViewportDoNotMoveVisibleRows() throws {
        let view = try makeChat()
        settle(view)
        let scroll = view.firstScroll()!
        view.scroll(scroll, by: 200_000)
        let jumped = rowFrames(view)
        XCTAssertGreaterThan(jumped.count, 5)
        settle(view)
        let settled = rowFrames(view)
        for (row, y) in jumped { XCTAssertEqual(settled[row], y, "row \(row) moved after the rows above it were measured") }
        var previous = settled
        for _ in 0..<60 {
            view.scroll(scroll, by: -37)
            let now = rowFrames(view)
            for (row, y) in previous { if let y2 = now[row] { XCTAssertEqual(y2 - y, 37, "row \(row) moved by more than the scroll") } }
            settle(view)
            let after = rowFrames(view)
            for (row, y) in now { if let y2 = after[row] { XCTAssertEqual(y2, y, "row \(row) moved while idle") } }
            previous = after
        }
    }

    func testBoxLaidOutWideServesEveryWidthDownToItsUsedWidth() {
        let system = TextSystem(theme: .light)
        let texts = OffMainLayoutTests.messages + [
            "Line one\nline two is a bit longer\n\nfour",
            "Supercalifragilisticexpialidocious is a long word that cannot break anywhere at all",
            "Emoji 👩‍👩‍👧‍👦 and ‘quotes’ — with a dash, and نص عربي mixed in",
            "**Bold** text with a [link](https://example.com) inside a sentence that wraps",
        ]
        var checked = 0
        for text in texts {
            for limit in [0, 2] {
                for markdown in ["", "bold"] {
                    let key = TextKey(text: text, font: FontSpec(), lineLimit: limit, align: limit == 2 ? .center : .start, strike: false, underline: false, markdown: markdown, ink: nil)
                    for wide in stride(from: CGFloat(60), through: 420, by: 23) {
                        guard let box = system.layout(key, width: wide, generation: nil) else { return XCTFail() }
                        for w in stride(from: box.size.width, through: wide, by: 3) where box.serves(w) {
                            let direct = system.layout(key, width: w, generation: nil)!
                            XCTAssertEqual(direct.lines.map { CTLineGetStringRange($0).location }, box.lines.map { CTLineGetStringRange($0).location }, "\(text) at \(w) vs \(wide)")
                            XCTAssertEqual(direct.keptLengths, box.keptLengths)
                            XCTAssertEqual(direct.drawnGlyphs, box.drawnGlyphs)
                            XCTAssertEqual(direct.drawnPositions, box.drawnPositions)
                            XCTAssertEqual(direct.origins, box.origins)
                            XCTAssertEqual(direct.size, box.size)
                            checked += 1
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(checked, 1000)
    }

    func testWarmResultsFromAnOlderThemeAreDropped() {
        let system = TextSystem(theme: .light)
        let key = TextKey(text: "Stale", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false)
        let generation = system.currentGeneration
        system.reset()
        system.warm([(key, [120])], generation: generation)
        XCTAssertEqual(system.warmed, 0)
        system.warm([(key, [])], generation: system.currentGeneration)
        XCTAssertEqual(system.warmed, 1)
    }

    func testSynchronousBitmapsLandInTheSameRender() throws {
        var rows: [String] = []
        for i in 0..<120 { rows.append("HStack { Text(\"Title \(i)\"); Spacer(); Text(\"Value \(i)\").color(.secondary) }.padding(8)") }
        let doc = try Document(data: LoomCompiler.compile("ScrollView { VStack(spacing: 0) { \(rows.joined(separator: "\n")) } }").encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 4800))
        view.updateNow()
        var texts = 0
        view.runtime.root.forEachDescendant { e in
            guard e.kind == .text, let layer = e.renderObject as? TextLayer else { return }
            texts += 1
            XCTAssertTrue(layer.hasGlyphs, "\(e.style.text) has no glyphs after the render that created it")
        }
        XCTAssertEqual(texts, 240)
        view.theme = .dark
        view.runtime.root.forEachDescendant { e in
            guard e.kind == .text, let layer = e.renderObject as? TextLayer else { return }
            XCTAssertTrue(layer.hasGlyphs)
            XCTAssertEqual(layer.color, LoomTheme.dark.color(e.effectiveForeground, default: "text"))
        }

        let chat = try makeChat()
        let scroll = chat.firstScroll()!
        chat.scroll(scroll, by: 90_000)
        let visible = CGRect(origin: scroll.scrollOffset, size: scroll.frame.size)
        var flat = 0
        chat.runtime.root.forEachDescendant { e in
            guard e.kind == .hstack, e.layoutParent?.kind == .list, e.frame.intersects(visible), let layer = e.renderObject as? FlatLayer else { return }
            flat += 1
            XCTAssertNotNil(layer.contents, "a row reached by a jump is drawn in the same frame")
        }
        XCTAssertGreaterThan(flat, 5)
    }
    func testParallelShapingLaysOutExactlyLikeSerialShaping() throws {
        var rows: [String] = []
        for i in 0..<60 {
            rows.append("HStack(alignment: .top) { VStack(spacing: 2, alignment: .leading) { Text(\"Setting \\(\(i))\").font(.headline); Text(\"\(OffMainLayoutTests.messages[i % 7])\").color(.secondary).lineLimit(\(i % 3)) }; Spacer(); Text(\"Value \(i) with a longer tail\").textAlign(.trailing) }.padding(h: 16, v: 10)")
        }
        let doc = try Document(data: LoomCompiler.compile("ScrollView { VStack(spacing: 0) { \(rows.joined(separator: "\n")); Text(\"\(OffMainLayoutTests.messages[5])\").textAlign(.center).padding(20) } }").encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 380, height: 4000))
        view.updateNow()
        var parallel: [CGRect] = []
        var texts = 0
        view.runtime.root.forEachDescendant { e in
            parallel.append(e.frame)
            if e.kind == .text { texts += 1 }
        }
        XCTAssertLessThan(view.textSystem.mainLayouts, texts / 4, "most text was shaped before layout, in parallel")
        view.textSystem.reset()
        view.runtime.root.forEachDescendant { $0.textLayout = nil }
        view.runtime.root.forEachDescendant { if $0.children.isEmpty { $0.invalidateLayout() } }
        view.layoutEngine.layout(view.runtime.root, in: view.bounds.size)
        var serial: [CGRect] = []
        view.runtime.root.forEachDescendant { serial.append($0.frame) }
        XCTAssertEqual(parallel, serial)
    }
    func testAnUpdateOfAlreadyShapedTextsKeepsEachTextsOwnBoxAndRaster() throws {
        TextLayer.drawsIntoStores = false
        defer { TextLayer.drawsIntoStores = true }
        let doc = try Document(data: LoomCompiler.compile("state t = 0\nGrid(columns: 8) { for i in range(48) { Text(\"\\(t + i % 6)\").font(size: 11) } }").encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.updateNow()
        for t in [1, 0, 1] {
            view.runtime.set("t", .int(t))
            view.updateNow()
        }
        let layouts = view.textSystem.layouts
        view.runtime.set("t", .int(0))
        view.updateNow()
        XCTAssertEqual(view.textSystem.layouts, layouts, "every text of the update was already shaped")
        var images: [String: ObjectIdentifier] = [:]
        var texts = 0
        view.runtime.root.forEachDescendant { e in
            guard e.kind == .text else { return }
            texts += 1
            let box = e.textLayout as? TextBox
            XCTAssertEqual(box?.key.text, e.style.text)
            XCTAssertEqual(e.textStamp, e.styleStamp)
            guard let layer = e.renderObject as? TextLayer else { return XCTFail("text \(e.style.text) has no layer") }
            XCTAssertTrue(layer.box === box)
            if let live = layer.sublayers?.lazy.compactMap({ $0 as? LiveTextLayer }).first {
                XCTAssertTrue(live.box === box, "text \(e.style.text) draws another text's box")
                return
            }
            guard let contents = layer.contents else { return XCTFail("text \(e.style.text) has no raster") }
            let id = ObjectIdentifier(contents as AnyObject)
            if let shared = images[e.style.text] { XCTAssertEqual(shared, id, "equal texts share one cached raster") } else { images[e.style.text] = id }
        }
        XCTAssertEqual(texts, 48)
        XCTAssertEqual(Set(images.keys), Set((0..<6).map { "\($0)" }))
    }
    func testRecycledRowNeverShowsAnotherRowsBitmap() throws {
        let doc = try Document(data: LoomCompiler.compile("ScrollView { List { for i in range(3000) { HStack { Text(\"Row \\(i)\"); Spacer() }.padding(h: 14, v: 10) } } }").encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        view.updateNow()
        settle(view)
        var old: [ObjectIdentifier] = []
        view.runtime.root.forEachDescendant { e in
            if let layer = e.renderObject as? FlatLayer, let c = layer.contents { old.append(ObjectIdentifier(c as AnyObject)) }
        }
        XCTAssertGreaterThan(old.count, 10)
        let scroll = view.firstScroll()!
        view.scroll(scroll, by: 60_000)
        let visible = CGRect(origin: scroll.scrollOffset, size: scroll.frame.size)
        var rows = 0
        view.runtime.root.forEachDescendant { e in
            guard e.kind == .hstack, e.frame.intersects(visible), let layer = e.renderObject as? FlatLayer else { return }
            rows += 1
            if let c = layer.contents { XCTAssertFalse(old.contains(ObjectIdentifier(c as AnyObject)), "row \(e.parent?.locals.last?.asInt ?? -1) shows the bitmap of a row it was recycled from") }
        }
        XCTAssertGreaterThan(rows, 10)
    }
}
