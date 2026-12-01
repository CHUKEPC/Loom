import XCTest
@testable import LoomCore
@testable import LoomCompiler

final class BaselineMeasurer: TextMeasurer {
    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
        let size = CGFloat(element.effectiveFont.size ?? 10)
        return CGSize(width: CGFloat(element.style.text.count) * size / 2, height: size * 1.25)
    }
    func imageSize(_ element: Element) -> CGSize { CGSize(width: 20, height: 20) }
    func firstBaseline(_ element: Element) -> CGFloat? { CGFloat(element.effectiveFont.size ?? 10) }
}

final class BoxModelTests: XCTestCase {
    private func layout(_ source: String, _ size: CGSize, measurer: TextMeasurer = FixedMeasurer()) throws -> Element {
        let rt = LoomRuntime(document: try LoomCompiler.compile(source))
        _ = rt.flush()
        LayoutEngine(measurer: measurer).layout(rt.root, in: size)
        return rt.root
    }

    private func find(_ root: Element, _ id: String) -> Element {
        var found: Element? = root.style.id == id ? root : nil
        root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found!
    }

    func testMarginIsOutsideTheFrame() throws {
        let root = try layout("""
        VStack(spacing: 0, alignment: .leading) {
            Rect().frame(width: 50, height: 20).margin(top: 6, leading: 10, bottom: 4).id("a")
            Rect().frame(width: 50, height: 20).id("b")
        }
        """, CGSize(width: 200, height: CGFloat.infinity))
        XCTAssertEqual(find(root, "a").frame, CGRect(x: 10, y: 6, width: 50, height: 20))
        XCTAssertEqual(find(root, "b").frame.minY, 30)
        XCTAssertEqual(root.frame.height, 50)
    }

    func testMarginFormsAndFillWidth() throws {
        let root = try layout("""
        VStack(spacing: 0) {
            Rect().frame(height: 10).fillWidth().margin(h: 12, v: 3).id("a")
            Rect().frame(height: 10).fillWidth().margin(5).id("b")
        }
        """, CGSize(width: 200, height: CGFloat.infinity))
        XCTAssertEqual(find(root, "a").frame, CGRect(x: 12, y: 3, width: 176, height: 10))
        XCTAssertEqual(find(root, "b").frame, CGRect(x: 5, y: 21, width: 190, height: 10))
    }

    func testMarginInHStackAndZStack() throws {
        let root = try layout("""
        VStack(spacing: 0) {
            HStack(spacing: 0) { Rect().frame(width: 20, height: 20).margin(trailing: 8).id("a"); Rect().frame(width: 20, height: 20).id("b") }
            ZStack(alignment: .topLeading) { Rect().frame(width: 100, height: 40); Rect().frame(width: 10, height: 10).margin(top: 5, leading: 7).id("z") }
        }
        """, CGSize(width: 200, height: CGFloat.infinity))
        XCTAssertEqual(find(root, "b").frame.minX - find(root, "a").frame.maxX, 8)
        let z = find(root, "z")
        XCTAssertEqual(z.frame.origin, CGPoint(x: 7, y: 5))
    }

    func testPercentSizes() throws {
        let root = try layout("""
        VStack(spacing: 0, alignment: .leading) {
            Rect().frame(width: 50%, height: 10).id("a")
            HStack(spacing: 0) { Rect().frame(width: 25%, height: 10).id("b"); Text("abc").id("t") }.fillWidth()
        }
        """, CGSize(width: 300, height: CGFloat.infinity))
        XCTAssertEqual(find(root, "a").frame.width, 150)
        XCTAssertEqual(find(root, "b").frame.width, 75)
    }

    func testPercentFromAnExpression() throws {
        let root = try layout("""
        state p = 40
        VStack(alignment: .leading) { Rect().frame(width: "\\(p)%", height: 10).id("a") }
        """, CGSize(width: 200, height: CGFloat.infinity))
        XCTAssertEqual(find(root, "a").frame.width, 80)
    }

    func testPercentIsNotModulo() throws {
        let doc = try LoomCompiler.compile("state a = 7\nstate b = 50%\nText(\"\\(a % 4) \\(a %4)\").frame(width: 10%)")
        XCTAssertEqual(doc.state[1].initial, .string("50%"))
        let rt = LoomRuntime(document: doc)
        _ = rt.flush()
        XCTAssertEqual(rt.root.style.text, "3 3")
        XCTAssertEqual(rt.root.style.widthPercent ?? 0, 0.1, accuracy: 0.0001)
    }

