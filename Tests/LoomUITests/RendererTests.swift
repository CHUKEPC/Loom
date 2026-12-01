import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools

final class RendererTests: XCTestCase {
    let source = """
    state count = 3000
    state selected = -1
    ScrollView {
        List {
            for i in range(count) {
                HStack(spacing: 10) {
                    ZStack { Circle().frame(width: 36, height: 36).fill(.accent); Text("U").color(.white) }
                    VStack(spacing: 2, alignment: .leading) { Text("Row \\(i)").font(.headline); Text(i % 2 == 0 ? "online" : "offline").color(.secondary) }
                    Spacer()
                    if selected == i { Image("checkmark") }
                }.padding(8).onTap { selected = i }
            }
        }
    }
    """

    func makeView() throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        view.updateNow()
        return view
    }

    func pumpIdle(_ view: LoomView) {
        for _ in 0..<20 { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002)) }
    }

    func assertVisibleRowsComplete(_ view: LoomView, file: StaticString = #filePath, line: UInt = #line) {
        guard let scroll = view.firstScroll() else { return XCTFail("no scroll") }
        let visible = CGRect(origin: scroll.scrollOffset, size: scroll.frame.size)
        var checked = 0
        func visit(_ e: Element) {
            if e.kind == .hstack, e.layoutParent?.kind == .list, e.frame.intersects(visible) {
                checked += 1
                if let flat = e.renderObject as? CALayer, String(describing: type(of: flat)) == "FlatLayer" {
                    XCTAssertNotNil(flat.superlayer, file: file, line: line)
                    return
                }
                e.forEachDescendant { d in
                    guard !d.kind.isTransparent, d.kind != .spacer, d.kind != .vstack, d.kind != .zstack else { return }
                    let layer = d.renderObject as? CALayer
                    XCTAssertNotNil(layer?.superlayer, "\(d.kind) \(d.style.text) in a visible row \(e.frame) has no layer; visible \(visible) rendered=\(e.rendered) touched=\(e.touched)", file: file, line: line)
                }
            }
            e.children.forEach(visit)
        }
        visit(view.runtime.root)
        XCTAssertGreaterThan(checked, 8, file: file, line: line)
    }

    func testTitledButtonsHaveTheDefaultLookAndTheirOwnModifiersWin() throws {
        let view = LoomView(document: try LoomCompiler.compile("""
        state off = true
        HStack {
            Button("Default") { }.id("default")
            Button("Styled") { }.background(.secondary).cornerRadius(2).id("styled")
            Button("Off") { }.disabled(off).id("off")
            Button { Text("Label") }.onTap { }.id("label")
        }
        """), frame: NSRect(x: 0, y: 0, width: 600, height: 100))
        view.updateNow()
        let plain = try XCTUnwrap(view.element(id: "default"))
        XCTAssertEqual(plain.style.background, .token("accent"))
        XCTAssertEqual(plain.style.foreground, .token("accentText"))
        XCTAssertEqual(plain.style.cornerRadius, 8)
        XCTAssertEqual(plain.frame.height, ceil(plain.children[0].frame.height) + 12, accuracy: 1)
        XCTAssertEqual(plain.children.first?.style.lineLimit, 1)
        XCTAssertEqual(plain.style.opacity, 1)
        let styled = try XCTUnwrap(view.element(id: "styled"))
        XCTAssertNotEqual(styled.style.background, plain.style.background)
        XCTAssertEqual(styled.style.cornerRadius, 2)
        XCTAssertEqual(view.element(id: "off")?.style.opacity, 0.5)
        view.runtime.set("off", .bool(false))
        view.updateNow()
        XCTAssertEqual(view.element(id: "off")?.style.opacity, 1)
        XCTAssertNil(view.element(id: "label")?.style.background, "the label form draws only its label")
    }

    func testScrollingKeepsVisibleRowsComplete() throws {
        let view = try makeView()
        assertVisibleRowsComplete(view)
        let scroll = view.firstScroll()!
        for step in [37.0, 400, 400, 1200, -900, 5000, -4800, 20000, 60000, -1000] {
            view.scroll(scroll, by: CGFloat(step))
            assertVisibleRowsComplete(view)
            pumpIdle(view)
            assertVisibleRowsComplete(view)
        }
    }

    func testSelectionTouchesOneRowAndKeepsMemoryBounded() throws {
        let view = try makeView()
        pumpIdle(view)
        let scroll = view.firstScroll()!
        for _ in 0..<60 {
            view.scroll(scroll, by: 300)
            pumpIdle(view)
        }
        XCTAssertLessThan(view.runtime.liveElements, 1200, "far rows are unrealized")
        let before = view.metrics.createdLayers
        view.runtime.set("selected", .int(Int(scroll.scrollOffset.y / 52) + 2))
        view.updateNow()
        assertVisibleRowsComplete(view)
        XCTAssertLessThanOrEqual(view.metrics.createdLayers - before, 12)
    }

    func testThemeSwitchRepaints() throws {
        let view = try makeView()
        view.theme = .dark
        assertVisibleRowsComplete(view)
        XCTAssertEqual(view.layer?.sublayers?.first?.backgroundColor, LoomTheme.dark.colors["background"])
    }

    func testHidingLayerlessLeavesDoesNotDetach() throws {
        let doc = try LoomCompiler.compile("""
        state hide = false
        VStack {
            Spacer().frame(height: 20).id("spacer").hidden(hide)
            VStack {}.frame(height: 20).id("stack").hidden(hide)
        }
        """)
        let view = LoomView(document: doc, frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        view.mediaFollowsScroll = true
        view.updateNow()
        let leaves = try ["spacer", "stack"].map { try XCTUnwrap(view.element(id: $0)) }
        for leaf in leaves {
            XCTAssertTrue(leaf.rendered)
            XCTAssertNil(leaf.renderObject)
            XCTAssertTrue(leaf.children.isEmpty)
        }
        let detaches = view.layerDetaches

        view.runtime.set("hide", .bool(true))
        view.updateNow()

        XCTAssertTrue(leaves.allSatisfy { $0.style.hidden })
        XCTAssertEqual(view.layerDetaches, detaches)
    }

    func testTapRunsAction() throws {
        let view = try makeView()
        var row: Element?
        view.runtime.root.forEachDescendant { if row == nil, $0.kind == .hstack, $0.style.onTap != nil { row = $0 } }
        view.activate(row!)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "selected"), .int(0))
    }
}

