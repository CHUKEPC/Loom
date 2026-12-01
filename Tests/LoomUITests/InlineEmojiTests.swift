import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class EmojiSource: LoomImageSource {
    var live = 0
    var names: [String] = []
    var sizes: [CGSize] = []
    func handles(_ name: String) -> Bool { name.hasPrefix("emoji:") }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        live += 1
        names.append(name)
        sizes.append(size)
        let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        update(ctx.makeImage(), false)
        return LoomImageRequest(cancel: { [weak self] in self?.live -= 1 })
    }
}

private final class TestInlineMedia: LoomInlineMedia {
    let layer = CALayer()
    let id: String
    let tint: CGColor
    var playable: [Bool] = []
    weak var view: NSView?
    static var live = 0
    init(id: String, tint: CGColor) {
        self.id = id
        self.tint = tint
        TestInlineMedia.live += 1
    }
    deinit { TestInlineMedia.live -= 1 }
    func setPlayable(_ playable: Bool) { self.playable.append(playable) }
    func hosted(in view: NSView?) { self.view = view }
}

private final class MediaSource: LoomImageSource {
    var made: [TestInlineMedia] = []
    var names: [String] = []
    func handles(_ name: String) -> Bool { name.hasPrefix("emoji:") }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        names.append(name)
        return nil
    }
    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        guard id.hasPrefix("lottie:") else { return nil }
        let media = TestInlineMedia(id: id, tint: tint)
        made.append(media)
        return media
    }
}

