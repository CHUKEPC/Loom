import AppKit
import CoreText
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

extension TextBox {
    var drawnGlyphs: [[CGGlyph]] {
        lines.map { line in
            (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).flatMap { run -> [CGGlyph] in
                var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                return glyphs
            }
        }
    }

    var drawnPositions: [[CGPoint]] {
        lines.map { line in
            (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).flatMap { run -> [CGPoint] in
                var points = [CGPoint](repeating: .zero, count: CTRunGetGlyphCount(run))
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &points)
                return points
            }
        }
    }

    var keptLengths: [Int] {
        lines.dropLast(truncated ? 1 : 0).map { CTLineGetStringRange($0).length }
    }
}

final class LiveResizeTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    func testTextBoxServesWideningMatchesDirectShaping() {
        let system = TextSystem(theme: .light)
        system.sharedBoxes = nil
        let samples = [
            "Short title",
            "12:34",
            "A message that is long enough to wrap onto a second line in a narrow column of a chat list",
            "Line one\nline two is a bit longer\n\nfour",
            "Supercalifragilisticexpialidocious is a long word that cannot break anywhere at all",
            "Hi Supercalifragilisticexpialidocious",
            "self-contained hyphen-words and a/b/c paths in a sentence that wraps across lines",
            "Emoji 👩‍👩‍👧‍👦 and ‘quotes’ — with a dash, and نص عربي mixed in",
            "日本語の文章が折り返されるときのテスト文字列です",
            "**Bold** text with a [link](https://example.com) inside a sentence that wraps",
            "Single line with trailing spaces   ",
        ]
        var widenedHits = 0
        var singleLineHits = 0
        for text in samples {
            for limit in [0, 1, 2] {
                for align in [Align.start, .center, .end] {
                    for markdown in ["", "bold"] {
                        let key = TextKey(
                            text: text,
                            font: FontSpec(),
                            lineLimit: limit,
                            align: align,
                            strike: false,
                            underline: false,
                            markdown: markdown,
                            ink: nil
                        )
                        for baseW in stride(from: CGFloat(60), through: 360, by: 37) {
                            guard let box = system.layout(key, width: baseW, generation: nil) else {
                                return XCTFail("missing box for \(text)")
                            }
                            for w in stride(from: baseW + 1, through: baseW + 80, by: 1) where box.serves(w) {
                                let direct = system.layout(key, width: w, generation: nil)!
                                XCTAssertEqual(
                                    direct.lines.map { CTLineGetStringRange($0).location },
                                    box.lines.map { CTLineGetStringRange($0).location },
                                    "loc mismatch for '\(text)' limit=\(limit) align=\(align) base=\(baseW) w=\(w)"
                                )
                                XCTAssertEqual(
                                    direct.lines.map { CTLineGetStringRange($0).length },
                                    box.lines.map { CTLineGetStringRange($0).length },
                                    "len mismatch for '\(text)' limit=\(limit) align=\(align) base=\(baseW) w=\(w)"
                                )
                                XCTAssertEqual(direct.origins, box.origins, "origins mismatch for '\(text)' base=\(baseW) w=\(w)")
                                XCTAssertEqual(direct.size, box.size, "size mismatch for '\(text)' base=\(baseW) w=\(w)")
                                widenedHits += 1
                                if box.lines.count <= 1 { singleLineHits += 1 }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(widenedHits, 5000)
        XCTAssertGreaterThan(singleLineHits, 2000)
    }

    func testTruncatedTextBoxServesItsUsedWidthLikeDirectShaping() {
        let system = TextSystem(theme: .light)
        system.sharedBoxes = nil
        let samples = [
            "A message that is long enough to wrap onto a second line in a narrow column of a chat list and then keeps going for a while",
            "The quarterly report shows steady growth across regions while analysts expect new markets to open next year with stronger demand",
            "Supercalifragilisticexpialidocious is a long word that cannot break anywhere at all, followed by more words to truncate",
            "self-contained hyphen-words and a/b/c paths in a sentence that wraps across lines and gets cut off at the end of the box",
            "Emoji 👩‍👩‍👧‍👦 and ‘quotes’ — with a dash, and نص عربي mixed in, plus enough trailing words to need three full lines here",
            "日本語の文章が折り返されるときのテスト文字列です。さらに長くするために文章を続けて、三行目で切れるようにします。",
            "**Bold** text with a [link](https://example.com) inside a sentence that wraps and wraps and wraps until it is truncated",
            "Line one\nline two is a bit longer than the first one\n\nfour and five and six",
        ]
        var narrowedHits = 0
        for text in samples {
            for limit in [2, 3] {
                for align in [Align.start, .center, .end] {
                    for markdown in ["", "bold"] {
                        let key = TextKey(text: text, font: FontSpec(), lineLimit: limit, align: align, strike: false, underline: false, markdown: markdown, ink: nil)
                        for baseW in stride(from: CGFloat(60), through: 360, by: 13) {
                            guard let box = system.layout(key, width: baseW, generation: nil) else {
                                return XCTFail("missing box for \(text)")
                            }
                            guard box.truncated, box.lines.count > 1 else { continue }
                            for w in stride(from: box.size.width, to: baseW, by: 1) {
                                XCTAssertTrue(box.serves(w), "'\(text)' limit=\(limit) base=\(baseW) w=\(w)")
                                let direct = system.layout(key, width: w, generation: nil)!
                                let label = "'\(text)' limit=\(limit) align=\(align) base=\(baseW) w=\(w)"
                                XCTAssertEqual(direct.lines.map { CTLineGetStringRange($0).location }, box.lines.map { CTLineGetStringRange($0).location }, label)
                                XCTAssertEqual(direct.keptLengths, box.keptLengths, label)
                                XCTAssertEqual(direct.drawnGlyphs, box.drawnGlyphs, label)
                                XCTAssertEqual(direct.drawnPositions, box.drawnPositions, label)
                                XCTAssertEqual(direct.origins, box.origins, label)
                                XCTAssertEqual(direct.size, box.size, label)
                                XCTAssertTrue(direct.truncated, label)
                                narrowedHits += 1
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(narrowedHits, 300)
    }

    func testLiveResizeKeepsBoxesAndStopsWarmStorm() throws {
        let source = """
        state count = 200
        ScrollView {
            List(spacing: 0) {
                for i in range(count) {
                    HStack(spacing: 8) {
                        Text("Title \\(i)").font(size: 14, weight: "medium").lineLimit(1)
                        Spacer()
                        Text("12:\\(i % 60)").font(size: 12).color(.secondary).lineLimit(1)
                    }.padding(h: 12, v: 10).frame(height: 44).fillWidth()
                }
            }
        }
        """
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 320, height: 400))
        view.textSystem.sharedBoxes = nil
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        view.waitForTextWarming()

        let layouts0 = view.textSystem.layouts
        let warmed0 = view.textSystem.warmed

        view.viewWillStartLiveResize()
        for w in stride(from: CGFloat(321), through: 380, by: 1) {
            view.setFrameSize(NSSize(width: w, height: 400))
        }
        for w in stride(from: CGFloat(379), through: 320, by: -1) {
            view.setFrameSize(NSSize(width: w, height: 400))
        }
        view.viewDidEndLiveResize()
        view.waitForTextWarming()

        XCTAssertEqual(view.textSystem.warmed, warmed0)
        XCTAssertEqual(view.textSystem.layouts, layouts0)
    }

    func testLiveTextLayerDoesNotRedrawWhenOnlyContainerWidthChanges() throws {
        let source = """
        VStack(spacing: 8) {
            Text("Leading label").id("lead").padding(h: 12, v: 4).fillWidth()
            Text("Centered label").id("mid").textAlign(.center).padding(h: 12, v: 4).fillWidth()
            Text("Trailing label").id("trail").textAlign(.trailing).padding(h: 12, v: 4).fillWidth()
        }.padding(12).fillWidth()
        """
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.contentView = view
        windows.append(window)
        view.updateNow()

        func liveLayer(_ id: String) throws -> LiveTextLayer {
            let textLayer = try XCTUnwrap(view.element(id: id)?.renderObject as? TextLayer)
            return try XCTUnwrap(textLayer.sublayers?.first { $0 is LiveTextLayer } as? LiveTextLayer)
        }

        let lead = try liveLayer("lead")
        let mid = try liveLayer("mid")
        let trail = try liveLayer("trail")
        XCTAssertFalse(lead.needsDisplayOnBoundsChange)
        let leadV0 = lead.version
        let midV0 = mid.version
        let trailV0 = trail.version
        let leadX0 = lead.frame.minX
        let midX0 = mid.frame.minX
        let trailX0 = trail.frame.minX

        view.viewWillStartLiveResize()
        for w in stride(from: CGFloat(321), through: 420, by: 1) {
            view.setFrameSize(NSSize(width: w, height: 200))
        }
        XCTAssertEqual(lead.version, leadV0)
        XCTAssertEqual(mid.version, midV0)
        XCTAssertEqual(trail.version, trailV0)
        XCTAssertEqual(lead.frame.minX, leadX0, accuracy: 0.5)
        XCTAssertEqual(mid.frame.minX - midX0, 50, accuracy: 1.0)
        XCTAssertEqual(trail.frame.minX - trailX0, 100, accuracy: 0.5)

        for w in stride(from: CGFloat(419), through: 320, by: -1) {
            view.setFrameSize(NSSize(width: w, height: 200))
        }
        view.viewDidEndLiveResize()

        XCTAssertEqual(lead.version, leadV0)
        XCTAssertEqual(mid.version, midV0)
        XCTAssertEqual(trail.version, trailV0)
        XCTAssertEqual(trail.frame.minX, trailX0, accuracy: 0.5)
    }

    func testCompactRasterMatchesFullDrawPixelForPixelAndSkipsResizeReraster() throws {
        func pixels(_ image: CGImage) -> (w: Int, h: Int, px: [UInt32]) {
            let w = image.width, h = image.height
            var px = [UInt32](repeating: 0, count: w * h)
            px.withUnsafeMutableBytes { b in
                let ctx = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: LoomRasterSpace.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                ctx.setBlendMode(.copy)
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            return (w, h, px)
        }

        let source = """
        VStack(spacing: 6, alignment: .leading) {
            Text("Default label").id("t0").padding(h: 16, v: 4).fillWidth()
            Text("Popcorn jumpy Quiz").id("t1").font(size: 17).fillWidth()
            Text("Ångström Ç ẞ Ệ ỹ ǅ ff").id("t2").font(size: 13, weight: "bold").padding(h: 12, v: 4).fillWidth()
            Text("العربية لغة").id("t3").textAlign(.trailing).padding(h: 12, v: 4).fillWidth()
            Text("Trailing plain").id("t4").textAlign(.trailing).fillWidth()
            Text("Smooth menu title").id("t5").font(size: 13).smoothFonts().padding(h: 8, v: 4).fillWidth()
            Text("Tap **bold** and [link](https://example.com) here").id("t6").markdown().padding(h: 20, v: 6).fillWidth()
            Text("Underlined gy").id("t7").underline().padding(h: 10, v: 4).fillWidth()
            Text("Struck through").id("t8").strikethrough().padding(h: 10, v: 4).fillWidth()
            Text("Italic lean ff fl").id("t9").font(size: 22).markdown().italic().padding(h: 8, v: 4).fillWidth()
        }.padding(10).fillWidth()
        """
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 420, height: 600))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.contentView = view
        windows.append(window)
        view.updateNow()

        let color = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        let o = TextLayer.outset
        var compactCount = 0
        view.runtime.root.forEachDescendant { e in
            guard e.kind == .text, let box = e.textLayout as? TextBox else { return }
            let size = e.frame.size
            for scale in [CGFloat(1), 2] {
                let plan = TextRasterizer.plan(box, color: color, size: size, scale: scale, inset: e.style.padding, align: e.style.textAlign, space: LoomRasterSpace.sRGB)
                guard plan.mode != 0 else { continue }
                compactCount += 1
                guard let fullImg = TextRasterizer.draw(box, color: color, size: size, scale: scale, inset: e.style.padding, align: e.style.textAlign, space: LoomRasterSpace.sRGB),
                      let compImg = TextRasterizer.raster(plan, box: box, color: color, scale: scale) else {
                    XCTFail("missing image for \(e.style.id)")
                    continue
                }
                let full = pixels(fullImg)
                let comp = pixels(compImg)
                let ox = Int(o.width * scale)
                let cx: Int
                if plan.mode == 1 {
                    cx = ox
                } else {
                    cx = full.w - ox - comp.w
                }
                XCTAssertEqual((full.h - comp.h) % 2, 0, "\(e.style.id) @\(scale)x")
                let cy = (full.h - comp.h) / 2
                var outside = 0, mismatched = 0
                for y in 0 ..< full.h {
                    for x in 0 ..< full.w {
                        let v = full.px[y * full.w + x]
                        let inside = x >= cx && x < cx + comp.w && y >= cy && y < cy + comp.h
                        if inside {
                            if comp.px[(y - cy) * comp.w + (x - cx)] != v { mismatched += 1 }
                        } else if v != 0 {
                            outside += 1
                        }
                    }
                }
                XCTAssertEqual(outside, 0, "\(e.style.id) @\(scale)x: ink outside compact bitmap")
                XCTAssertEqual(mismatched, 0, "\(e.style.id) @\(scale)x: compact bitmap pixels differ")
            }
        }
        XCTAssertGreaterThanOrEqual(compactCount, 14)

        let wasStores = TextLayer.drawsIntoStores
        TextLayer.drawsIntoStores = false
        defer { TextLayer.drawsIntoStores = wasStores }
        let view2 = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 420, height: 600))
        let window2 = NSWindow(contentRect: view2.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window2.isReleasedWhenClosed = false
        window2.colorSpace = .sRGB
        window2.contentView = view2
        windows.append(window2)
        view2.updateNow()

        let rendered0 = TextRasterizer.shared.rendered
        view2.viewWillStartLiveResize()
        for w in stride(from: CGFloat(421), through: 460, by: 1) {
            view2.setFrameSize(NSSize(width: w, height: 600))
        }
        for w in stride(from: CGFloat(459), through: 420, by: -1) {
            view2.setFrameSize(NSSize(width: w, height: 600))
        }
        view2.viewDidEndLiveResize()

        XCTAssertEqual(TextRasterizer.shared.rendered, rendered0)
    }

    func testVisibleOnlyLiveResizeSkipsOffscreenRowsAndPreservesAnchorOnEnd() throws {
        let source = """
        state head = []
        state pinned = []
        state rest = []
        ScrollView {
            List(spacing: 0) {
                for row in head key row.id {
                    Text(row.body).padding(h: 12, v: 8).fillWidth()
                }
                if count(pinned) > 0 {
                    VStack(spacing: 0) {
                        for row in pinned key row.id {
                            Text(row.body).padding(h: 12, v: 8).fillWidth()
                        }
                    }.fillWidth()
                }
                for row in rest key row.id {
                    VStack(spacing: 2, alignment: .leading) {
                        Text(row.title).font(size: 14, weight: "medium").lineLimit(1)
                        Text(row.body).font(size: 13).fillWidth()
                    }.padding(h: 12, v: 8).fillWidth()
                }
            }
        }.fillWidth().fillHeight()
        """
        func makeRow(_ i: Int) -> Value {
            let body = i % 2 == 0
                ? "Short message \(i)"
                : "Message \(i) with enough words to wrap across multiple lines when the window narrows and unwrap when it widens again"
            return .record(["id": .string("r\(i)"), "title": .string("Row \(i)"), "body": .string(body)])
        }
        let state: [String: Value] = [
            "head": .list([makeRow(0)]),
            "pinned": .list((1 ..< 5).map(makeRow)),
            "rest": .list((5 ..< 405).map(makeRow)),
        ]
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, initialState: state, frame: NSRect(x: 0, y: 0, width: 300, height: 480))
        view.lazyKeep = 8
        view.lazyGridKeep = 8
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()

        let scroll = try XCTUnwrap(view.firstScroll())
        for _ in 0 ..< 25 {
            view.scroll(scroll, by: 240)
        }
        for _ in 0 ..< 15 {
            view.waitForTextWarming()
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
        let restFE = try XCTUnwrap(view.runtime.lazyForEaches.max { $0.rowCount < $1.rowCount })
        let realizedBefore = restFE.children.count
        XCTAssertGreaterThan(realizedBefore, 60)

        let anchorPin = try XCTUnwrap(view.capturePins(limit: 1).first?.rows.first)
        let anchorIndex = try XCTUnwrap(anchorPin.row.locals.last?.asInt)
        let anchorScreenY0 = anchorPin.y - scroll.scrollOffset.y

        let measures0 = view.layoutEngine.measureCount
        view.viewWillStartLiveResize()
        for w in stride(from: CGFloat(301), through: 360, by: 1) {
            view.setFrameSize(NSSize(width: w, height: 480))
        }
        let measuresDuring = Double(view.layoutEngine.measureCount - measures0) / 60.0
        XCTAssertLessThan(measuresDuring, Double(realizedBefore) * 2.0, "off-screen kept rows should be deferred during live resize")
        XCTAssertTrue(view.layoutEngine.hasDeferredResize)

        let midY = try XCTUnwrap(view.verticalListTop(restFE)).top + restFE.rowOffsets[anchorIndex] - scroll.scrollOffset.y
        XCTAssertEqual(midY, anchorScreenY0, accuracy: 0.5)

        view.viewDidEndLiveResize()
        XCTAssertFalse(view.layoutEngine.hasDeferredResize)
        let endY = try XCTUnwrap(view.verticalListTop(restFE)).top + restFE.rowOffsets[anchorIndex] - scroll.scrollOffset.y
        XCTAssertEqual(endY, anchorScreenY0, accuracy: 0.5, "E-138 anchor must hold when deferred rows settle on live-resize end")

        let settledOffsets = restFE.rowOffsets
        let settledFrames = restFE.children.compactMap { row -> (Int, CGRect)? in
            guard let i = row.locals.last?.asInt, let first = row.layoutChildren.first else { return nil }
            return (i, first.frame)
        }
        restFE.offsetsValid = false
        restFE.invalidateLayout()
        view.layoutEngine.layout(view.runtime.root, in: view.bounds.size)
        XCTAssertEqual(restFE.rowOffsets, settledOffsets)
        for (i, frame) in settledFrames {
            let row = try XCTUnwrap(restFE.lazyRows?[i])
            XCTAssertEqual(row.layoutChildren.first?.frame, frame)
        }
    }

    func testLazyGridLiveResizeSkipsFillGridAndOffscreenCellsAndMatchesColdOnEnd() throws {
        let source = """
        state items = []
        ScrollView {
            LazyGrid(columns: 3, spacing: 8, rowSpacing: 8, cellHeight: 110) {
                for item in items key item.id {
                    VStack(spacing: 4, alignment: .leading) {
                        Rect().fill(.accent).frame(height: 76).fillWidth()
                        Text(item.title).font(size: 12).lineLimit(1).fillWidth()
                    }.padding(4)
                }
            }.padding(12)
        }.fillWidth().fillHeight()
        """
        let state: [String: Value] = [
            "items": .list((0 ..< 500).map { .record(["id": .int($0), "title": .string("Item \($0)")]) })
        ]
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, initialState: state, frame: NSRect(x: 0, y: 0, width: 360, height: 600))
        view.lazyKeep = 8
        view.lazyGridKeep = 8
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()

        let scroll = try XCTUnwrap(view.firstScroll())
        for _ in 0 ..< 15 {
            view.scroll(scroll, by: 400)
        }
        for _ in 0 ..< 15 {
            view.waitForTextWarming()
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
        let gridFE = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let realized = gridFE.children.count
        XCTAssertGreaterThan(realized, 120)

        let walks0 = view.layoutEngine.listWalks
        let measures0 = view.layoutEngine.measureCount
        view.viewWillStartLiveResize()
        for w in stride(from: CGFloat(361), through: 440, by: 1) {
            view.setFrameSize(NSSize(width: w, height: 600))
        }
        XCTAssertEqual(view.layoutEngine.listWalks, walks0, "fixed cellHeight LazyGrid should not re-walk fillGrid on width resize")
        let measuresPerStep = Double(view.layoutEngine.measureCount - measures0) / 80.0
        XCTAssertLessThan(measuresPerStep, Double(realized) * 1.5, "off-screen kept grid cells should be deferred during live resize")

        view.viewDidEndLiveResize()
        XCTAssertFalse(view.layoutEngine.hasDeferredResize)
        let expectedCellW = (440 - 24 - 16) / 3.0
        for row in gridFE.children {
            let cell = try XCTUnwrap(row.layoutChildren.first)
            XCTAssertEqual(cell.frame.width, expectedCellW, accuracy: 0.5)
        }
    }

    func testSplitViewCoalescesSlotRelayoutWhenFrameSizeChanges() {
        final class MockPane: LoomSplitPane {
            let view = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 400))
            var relayoutFlags: [Bool] = []
            var slot: (CGFloat, CGFloat) = (0, 0)
            var splitPaneView: NSView { view }
            func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat, relayout: Bool) {
                slot = (leading, trailing)
                relayoutFlags.append(relayout)
            }
        }
        let split = LoomSplitView(frame: NSRect(x: 0, y: 0, width: 550, height: 400))
        split.canChangeState = false
        let left = MockPane()
        let right = MockPane()
        split.add(pane: left, proportion: LoomSplitProportion(min: 300, max: 350))
        split.add(pane: right, proportion: LoomSplitProportion(min: 350, max: .greatestFiniteMagnitude))
        split.layoutSubtreeIfNeeded()
        right.relayoutFlags.removeAll()

        split.frame = NSRect(x: 0, y: 0, width: 580, height: 400)
        split.layoutSubtreeIfNeeded()
        XCTAssertEqual(right.relayoutFlags, [false])
        XCTAssertEqual(right.slot.0, 230, accuracy: 0.5)

        right.relayoutFlags.removeAll()
        split.layout()
        XCTAssertEqual(right.relayoutFlags, [true])
    }

    func testLiveResizeKeepsTrackingAreaAndDefersTooltipsUntilEnd() throws {
        let source = """
        HStack(spacing: 8) {
            Spacer()
            Text("Info").tooltip("Helpful tip").padding(8)
        }.fillWidth().fillHeight()
        """
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        view.updateTrackingAreas()

        let areasBefore = view.trackingAreas.filter { $0.owner === view }
        XCTAssertEqual(areasBefore.count, 1)
        let tipRectBefore = try XCTUnwrap(view.tooltipRects.first)

        view.viewWillStartLiveResize()
        for w in stride(from: CGFloat(301), through: 360, by: 1) {
            view.setFrameSize(NSSize(width: w, height: 100))
            view.updateTrackingAreas()
        }
        let areasAfter = view.trackingAreas.filter { $0.owner === view }
        XCTAssertEqual(areasAfter.count, 1)
        XCTAssertTrue(areasAfter[0] === areasBefore[0])
        XCTAssertEqual(view.tooltipRects.first, tipRectBefore)

        view.viewDidEndLiveResize()
        let tipRectAfter = try XCTUnwrap(view.tooltipRects.first)
        XCTAssertEqual(tipRectAfter.minX - tipRectBefore.minX, 60, accuracy: 0.5)
    }

    func testMovingToAnotherWindowDuringLiveResizeEndsIt() throws {
        let source = """
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for row in rows key row.id {
                    Text(row.body).padding(h: 12, v: 8).fillWidth()
                }
            }
        }.fillWidth().fillHeight()
        """
        let rows: [Value] = (0 ..< 200).map { i in
            .record(["id": .string("r\(i)"), "body": .string("Message \(i) with enough words to wrap across lines when the window narrows")])
        }
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, initialState: ["rows": .list(rows)], frame: NSRect(x: 0, y: 0, width: 300, height: 480))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()

        view.viewWillStartLiveResize()
        for w in stride(from: CGFloat(301), through: 340, by: 1) {
            view.setFrameSize(NSSize(width: w, height: 480))
        }
        XCTAssertTrue(view.layoutEngine.visibleResizeOnly)

        let other = NSWindow(contentRect: view.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        windows.append(other)
        window.contentView = NSView()
        other.contentView = view
        XCTAssertFalse(view.layoutEngine.visibleResizeOnly)
        XCTAssertFalse(view.layoutEngine.hasDeferredResize)

        view.setFrameSize(NSSize(width: 320, height: 480))
        XCTAssertFalse(view.layoutEngine.visibleResizeOnly)
        XCTAssertFalse(view.layoutEngine.hasDeferredResize)
    }

    func testLiveResizeSkipsRedundantNativeControlUpdates() throws {
        final class CountingControl: LoomNativeControl {
            let view = NSView()
            var updates = 0
            func update(_ element: Element, theme: LoomTheme, animated: Bool) {
                updates += 1
            }
        }
        let source = """
        state title: string = "Hello"
        VStack(spacing: 8) {
            TextField(title).fillWidth().height(30)
            HStack {
                Spacer()
                Media("fixed").width(32).height(32)
            }.fillWidth()
            Media("flexible").fillWidth().height(40)
        }.fillWidth().padding(12)
        """
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        var fieldControl: CountingControl?
        var fixedMedia: CountingControl?
        var flexMedia: CountingControl?
        let ctx = LoomUIContext(theme: .light, localize: { $0 }, nativeControls: [.textField], makeNativeControl: { _, _ in
            let c = CountingControl()
            fieldControl = c
            return c
        })
        let mediaFactory: LoomNativeControlFactory = { e, _ in
            let c = CountingControl()
            if e.style.image == "fixed" { fixedMedia = c } else { flexMedia = c }
            return c
        }
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 320, height: 200), native: ctx, media: mediaFactory)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()

        let field = try XCTUnwrap(fieldControl)
        let fixed = try XCTUnwrap(fixedMedia)
        let flex = try XCTUnwrap(flexMedia)
        field.updates = 0
        fixed.updates = 0
        flex.updates = 0

        view.viewWillStartLiveResize()
        for w in stride(from: CGFloat(321), through: 350, by: 1) {
            view.setFrameSize(NSSize(width: w, height: 200))
        }
        XCTAssertEqual(field.updates, 0)
        XCTAssertEqual(fixed.updates, 0)
        XCTAssertEqual(flex.updates, 30)
        XCTAssertEqual(field.view.frame.width, 350 - 24, accuracy: 0.5)

        view.runtime.set("title", .string("Updated"))
        view.updateNow()
        XCTAssertEqual(field.updates, 1)
        view.viewDidEndLiveResize()
    }
}