final class PreviewTests: XCTestCase {
    func demo(_ path: String) throws -> Data {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<2 { url.deleteLastPathComponent() }
        return try Data(contentsOf: url.appendingPathComponent("Fixtures/demos/" + path))
    }

    func testPreviewOpensOnlySource() throws {
        LoomCompilation.useInProcessCompiler()
        for name in ["contacts", "dashboard", "premium", "settings", "showcase", "todo"] {
            let source = try demo("\(name).loom")
            let binary = try LoomCompiler.compile(String(decoding: source, as: UTF8.self)).encoded()
            XCTAssertTrue(LoomFile.canOpen(fileName: "\(name).LOOM"))
            XCTAssertFalse(LoomFile.canOpen(fileName: "\(name).loomb"))
            XCTAssertThrowsError(try LoomFile.load(binary, fileName: "\(name).LOOMB"))
            XCTAssertThrowsError(try LoomFile.load(binary, fileName: "\(name).loom"))
            let window = LoomPreviewWindow.present(source, fileName: "\(name).loom", dark: false)
            let view = try XCTUnwrap(window.contentView as? LoomView, name)
            view.updateNow()
            XCTAssertGreaterThan(view.metrics.liveLayers, 5, name)
            window.close()
        }
        XCTAssertFalse(LoomFile.canOpen(fileName: "a.html"))
    }

    func testBrokenFileShowsAnError() throws {
        let window = LoomPreviewWindow.present(Data([0x4c, 0x4f, 0x4f, 0x4d, 9, 9]), fileName: "x.loomb", dark: true)
        XCTAssertTrue(window.contentView is NSTextField)
        window.close()
    }
}