final class InlineEmojiTests: XCTestCase {
    func render(_ source: String, images: LoomImageSource) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 200), images: images)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    func text(_ view: LoomView) -> Element? {
        var out: Element?
        view.runtime.root.forEachDescendant { if $0.kind == .text, out == nil { out = $0 } }
        return out
    }

    func testEmojiSpanCompilesAndParses() throws {
        let doc = try LoomCompiler.compile("Text { Span(\"a \"); Span(\"👍\").emoji(\"42\") }")
        let spans = doc.nodes.lazy.compactMap { $0.props.first { $0.key == .spans }?.value }.first
        guard case let .constant(list)? = spans else { return XCTFail("spans fold") }
        XCTAssertTrue(LoomSpans.hasEmoji(list))
        let rich = LoomSpans.parse(list)
        XCTAssertEqual(rich.emojis.map { $0.id }, ["42"])
        XCTAssertEqual(rich.emojis.first?.range, NSRange(location: 2, length: 2))
        XCTAssertThrowsError(try LoomCompiler.compile("Text { Span(\"👍\").emoji() }"))
    }

    func testEmojiLayersFollowEmbeddedItemGeometryAndEndWithTheView() throws {
        let source = EmojiSource()
        weak var weakView: LoomView?
        try autoreleasepool {
            let (view, window) = try render("state s = 1\nVStack { Text { Span(\"Great \"); Span(\"👍\").emoji(\"1\"); Span(\" and \"); Span(\"🎉\").emoji(\"\\(s)\") }.padding(leading: 10) }", images: source)
            let e = try XCTUnwrap(text(view))
            XCTAssertFalse(Flattener.isFlattenable(e))
            let box = try XCTUnwrap(e.textLayout as? TextBox)
            let rects = box.emojiRects()
            XCTAssertEqual(rects.count, 2)
            for r in rects {
                XCTAssertEqual(Int(r.rect.width - 4) % 2, 0, "embedded width is even")
                XCTAssertEqual(r.rect.minX, floor(r.rect.minX))
            }
            let layer = try XCTUnwrap(e.renderObject as? TextLayer)
            let images = (layer.sublayers ?? []).filter { $0.contents != nil }
            XCTAssertEqual(images.count, 2)
            XCTAssertEqual(images[0].frame.minX, rects[0].rect.minX + 10, accuracy: 0.001)
            XCTAssertEqual(source.names, ["emoji:1", "emoji:1"])
            XCTAssertEqual(source.sizes.first, rects[0].rect.size)
            XCTAssertEqual(source.live, 2)
            view.runtime.set("s", .int(7))
            view.updateNow()
            XCTAssertEqual(source.names.last, "emoji:7")
            XCTAssertEqual(source.live, 2, "the replaced request is cancelled")
            weakView = view
            window.contentView = nil
            window.close()
        }
        let end = Date().addingTimeInterval(0.5)
        while Date() < end, weakView != nil || source.live > 0 { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertNil(weakView)
        XCTAssertEqual(source.live, 0, "every emoji request ends with its view")
    }

    func testImageSpanKernsThePlaceholderAndDrawsTheImageInTheTextBitmap() throws {
        let ctx = CGContext(data: nil, width: 22, height: 26, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 26))
        ctx.fill(CGRect(x: 0, y: 18, width: 22, height: 8))
        ctx.fill(CGRect(x: 0, y: 10, width: 15, height: 4))
        let icon = ctx.makeImage()!
        var theme = LoomTheme.light
        theme.images = { $0 == "icon.x" ? icon : nil }
        let doc = try Document(data: LoomCompiler.compile("VStack { Text { Span(\"Click \"); Span(\"#\").image(\"icon.x\"); Span(\" here\") }; Text(\"Click # here\") }").encoded())
        XCTAssertThrowsError(try LoomCompiler.compile("Text { Span(\"#\").image() }"))
        let view = LoomView(document: doc, context: LoomUIContext(theme: theme, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        view.updateNow()
        var texts: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .text { texts.append($0) } }
        XCTAssertEqual(texts.count, 2)
        XCTAssertTrue(Flattener.isFlattenable(texts[0]) == Flattener.isFlattenable(texts[1]), "an image span keeps the text flattenable")
        let box = try XCTUnwrap(texts[0].textLayout as? TextBox)
        let plain = try XCTUnwrap(texts[1].textLayout as? TextBox)
        let placeholder = CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: "#", attributes: [.font: LoomTheme.light.font(texts[1].effectiveFont)])), nil, nil, nil))
        XCTAssertEqual(box.size.width, ceil(CGFloat(CTLineGetTypographicBounds(plain.lines[0], nil, nil, nil)) + 11 - placeholder), accuracy: 1)
        let rect = try XCTUnwrap(box.embeddedRects([NSRange(location: 6, length: 1)]).first ?? nil)
        let image = try XCTUnwrap(TextRasterizer.draw(box, color: CGColor(gray: 0, alpha: 1), size: box.size, scale: 2, inset: Insets(), align: .start, space: LoomRasterSpace.sRGB))
        let data = try XCTUnwrap(image.dataProvider?.data as Data?)
        let o = TextLayer.outset
        func pixel(_ x: CGFloat, _ y: CGFloat) -> (UInt8, UInt8) {
            let px = Int((x + o.width) * 2), py = Int((y + o.height) * 2)
            let i = py * image.bytesPerRow + px * 4
            return (data[i + 2], data[i + 1])
        }
        let top = pixel(rect.midX + 3, rect.midY - 3)
        let bottom = pixel(rect.midX + 3, rect.midY + 4)
        XCTAssertEqual(top.0, 255, "the F's top arm is above the baseline")
        XCTAssertEqual(top.1, 0)
        XCTAssertEqual(bottom.0, 0, "the F has no bottom arm")
    }

    func testInlineMediaReplacesTheImageSlotAndNumericIdsStayImages() throws {
        let source = MediaSource()
        weak var weakView: LoomView?
        try autoreleasepool {
            let (view, window) = try render("state c = \"text\"\nVStack { Text { Span(\"What \"); Span(\"🤡\").emoji(\"lottie:ton_logo\"); Span(\" and \"); Span(\"👍\").emoji(\"5\") }.color(c).padding(leading: 10) }", images: source)
            let e = try XCTUnwrap(text(view))
            let box = try XCTUnwrap(e.textLayout as? TextBox)
            let rects = box.emojiRects()
            XCTAssertEqual(rects.count, 2)
            let layer = try XCTUnwrap(e.renderObject as? TextLayer)
            XCTAssertEqual(source.made.count, 1)
            let media = try XCTUnwrap(source.made.first)
            XCTAssertEqual(media.id, "lottie:ton_logo")
            XCTAssertTrue(media.layer.superlayer === layer)
            XCTAssertTrue(media.view === view)
            XCTAssertEqual(media.layer.frame.minX, rects[0].rect.minX + 10, accuracy: 0.001)
            XCTAssertEqual(media.layer.frame.size, rects[0].rect.size)
            XCTAssertEqual(source.names, ["emoji:5"], "only the numeric id goes to the image loader")
            XCTAssertTrue(layer.hasInlineMedia)
            XCTAssertEqual(media.playable, [], "a window that is not key never starts playback")
            view.renderer.updateInlinePlayback(visible: view.bounds)
            XCTAssertEqual(media.playable, [true])
            view.renderer.updateInlinePlayback(visible: view.bounds)
            XCTAssertEqual(media.playable, [true], "unchanged playback is not re-applied")
            view.renderer.updateInlinePlayback(visible: CGRect(x: 0, y: 150, width: 400, height: 50))
            XCTAssertEqual(media.playable, [true, false], "a slot outside the visible rect pauses")
            view.renderer.updateInlinePlayback(visible: view.bounds)
            view.runtime.set("c", .string("accent"))
            view.updateNow()
            XCTAssertEqual(source.made.count, 2, "a new tint makes a new media")
            XCTAssertEqual(media.playable, [true, false, true, false], "the replaced media is paused")
            XCTAssertNil(media.layer.superlayer)
            XCTAssertNil(media.view)
            weakView = view
            window.contentView = nil
            window.close()
        }
        let end = Date().addingTimeInterval(0.5)
        while Date() < end, weakView != nil || TestInlineMedia.live > 0 { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        source.made.removeAll()
        XCTAssertNil(weakView)
        XCTAssertEqual(TestInlineMedia.live, 0, "inline media ends with its view")
    }

    func testPlaybackFollowsTheViewOnceItGetsItsFrame() throws {
        let source = MediaSource()
        let doc = try Document(data: LoomCompiler.compile("VStack { Text { Span(\"a \"); Span(\"🤡\").emoji(\"lottie:x\") } }").encoded())
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: .zero, images: source)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        window.contentView?.addSubview(view)
        defer { window.contentView = nil; window.close() }
        view.updateNow()
        view.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        view.updateNow()
        XCTAssertTrue(view.inlinePlaybackScheduled, "an update with inline media schedules a playback check")
        let deadline = Date().addingTimeInterval(5)
        while view.inlinePlaybackScheduled && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
        XCTAssertFalse(view.inlinePlaybackScheduled)
    }

    func testHostedInlineMediaTintDoesNotChangeTextAndUpdatesAfterRegistration() throws {
        let source = MediaSource()
        let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
        let id = "host tint"
        let text = NSAttributedString(string: "A X", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.systemPurple])
        let measured = try XCTUnwrap(TextSystem.shapeAttributedText(text, maxWidth: 120, alignment: .leading, lineLimit: 1))
        let marker = (range: NSRange(location: 2, length: 1), id: "lottie:x", rect: CGRect(x: 12, y: 1, width: 12, height: 12))
        let explicit = NSColor.systemGreen.cgColor
        let theme = LoomTheme.light
        let document = try LoomCompiler.compile("""
        state label = [["text": ""]]
        ZStack { Text(spans: label).color("accent").frame(width: 120).id("hosted") }
        """)

        func register(_ tint: CGColor?) throws -> Value {
            let layout = try XCTUnwrap(LoomHostTextLayout(lines: measured.lines, origins: measured.origins, size: measured.size,
                lineHeight: measured.lineHeight, string: text, paletteIdentity: 0, supported: true, emojis: [marker], inlineMediaTint: tint))
            let generation = registry.register(id, layout.withFixedColors())
            return .list([.record(["text": .string(text.string), "host": .string(id), "gen": .int(Int(generation))])])
        }

        let view = LoomView(document: document, theme: theme, initialState: ["label": try register(explicit)],
                            frame: CGRect(x: 0, y: 0, width: 150, height: 40), images: source, trust: .app, hostTextRegistry: registry)
        view.updateNow()
        let element = try XCTUnwrap(view.element(id: "hosted"))
        let explicitBox = try XCTUnwrap(element.textLayout as? TextBox)
        XCTAssertEqual(explicitBox.hostInlineMediaTint, explicit)
        XCTAssertEqual(source.made.last?.tint, explicit)

        view.runtime.set("label", try register(nil))
        view.updateNow()
        let defaultBox = try XCTUnwrap(element.textLayout as? TextBox)
        XCTAssertNil(defaultBox.hostInlineMediaTint)
        XCTAssertEqual(source.made.map(\.tint), [explicit, try XCTUnwrap(theme.colors["accent"])])
        XCTAssertEqual(defaultBox.origins, explicitBox.origins)
        XCTAssertEqual(defaultBox.size, explicitBox.size)
        XCTAssertTrue(defaultBox.lines.first === explicitBox.lines.first)
    }

    func testTextWithoutInlineMediaRegistersNothing() throws {
        let source = MediaSource()
        let (view, window) = try render("VStack { Text { Span(\"Great \"); Span(\"👍\").emoji(\"1\") } }", images: source)
        defer { window.contentView = nil; window.close() }
        XCTAssertEqual(view.renderer.inlineMediaLayers.count, 0)
        XCTAssertEqual(source.made.count, 0)
    }
}