    func testAlignSelfOverridesTheStack() throws {
        let root = try layout("""
        VStack(alignment: .leading) {
            VStack(spacing: 0, alignment: .leading) {
                Text("hello world").id("msg")
                Text("12:00").alignSelf(.trailing).id("time")
            }.id("bubble")
        }
        """, CGSize(width: 300, height: CGFloat.infinity))
        let bubble = find(root, "bubble")
        XCTAssertEqual(bubble.frame.width, 77)
        XCTAssertEqual(find(root, "time").frame.maxX, 77)
        XCTAssertEqual(find(root, "msg").frame.minX, 0)
    }

    func testFirstBaselineAlignment() throws {
        let root = try layout("""
        HStack(spacing: 4, alignment: .firstBaseline) {
            Text("12").font(size: 24).id("big")
            Text("/ mo").font(size: 12).id("small")
            Rect().frame(width: 8, height: 8).id("box")
        }.id("row")
        """, CGSize(width: 300, height: 100), measurer: BaselineMeasurer())
        let big = find(root, "big"), small = find(root, "small"), box = find(root, "box")
        XCTAssertEqual(big.frame.minY + 24, small.frame.minY + 12)
        XCTAssertEqual(box.frame.maxY, big.frame.minY + 24)
        XCTAssertEqual(find(root, "row").layoutChildren.map { $0.frame.minY }.min(), 0)
    }

    func testBaselineThroughAVStack() throws {
        let root = try layout("""
        HStack(spacing: 0, alignment: .firstBaseline) {
            VStack(spacing: 0) { Text("A").font(size: 20).id("a"); Text("sub").font(size: 10) }.padding(top: 4)
            Text("b").font(size: 10).id("b")
        }
        """, CGSize(width: 300, height: 100), measurer: BaselineMeasurer())
        XCTAssertEqual(find(root, "a").frame.minY + 20, find(root, "b").frame.minY + 10)
    }

    func testLineHeightInheritsLikeFont() throws {
        let rt = LoomRuntime(document: try LoomCompiler.compile("VStack { Text(\"a\").id(\"a\"); Text(\"b\").lineHeight(points: 20).id(\"b\") }.font(size: 14).lineHeight(1.3)"))
        _ = rt.flush()
        var a: Element?, b: Element?
        rt.root.forEachDescendant { if $0.style.id == "a" { a = $0 } else if $0.style.id == "b" { b = $0 } }
        XCTAssertEqual(a?.effectiveFont.lineHeightMultiple ?? 0, 1.3, accuracy: 0.001)
        XCTAssertEqual(a?.effectiveFont.lineHeight(pointSize: 14) ?? 0, 18.2, accuracy: 0.01)
        XCTAssertEqual(b?.effectiveFont.lineHeightPoints, 20)
        XCTAssertNil(b?.effectiveFont.lineHeightMultiple)
        XCTAssertEqual(MemoryLayout<FontSpec>.size, 53)
    }

    func testBoxPropertiesCompile() throws {
        let doc = try LoomCompiler.compile("""
        VStack {
            Rect().cornerRadius(topLeading: 6, topTrailing: 6)
            Rect().cornerRadius(18).cornerRadius(bottomTrailing: 4)
            Text("q").border(.blue, leading: 4)
            Text("r").border(bottom: 1)
            Rect().border(.separator, 1, dash: [4, 2])
        }
        """)
        let props = doc.nodes.flatMap { $0.props.map(\.key) }
        XCTAssertEqual(props.filter { $0 == .corners }.count, 2)
        XCTAssertEqual(props.filter { $0 == .borderSides }.count, 2)
        XCTAssertTrue(props.contains(.dash))
        XCTAssertThrowsError(try LoomCompiler.compile("Rect().cornerRadius(top: 4)"))
    }

    func testOldDocumentsLayOutTheSame() throws {
        let source = "VStack(spacing: 6) { HStack { Text(\"a\"); Spacer(); Text(\"bb\") }.padding(8); Rect().frame(height: 10) }"
        let root = try layout(source, CGSize(width: 200, height: CGFloat.infinity))
        XCTAssertEqual(root.frame.height, 48)
        XCTAssertNil(root.style.layoutBox)
    }
}