final class FocusTests: XCTestCase {
    func testTabCyclesControlsAndSpaceActivates() throws {
        let doc = try LoomCompiler.compile("""
        state on = false
        state n = 0
        VStack { Button("A") { n += 1 }; Toggle(isOn: $on); Text("x") }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.updateNow()
        func key(_ code: UInt16, shift: Bool = false) {
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.shift] : [], timestamp: 0, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: code)!
            view.keyDown(with: e)
            view.updateNow()
        }
        key(48)
        XCTAssertEqual(view.focused?.kind, .button)
        key(49)
        XCTAssertEqual(view.runtime.value(of: "n"), .int(1))
        key(48)
        XCTAssertEqual(view.focused?.kind, .toggle)
        key(36)
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(true))
        key(48, shift: true)
        XCTAssertEqual(view.focused?.kind, .button)
        XCTAssertFalse(view.focusRing.isHidden)
    }
}

final class ResolverTests: XCTestCase {
    override func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    let bundled = """
    state on = false
    VStack { Text("bundled"); Toggle(value: on) }
    """

    func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-resolver-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testBundledWithoutOverride() throws {
        let (doc, origin) = try LoomScreenResolver(directory: tempDir(), prelude: nil).resolve(id: "a", bundled: bundled)
        XCTAssertEqual(origin, .bundled)
        XCTAssertEqual(doc.state.map { $0.name }, ["on"])
    }

    func testOverrideKeepingTheContractWins() throws {
        let dir = tempDir()
        try "state on = true\nstate extra = 1\nHStack { Text(\"mine\"); Toggle(value: on) }".write(to: dir.appendingPathComponent("a.loom"), atomically: true, encoding: .utf8)
        let (doc, origin) = try LoomScreenResolver(directory: dir, prelude: nil).resolve(id: "a", bundled: bundled)
        XCTAssertEqual(origin, .override(dir.appendingPathComponent("a.loom")))
        XCTAssertEqual(doc.nodes[Int(doc.root)].kind, .hstack)
    }

    func testOverrideBreakingTheContractOrNotCompilingFallsBack() throws {
        let dir = tempDir()
        try "VStack { Text(\"no state\") }".write(to: dir.appendingPathComponent("a.loom"), atomically: true, encoding: .utf8)
        let (_, o1) = try LoomScreenResolver(directory: dir, prelude: nil).resolve(id: "a", bundled: bundled)
        guard case .rejectedOverride(_, let why) = o1 else { return XCTFail() }
        XCTAssertTrue(why.contains("on"))
        try "VStack {".write(to: dir.appendingPathComponent("a.loom"), atomically: true, encoding: .utf8)
        let (doc, o2) = try LoomScreenResolver(directory: dir, prelude: nil).resolve(id: "a", bundled: bundled)
        guard case .rejectedOverride = o2 else { return XCTFail() }
        XCTAssertEqual(doc.state.map { $0.name }, ["on"])
    }

    func testBinaryOverrideIsRejectedAndExportStillWorks() throws {
        let dir = tempDir()
        try LoomCompiler.compile("state on = false\nText(\"bin\")").encoded().write(to: dir.appendingPathComponent("b.loomb"))
        let resolver = LoomScreenResolver(directory: dir, prelude: nil)
        let (doc, origin) = try resolver.resolve(id: "b", bundled: bundled)
        XCTAssertEqual(origin, .rejectedOverride(dir.appendingPathComponent("b.loomb"), "only .loom source files are accepted"))
        XCTAssertEqual(doc.state.map { $0.name }, ["on"])
        XCTAssertThrowsError(try resolver.writeOverride(id: "b", binary: Data()))
        resolver.exportDefault(id: "b", source: bundled)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("b.default.loom"), encoding: .utf8), bundled)
    }
}

final class StructuralAnimationTests: XCTestCase {
    func testRemovedRowsFadeAndUnbind() throws {
        let doc = try LoomCompiler.compile("""
        state show = true
        VStack(spacing: 0) { Text("top"); if show { Rect().frame(width: 100, height: 40).fill(.accent); Text("gone") }; Text("bottom") }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.structuralAnimation = 0.2
        view.updateNow()
        let before = view.metrics.liveLayers
        view.runtime.set("show", .bool(false))
        view.updateNow()
        XCTAssertEqual(view.metrics.liveLayers, before - 2)
        let fading = (view.layer?.sublayers?.first?.sublayers ?? []).filter { $0.animation(forKey: "retire") != nil }
        XCTAssertEqual(fading.count, 2, "removed layers fade out instead of vanishing")
        view.runtime.set("show", .bool(true))
        view.updateNow()
        XCTAssertEqual(view.metrics.liveLayers, before)
    }

    private func structuralView(_ source: String) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.structuralAnimation = 0.2
        view.updateNow()
        return view
    }

