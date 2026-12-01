import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class LayoutOptimizationTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        var onText: ((Element, CGFloat) -> Void)?
        var onImage: ((Element) -> Void)?

        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            onText?(element, maxWidth)
            let width = CGFloat(element.style.text.utf8.count) * 7.25
            if width <= maxWidth { return CGSize(width: width, height: 13.5) }
            return CGSize(width: maxWidth, height: 13.5 * (width / max(1, maxWidth)).rounded(.up))
        }

        func imageSize(_ element: Element) -> CGSize {
            onImage?(element)
            return CGSize(width: 19.5, height: 16.25)
        }

        func firstBaseline(_ element: Element) -> CGFloat? {
            element.style.text.hasPrefix("!") ? nil : 9.25
        }
    }

    private struct Generator {
        var state: UInt64 = 0xe222031244eadc16

        mutating func next(_ upperBound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 32) % UInt64(upperBound))
        }
    }

    private static let source = #"""
    state tick = 0
    state hide = false
    state wide = false
    state count = 3
    state packing = "start"
    VStack(spacing: 2.25, alignment: .leading) {
        for i in range(count) key i {
            VStack(spacing: 1.5, alignment: .trailing) {
                HStack(spacing: 2.5, alignment: .firstBaseline) {
                    Text("label \(i) \(tick)").priority(2).margin(top: 0.25, leading: 0.5)
                    VStack(spacing: 0.75) { Text("!\(tick % 7)"); Text("detail detail detail") }
                    Spacer().frame(width: 1.25)
                    Image("icon").alignSelf(.bottom)
                }
                ZStack(alignment: .bottomTrailing) {
                    Rect().frame(width: "75%", height: 6.5).margin(h: -0.5, v: 0.25)
                    Text("café \(tick % 2)").alignSelf(.topLeading).hidden(hide && i == 0)
                }.frame(minWidth: 17, maxWidth: 100, minHeight: 9)
                if i % 2 == 0 {
                    HStack(spacing: 1.25) {
                        Text("\(tick % 9)").grow(2)
                        Spacer()
                        Rect().frame(width: "25%", height: 3.25)
                    }.frame(maxWidth: .infinity)
                }
            }.padding(h: 1.25, v: 0.75)
        }
        Grid(columns: 3, spacing: 2.75) {
            Text("Grid \(tick)")
            Rect().frame(height: 7.5).hidden(hide)
            Text("two words")
            Text("tail")
        }
        Wrap(spacing: 2.5) {
            Text("alpha \(tick % 11)")
            Text("beta")
            Text("gamma!")
            Image("token").margin(1.25)
        }
        ViewThatFits {
            Text("wide \(tick)").frame(minWidth: wide ? 300 : 32)
            Text("narrow")
        }
        VStack(spacing: 2, justify: packing) {
            Text("A")
            Rect().frame(height: "20%")
        }.frame(height: 43.25)
        VStack(spacing: 1.25) {
            Text("start")
            Spacer().frame(height: 3.75)
            Spacer()
            Rect().frame(maxHeight: .infinity).grow(2)
        }.frame(height: 40.5)
        ScrollView(.horizontal) {
            HStack(spacing: 2.25) {
                Text("wide \(tick)")
                Spacer().frame(width: 3.5)
                Spacer()
                Text("end").grow()
            }
        }.frame(height: 19.75)
    }
    """#

    private func assertFrame(_ actual: CGRect, _ expected: CGRect, at path: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.origin.x.bitPattern, expected.origin.x.bitPattern, "\(path) x", file: file, line: line)
        XCTAssertEqual(actual.origin.y.bitPattern, expected.origin.y.bitPattern, "\(path) y", file: file, line: line)
        XCTAssertEqual(actual.size.width.bitPattern, expected.size.width.bitPattern, "\(path) width", file: file, line: line)
        XCTAssertEqual(actual.size.height.bitPattern, expected.size.height.bitPattern, "\(path) height", file: file, line: line)
    }

    private func assertLayout(_ actual: Element, _ expected: Element, at path: String) {
        let node = "\(path)/\(actual.kind)[\(actual.node)]"
        XCTAssertEqual(actual.kind, expected.kind, node)
        XCTAssertEqual(actual.node, expected.node, node)
        XCTAssertEqual(actual.style.hidden, expected.style.hidden, node)
        guard !actual.style.hidden else { return }
        assertFrame(actual.frame, expected.frame, at: node)
        if actual.kind == .fits {
            XCTAssertEqual(actual.fitsChoice, expected.fitsChoice, node)
        }
        if actual.kind == .scroll || actual.kind == .hscroll {
            XCTAssertEqual(actual.scrollOffset.x.bitPattern, expected.scrollOffset.x.bitPattern, "\(node) scroll x")
            XCTAssertEqual(actual.scrollOffset.y.bitPattern, expected.scrollOffset.y.bitPattern, "\(node) scroll y")
            XCTAssertEqual(actual.contentSize.width.bitPattern, expected.contentSize.width.bitPattern, "\(node) content width")
            XCTAssertEqual(actual.contentSize.height.bitPattern, expected.contentSize.height.bitPattern, "\(node) content height")
        }
        let children = actual.children
        let reference = expected.children
        XCTAssertEqual(children.count, reference.count, node)
        for (index, pair) in zip(children, reference).enumerated() {
            assertLayout(pair.0, pair.1, at: "\(node)/\(index)")
        }
    }

    private func clearDirty(_ element: Element) {
        element.dirty = []
        element.touched = false
        for child in element.children { clearDirty(child) }
    }

    func testSeededMixedFramesMatchFreshLayout() throws {
        let document = try Document(data: LoomCompiler.compile(Self.source).encoded())
        var generator = Generator()
        var layouts = 0
        for width: CGFloat in [71.25, 186.75, 295.5] {
            let proposal = CGSize(width: width, height: .infinity)
            let runtime = LoomRuntime(document: document)
            let engine = LayoutEngine(measurer: Measurer())
            engine.layout(runtime.root, in: proposal)
            clearDirty(runtime.root)
            for step in 0..<48 {
                let values: [(String, Value)] = [
                    ("tick", .int(generator.next(320))),
                    ("hide", .bool(generator.next(3) == 0)),
                    ("wide", .bool(generator.next(2) == 0)),
                    ("count", .int(generator.next(6))),
                    ("packing", .string(["start", "end", "spaceBetween", "center", "other"][generator.next(5)]))
                ]
                for (name, value) in values { runtime.set(name, value) }
                let update = runtime.flush()
                if update.needsLayout {
                    layouts += 1
                    engine.layout(runtime.root, in: proposal)
                }
                let fresh = LoomRuntime(document: document, initialState: Dictionary(uniqueKeysWithValues: values))
                LayoutEngine(measurer: Measurer()).layout(fresh.root, in: proposal)
                assertLayout(runtime.root, fresh.root, at: "width \(width), step \(step)")
                clearDirty(runtime.root)
            }
        }
        XCTAssertGreaterThan(layouts, 100)
    }

    func testSingleShrinkableChildUsesTheRoundedAvailableWidth() throws {
        let document = try LoomCompiler.compile("""
        HStack(spacing: 2.5) {
            Circle().frame(width: 20, height: 20)
            Text("long label").priority(2)
            Rect().frame(width: 10, height: 20)
        }.fillWidth()
        """)
        let runtime = LoomRuntime(document: document)
        let engine = LayoutEngine(measurer: Measurer())
        var text: Element?
        runtime.root.forEachDescendant { if $0.kind == .text { text = $0 } }
        let label = try XCTUnwrap(text)

        engine.layout(runtime.root, in: CGSize(width: 71.25, height: .infinity))
        XCTAssertEqual(label.frame.width, 36)

        engine.layout(runtime.root, in: CGSize(width: 140, height: CGFloat.infinity))
        XCTAssertEqual(label.frame.width, 72.5)
    }

    func testFitAlternativesKeepTheirFramesWhenHidden() throws {
        let document = try LoomCompiler.compile("""
        state wide = false
        state hide = false
        ViewThatFits {
            Text("a").frame(minWidth: wide ? 60 : 24).padding(h: 2)
            Text("bb").frame(minWidth: 16).hidden(hide)
        }
        """)
        let runtime = LoomRuntime(document: document)
        let fits = try XCTUnwrap(runtime.root)
        XCTAssertEqual(fits.children.count, 2)
        let first = try XCTUnwrap(fits.children.first)
        let second = try XCTUnwrap(fits.children.last)
        let engine = LayoutEngine(measurer: Measurer())
        let proposal = CGSize(width: 40, height: 20)
        let firstFrame = CGRect(x: 0, y: 0, width: 24, height: 13.5)
        let secondFrame = CGRect(x: 0, y: 0, width: 16, height: 13.5)

        engine.layout(fits, in: proposal)
        XCTAssertEqual(fits.fitsChoice, 0)
        assertFrame(first.frame, firstFrame, at: "first fit alternative")
        assertFrame(second.frame, .zero, at: "second fit alternative, unchosen")

        runtime.set("wide", .bool(true))
        XCTAssertTrue(runtime.flush().needsLayout)
        engine.layout(fits, in: proposal)
        XCTAssertEqual(fits.fitsChoice, 1)
        assertFrame(first.frame, .zero, at: "first fit alternative, unchosen")
        assertFrame(second.frame, secondFrame, at: "second fit alternative")

        runtime.set("hide", .bool(true))
        XCTAssertTrue(runtime.flush().needsLayout)
        engine.layout(fits, in: proposal)
        XCTAssertEqual(fits.fitsChoice, 0)
        XCTAssertTrue(second.style.hidden)
        assertFrame(first.frame, CGRect(x: 0, y: 0, width: 40, height: 13.5), at: "first fit alternative, clamped")
        assertFrame(second.frame, secondFrame, at: "second fit alternative, hidden")
    }

    func testTextCallbacksKeepTheirOrderAcrossReentrantMeasurementAndPlacement() throws {
        let document = try LoomCompiler.compile("""
        VStack {
            Text("outer").frame(width: 17.5).padding(h: 1.25)
            Text("inner")
        }
        """)
        let runtime = LoomRuntime(document: document)
        let outer = runtime.root.children[0], inner = runtime.root.children[1]
        let measurer = Measurer()
        let engine = LayoutEngine(measurer: measurer)
        var texts: [String] = []
        var widths: [CGFloat] = []
        var nested: CGSize?
        var placement: CGRect?
        let proposal = CGSize(width: 100, height: CGFloat.infinity)
        measurer.onText = { element, width in
            texts.append(element.style.text)
            widths.append(width)
            if element === outer, nested == nil { nested = engine.size(inner, proposal) }
            if let placement = placement, element === outer {
                self.assertFrame(element.frame, placement, at: "outer placement callback")
                XCTAssertTrue(element.needsLayout)
                XCTAssertTrue(element.subtreeNeedsLayout)
                element.invalidateLayout()
            }
        }
        defer { measurer.onText = nil }

        let measured = CGSize(width: 17.5, height: 40.5)
        XCTAssertEqual(engine.size(outer, proposal), measured)
        XCTAssertEqual(nested, CGSize(width: 36.25, height: 13.5))
        XCTAssertEqual(engine.size(outer, proposal), measured)
        XCTAssertEqual(engine.size(inner, CGSize(width: CGFloat.infinity, height: CGFloat.infinity)), nested)
        let nonfinite = CGSize(width: CGFloat.nan, height: CGFloat.nan)
        XCTAssertEqual(engine.size(outer, nonfinite), measured)
        XCTAssertEqual(engine.size(outer, nonfinite), measured)
        XCTAssertEqual(engine.measureCount, 5)

        clearDirty(runtime.root)
        let frame = CGRect(x: -0.0, y: 4, width: 17.5, height: 40.5)
        placement = frame
        engine.place(outer, frame)
        XCTAssertFalse(outer.needsLayout)
        XCTAssertFalse(outer.subtreeNeedsLayout)
        XCTAssertEqual(outer.frame.origin.x.bitPattern, CGFloat(-0.0).bitPattern)
        XCTAssertTrue(outer.touched)
        XCTAssertTrue(runtime.root.touched)
        XCTAssertTrue(outer.dirty.contains(.moved))
        engine.place(outer, frame)
        XCTAssertFalse(outer.needsLayout)
        XCTAssertFalse(outer.subtreeNeedsLayout)
        clearDirty(runtime.root)
        engine.place(outer, CGRect(x: 0, y: 4, width: 17.5, height: 40.5))
        XCTAssertEqual(outer.frame.origin.x.bitPattern, CGFloat(0).bitPattern)
        XCTAssertFalse(outer.touched)
        XCTAssertFalse(runtime.root.touched)
        XCTAssertFalse(outer.dirty.contains(.moved))
        XCTAssertEqual(engine.measureCount, 5)
        XCTAssertEqual(texts, ["outer", "inner", "inner", "outer", "outer", "outer"])
        XCTAssertEqual(widths, [15, 100, .infinity, 15, 15, 15])
    }

    func testTextPlacementCanReenterLayoutWithAncestorsTouched() throws {
        let document = try LoomCompiler.compile("""
        VStack { HStack { Text("outer") } }
        """)
        let runtime = LoomRuntime(document: document)
        let root = try XCTUnwrap(runtime.root, "placement re-entry root")
        let parent = try XCTUnwrap(root.children.first, "placement re-entry parent")
        let text = try XCTUnwrap(parent.children.first, "placement re-entry text")
        let nested = LoomRuntime(document: try LoomCompiler.compile("Text(\"nested\")"))
        let measurer = Measurer()
        let engine = LayoutEngine(measurer: measurer)
        engine.layout(root, in: CGSize(width: 100, height: 50))
        clearDirty(root)

        let frame = CGRect(x: 3, y: 4, width: 18, height: 27)
        measurer.onText = { element, _ in
            guard element === text else { return }
            engine.layout(nested.root, in: CGSize(width: 60, height: 20))
            self.assertFrame(text.frame, frame, at: "placement re-entry outer text")
            for (name, ancestor) in [("parent", parent), ("root", root)] {
                XCTAssertTrue(ancestor.touched, "placement re-entry \(name) touched")
                XCTAssertFalse(ancestor.needsLayout, "placement re-entry \(name) needsLayout")
                XCTAssertFalse(ancestor.subtreeNeedsLayout, "placement re-entry \(name) subtreeNeedsLayout")
            }
        }
        defer { measurer.onText = nil }

        engine.place(text, frame)
        assertFrame(nested.root.frame, CGRect(x: 0, y: 0, width: 60, height: 20), at: "placement re-entry nested text")
    }

    func testPlacementAppliesNegativeMarginsAndClampsSize() throws {
        let engine = LayoutEngine(measurer: Measurer())
        let frame = CGRect(x: 3, y: 4, width: 12, height: 8)
        let cases: [(name: String, margin: String, expected: CGRect)] = [
            ("negative leading margin", "leading: -5", CGRect(x: -2, y: 4, width: 17, height: 8)),
            ("negative top margin", "top: -6", CGRect(x: 3, y: -2, width: 12, height: 14)),
            ("margin larger than frame", "top: 9, leading: 13", CGRect(x: 16, y: 13, width: 0, height: 0))
        ]
        for test in cases {
            let document = try LoomCompiler.compile("Text(\"margin\").margin(\(test.margin))")
            let runtime = LoomRuntime(document: document)
            engine.place(runtime.root, frame)
            XCTAssertEqual(runtime.root.frame, test.expected, test.name)
        }
    }

    func testTextPlacementKeepsInfiniteWidthAndAppliesMarginBeforePadding() throws {
        let document = try LoomCompiler.compile("""
        Text("wide").padding(h: 2.25, v: 1).margin(top: 1.5, leading: 3.25, bottom: 2.5, trailing: 4.75)
        """)
        let runtime = LoomRuntime(document: document)
        let text = try XCTUnwrap(runtime.root)
        let measurer = Measurer()
        let engine = LayoutEngine(measurer: measurer)
        var widths: [CGFloat] = []
        measurer.onText = { element, width in
            XCTAssertTrue(element === text)
            widths.append(width)
        }

        engine.place(text, CGRect(x: 1, y: 2, width: CGFloat.infinity, height: 12))
        assertFrame(text.frame, CGRect(x: 4.25, y: 3.5, width: CGFloat.infinity, height: 8), at: "wide text")
        engine.place(text, CGRect(x: 1, y: 2, width: 18, height: 12))
        assertFrame(text.frame, CGRect(x: 4.25, y: 3.5, width: 10, height: 8), at: "wide text resized")
        engine.place(text, CGRect(x: 1, y: 2, width: 7, height: 12))
        assertFrame(text.frame, CGRect(x: 4.25, y: 3.5, width: 0, height: 8), at: "wide text clamped")
        XCTAssertEqual(widths.map(\.bitPattern), [CGFloat.infinity, 5.5, 0].map(\.bitPattern))
        XCTAssertEqual(engine.measureCount, 0)
    }

    func testImageCallbacksAndPaddedScrollFrames() throws {
        let document = try LoomCompiler.compile("""
        ScrollView(.horizontal) {
            Image("icon").frame(width: 80).padding(h: 1.25, v: 0.5)
        }.padding(h: 2, v: 1.5)
        """)
        let runtime = LoomRuntime(document: document)
        let scroll = try XCTUnwrap(runtime.root)
        let image = try XCTUnwrap(scroll.children.first)
        let measurer = Measurer()
        let engine = LayoutEngine(measurer: measurer)
        var frames: [CGRect] = []
        measurer.onImage = { element in
            XCTAssertTrue(element === image)
            frames.append(element.frame)
        }
        scroll.scrollOffset = CGPoint(x: 100, y: 9)
        let size = CGSize(width: 40, height: 29)
        engine.layout(scroll, in: size)
        let imageFrame = CGRect(x: 2, y: 1.5, width: 80, height: 17.25)
        XCTAssertEqual(frames.count, 2)
        if frames.count == 2 {
            assertFrame(frames[0], .zero, at: "icon measurement callback")
            assertFrame(frames[1], imageFrame, at: "icon placement callback")
        }
        assertFrame(image.frame, imageFrame, at: "icon")
        XCTAssertEqual(scroll.contentSize, CGSize(width: 84, height: 29))
        XCTAssertEqual(scroll.scrollOffset, CGPoint(x: 44, y: 0))
        engine.layout(scroll, in: size)
        XCTAssertEqual(frames.count, 2)
    }
}
