import AppKit
import CoreText
import LoomCore

enum PickerEmojiRaster {
    static let size = CGSize(width: 30, height: 33)

    private static let verifiedFont: CTFont? = {
        let text = NSAttributedString(string: "😀", attributes: [.font: NSFont.systemFont(ofSize: 26)])
        let line = CTLineCreateWithAttributedString(text)
        guard let run = (CTLineGetGlyphRuns(line) as? [CTRun])?.first,
              let font = font(of: run) else { return nil }
        guard CTFontCopyPostScriptName(font) as String == ".AppleColorEmojiUI",
              CTFontCopyName(font, kCTFontVersionNameKey) as String? == "22.0d3e2",
              CTFontGetGlyphCount(font) == 3844 else { return nil }
        return font
    }()

    private static func font(of run: CTRun) -> CTFont? {
        guard let value = CFDictionaryGetValue(CTRunGetAttributes(run), Unmanaged.passUnretained(kCTFontAttributeName).toOpaque()) else { return nil }
        return unsafeBitCast(value, to: CTFont.self)
    }

    static func raster(_ box: TextBox, color: CGColor, scale: CGFloat, inset: Insets, width: Int, height: Int, space: CGColorSpace) -> CGImage? {
        guard box.key.font.size == 26, box.size == size,
              scale == 1 || scale == 2, inset == Insets(), box.key.host == nil,
              box.key.spans.isNull, box.key.markdown.isEmpty, !box.key.underline, !box.key.strike,
              box.backgrounds.isEmpty, box.images.isEmpty, box.spoilers.isEmpty, box.quotes.isEmpty,
              box.legacyStrikes.isEmpty, box.inks.isEmpty, !box.key.smooth, box.lines.count == 1, box.origins.first == CGPoint(x: 0, y: 24),
              !box.truncated, box.key.text.count == 1, let verifiedFont else { return nil }

        let runs = CTLineGetGlyphRuns(box.lines[0])
        guard CFArrayGetCount(runs) == 1 else { return nil }
        let run = unsafeBitCast(CFArrayGetValueAtIndex(runs, 0), to: CTRun.self)
        let count = CTRunGetGlyphCount(run)
        guard (1 ... 2).contains(count), CTRunGetTextMatrix(run).isIdentity,
              let font = font(of: run), CFEqual(font, verifiedFont) else { return nil }
        return withUnsafeTemporaryAllocation(of: CGGlyph.self, capacity: count) { glyphs in
            withUnsafeTemporaryAllocation(of: CGPoint.self, capacity: count) { positions in
                let range = CFRange(location: 0, length: count)
                CTRunGetGlyphs(run, range, glyphs.baseAddress!)
                CTRunGetPositions(run, range, positions.baseAddress!)
                for index in 0 ..< count {
                    guard (136 ... 3843).contains(glyphs[index]), positions[index] == .zero else { return nil }
                }
                let dx = scale == 2 ? 2 : 1
                let dy = scale == 2 ? 5 : 2
                guard let bitmap = LoomBitmap(width: width - 2 * dx, height: height - 2 * dy, space: space) else { return nil }
                let ctx = bitmap.context
                let outset = TextLayer.outset
                ctx.translateBy(x: outset.width * scale - CGFloat(dx), y: CGFloat(height - dy) - outset.height * scale)
                ctx.scaleBy(x: scale, y: -scale)
                ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                ctx.textPosition = box.origins[0]
                ctx.setFillColor(color)
                CTFontDrawGlyphs(font, glyphs.baseAddress!, positions.baseAddress!, count, ctx)
                return bitmap.makeImage()
            }
        }
    }
}