    private func layer(_ view: LoomView, _ id: String) throws -> CALayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? CALayer)
    }

    func testRowsBelowAnInsertionSlideLikeTableView() throws {
        let view = try structuralView("""
        state show = false
        VStack(spacing: 0) { if show { Rect().frame(width: 100, height: 40).fill(.accent) }; Rect().frame(width: 100, height: 40).fill(show ? .accent : .separator).id("below") }
        """)
        let l = try layer(view, "below")
        let start = l.position
        view.runtime.set("show", .bool(true))
        view.updateNow()
        let a = try XCTUnwrap(l.animation(forKey: "position") as? CABasicAnimation)
        XCTAssertEqual(a.duration, 0.2)
        XCTAssertEqual(a.timingFunction, CAMediaTimingFunction(name: .easeOut))
        XCTAssertEqual((a.fromValue as? NSValue)?.pointValue, start)
        XCTAssertNotEqual(l.position, start)
        XCTAssertNil(l.animation(forKey: "backgroundColor"), "structural updates move rows, they don't cross-fade colours")
    }

    func testCardGrowsWithItsRows() throws {
        let view = try structuralView("""
        state show = false
        VStack(spacing: 0) { VStack(spacing: 0) { Rect().frame(width: 100, height: 40); if show { Rect().frame(width: 100, height: 40) } }.background(.card).cornerRadius(10).clip().id("card") }
        """)
        let l = try layer(view, "card")
        view.runtime.set("show", .bool(true))
        view.updateNow()
        let a = try XCTUnwrap(l.animation(forKey: "bounds") as? CABasicAnimation)
        XCTAssertEqual((a.fromValue as? NSValue)?.rectValue.height, 40)
        XCTAssertEqual(l.bounds.height, 80)
    }

    func testFlattenedListRowsSlide() throws {
        let view = try structuralView("""
        state show = false
        List(spacing: 0) { if show { Text("new").frame(height: 40) }; Text("row").frame(height: 40).fillWidth().id("row") }
        """)
        let l = try layer(view, "row")
        XCTAssertTrue(l is FlatLayer)
        view.runtime.set("show", .bool(true))
        view.updateNow()
        let a = try XCTUnwrap(l.animation(forKey: "position") as? CABasicAnimation)
        XCTAssertEqual(a.duration, 0.2)
    }

    func testNoAnimationWithoutStructuralAnimation() throws {
        let view = LoomView(document: try LoomCompiler.compile("""
        state show = false
        VStack(spacing: 0) { if show { Rect().frame(width: 100, height: 40) }; Rect().frame(width: 100, height: 40).fill(.accent).id("below") }
        """), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.updateNow()
        let l = try layer(view, "below")
        view.runtime.set("show", .bool(true))
        view.updateNow()
        XCTAssertNil(l.animationKeys())
    }

    func testWithAnimationAnimatesEveryProperty() throws {
        let view = try structuralView("""
        state show = false
        VStack(spacing: 0) {
            Rect().frame(width: 40, height: 40).fill(.accent).onTap { withAnimation(0.3) { show = !show } }.id("button")
            if show { Rect().frame(width: 100, height: 40) }
            Rect().frame(width: 100, height: 40).opacity(show ? 0.5 : 1).fill(.accent).id("below")
        }
        """)
        let l = try layer(view, "below")
        let button = try XCTUnwrap(view.element(id: "button"))
        view.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        view.updateNow()
        XCTAssertEqual((l.animation(forKey: "position") as? CABasicAnimation)?.duration, 0.3)
        XCTAssertEqual((l.animation(forKey: "opacity") as? CABasicAnimation)?.duration, 0.3)
    }
}

