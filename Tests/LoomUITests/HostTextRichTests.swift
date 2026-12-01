import AppKit
import CoreText
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class HostTextRichTests: XCTestCase {
    override func tearDown() {
        LoomHostText.shared.removeAll()
        super.tearDown()
    }

    private let font = NSFont.systemFont(ofSize: 13)

    private func lines(_ string: NSAttributedString) -> (lines: [CTLine], origins: [CGPoint], size: CGSize, lineHeight: CGFloat) {
        let line = CTLineCreateWithAttributedString(string)
        let lineHeight = floor(CTFontGetAscent(font) + CTFontGetDescent(font))
        let width = ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
        return ([line], [CGPoint(x: 0, y: floor(lineHeight - floor(lineHeight * 0.12) * 2))], CGSize(width: width, height: lineHeight), lineHeight)
    }

    private func layout(_ text: String = "Hidden words here", spoilers: [(range: NSRange, rect: CGRect)] = [],
                        emojis: [(range: NSRange, id: String, rect: CGRect)] = [], decoration: LoomHostTextDecoration? = nil,
                        spoilerColor: CGColor? = nil, supported: Bool = true, spoilerMaskBounds: CGRect? = nil,
                        onSpoilerReveal: (() -> Void)? = nil) -> LoomHostTextLayout? {
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black])
        let shaped = lines(string)
        return LoomHostTextLayout(lines: shaped.lines, origins: shaped.origins, size: shaped.size, lineHeight: shaped.lineHeight,
                                  string: string, paletteIdentity: LoomTheme.light.identity, supported: supported,
                                  spoilers: spoilers, spoilerColor: spoilerColor, emojis: emojis, decoration: decoration,
                                  spoilerMaskBounds: spoilerMaskBounds, onSpoilerReveal: onSpoilerReveal)
    }

    private func view(_ id: String, text: String) throws -> LoomView {
        let source = """
        state message = []
        ZStack {
            Text(spans: message).font(size: 13).id("t")
        }
        """
        let span: LoomRecord = ["text": .string(text), "host": .string(id)]
        let view = LoomView(document: try LoomCompiler.compile(source), theme: .light, initialState: ["message": .list([.record(span)])],
                            frame: NSRect(x: 0, y: 0, width: 300, height: 120), trust: .app, rendersInitially: false)
        view.updateNow()
        return view
    }

    private func textBox(_ view: LoomView) throws -> TextBox {
        try XCTUnwrap(view.element(id: "t")?.textLayout as? TextBox)
    }

    private func alphaSum(_ image: CGImage, in rect: CGRect, scale: CGFloat) -> Int {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return 0 }
        let o = TextLayer.outset
        let x0 = max(0, Int(((rect.minX + o.width) * scale).rounded(.down)))
        let y0 = max(0, Int(((rect.minY + o.height) * scale).rounded(.down)))
        let x1 = min(image.width, Int(((rect.maxX + o.width) * scale).rounded(.up)))
        let y1 = min(image.height, Int(((rect.maxY + o.height) * scale).rounded(.up)))
        var sum = 0
        for y in y0 ..< max(y0, y1) {
            for x in x0 ..< max(x0, x1) { sum += Int(bytes[y * image.bytesPerRow + x * 4 + 3]) }
        }
        return sum
    }

    func testDefaultsStayInertAndKeepTheEstimatedCost() throws {
        let plain = try XCTUnwrap(layout())
        XCTAssertTrue(plain.spoilers.isEmpty)
        XCTAssertTrue(plain.emojis.isEmpty)
        XCTAssertNil(plain.decoration)
        XCTAssertNil(plain.spoilerColor)
        let rich = try XCTUnwrap(layout(spoilers: [(NSRange(location: 0, length: 6), CGRect(x: 0, y: 0, width: 40, height: 16))],
                                        decoration: LoomHostTextDecoration(bounds: .zero, cost: 100) { _, _, glyphs in glyphs() }))
        XCTAssertGreaterThan(rich.estimatedCost, plain.estimatedCost)
        let unsupported = try XCTUnwrap(layout(spoilers: [(NSRange(location: 0, length: 6), .zero)], spoilerColor: CGColor(gray: 0, alpha: 1), supported: false))
        XCTAssertTrue(unsupported.spoilers.isEmpty)
        XCTAssertNil(unsupported.spoilerColor)

        LoomHostText.shared.register("rich/plain", plain)
        let box = try textBox(try view("rich/plain", text: "Hidden words here"))
        XCTAssertTrue(box.spoilers.isEmpty)
        XCTAssertNil(box.hostSpoilerRects)
        XCTAssertNil(box.hostEmojiRects)
        XCTAssertNil(box.hostDecoration)
    }

    func testHostLineFillsDrawBeforeFollowingGlyphs() throws {
        typealias Fill = (rect: CGRect, color: CGColor)
        let text = NSAttributedString(string: "Overlapping glyphs", attributes: [.font: font, .foregroundColor: NSColor.black])
        let shaped = lines(text)
        let blank = CTLineCreateWithAttributedString(NSAttributedString(string: ""))
        let twoLines = [blank, shaped.lines[0]]
        let duplicatedOrigin = [shaped.origins[0], shaped.origins[0]]
        let fill: Fill = (CGRect(origin: CGPoint(x: -1, y: -1), size: shaped.size), CGColor(gray: 0.8, alpha: 1))

        func prepared(background: [Fill] = [], foreground: [Fill] = [], perLine: [[Fill]] = [], supported: Bool = true) -> LoomHostTextLayout? {
            LoomHostTextLayout(lines: twoLines, origins: duplicatedOrigin, size: shaped.size, lineHeight: shaped.lineHeight,
                               string: text, paletteIdentity: LoomTheme.light.identity, supported: supported,
                               fills: foreground, backgroundFills: background, lineFills: perLine)
        }

        func raster(_ suffix: String, _ layout: LoomHostTextLayout) throws -> Data {
            let key = "rich/line-fill/" + suffix
            LoomHostText.shared.register(key, layout)
            let box = try textBox(view(key, text: text.string))
            XCTAssertTrue(try XCTUnwrap(box.ink()).contains(fill.rect))
            let image = try XCTUnwrap(TextRasterizer.draw(box, color: CGColor(gray: 0, alpha: 1), size: shaped.size, scale: 2,
                                                        inset: Insets(), align: .start, space: CGColorSpace(name: CGColorSpace.sRGB)!))
            return try XCTUnwrap(image.dataProvider?.data) as Data
        }

        let beforeGlyphs = try XCTUnwrap(prepared(background: [fill]))
        let afterGlyphs = try XCTUnwrap(prepared(foreground: [fill]))
        let afterFirstLine = try XCTUnwrap(prepared(perLine: [[fill], []]))
        XCTAssertEqual(try raster("after-line", afterFirstLine), try raster("before-all", beforeGlyphs))
        XCTAssertNotEqual(try raster("after-line", afterFirstLine), try raster("after-all", afterGlyphs))
        XCTAssertGreaterThan(afterFirstLine.estimatedCost, beforeGlyphs.estimatedCost)
        XCTAssertNil(prepared(perLine: [[fill]]))
        XCTAssertTrue(try XCTUnwrap(prepared(perLine: [[fill]], supported: false)).lineFills.isEmpty)
    }

    func testExplicitHostSpoilerMaskClipsAgainstItsOwnBounds() throws {
        let text = "Hidden words"
        let region = CGRect(x: 0, y: 0, width: 52, height: 18)
        let mask = CGRect(x: 8, y: 0, width: 70, height: 18)
        let original = try XCTUnwrap(layout(text, spoilers: [(NSRange(location: 0, length: 6), region)]))
        let explicit = try XCTUnwrap(layout(text, spoilers: [(NSRange(location: 0, length: 6), region)], spoilerMaskBounds: mask))

        func raster(_ suffix: String, layout: LoomHostTextLayout) throws -> CGImage {
            let key = "rich/spoiler-mask/" + suffix
            LoomHostText.shared.register(key, layout)
            let box = try textBox(view(key, text: text))
            XCTAssertEqual(box.hostSpoilerMaskBounds, layout.spoilerMaskBounds)
            return try XCTUnwrap(TextRasterizer.draw(box, color: CGColor(gray: 0, alpha: 1), size: layout.size, scale: 2,
                                                    inset: Insets(), align: .start, space: CGColorSpace(name: CGColorSpace.sRGB)!))
        }

        let outerEdge = CGRect(x: 0, y: 0, width: 8, height: 18)
        XCTAssertEqual(alphaSum(try raster("default", layout: original), in: outerEdge, scale: 2), 0)
        XCTAssertGreaterThan(alphaSum(try raster("explicit", layout: explicit), in: outerEdge, scale: 2), 0)
        XCTAssertNil(try XCTUnwrap(layout(text, supported: false, spoilerMaskBounds: mask)).spoilerMaskBounds)
    }

    func testLiveConcealedSpoilerPaintStaysBehindRetainedDust() throws {
        let rect = CGRect(x: 0, y: 0, width: 48, height: 18)
        let spoilers = [(NSRange(location: 0, length: 6), rect)]
        let ordinary = try XCTUnwrap(layout(spoilers: spoilers))
        let decoration = LoomHostTextDecoration(bounds: .zero, drawsLiveWithConcealedSpoilers: true) { _, _, glyphs in glyphs() }
        var reveals = 0
        let live = try XCTUnwrap(layout(spoilers: spoilers, decoration: decoration, onSpoilerReveal: { reveals += 1 }))
        LoomHostText.shared.register("rich/bitmap-spoiler", ordinary)
        LoomHostText.shared.register("rich/live-spoiler", live)
        let mounted = try view("rich/bitmap-spoiler", text: "Hidden words here")
        let layer = try XCTUnwrap(mounted.element(id: "t")?.renderObject as? TextLayer)
        let dust = try XCTUnwrap(layer.sublayers?.first { $0 is CAEmitterLayer })
        XCTAssertNil(layer.sublayers?.first { $0 is LiveTextLayer })
        let span: LoomRecord = ["text": .string("Hidden words here"), "host": .string("rich/live-spoiler")]
        mounted.runtime.set("message", .list([.record(span)]))
        mounted.updateNow()
        XCTAssertTrue(mounted.element(id: "t")?.renderObject === layer)
        let sublayers = try XCTUnwrap(layer.sublayers)
        let liveIndex = try XCTUnwrap(sublayers.firstIndex { $0 is LiveTextLayer })
        let dustIndex = try XCTUnwrap(sublayers.firstIndex { $0 === dust })
        XCTAssertLessThan(liveIndex, dustIndex)
        XCTAssertEqual(reveals, 0)
        layer.reveal()
        layer.reveal()
        XCTAssertEqual(reveals, 1)
        layer.refresh()
        XCTAssertNil(layer.sublayers?.first { $0 is LiveTextLayer })
    }

    func testHostSpoilerRevealUsesTheScrolledTextPosition() throws {
        let text = "Hidden words here"
        let rect = CGRect(x: 0, y: 0, width: 44, height: 14)
        var revealed = 0
        let host = try XCTUnwrap(layout(text, spoilers: [(NSRange(location: 0, length: 6), rect)], onSpoilerReveal: { revealed += 1 }))
        let id = "rich/scrolled-spoiler"
        LoomHostText.shared.register(id, host)
        let document = try LoomCompiler.compile("""
        state message = []
        ZStack(alignment: .topLeading) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    Rect().frame(width: 150, height: 16)
                    Text(spans: message).font(size: 13).id("t")
                }
            }.frame(width: 100, height: 32).clip().id("strip")
        }
        """)
        let span: LoomRecord = ["text": .string(text), "host": .string(id)]
        let view = LoomView(document: document, theme: .light, initialState: ["message": .list([.record(span)])],
                            frame: CGRect(x: 0, y: 0, width: 300, height: 120), trust: .app, rendersInitially: false)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()

        let strip = try XCTUnwrap(view.element(id: "strip"))
        let content = try XCTUnwrap(view.element(id: "t"))
        let frame = view.frameInRoot(content)
        XCTAssertNil(view.spoiler(at: CGPoint(x: frame.minX + rect.midX, y: frame.minY + rect.midY)), "text=\(frame), strip=\(view.frameInRoot(strip)), contentWidth=\(strip.contentSize.width), offset=\(strip.scrollOffset)")
        view.scroll(strip, byX: 120)
        let visible = view.frameInRoot(content)
        let point = CGPoint(x: visible.minX + rect.midX, y: visible.minY + rect.midY)
        XCTAssertNotNil(view.spoiler(at: point), "text=\(visible), point=\(point), offset=\(strip.scrollOffset)")

        let location = view.convert(point, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
        XCTAssertEqual(revealed, 1)
        XCTAssertNil(view.spoiler(at: point))
    }

    func testHostSpoilersUseTheRegisteredRectsAndHideTheGlyphsUntilShown() throws {
        let rect = CGRect(x: 0, y: 0, width: 48, height: 18)
        let host = try XCTUnwrap(layout(spoilers: [(NSRange(location: 0, length: 6), rect)], spoilerColor: CGColor(red: 1, green: 0, blue: 0, alpha: 1)))
        LoomHostText.shared.register("rich/spoiler", host)
        let box = try textBox(try view("rich/spoiler", text: "Hidden words here"))
        XCTAssertEqual(box.spoilers, [NSRange(location: 0, length: 6)])
        XCTAssertEqual(box.spoilerRects(), [rect])
        XCTAssertEqual(box.hostSpoilerColor, CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        XCTAssertTrue(box.spoiler(at: CGPoint(x: 10, y: 8)))

        let size = CGSize(width: host.size.width, height: host.size.height)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let color = CGColor(gray: 0, alpha: 1)
        let hidden = try XCTUnwrap(TextRasterizer.draw(box, color: color, size: size, scale: 1, inset: Insets(), align: .start, space: space, spoiler: .hidden))
        let shown = try XCTUnwrap(TextRasterizer.draw(box, color: color, size: size, scale: 1, inset: Insets(), align: .start, space: space, spoiler: .shown))
        let only = try XCTUnwrap(TextRasterizer.draw(box, color: color, size: size, scale: 1, inset: Insets(), align: .start, space: space, spoiler: .only))
        XCTAssertEqual(alphaSum(hidden, in: rect, scale: 1), 0)
        XCTAssertGreaterThan(alphaSum(shown, in: rect, scale: 1), 0)
        XCTAssertGreaterThan(alphaSum(only, in: rect, scale: 1), 0)
        let tail = CGRect(x: rect.maxX + 2, y: 0, width: size.width - rect.maxX - 2, height: size.height)
        XCTAssertGreaterThan(alphaSum(hidden, in: tail, scale: 1), 0)
        XCTAssertEqual(alphaSum(only, in: tail, scale: 1), 0)
    }

    func testHostTextSelectionClippingClearsGlyphsWithTheSelection() throws {
        let text = "Hidden words here"
        let decoration = LoomHostTextDecoration(bounds: .zero, clipsGlyphsToSelection: true) { _, _, glyphs in glyphs() }
        let host = try XCTUnwrap(layout(text, decoration: decoration))
        LoomHostText.shared.register("rich/clipped-selection", host)
        let mounted = try view("rich/clipped-selection", text: text)
        let element = try XCTUnwrap(mounted.element(id: "t"))
        let layer = try XCTUnwrap(element.renderObject as? TextLayer)
        let box = try textBox(mounted)
        let range = NSRange(location: 0, length: 6)
        let clip = try XCTUnwrap(box.selectionRects(range).first)
        let bounds = CGRect(origin: .zero, size: host.size)
        let tail = CGRect(x: clip.maxX + 2, y: 0, width: bounds.width - clip.maxX - 2, height: bounds.height)

        let image = try XCTUnwrap(TextRasterizer.draw(box, color: NSColor.black.cgColor, size: host.size, scale: 2,
                                                     inset: Insets(), align: .start, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                     selection: (range, NSColor.clear.cgColor)))
        XCTAssertGreaterThan(alphaSum(image, in: clip, scale: 2), 0)
        XCTAssertEqual(alphaSum(image, in: tail, scale: 2), 0)

        let initial = try XCTUnwrap(layer.image) as! CGImage
        XCTAssertEqual(alphaSum(initial, in: bounds, scale: layer.contentsScale), 0)
        mounted.setTextSelection(element, range)
        let selected = try XCTUnwrap(layer.image) as! CGImage
        XCTAssertGreaterThan(alphaSum(selected, in: clip, scale: layer.contentsScale), 0)
        mounted.clearTextSelection()
        let cleared = try XCTUnwrap(layer.image) as! CGImage
        XCTAssertEqual(alphaSum(cleared, in: bounds, scale: layer.contentsScale), 0)
    }

    func testDecorationWrapsTheGlyphPassAndWidensTheInk() throws {
        final class Calls { var passes: [LoomHostTextDecoration.Pass] = [] }
        let calls = Calls()
        let bounds = CGRect(x: -4, y: -2, width: 220, height: 30)
        let decoration = LoomHostTextDecoration(bounds: bounds) { ctx, pass, glyphs in
            calls.passes.append(pass)
            if pass == .full {
                ctx.setFillColor(CGColor(gray: 0.5, alpha: 0.5))
                ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
            }
            glyphs()
        }
        let host = try XCTUnwrap(layout(spoilers: [(NSRange(location: 0, length: 6), CGRect(x: 0, y: 0, width: 48, height: 18))], decoration: decoration))
        LoomHostText.shared.register("rich/decoration", host)
        let hostBox = try textBox(try view("rich/decoration", text: "Hidden words here"))
        XCTAssertNotNil(hostBox.hostDecoration)
        let ink = try XCTUnwrap(hostBox.ink())
        XCTAssertTrue(ink.contains(bounds))

        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        calls.passes.removeAll()
        _ = TextRasterizer.draw(hostBox, color: CGColor(gray: 0, alpha: 1), size: host.size, scale: 1, inset: Insets(), align: .start, space: space, spoiler: .hidden)
        _ = TextRasterizer.draw(hostBox, color: CGColor(gray: 0, alpha: 1), size: host.size, scale: 1, inset: Insets(), align: .start, space: space, spoiler: .only)
        XCTAssertEqual(calls.passes, [.full, .glyphsOnly])

        let decorated = try XCTUnwrap(layout("Decorated only", decoration: decoration))
        LoomHostText.shared.register("rich/decorated", decorated)
        let decoratedBox = try textBox(try view("rich/decorated", text: "Decorated only"))
        XCTAssertTrue(decoratedBox.spoilers.isEmpty)
        XCTAssertNotNil(decoratedBox.hostDecoration)
        XCTAssertNil(LoomLetters(box: decoratedBox, color: CGColor(gray: 0, alpha: 1), bounds: CGRect(origin: .zero, size: decorated.size), scale: 2,
                                 inset: Insets(), align: .start, space: space))
    }

    func testDecoratedBoxesRasterOnTheCallingThreadEvenWhenAsyncIsRequested() throws {
        let decoration = LoomHostTextDecoration(bounds: .zero) { _, _, glyphs in glyphs() }
        let host = try XCTUnwrap(layout("Main thread only", decoration: decoration))
        LoomHostText.shared.register("rich/main", host)
        let box = try textBox(try view("rich/main", text: "Main thread only"))
        XCTAssertTrue(box.rastersOnMain)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let plan = TextRasterizer.plan(box, color: CGColor(gray: 0, alpha: 1), size: host.size, scale: 1, inset: Insets(), align: .start, space: space)
        var delivered = false
        TextRasterizer.shared.miss(plan, box: box, color: CGColor(gray: 0, alpha: 1), scale: 1, async: true) { image in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertNotNil(image)
            delivered = true
        }
        XCTAssertTrue(delivered)
    }

    func testHostEmojiUseTheRegisteredRects() throws {
        let rect = CGRect(x: 10, y: 1, width: 20, height: 20)
        let host = try XCTUnwrap(layout("Hi 🤡 there", emojis: [(NSRange(location: 3, length: 2), "chathost:e:1", rect)]))
        LoomHostText.shared.register("rich/emoji", host)
        let box = try textBox(try view("rich/emoji", text: "Hi 🤡 there"))
        XCTAssertEqual(box.emojis.map { $0.id }, ["chathost:e:1"])
        XCTAssertEqual(box.emojiRects().map { $0.rect }, [rect])
        XCTAssertEqual(box.hostEmojiRects, [rect])
    }
}