final class InsetTests: XCTestCase {
    func testScrollInsetsShiftContent() throws {
        let view = LoomView(document: try LoomCompiler.compile("ScrollView { VStack { Text(\"a\") } }"), frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        view.updateNow()
        let stack = view.firstScroll()!.layoutChildren[0]
        XCTAssertEqual(stack.frame.minY, 0)
        view.setScrollInsets(top: 50, bottom: 10)
        XCTAssertEqual(stack.frame.minY, 50)
        XCTAssertEqual(view.firstScroll()!.contentSize.height, stack.frame.maxY + 10)
    }

    func testScrollInsetsReachANewRootScroll() throws {
        let view = LoomView(document: try LoomCompiler.compile("state loading = true\nif loading { ScrollView { Text(\"wait\") } } else { ScrollView { VStack { Text(\"a\") } } }"), frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        view.updateNow()
        view.setScrollInsets(top: 50, bottom: 10)
        view.runtime.set("loading", .bool(false))
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertEqual(scroll.contentInsetTop, 50)
        XCTAssertEqual(scroll.layoutChildren[0].frame.minY, 50)
        view.update(context: LoomUIContext(theme: .light, localize: { $0 }))
        view.updateNow()
        XCTAssertEqual(view.firstScroll()?.contentInsetTop, 50)
    }
}

final class DrawnTextBoxTests: XCTestCase {
    private func make(_ count: String = "12", animated: Bool = false) throws -> LoomView {
        let animation = animated ? ".animation(0.2)" : ""
        let source = """
        state count = "\(count)"
        VStack(spacing: 4) {
            HStack(spacing: 0) { Text(count).font(size: 12, weight: .medium).color("#ffffff").padding(h: 4) }.justify(.center).frame(minWidth: 20, height: 20).background(.accent).cornerRadius(10, curve: "drawn")\(animation).id("a")
            HStack(spacing: 0) { Text(count).font(size: 12, weight: .medium).color("#ffffff").padding(h: 4) }.justify(.center).frame(minWidth: 20, height: 20).background(.accent).cornerRadius(10, curve: "drawn")\(animation).id("b")
        }
        """
        let view = LoomView(document: try Document(data: LoomCompiler.compile(source).encoded()), frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.updateNow()
        return view
    }

    func testDrawnTextBoxIsOneSharedBitmap() throws {
        FlatImageKey.cache.removeAll()
        let view = try make()
        let a = try XCTUnwrap(view.element(id: "a")?.renderObject as? FlatLayer)
        let b = try XCTUnwrap(view.element(id: "b")?.renderObject as? FlatLayer)
        let image = try XCTUnwrap(a.contents)
        XCTAssertTrue(image as AnyObject === b.contents as AnyObject)
        XCTAssertNil(view.element(id: "a")?.children.first?.renderObject)
        XCTAssertEqual(FlatImageKey.cache.count, 1)
        view.runtime.set("count", .string("128"))
        view.updateNow()
        let wider = try XCTUnwrap(view.element(id: "a")?.renderObject as? FlatLayer)
        XCTAssertFalse(wider.contents as AnyObject === image as AnyObject)
        XCTAssertGreaterThan(wider.bounds.width, 20)
    }

    func testAnimatedDrawnBoxKeepsItsLayers() throws {
        let view = try make(animated: true)
        let box = try XCTUnwrap(view.element(id: "a"))
        XCTAssertFalse(box.renderObject is FlatLayer)
        XCTAssertNotNil(box.children.first?.renderObject as? TextLayer)
    }

    func testDrawnTextBoxCanBeSwitchedOff() throws {
        let view = try make()
        XCTAssertTrue(view.element(id: "a")?.renderObject is FlatLayer)
        view.renderer.flattenDrawnBoxes = false
        view.runtime.set("count", .string("7"))
        view.updateNow()
        let box = try XCTUnwrap(view.element(id: "a"))
        XCTAssertFalse(box.renderObject is FlatLayer)
        XCTAssertNotNil(box.children.first?.renderObject as? TextLayer)
    }
    func testAPlateAppearingInALazyRowGoesUnderTheRowsContent() throws {
        let view = LoomView(document: try LoomCompiler.compile("""
        state selected = ""
        ScrollView {
            List(spacing: 0) {
                for id in ["a", "b", "c"] key id {
                    ZStack(alignment: .topLeading) {
                        if selected == id { HStack(spacing: 0) { Spacer() }.frame(height: 64).fillWidth().background("accent").cornerRadius(14).id("plate-" + id) }
                        Circle().frame(width: 50, height: 50).fill(.separator).id("avatar-" + id)
                        Text("Row " + id).margin(leading: 70, top: 10).animation(duration: 0.2).id("title-" + id)
                    }.frame(height: 70).fillWidth().onTap { selected = id }
                }
            }
        }
        """), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        view.runtime.set("selected", .string("b"))
        view.updateNow()
        func layer(_ view: LoomView, _ id: String) throws -> CALayer {
            try XCTUnwrap(view.element(id: id)?.renderObject as? CALayer, id)
        }
        let plate = try layer(view, "plate-b")
        let host = try XCTUnwrap(plate.superlayer)
        let order = host.sublayers ?? []
        let plateIndex = try XCTUnwrap(order.firstIndex { $0 === plate })
        for id in ["avatar-b", "title-b"] {
            let content = try layer(view, id)
            var top = content
            while let parent = top.superlayer, parent !== host { top = parent }
            let index = try XCTUnwrap(order.firstIndex { $0 === top }, id)
            XCTAssertLessThan(plateIndex, index, "\(id) must stay above the plate that appeared under it")
        }
        let next = try layer(view, "avatar-c")
        var nextTop = next
        while let parent = nextTop.superlayer, parent !== host { nextTop = parent }
        if let nextIndex = order.firstIndex(where: { $0 === nextTop }) {
            XCTAssertLessThan(plateIndex, nextIndex)
        }
    }
}
