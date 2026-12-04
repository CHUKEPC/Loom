import AppKit
import CoreText
import LoomCore

class HostTextIdentity: NSObject {
    let id: String
    let generation: UInt64
    let paletteIdentity: Int
    let filterID: AnyHashable?
    let smooth: Bool
    let font: FontSpec

    init(id: String, generation: UInt64, paletteIdentity: Int, filterID: AnyHashable?, smooth: Bool, font: FontSpec) {
        self.id = id
        self.generation = generation
        self.paletteIdentity = paletteIdentity
        self.filterID = filterID
        self.smooth = smooth
        self.font = font
    }

    override var hash: Int {
        var hasher = Hasher()
        hasher.combine(id)
        hasher.combine(generation)
        hasher.combine(paletteIdentity)
        hasher.combine(filterID)
        hasher.combine(smooth)
        hasher.combine(font)
        return hasher.finalize()
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? HostTextIdentity else { return false }
        return matchesRegistration(id: other.id, generation: other.generation, paletteIdentity: other.paletteIdentity, filterID: other.filterID)
            && smooth == other.smooth && font == other.font
    }

    func matchesRegistration(id: String, generation: UInt64, paletteIdentity: Int, filterID: AnyHashable?) -> Bool {
        self.id == id && self.generation == generation && self.paletteIdentity == paletteIdentity && self.filterID == filterID
    }
}

final class RegisteredHostTextIdentity: HostTextIdentity {
    var raster: (key: TextRasterizer.Key, image: CGImage)?
}

public struct TextKey: Hashable {
    var text: String
    var font: FontSpec
    var lineLimit: Int
    var align: Align
    var strike: Bool
    var underline: Bool
    var markdown: String = ""
    var ink: ColorRef? = nil
    var boldInk: ColorRef? = nil
    var spans: Value = .null
    var linkWeight: String = ""
    var truncation: UInt8 = 0
    var smooth: Bool = false
    var host: HostTextIdentity? = nil
    var legacyStrike = false
    var firstLineIndent: CGFloat = 0
    var hostFallback = false
    var naturalAlignment = false
    var secret = false

    static let balance: UInt8 = 3
    var truncates: Bool { truncation == 1 || truncation == 2 }

    public func hash(into h: inout Hasher) {
        if spans.isNull {
            h.combine(text)
        } else {
            h.combine(spans)
        }
        h.combine(font.size)
        h.combine(lineLimit)
        if firstLineIndent > 0 { h.combine(firstLineIndent) }
        if let host { h.combine(host) }
        if naturalAlignment { h.combine(naturalAlignment) }
    }
}

final class LoomGlyphInk {
    private struct Slot {
        var glyph: UInt32 = .max
        var minX: Float = 0
        var minY: Float = 0
        var maxX: Float = 0
        var maxY: Float = 0
    }

    static let shared = LoomGlyphInk()
    private static let slots = 256
    private static let fontLimit = 64
    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()
    private var tables: [ObjectIdentifier: (font: CTFont, slots: UnsafeMutablePointer<Slot>)] = [:]

    func purge() {
        os_unfair_lock_lock(lock)
        for t in tables.values { t.slots.deallocate() }
        tables.removeAll()
        os_unfair_lock_unlock(lock)
    }

    private func table(_ font: CTFont) -> UnsafeMutablePointer<Slot> {
        let id = ObjectIdentifier(font)
        if let t = tables[id] { return t.slots }
        if tables.count >= LoomGlyphInk.fontLimit {
            for t in tables.values { t.slots.deallocate() }
            tables.removeAll()
        }
        let p = UnsafeMutablePointer<Slot>.allocate(capacity: LoomGlyphInk.slots)
        p.initialize(repeating: Slot(), count: LoomGlyphInk.slots)
        tables[id] = (font, p)
        return p
    }

    func bounds(_ line: CTLine, into b: inout (minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat)) -> Bool {
        let runs = CTLineGetGlyphRuns(line)
        let fontKey = Unmanaged.passUnretained(kCTFontAttributeName).toOpaque()
        for r in 0..<CFArrayGetCount(runs) {
            let run = unsafeBitCast(CFArrayGetValueAtIndex(runs, r), to: CTRun.self)
            let n = CTRunGetGlyphCount(run)
            guard n > 0 else { continue }
            guard let value = CFDictionaryGetValue(CTRunGetAttributes(run), fontKey) else { return false }
            let font = unsafeBitCast(value, to: CTFont.self)
            if CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) { return false }
            withUnsafeTemporaryAllocation(of: CGGlyph.self, capacity: n) { gbuf in
                withUnsafeTemporaryAllocation(of: CGPoint.self, capacity: n) { pbuf in
                    let glyphs: UnsafePointer<CGGlyph>
                    if let p = CTRunGetGlyphsPtr(run) { glyphs = p } else {
                        CTRunGetGlyphs(run, CFRange(location: 0, length: n), gbuf.baseAddress!)
                        glyphs = UnsafePointer(gbuf.baseAddress!)
                    }
                    let positions: UnsafePointer<CGPoint>
                    if let p = CTRunGetPositionsPtr(run) { positions = p } else {
                        CTRunGetPositions(run, CFRange(location: 0, length: n), pbuf.baseAddress!)
                        positions = UnsafePointer(pbuf.baseAddress!)
                    }
                    os_unfair_lock_lock(lock)
                    let t = table(font)
                    for k in 0..<n {
                        var g = glyphs[k]
                        let i = Int(g) & (LoomGlyphInk.slots - 1)
                        if t[i].glyph != UInt32(g) {
                            var rect = CGRect.zero
                            CTFontGetBoundingRectsForGlyphs(font, .default, &g, &rect, 1)
                            t[i] = rect.isEmpty ? Slot(glyph: UInt32(g), minX: 1, minY: 1, maxX: 0, maxY: 0) : Slot(glyph: UInt32(g), minX: Float(rect.minX), minY: Float(rect.minY), maxX: Float(rect.maxX), maxY: Float(rect.maxY))
                        }
                        let s = t[i]
                        guard s.maxX >= s.minX else { continue }
                        let x = positions[k].x, y = positions[k].y
                        b.minX = min(b.minX, x + CGFloat(s.minX))
                        b.maxX = max(b.maxX, x + CGFloat(s.maxX))
                        b.minY = min(b.minY, y + CGFloat(s.minY))
                        b.maxY = max(b.maxY, y + CGFloat(s.maxY))
                    }
                    os_unfair_lock_unlock(lock)
                }
            }
        }
        return true
    }
}

struct TextInk: Equatable {
    let ref: ColorRef?
    let fallback: String
}

final class TextBox {
    private static let serialLock = NSLock()
    private static var nextSerial: UInt64 = 0
    let serial: UInt64 = {
        TextBox.serialLock.lock()
        defer { TextBox.serialLock.unlock() }
        TextBox.nextSerial &+= 1
        return TextBox.nextSerial
    }()
    let key: TextKey
    let checksHostRegistration: Bool
    let width: CGFloat
    let lines: [CTLine]
    let origins: [CGPoint]
    let size: CGSize
    var links: [(range: NSRange, target: String)] = []
    var backgrounds: [(range: NSRange, color: CGColor, ascent: CGFloat, descent: CGFloat, badge: Bool, block: Bool, pad: CGFloat)] = []
    var string: NSString = ""
    var lineHeight: CGFloat = 0
    var spoilers: [NSRange] = []
    var emojis: [(range: NSRange, id: String)] = []
    var images: [(range: NSRange, image: CGImage)] = []
    var imageScale: CGFloat = 2
    var inks: [TextInk] = []
    var backgroundInks: [ColorRef] = []
    var imageNames: [String] = []
    var paletteIdentity = 0
    private(set) var inkColors: [CGColor]?
    private(set) var inkVersion = 0
    var hasStrike = false
    var legacyStrikes: [LoomLegacyStrike] = []
    var hiddenBackground = false
    var quotes: [TextQuote] = []
    var backgroundFills: [(rect: CGRect, color: CGColor)] = []
    var fills: [(rect: CGRect, color: CGColor)] = []
    var hostLineFills: [[(rect: CGRect, color: CGColor)]] = []
    var hostContentFilter: LoomHostTextContentFilter?
    var hostSpoilerRects: [CGRect]?
    var hostSpoilerReveal: (() -> Void)?
    var hostSpoilerColor: CGColor?
    var hostSpoilerMaskBounds: CGRect?
    var hostEmojiRects: [CGRect]?
    var hostInlineMediaTint: CGColor?
    var hostDecoration: LoomHostTextDecoration?
    var hostRollSource: NSAttributedString?
    var rastersOnMain: Bool { hostDecoration != nil }

    static let inkKey = NSAttributedString.Key("LoomInk")

    var themed: Bool { !inks.isEmpty || !backgroundInks.isEmpty || !imageNames.isEmpty || hiddenBackground || !quotes.isEmpty }

    var recolorable: Bool { ((!hasStrike && !usesNativeFont) || inks.isEmpty) && !hiddenBackground && quotes.isEmpty }

    func recolor(_ theme: LoomTheme) {
        guard paletteIdentity != theme.identity else { return }
        paletteIdentity = theme.identity
        guard themed else { return }
        if !inks.isEmpty { inkColors = inks.map { theme.color($0.ref, default: $0.fallback) } }
        if !backgroundInks.isEmpty {
            for i in 0..<min(backgrounds.count, backgroundInks.count) {
                backgrounds[i].color = theme.colorOrNil(backgroundInks[i]) ?? backgrounds[i].color
            }
        }
        if !imageNames.isEmpty {
            for i in 0..<min(images.count, imageNames.count) {
                if let image = theme.images?(imageNames[i]) { images[i].image = image }
            }
        }
        inkVersion &+= 1
        inkResolved = false
    }

    func runInk(_ attributes: NSDictionary) -> CGColor? {
        if let colors = inkColors, let i = attributes[TextBox.inkKey.rawValue as NSString] as? Int, i < colors.count { return colors[i] }
        guard let value = attributes[NSAttributedString.Key.foregroundColor.rawValue as NSString] ?? attributes[kCTForegroundColorAttributeName as NSString] else { return nil }
        if let value = value as? NSColor { return value.cgColor }
        if CFGetTypeID(value as CFTypeRef) == CGColor.typeID { return (value as! CGColor) }
        return nil
    }

    enum SpoilerMode {
        case hidden
        case shown
        case only
    }
    var wrapped = false
    var truncated = false
    var truncationSource: CTLine?
    var rasterized = false
    weak var liveLayer: TextLayer?

    private var glyphInk: CGColor?? = .none
    private var inkResolved = false

    static let inkPad = 3

    static func inkBounds(lines: [CTLine], origins: [CGPoint]) -> CGRect {
        var out = CGRect.null
        for (line, origin) in zip(lines, origins) {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let bounds = CTRunGetImageBounds(run, nil, CFRange(location: 0, length: 0))
                if !bounds.isEmpty {
                    out = out.union(CGRect(x: origin.x + bounds.minX, y: origin.y - bounds.maxY, width: bounds.width, height: bounds.height))
                }
            }
        }
        return out
    }

    var hostGlyphInk: CGRect?
    private var hostInk: CGRect?

    func ink() -> CGRect? {
        if key.host != nil {
            if let hostInk { return hostInk }
            var out = hostGlyphInk ?? TextBox.inkBounds(lines: lines, origins: origins)
            for fill in backgroundFills where !fill.rect.isEmpty { out = out.union(fill.rect) }
            for fill in fills where !fill.rect.isEmpty { out = out.union(fill.rect) }
            for line in hostLineFills {
                for fill in line where !fill.rect.isEmpty { out = out.union(fill.rect) }
            }
            if let bounds = hostDecoration?.bounds, !bounds.isEmpty { out = out.union(bounds) }
            let resolved = out.isNull ? .zero : out
            hostInk = resolved
            return resolved
        }
        guard backgrounds.isEmpty, images.isEmpty, spoilers.isEmpty, quotes.isEmpty else { return nil }
        let decorated = key.underline || key.strike || !key.spans.isNull || key.markdown == LoomRichMarkdown.mode
        var out = CGRect.null
        for (line, o) in zip(lines, origins) {
            var b = (minX: CGFloat.infinity, minY: CGFloat.infinity, maxX: -CGFloat.infinity, maxY: -CGFloat.infinity)
            guard LoomGlyphInk.shared.bounds(line, into: &b) else { return nil }
            if decorated {
                let t = CTLineGetBoundsWithOptions(line, [])
                b = (min(b.minX, t.minX), min(b.minY, t.minY), max(b.maxX, t.maxX), max(b.maxY, t.maxY))
            }
            guard b.maxX > b.minX, b.maxY > b.minY else { continue }
            out = out.union(CGRect(x: o.x + b.minX, y: o.y - b.maxY, width: b.maxX - b.minX, height: b.maxY - b.minY))
        }
        return out.isNull ? .zero : out
    }

    var singleInk: CGColor?? {
        if inkResolved { return glyphInk }
        inkResolved = true
        glyphInk = singleInk(lines)
        return glyphInk
    }

    private func singleInk(_ lines: [CTLine]) -> CGColor?? {
        let fontKey = kCTFontAttributeName as NSString
        var first: CGColor?
        var seen = false
        for line in lines {
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                let color = runInk(attributes)
                if let color, color.alpha == 0 { continue }
                if let font = attributes[fontKey], CFGetTypeID(font as CFTypeRef) == CTFontGetTypeID(), CTFontGetSymbolicTraits(font as! CTFont).contains(.traitColorGlyphs) { return .none }
                if !seen {
                    first = color
                    seen = true
                } else if first != color {
                    return .none
                }
            }
        }
        return .some(first)
    }

    private let usesNativeFont: Bool

    init(key: TextKey, width: CGFloat, lines: [CTLine], origins: [CGPoint], size: CGSize, usesNativeFont: Bool = false) {
        self.usesNativeFont = usesNativeFont
        self.key = key
        self.checksHostRegistration = key.host != nil || key.hostFallback
        self.width = width
        self.lines = lines
        self.origins = origins
        self.size = size
    }

    func serves(_ w: CGFloat) -> Bool {
        if key.host != nil { return w >= size.width - 0.5 }
        if width == w { return true }
        if size.width <= w && w <= width && (lines.count <= 1 || !truncated || keepsTruncationWhenNarrowed) { return true }
        if w > width, !truncated, quotes.isEmpty, key.firstLineIndent == 0, key.truncation != TextKey.balance, size.width <= w {
            return w < maxServingWidth()
        }
        return false
    }

    private var keepsTruncationWhenNarrowed: Bool {
        key.truncation == 0 && key.firstLineIndent == 0 && quotes.isEmpty
    }

    private func maxServingWidth() -> CGFloat {
        guard lines.count > 1 else { return .greatestFiniteMagnitude }
        var limit = CGFloat.greatestFiniteMagnitude
        let totalLength = string.length
        for i in 0 ..< lines.count - 1 {
            let r0 = CTLineGetStringRange(lines[i])
            let r1 = CTLineGetStringRange(lines[i + 1])
            let end0 = r0.location + r0.length
            guard end0 > r0.location, end0 <= totalLength, r1.location == end0, r1.length > 0, r1.location + r1.length <= totalLength else {
                return width
            }
            let tail = string.character(at: end0 - 1)
            if tail == 0x0A || tail == 0x0D || tail == 0x2028 || tail == 0x2029 {
                continue
            }
            guard tail == 0x20 else { return width }
            var p = r1.location
            let r1End = r1.location + r1.length
            while p < r1End {
                let c = string.character(at: p)
                if (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) {
                    p += 1
                } else {
                    break
                }
            }
            guard p > r1.location else { return width }
            let x0 = CTLineGetOffsetForStringIndex(lines[i + 1], r1.location, nil)
            let x1 = CTLineGetOffsetForStringIndex(lines[i + 1], p, nil)
            guard abs(x0) < 0.5, x1 > x0 else { return width }
            let lineFull = CGFloat(CTLineGetTypographicBounds(lines[i], nil, nil, nil))
            let needed = floor(lineFull + (x1 - x0) - 2)
            if needed < limit { limit = needed }
        }
        return limit
    }

    func smoothFonts(at scale: CGFloat) -> Bool { key.smooth || ((key.host != nil || usesNativeFont) && scale == 1) }

    var rasterOwner: AnyObject {
        if let host = key.host { return host }
        return self
    }

    func draw(in ctx: CGContext, color: CGColor, height: CGFloat, backingScale: CGFloat = 1, selection: (range: NSRange, color: CGColor)? = nil, spoiler: SpoilerMode = .hidden) {
        if key.host != nil {
            drawHost(in: ctx, color: color, backingScale: backingScale, selection: selection, spoiler: spoiler)
            return
        }
        drawSelection(selection, in: ctx)
        if !quotes.isEmpty { drawQuotes(in: ctx) }
        if !backgrounds.isEmpty { drawBackgrounds(in: ctx) }
        ctx.saveGState()
        if !spoilers.isEmpty, spoiler != .shown {
            let rects = spoilerRects()
            if spoiler == .only {
                ctx.clip(to: rects)
            } else {
                ctx.addRects(rects)
                ctx.addRect(ctx.boundingBoxOfClipPath)
                ctx.clip(using: .evenOdd)
            }
        }
        configureGlyphDrawing(in: ctx, smooth: smoothFonts(at: backingScale))
        ctx.setFillColor(color)
        ctx.setStrokeColor(color)
        let recolored = inkColors != nil
        for (line, o) in zip(lines, origins) {
            ctx.textPosition = o
            if recolored {
                drawRuns(line, at: o, color: color, in: ctx)
            } else if usesNativeFont, !inks.isEmpty {
                for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                    ctx.textPosition = o
                    CTRunDraw(run, ctx, CFRange(location: 0, length: 0))
                }
            } else {
                CTLineDraw(line, ctx)
            }
        }
        if !legacyStrikes.isEmpty { drawLegacyStrikes(color: color, in: ctx) }
        if underlined {
            ctx.translateBy(x: 0, y: height)
            ctx.scaleBy(x: 1, y: -1)
            for (line, o) in zip(lines, origins) { drawUnderlines(line, at: o, height: height, color: color, in: ctx) }
        }
        ctx.restoreGState()
        if !images.isEmpty { drawImages(in: ctx) }
    }

    private func drawHost(in ctx: CGContext, color: CGColor, backingScale: CGFloat, selection: (range: NSRange, color: CGColor)?, spoiler: SpoilerMode) {
        ctx.saveGState()
        configureGlyphDrawing(in: ctx, smooth: smoothFonts(at: backingScale))
        drawSelection(selection, in: ctx)
        if let decoration = hostDecoration {
            decoration.draw(ctx, spoiler == .only ? .glyphsOnly : .full) {
                if decoration.clipsGlyphsToSelection {
                    guard let selection else { return }
                    let clip = self.selectionRects(selection.range)
                    guard !clip.isEmpty else { return }
                    ctx.saveGState()
                    ctx.clip(to: clip)
                }
                self.drawHostGlyphs(in: ctx, color: color, spoiler: spoiler)
                if decoration.clipsGlyphsToSelection { ctx.restoreGState() }
            }
        } else {
            drawHostGlyphs(in: ctx, color: color, spoiler: spoiler)
        }
        ctx.restoreGState()
    }

    private func drawHostGlyphs(in ctx: CGContext, color: CGColor, spoiler: SpoilerMode) {
        ctx.saveGState()
        if !spoilers.isEmpty, spoiler != .shown {
            let rects = spoilerRects()
            if spoiler == .only {
                ctx.clip(to: rects)
            } else {
                ctx.addRects(rects)
                ctx.addRect(hostSpoilerMaskBounds ?? ctx.boundingBoxOfClipPath)
                ctx.clip(using: .evenOdd)
            }
        }
        drawFills(backgroundFills, in: ctx)
        ctx.setFillColor(color)
        ctx.setStrokeColor(color)
        for (index, (line, origin)) in zip(lines, origins).enumerated() {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                drawHostRun(run, at: origin, range: CFRange(location: 0, length: CTRunGetGlyphCount(run)), in: ctx)
            }
            if hostLineFills.indices.contains(index), !hostLineFills[index].isEmpty {
                drawFills(hostLineFills[index], in: ctx)
                ctx.setFillColor(color)
            }
        }
        drawFills(fills, in: ctx)
        ctx.restoreGState()
    }

    private func configureGlyphDrawing(in ctx: CGContext, smooth: Bool) {
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsFontSmoothing(smooth)
        ctx.setShouldSmoothFonts(smooth)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    }

    private func drawSelection(_ selection: (range: NSRange, color: CGColor)?, in ctx: CGContext) {
        guard let selection else { return }
        let rects = selectionRects(selection.range)
        guard let height = rects.map(\.height).min() else { return }
        ctx.setFillColor(selection.color)
        ctx.addPath(LoomSelectionShape.path(rects, radius: LoomSelectionShape.radius(lineHeight: height)))
        ctx.fillPath()
    }

    func drawHostRun(_ run: CTRun, at origin: CGPoint, range: CFRange, in ctx: CGContext) {
        ctx.textPosition = origin
        if let filter = hostContentFilter {
            filter.draw(run, in: ctx, range: range)
        } else {
            CTRunDraw(run, ctx, range)
        }
    }

    private func drawFills(_ fills: [(rect: CGRect, color: CGColor)], in ctx: CGContext) {
        for fill in fills {
            ctx.setFillColor(fill.color)
            ctx.fill(fill.rect)
        }
    }

    static let underlineKey = NSAttributedString.Key("LoomUnderline")

    func attributed(_ range: NSRange) -> NSAttributedString? {
        guard range.location != NSNotFound, range.length > 0, NSMaxRange(range) <= string.length else { return nil }
        let out = NSMutableAttributedString(string: string.substring(with: range))
        let fontKey = kCTFontAttributeName as NSString
        let strikeKey = NSAttributedString.Key.strikethroughStyle.rawValue as NSString
        for line in lines {
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let r = CTRunGetStringRange(run)
                let lo = max(r.location, range.location), hi = min(r.location + r.length, NSMaxRange(range))
                guard lo < hi else { continue }
                let target = NSRange(location: lo - range.location, length: hi - lo)
                let attributes = CTRunGetAttributes(run) as NSDictionary
                if let font = attributes[fontKey], CFGetTypeID(font as CFTypeRef) == CTFontGetTypeID() {
                    out.addAttribute(.font, value: font as! NSFont, range: target)
                }
                if let strike = attributes[strikeKey] { out.addAttribute(.strikethroughStyle, value: strike, range: target) }
                if attributes[LoomLegacyStrike.key.rawValue as NSString] != nil { out.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: target) }
                if attributes[TextBox.underlineKey.rawValue as NSString] != nil { out.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: target) }
            }
        }
        for link in links {
            let lo = max(link.range.location, range.location), hi = min(NSMaxRange(link.range), NSMaxRange(range))
            guard lo < hi else { continue }
            out.addAttribute(.link, value: link.target, range: NSRange(location: lo - range.location, length: hi - lo))
        }
        return out
    }

    private func drawRuns(_ line: CTLine, at origin: CGPoint, color: CGColor, in ctx: CGContext) {
        let fontKey = kCTFontAttributeName as NSString
        var glyphs: [CGGlyph] = []
        var positions: [CGPoint] = []
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let font = attributes[fontKey], CFGetTypeID(font as CFTypeRef) == CTFontGetTypeID() else {
                CTRunDraw(run, ctx, CFRange(location: 0, length: 0))
                continue
            }
            let fill = runInk(attributes) ?? color
            if fill.alpha == 0 { continue }
            if glyphs.count < count {
                glyphs = [CGGlyph](repeating: 0, count: count)
                positions = [CGPoint](repeating: .zero, count: count)
            }
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            ctx.textPosition = origin
            ctx.setFillColor(fill)
            CTFontDrawGlyphs(font as! CTFont, glyphs, positions, count, ctx)
        }
        ctx.setFillColor(color)
    }

    var underlined: Bool {
        if key.underline { return true }
        return !key.spans.isNull && LoomSpans.hasUnderline(key.spans)
    }

    private func drawUnderlines(_ line: CTLine, at o: CGPoint, height: CGFloat, color: CGColor, in ctx: CGContext) {
        let runs = CTLineGetGlyphRuns(line) as! [CTRun]
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard attributes[TextBox.underlineKey.rawValue as NSString] != nil else { continue }
            let range = CTRunGetStringRange(run)
            let lower = floor(CTLineGetOffsetForStringIndex(line, range.location, nil))
            let upper = ceil(CTLineGetOffsetForStringIndex(line, range.location + range.length, nil))
            let fill = runInk(attributes) ?? color
            ctx.setFillColor(fill)
            ctx.fill(CGRect(x: o.x + min(lower, upper), y: height - o.y - 2, width: abs(upper - lower), height: 1))
        }
        ctx.setFillColor(color)
    }

    func drawImages(in ctx: CGContext) {
        let scale = max(1, abs(ctx.ctm.a))
        let rects = embeddedRects(images.map { $0.range })
        for (image, rect) in zip(images.map { $0.image }, rects) {
            guard let rect = rect else { continue }
            let w = CGFloat(image.width) / imageScale, h = CGFloat(image.height) / imageScale
            let x = floor((rect.midX - w / 2) * scale) / scale
            let y = floor((rect.midY - h / 2 + 1) * scale) / scale
            ctx.saveGState()
            ctx.translateBy(x: x, y: y + h)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.restoreGState()
        }
    }

    static let codePad: CGFloat = 4
    static let badgeTrail: CGFloat = 3
    static let badgeGrow: CGFloat = 2

    func spoilerRects() -> [CGRect] {
        if let hostSpoilerRects { return hostSpoilerRects }
        return rects(for: spoilers)
    }

    func rects(for ranges: [NSRange]) -> [CGRect] {
        var out: [CGRect] = []
        for i in 0..<lines.count {
            let line = lines[i]
            let r = CTLineGetStringRange(line)
            let lineRange = NSRange(location: r.location, length: r.length)
            var descent: CGFloat = 0, leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, nil, &descent, &leading)
            let y = origins[i].y - lineHeight + 2
            let h = lineHeight + ceil(descent - leading)
            for sourceRange in ranges {
                let range = NSIntersectionRange(sourceRange, lineRange)
                guard range.length > 0 else { continue }
                let start = CTLineGetOffsetForStringIndex(line, range.location, nil)
                let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(range), nil)
                out.append(CGRect(x: min(start, end) + origins[i].x, y: y, width: abs(end - start), height: h))
            }
        }
        return out
    }

    func emojiRects() -> [(rect: CGRect, id: String)] {
        if let hostEmojiRects { return zip(hostEmojiRects, emojis).map { ($0, $1.id) } }
        return zip(embeddedRects(emojis.map { $0.range }), emojis).compactMap { rect, emoji in rect.map { ($0, emoji.id) } }
    }

    func embeddedRects(_ ranges: [NSRange]) -> [CGRect?] {
        Self.embeddedRects(ranges, lines: lines, origins: origins)
    }

    static func embeddedRects(_ ranges: [NSRange], lines: [CTLine], origins: [CGPoint]) -> [CGRect?] {
        var out = [CGRect?](repeating: nil, count: ranges.count)
        for i in 0..<lines.count {
            let line = lines[i]
            let r = CTLineGetStringRange(line)
            let lineRange = NSRange(location: r.location, length: r.length)
            var ascent: CGFloat = 0, descent: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            for (n, range) in ranges.enumerated() where out[n] == nil {
                let start = range.location, end = NSMaxRange(range)
                guard NSIntersectionRange(lineRange, range) == range else { continue }
                var secondary: CGFloat = 0
                let rawLeft = CTLineGetOffsetForStringIndex(line, start, &secondary)
                var left = floor(rawLeft == secondary ? rawLeft : secondary)
                let rawRight = CTLineGetOffsetForStringIndex(line, end, &secondary)
                var right = ceil(rawRight == secondary ? rawRight : secondary)
                var extent: (CGFloat, CGFloat)?
                for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                    let runRange = CTRunGetStringRange(run)
                    let count = CTRunGetGlyphCount(run)
                    guard count > 0, runRange.location < end, runRange.location + runRange.length > start else { continue }
                    var indices = [CFIndex](repeating: 0, count: count)
                    var positions = [CGPoint](repeating: .zero, count: count)
                    var advances = [CGSize](repeating: .zero, count: count)
                    CTRunGetStringIndices(run, CFRange(location: 0, length: count), &indices)
                    CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
                    CTRunGetAdvances(run, CFRange(location: 0, length: count), &advances)
                    for g in 0..<count where indices[g] >= start && indices[g] < end {
                        let lo = positions[g].x, hi = positions[g].x + advances[g].width
                        extent = extent.map { (min($0.0, lo), max($0.1, hi)) } ?? (lo, hi)
                    }
                }
                if let extent = extent {
                    left = floor(extent.0)
                    right = ceil(extent.1)
                }
                if lineRange.location != start, rawLeft == 0 { continue }
                guard abs(right - left) < 200 else { continue }
                var width = floor(abs(right - left))
                if Int(width) % 2 != 0 { width += 1 }
                let rect = CGRect(x: floor(min(left, right)) + 1, y: floor(descent - (ascent + descent)), width: width, height: ceil(ascent + descent)).insetBy(dx: -2, dy: -2)
                out[n] = rect.offsetBy(dx: floor(origins[i].x), dy: origins[i].y)
            }
        }
        return out
    }

    func spoiler(at p: CGPoint) -> Bool {
        spoilerRects().contains { $0.contains(p) }
    }

    func drawBackgrounds(in ctx: CGContext) {
        var blocks: [(range: NSRange, color: CGColor, ascent: CGFloat, descent: CGFloat)] = []
        for bg in backgrounds {
            if bg.block {
                if let i = blocks.firstIndex(where: { $0.color == bg.color && NSMaxRange($0.range) == bg.range.location }) {
                    blocks[i].range.length += bg.range.length
                    blocks[i].ascent = max(blocks[i].ascent, bg.ascent)
                    blocks[i].descent = max(blocks[i].descent, bg.descent)
                } else {
                    blocks.append((bg.range, bg.color, bg.ascent, bg.descent))
                }
                continue
            }
            ctx.setFillColor(bg.color)
            for (i, line) in lines.enumerated() {
                let r = CTLineGetStringRange(line)
                let lo = max(bg.range.location, r.location), hi = min(bg.range.location + bg.range.length, r.location + r.length)
                guard lo < hi else { continue }
                let o = origins[i]
                if bg.badge {
                    var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
                    CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
                    let x0 = o.x + CTLineGetOffsetForStringIndex(line, lo, nil)
                    let x1 = o.x + CTLineGetOffsetForStringIndex(line, hi, nil) + (hi == NSMaxRange(bg.range) ? TextBox.badgeTrail : 0)
                    let lineHeight = ascent + descent + leading + TextBox.badgeGrow
                    let glyphCenter = o.y - (bg.ascent - bg.descent) / 2
                    let rect = CGRect(x: x0, y: glyphCenter - lineHeight / 2, width: x1 - x0, height: lineHeight)
                    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil))
                    ctx.fillPath()
                    continue
                }
                let x0 = o.x + CTLineGetOffsetForStringIndex(line, lo, nil) - (lo == bg.range.location ? bg.pad : 0)
                let x1 = o.x + CTLineGetOffsetForStringIndex(line, hi, nil)
                let rect = CGRect(x: max(0, x0), y: o.y - bg.ascent - 1, width: x1 - max(0, x0), height: bg.ascent + bg.descent + 2)
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: min(4, rect.height / 2), cornerHeight: min(4, rect.height / 2), transform: nil))
                ctx.fillPath()
            }
        }
        for block in blocks {
            let rects = blockRects(block.range, ascent: block.ascent, descent: block.descent)
            TextBox.fillBlock(rects, color: block.color, in: ctx)
        }
    }

    static let blockPad: CGFloat = 5
    static let blockMerge: CGFloat = 40
    static let blockInnerRadius: CGFloat = 5

    func blockRects(_ range: NSRange, ascent: CGFloat, descent: CGFloat) -> [CGRect] {
        let height = floor(ascent + descent)
        let top = floor(ascent) - 2
        var rects: [CGRect] = []
        for (i, line) in lines.enumerated() {
            let r = CTLineGetStringRange(line)
            let lo = max(range.location, r.location), hi = min(NSMaxRange(range), r.location + r.length)
            guard lo < hi else { continue }
            let o = origins[i]
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
            let x0 = o.x + CTLineGetOffsetForStringIndex(line, lo, nil)
            let x1 = min(o.x + CTLineGetOffsetForStringIndex(line, hi, nil), o.x + width)
            rects.append(CGRect(x: x0, y: o.y - top, width: max(0, x1 - x0), height: height))
        }
        return TextBox.blockShape(rects)
    }

    static func blockShape(_ lines: [CGRect]) -> [CGRect] {
        var rects = lines
        guard !rects.isEmpty else { return [] }
        let order = rects.indices.sorted { rects[$0].width > rects[$1].width }
        for index in order {
            for j in [index - 1, index + 1] where j >= 0 && j < rects.count {
                if abs(rects[j].width - rects[index].width) < blockMerge {
                    rects[j].size.width = max(rects[j].width, rects[index].width)
                }
            }
        }
        return rects.map { rect in
            CGRect(x: rect.minX - blockPad, y: rect.minY + floor((rect.height - (rect.height + blockPad)) / 2), width: rect.width + blockPad * 2, height: rect.height + blockPad)
        }
    }

    static func fillBlock(_ rects: [CGRect], color: CGColor, in ctx: CGContext) {
        guard !rects.isEmpty else { return }
        let outer = rects.count == 1 ? rects[0].height / 2 : 10
        let clear = CGColor(gray: 0, alpha: 0)
        func full(_ p: CGPoint, _ corner: Int, _ r: CGFloat) {
            let dx: CGFloat = corner % 2 == 0 ? 0 : -r, dy: CGFloat = corner < 2 ? 0 : -r
            ctx.clear(CGRect(x: p.x + dx, y: p.y + dy, width: r, height: r))
            ctx.setFillColor(color)
            ctx.fillEllipse(in: CGRect(x: p.x + dx * 2, y: p.y + dy * 2, width: r * 2, height: r * 2))
        }
        func joint(_ p: CGPoint, _ corner: Int, _ r: CGFloat) {
            let left = corner % 2 == 0, upper = corner < 2
            ctx.setFillColor(color)
            ctx.fill(CGRect(x: left ? p.x - r : p.x, y: upper ? p.y : p.y - r, width: r, height: r))
            ctx.setFillColor(clear)
            ctx.fillEllipse(in: CGRect(x: left ? p.x - r * 2 : p.x, y: upper ? p.y : p.y - r * 2, width: r * 2, height: r * 2))
        }
        ctx.saveGState()
        ctx.clip(to: rects.dropFirst().reduce(rects[0]) { $0.union($1) })
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setBlendMode(.copy)
        ctx.setFillColor(color)
        for rect in rects { ctx.fill(rect) }
        for i in rects.indices {
            let rect = rects[i]
            let previous: CGRect? = i > 0 ? rects[i - 1] : nil
            let next: CGRect? = i + 1 < rects.count ? rects[i + 1] : nil
            func gap(_ a: CGRect?, _ b: CGRect?) -> CGFloat {
                guard let a, let b else { return blockInnerRadius }
                return min(blockInnerRadius, floor((b.minY - a.maxY) / 2))
            }
            if let previous {
                if previous.contains(CGPoint(x: rect.minX, y: rect.minY)) {
                    if abs(rect.minX - previous.minX) >= blockInnerRadius { joint(CGPoint(x: rect.minX, y: previous.maxY), 0, next.map { _ in gap(previous, next) } ?? blockInnerRadius) }
                } else {
                    full(CGPoint(x: rect.minX, y: rect.minY), 0, outer)
                }
                if previous.contains(CGPoint(x: rect.maxX - 1, y: rect.minY)) {
                    if abs(rect.maxX - previous.maxX) >= blockInnerRadius { joint(CGPoint(x: rect.maxX, y: previous.maxY), 1, next.map { _ in gap(previous, next) } ?? blockInnerRadius) }
                } else {
                    full(CGPoint(x: rect.maxX, y: rect.minY), 1, outer)
                }
            } else {
                full(CGPoint(x: rect.minX, y: rect.minY), 0, outer)
                full(CGPoint(x: rect.maxX, y: rect.minY), 1, outer)
            }
            if let next {
                if next.contains(CGPoint(x: rect.minX, y: rect.maxY)) {
                    if abs(rect.maxX - next.maxX) >= blockInnerRadius { joint(CGPoint(x: rect.minX, y: next.minY), 2, previous.map { _ in gap(previous, next) } ?? blockInnerRadius) }
                } else {
                    full(CGPoint(x: rect.minX, y: rect.maxY), 2, outer)
                }
                if next.contains(CGPoint(x: rect.maxX - 1, y: rect.maxY)) {
                    if abs(rect.maxX - next.maxX) >= blockInnerRadius { joint(CGPoint(x: rect.maxX, y: next.minY), 3, previous.map { _ in gap(previous, next) } ?? blockInnerRadius) }
                } else {
                    full(CGPoint(x: rect.maxX, y: rect.maxY), 3, outer)
                }
            } else {
                full(CGPoint(x: rect.minX, y: rect.maxY), 2, outer)
                full(CGPoint(x: rect.maxX, y: rect.maxY), 3, outer)
            }
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    func link(at p: CGPoint) -> String? {
        guard !links.isEmpty else { return nil }
        for (line, o) in zip(lines, origins) {
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let w = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            guard p.y >= o.y - ascent, p.y <= o.y + descent, p.x >= o.x, p.x <= o.x + w else { continue }
            let r = CTLineGetStringRange(line)
            for link in links {
                let lo = max(link.range.location, r.location), hi = min(link.range.location + link.range.length, r.location + r.length)
                guard lo < hi else { continue }
                let x0 = o.x + CTLineGetOffsetForStringIndex(line, lo, nil)
                let x1 = o.x + CTLineGetOffsetForStringIndex(line, hi, nil)
                if p.x >= min(x0, x1), p.x <= max(x0, x1) { return link.target }
            }
        }
        return nil
    }
}

public struct LoomMarkdown {
    public var string: String
    public var bold: [NSRange]
    public var links: [(range: NSRange, target: String)]

    private static let linkKey = NSAttributedString.Key("LoomMarkdownLink")
    private static let boldKey = NSAttributedString.Key("LoomMarkdownBold")

    public static let linksOnly = "links"

    public static func needsParsing(_ text: String, bold: Bool = true) -> Bool {
        text.contains("[") || (bold && text.contains("**"))
    }

    public static func parse(_ text: String, bold detectBold: Bool = true) -> LoomMarkdown {
        guard needsParsing(text, bold: detectBold) else { return LoomMarkdown(string: text, bold: [], links: []) }
        let ns = text as NSString
        let out = NSMutableAttributedString()
        let open = UInt16(("[" as UnicodeScalar).value)
        var start = 0
        var i = 0
        while i < ns.length {
            guard ns.character(at: i) == open, let link = parseLink(ns, from: i + 1) else { i += 1; continue }
            if i > start { out.append(NSAttributedString(string: ns.substring(with: NSRange(location: start, length: i - start)))) }
            out.append(NSAttributedString(string: link.text, attributes: [linkKey: link.target]))
            i = link.end
            start = i
        }
        if start < ns.length { out.append(NSAttributedString(string: ns.substring(from: start))) }
        guard detectBold else {
            var links: [(NSRange, String)] = []
            out.enumerateAttribute(linkKey, in: NSRange(location: 0, length: out.length)) { v, r, _ in if let t = v as? String { links.append((r, t)) } }
            return LoomMarkdown(string: out.string, bold: [], links: links)
        }
        let s = out.string as NSString
        var offset = 0
        while offset < s.length {
            let opening = s.range(of: "**", range: NSRange(location: offset, length: s.length - offset))
            guard opening.location != NSNotFound else { break }
            offset = opening.upperBound
            let closing = s.range(of: "**", range: NSRange(location: offset, length: s.length - offset))
            if closing.location != NSNotFound {
                out.addAttribute(boldKey, value: true, range: NSRange(location: offset, length: closing.location - offset))
                offset = closing.upperBound
            }
        }
        var markers: [NSRange] = []
        var cursor = 0
        while cursor < s.length {
            let m = s.range(of: "**", range: NSRange(location: cursor, length: s.length - cursor))
            guard m.location != NSNotFound else { break }
            markers.append(m)
            cursor = m.upperBound
        }
        for m in markers.reversed() { out.deleteCharacters(in: m) }
        var bold: [NSRange] = []
        var links: [(NSRange, String)] = []
        let all = NSRange(location: 0, length: out.length)
        out.enumerateAttribute(boldKey, in: all) { v, r, _ in if v != nil { bold.append(r) } }
        out.enumerateAttribute(linkKey, in: all) { v, r, _ in if let t = v as? String { links.append((r, t)) } }
        return LoomMarkdown(string: out.string, bold: bold, links: links)
    }

    private static func parseLink(_ s: NSString, from: Int) -> (text: String, target: String, end: Int)? {
        let escape = UInt16(("\\" as UnicodeScalar).value)
        func next(_ c: UInt16, _ from: Int) -> Int? {
            var i = from
            while i < s.length {
                if s.character(at: i) == c, !(i > 0 && s.character(at: i - 1) == escape) { return i }
                i += 1
            }
            return nil
        }
        guard let close = next(UInt16(("]" as UnicodeScalar).value), from), close + 1 < s.length, s.character(at: close + 1) == UInt16(("(" as UnicodeScalar).value), let paren = next(UInt16((")" as UnicodeScalar).value), close + 2) else { return nil }
        func unescape(_ x: String) -> String {
            var r = ""
            var esc = false
            for c in x {
                if esc { r.append(c); esc = false } else if c == "\\" { esc = true } else { r.append(c) }
            }
            return r
        }
        return (unescape(s.substring(with: NSRange(location: from, length: close - from))), unescape(s.substring(with: NSRange(location: close + 2, length: paren - close - 2))), paren + 1)
    }
}

public final class TextSystem: TextMeasurer {
    public var theme: LoomTheme {
        get {
            lock.lock()
            defer { lock.unlock() }
            return current
        }
        set {
            lock.lock()
            var theme = newValue
            swap(&theme, &current)
            paletteKey = nil
            imageSizes.removeAll(keepingCapacity: true)
            lock.unlock()
        }
    }
    private struct ImageSizeKey: Hashable {
        let name: String
        let scale: CGFloat
    }
    private var current: LoomTheme
    private var paletteKey: Int?
    private var imageSizes: [ImageSizeKey: CGSize] = [:]
    weak var images: LoomImageSource? {
        didSet {
            if images !== oldValue { clearImageSizeCache() }
        }
    }
    var scale: CGFloat = 2 {
        didSet {
            if scale != oldValue { clearImageSizeCache() }
        }
    }

    func clearImageSizeCache() {
        lock.lock()
        imageSizes.removeAll(keepingCapacity: true)
        lock.unlock()
    }
    var sharedBoxes: LoomSharedTextBoxes? = .shared
    private let hostTextRegistry: LoomHostText?
    private var hostRegistry: LoomHostText { hostTextRegistry ?? LoomHostText.shared }
    private lazy var hostBoxes = HostTextBoxCache()
    var hostBoxKeyCount: Int {
        lock.lock()
        let cache = hostBoxes
        lock.unlock()
        return hostRegistry.boxKeyCount(in: cache)
    }
    var onHostLayoutInvalidated: ((Element) -> Void)?
    private var hostTrust: LoomTrust = .untrusted
    private var mainThreadHostText = false
    var hostTextTrust: LoomTrust {
        get {
            lock.lock()
            defer { lock.unlock() }
            return hostTrust
        }
        set {
            lock.lock()
            hostTrust = newValue
            lock.unlock()
        }
    }

    var requiresMainThreadHostText: Bool {
        lock.lock()
        defer { lock.unlock() }
        return mainThreadHostText
    }

    func setRequiresMainThreadHostText(_ required: Bool) {
        precondition(Thread.isMainThread)
        lock.lock()
        defer { lock.unlock() }
        guard mainThreadHostText != required else { return }
        mainThreadHostText = required
        generation += 1
    }

    private func canResolveHostLocked() -> Bool {
        hostTrust >= .app && (!mainThreadHostText || Thread.isMainThread)
    }
    private struct Entry {
        var key: TextKey?
        var boxes: [TextBox]
        var older: Int32
        var newer: Int32
    }
    private struct BoxCache {
        var index: [TextKey: Int32] = [:]
        var entries: [Entry] = []
        var freeSlots: [Int32] = []
        var oldest: Int32 = -1
        var newest: Int32 = -1

        mutating func unlink(_ i: Int32) {
            let older = entries[Int(i)].older, newer = entries[Int(i)].newer
            if older >= 0 { entries[Int(older)].newer = newer } else { oldest = newer }
            if newer >= 0 { entries[Int(newer)].older = older } else { newest = older }
        }

        mutating func linkNewest(_ i: Int32) {
            entries[Int(i)].older = newest
            entries[Int(i)].newer = -1
            if newest >= 0 { entries[Int(newest)].newer = i } else { oldest = i }
            newest = i
        }

        mutating func touch(_ i: Int32) {
            guard i != newest else { return }
            unlink(i)
            linkNewest(i)
        }
    }
    private var boxCache = BoxCache()
    private let lock = NSLock()
    private var warmedCount = 0
    private var fonts: [FontSpec: (NSFont, [NSAttributedString.Key: Any], CGFloat, CGFloat)] = [:]
    private var cacheCount = 0
    var cacheLimit = 4000
    private var evictionCount = 0
    private var generation = 0
    private var liveResizing = false
    private var learned: [Int32: [CGFloat]] = [:]
    private(set) var learnedVersion = 0
    private var layoutCount = 0
    public private(set) var mainLayouts = 0
    var storedHits = 0
    public private(set) var hits: Int {
        get { storedHits }
        set { storedHits = newValue }
    }

    public var measureNativeControl: LoomNativeControlMeasure?
    public var measureMedia: LoomNativeControlMeasure?

    public var warmed: Int {
        lock.lock()
        defer { lock.unlock() }
        return warmedCount
    }

    var evictions: Int {
        lock.lock()
        defer { lock.unlock() }
        return evictionCount
    }

    public var layouts: Int {
        lock.lock()
        defer { lock.unlock() }
        return layoutCount
    }

    public init(theme: LoomTheme) {
        self.current = theme
        self.hostTextRegistry = nil
    }

    public static func prepareSingleLine(_ text: NSAttributedString, maxWidth: CGFloat) -> LoomHostTextLayout? {
        prepareSingleLine(text, maxWidth: maxWidth, centered: true)
    }

    public static func prepareSingleLine(_ text: NSAttributedString, maxWidth: CGFloat, centered: Bool) -> LoomHostTextLayout? {
        guard text.length > 0, maxWidth.isFinite, maxWidth > 0,
              let font = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return nil }
        let typesetter = CTTypesetterCreateWithAttributedString(text)
        let untruncated = CTTypesetterCreateLineWithOffset(typesetter, CFRange(location: 0, length: text.length), 0)
        func width(of line: CTLine) -> CGFloat {
            CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
        }
        let line: CTLine
        if width(of: untruncated) > maxWidth {
            let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: text.attributes(at: 0, effectiveRange: nil)))
            line = CTLineCreateTruncatedLine(untruncated, Double(maxWidth), .end, token) ?? token
        } else {
            line = untruncated
        }
        let lineHeight = floor(CTFontGetAscent(font) + CTFontGetDescent(font))
        let spacing = floor(lineHeight * 0.12)
        let size = CGSize(width: ceil(width(of: line)), height: lineHeight + spacing)
        let x = centered ? CGFloat(CTLineGetPenOffsetForFlush(line, 0.5, Double(size.width))) : 0
        let origin = CGPoint(x: x, y: lineHeight - spacing * 2)
        return LoomHostTextLayout(lines: [line], origins: [origin], size: size, lineHeight: lineHeight,
                                  string: text, paletteIdentity: 0, supported: true)
    }

    public enum AttributedTextAlignment {
        case leading
        case center
        case trailing
        case natural
        case naturalTrailing
    }

    public static func prepareParagraph(_ text: NSAttributedString, maxWidth: CGFloat, centered: Bool) -> LoomHostTextLayout? {
        return shapeAttributedText(text, maxWidth: maxWidth, alignment: centered ? .center : .leading)
    }

    public static func singleLineHeight(for font: NSFont) -> CGFloat {
        let height = floor(CTFontGetAscent(font) + CTFontGetDescent(font))
        return height + floor(height * 0.12)
    }

    private static func attributedLineWidth(_ line: CTLine) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
    }

    private static func lastAttributedLine(_ text: NSAttributedString, typesetter: CTTypesetter,
                                           font: NSFont, start: Int, maxWidth: CGFloat,
                                           truncation: CTLineTruncationType, useContextColor: Bool = false) -> (line: CTLine, truncated: Bool, source: CTLine?) {
        let remaining = CFRange(location: start, length: text.length - start)
        let original = CTTypesetterCreateLineWithOffset(typesetter, remaining, 0)
        guard attributedLineWidth(original) >= maxWidth else { return (original, false, nil) }

        let colorIndex = min(text.length - 1, start + max(1, CTTypesetterSuggestClusterBreak(typesetter, start, Double(maxWidth))) - 1)
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        let contextColor = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)
        if let color = text.attribute(.foregroundColor, at: colorIndex, effectiveRange: nil) {
            attributes[.foregroundColor] = color
        } else if useContextColor {
            attributes[contextColor] = true
        } else {
            attributes[.foregroundColor] = NSColor.black
        }
        attributes[TextBox.truncationTokenKey] = true
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        return (CTLineCreateTruncatedLine(original, Double(maxWidth), truncation, token) ?? token, true, original)
    }

    private static func attributedTruncationInk(_ text: NSAttributedString, near index: Int) -> Int {
        var ink: Int?
        text.enumerateAttribute(TextBox.inkKey, in: NSRange(location: 0, length: index + 1), options: .reverse) { value, _, stop in
            if let index = value as? Int {
                ink = index
                stop.pointee = true
            }
        }
        if let ink { return ink }
        let tail = NSRange(location: index + 1, length: text.length - index - 1)
        text.enumerateAttribute(TextBox.inkKey, in: tail) { value, _, stop in
            if let index = value as? Int {
                ink = index
                stop.pointee = true
            }
        }
        return ink ?? 0
    }

    private static func attributedLineContainsRightToLeftRuns(_ line: CTLine) -> Bool {
        (CTLineGetGlyphRuns(line) as! [CTRun]).contains { CTRunGetStatus($0).contains(.rightToLeft) }
    }

    public static func shapeAttributedText(_ text: NSAttributedString, maxWidth: CGFloat, alignment: AttributedTextAlignment, lineLimit: Int? = nil, truncation: CTLineTruncationType = .end) -> LoomHostTextLayout? {
        guard text.length > 0, maxWidth.isFinite, maxWidth > 0,
              let font = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return nil }

        let typesetter = CTTypesetterCreateWithAttributedString(text)
        let lineHeight = floor(CTFontGetAscent(font) + CTFontGetDescent(font))
        let spacing = floor(lineHeight * 0.12)
        var lines: [CTLine] = []
        var width: CGFloat = 0
        let string = text.string as NSString
        var index = 0
        while index < text.length {
            let line: CTLine
            if lines.count + 1 == lineLimit {
                line = lastAttributedLine(text, typesetter: typesetter, font: font, start: index, maxWidth: maxWidth, truncation: truncation).line
                index = text.length
            } else {
                let suggested = CTTypesetterSuggestLineBreak(typesetter, index, Double(maxWidth))
                let count = suggested > 0 ? suggested : string.rangeOfComposedCharacterSequence(at: index).length
                line = CTTypesetterCreateLineWithOffset(typesetter, CFRange(location: index, length: count), 100)
                index += count
            }
            width = max(width, ceil(attributedLineWidth(line)))
            lines.append(line)
        }

        let origins = lines.enumerated().map { index, line in
            let flush: Double
            switch alignment {
            case .leading:
                flush = 0
            case .center:
                flush = 0.5
            case .trailing:
                flush = 1
            case .natural, .naturalTrailing:
                let runs = CTLineGetGlyphRuns(line) as! [CTRun]
                let isRTL: (CTRun) -> Bool = { CTRunGetStatus($0).contains(.rightToLeft) }
                let rightAligned = index + 1 == lineLimit ? attributedLineContainsRightToLeftRuns(line) : runs.first.map(isRTL) ?? false
                flush = (rightAligned == (alignment == .natural)) ? 1 : 0
            }
            let x = flush == 0 && alignment != .naturalTrailing ? 0 : CGFloat(CTLineGetPenOffsetForFlush(line, flush, Double(width)))
            return CGPoint(x: x, y: CGFloat(index) * (lineHeight + spacing) + lineHeight - spacing * 2)
        }
        let size = CGSize(width: width, height: CGFloat(lines.count) * (lineHeight + spacing))
        return LoomHostTextLayout(lines: lines, origins: origins, size: size, lineHeight: lineHeight,
                                  string: text, paletteIdentity: 0, supported: true)
    }

    init(theme: LoomTheme, hostTextRegistry: LoomHostText?) {
        self.current = theme
        self.hostTextRegistry = hostTextRegistry
    }

    public func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        if element.kind == .media { return measureMedia?(element, maxWidth) }
        if element.kind == .segments {
            let segments = segmentsBox(element)
            if element.style.overlapping {
                let height = element.style.compact ? LoomSegmentsGeometry.compactHeight : LoomSegmentsGeometry.height
                return CGSize(width: segments.overlappingFrames.last?.maxX ?? 0, height: height)
            }
        }
        if element.kind == .tokenField { return LoomTokenFieldControl.measure(element, maxWidth: maxWidth, theme: current) }
        if element.kind == .chartLegend { return ChartLegendLayer.measure(element, maxWidth: maxWidth) }
        if element.kind == .chart { return ChartLegendLayer.measureChart(element, maxWidth: maxWidth) }
        if let m = measureNativeControl?(element, maxWidth) { return m }
        if element.kind == .segments, !element.style.overlapping, element.style.width == nil, element.style.maxWidth != .infinity, element.style.widthPercent == nil {
            let segments = segmentsBox(element)
            let needed = segments.sizes.reduce(LoomSegmentsGeometry.lensInset * 2) { $0 + ceil($1.width) + LoomSegmentsGeometry.itemInset * 2 }
            let standard = CGFloat(max(1, segments.boxes.count)) * 68 + 6
            if needed > standard || segments.hasIcons {
                let height = element.style.compact ? LoomSegmentsGeometry.compactHeight : LoomSegmentsGeometry.height
                return CGSize(width: maxWidth.isFinite ? min(needed, segments.hasIcons ? maxWidth : max(standard, maxWidth)) : needed, height: height)
            }
        }
        if element.kind == .textField, LoomMultilineField.applies(element) {
            return LoomMultilineField.size(element, font: cachedFont(element.effectiveFont), maxWidth: maxWidth)
        }
        return nil
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        fonts.removeAll()
        var fresh = BoxCache()
        swap(&fresh, &boxCache)
        cacheCount = 0
        imageSizes.removeAll(keepingCapacity: true)
        generation += 1
        learned.removeAll()
        learnedVersion += 1
    }

    var currentGeneration: Int {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    func setLiveResizing(_ active: Bool) {
        lock.lock()
        liveResizing = active
        if active { generation += 1 }
        lock.unlock()
    }

    func learnedWidths(_ node: Int32) -> [CGFloat] {
        learned[node] ?? []
    }

    func forgetWidths() {
        learned.removeAll()
        learnedVersion += 1
    }

    func cachedWidths(_ k: TextKey) -> [CGFloat] {
        lock.lock()
        defer { lock.unlock() }
        let cache = boxCache
        guard let i = cache.index[k] else { return [] }
        return cache.entries[Int(i)].boxes.map { $0.width }
    }

    func dropSizedBoxes() {
        lock.lock()
        defer { lock.unlock() }
        var c = BoxCache()
        swap(&c, &boxCache)
        defer { swap(&c, &boxCache) }
        for i in c.entries.indices where c.entries[i].key != nil {
            let boxes = c.entries[i].boxes
            let kept = boxes.filter { $0.width == .greatestFiniteMagnitude }
            guard kept.count != boxes.count else { continue }
            cacheCount -= boxes.count - kept.count
            if kept.isEmpty {
                c.unlink(Int32(i))
                if let k = c.entries[i].key { c.index[k] = nil }
                c.entries[i].key = nil
                c.entries[i].boxes = []
                c.freeSlots.append(Int32(i))
            } else {
                c.entries[i].boxes = kept
            }
        }
    }

    private func learn(_ node: Int32, _ width: CGFloat) {
        var widths = learned[node] ?? []
        guard !widths.contains(width) else { return }
        widths.append(width)
        if widths.count > 3 { widths.removeFirst() }
        learned[node] = widths
        learnedVersion += 1
    }

    private func key(_ e: Element) -> TextKey { key(e, e.style) }

    private var secretTexts: [String: String] = [:]

    func setSecretText(_ text: String?, for name: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard secretTexts[name] != text else { return false }
        secretTexts[name] = text
        return true
    }

    func secretText(for name: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return secretTexts[name]
    }

    private func key(_ e: Element, _ s: ElementStyle) -> TextKey {
        let secretName = s.secretText
        if !secretName.isEmpty {
            var secretKey = TextKey(text: secretText(for: secretName) ?? "", font: e.effectiveFont, lineLimit: s.lineLimit, align: s.textAlign, strike: s.strikethrough, underline: s.underline, truncation: s.truncation, smooth: s.smoothFonts, legacyStrike: s.legacyStrike, firstLineIndent: s.firstLineIndent, naturalAlignment: s.naturalTextAlignment)
            secretKey.secret = true
            return secretKey
        }
        let spans = s.spans
        let text = spans.isNull ? s.rawText : ""
        return TextKey(text: text, font: e.effectiveFont, lineLimit: s.lineLimit, align: s.textAlign, strike: s.strikethrough, underline: s.underline, markdown: s.markdown, ink: TextSystem.ink(text, e, s), boldInk: s.markdownInk, spans: spans, linkWeight: s.markdownLink, truncation: s.truncation, smooth: s.smoothFonts, legacyStrike: s.legacyStrike, firstLineIndent: s.firstLineIndent, naturalAlignment: s.naturalTextAlignment)
    }

    private typealias HostEntry = (layout: LoomHostTextLayout, generation: UInt64)

    private struct HostSnapshot {
        let resolves: Bool
        let paletteIdentity: Int
        let filter: LoomHostTextContentFilter?
    }

    private func hostSnapshot(generation g: Int? = nil) -> HostSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return HostSnapshot(resolves: (g == nil || g == generation) && canResolveHostLocked(),
                            paletteIdentity: current.identity, filter: current.hostTextContentFilter)
    }

    private func hostEntryLocked(_ id: String) -> HostEntry? {
        guard canResolveHostLocked(), let entry = hostRegistry.entry(id), entry.layout.supported,
              entry.layout.matchesPalette(current.identity) else { return nil }
        return entry
    }

    private func matchesHostLocked(_ host: HostTextIdentity, id: String, entry: HostEntry) -> Bool {
        host.matchesRegistration(id: id, generation: entry.generation, paletteIdentity: entry.layout.paletteIdentity, filterID: current.hostTextContentFilter?.id)
    }

    private func hostEntry(_ id: String, _ snapshot: HostSnapshot) -> HostEntry? {
        guard snapshot.resolves, let entry = hostRegistry.entry(id), entry.layout.supported,
              entry.layout.matchesPalette(snapshot.paletteIdentity) else { return nil }
        return entry
    }

    private func hostStatus(_ id: String?, existing: HostTextIdentity?, for e: Element) -> (matches: Bool, resolves: Bool) {
        guard let id else { return (existing == nil, false) }
        let snapshot = hostSnapshot()
        if let existing = existing as? RegisteredHostTextIdentity,
           existing.id == id, existing.paletteIdentity == snapshot.paletteIdentity, snapshot.resolves,
           hostRegistry.isNewestRegistration(existing.generation) {
            let matches = existing.filterID == snapshot.filter?.id
                && existing.smooth == e.style.smoothFonts && existing.font == e.effectiveFont
            return (matches, true)
        }
        guard let entry = hostEntry(id, snapshot) else { return (existing == nil, false) }
        guard let existing else { return (false, true) }
        let matches = existing.matchesRegistration(id: id, generation: entry.generation, paletteIdentity: entry.layout.paletteIdentity, filterID: snapshot.filter?.id)
            && existing.smooth == e.style.smoothFonts && existing.font == e.effectiveFont
        return (matches, true)
    }

    private func hostBox(_ k: TextKey, id: String, generation g: Int?, reusing old: TextBox?) -> TextBox? {
        let snapshot = hostSnapshot(generation: g)
        guard snapshot.resolves else { return nil }
        lock.lock()
        let cache = hostBoxes
        lock.unlock()
        let filter = snapshot.filter
        return hostRegistry.cachedBox(id, cache: cache) { layout, generation in
            guard layout.supported, layout.matchesPalette(snapshot.paletteIdentity) else { return nil }
            if let old, let host = old.key.host,
               host.matchesRegistration(id: id, generation: generation, paletteIdentity: layout.paletteIdentity, filterID: filter?.id),
               host.smooth == k.smooth, host.font == k.font { return old }
            let identity: HostTextIdentity
            if hostRegistry.keepsTextForRegistration {
                identity = RegisteredHostTextIdentity(id: id, generation: generation, paletteIdentity: layout.paletteIdentity, filterID: filter?.id, smooth: k.smooth, font: k.font)
            } else {
                identity = HostTextIdentity(id: id, generation: generation, paletteIdentity: layout.paletteIdentity, filterID: filter?.id, smooth: k.smooth, font: k.font)
            }
            return cache.box(for: identity) {
                var key = k
                key.host = identity
                let box = TextBox(key: key, width: layout.size.width, lines: layout.lines, origins: layout.origins, size: layout.size)
                box.paletteIdentity = layout.paletteIdentity
                box.links = layout.links.filter { link in
                    let range = link.range
                    return range.location >= 0 && range.location <= layout.string.length && range.length > 0 && range.length <= layout.string.length - range.location
                }
                box.backgroundFills = layout.backgroundFills
                box.fills = layout.fills
                box.hostLineFills = layout.lineFills
                if !layout.spoilers.isEmpty {
                    box.spoilers = layout.spoilers.map { $0.range }
                    box.hostSpoilerRects = layout.spoilers.map { $0.rect }
                    box.hostSpoilerColor = layout.spoilerColor
                    box.hostSpoilerMaskBounds = layout.spoilerMaskBounds
                    box.hostSpoilerReveal = layout.onSpoilerReveal
                }
                if !layout.emojis.isEmpty {
                    box.emojis = layout.emojis.map { (range: $0.range, id: $0.id) }
                    box.hostEmojiRects = layout.emojis.map { $0.rect }
                    box.hostInlineMediaTint = layout.inlineMediaTint
                }
                box.hostDecoration = layout.decoration
                box.hostGlyphInk = layout.glyphInk?.bounds
                box.hostRollSource = layout.rollSource
                box.hostContentFilter = filter
                box.string = layout.string
                box.lineHeight = layout.lineHeight
                return box
            }
        }
    }

    private func resolveHost(_ k: TextKey, generation: Int? = nil, reusing old: TextBox? = nil) -> (key: TextKey, host: TextBox?) {
        guard let id = LoomHostText.id(k.spans) else { return (k, nil) }
        if let box = hostBox(k, id: id, generation: generation, reusing: old) { return (k, box) }
        return (hostFallbackKey(k), nil)
    }

    private func hostFallbackKey(_ k: TextKey) -> TextKey {
        var fallback = k
        if case let .list(items) = k.spans, case var .record(record) = items[0] {
            record["host"] = nil
            record["gen"] = nil
            fallback.spans = .list([.record(record)])
        }
        fallback.host = nil
        fallback.hostFallback = true
        return fallback
    }

    static let parallelMinimum = 16
    var deferring = false
    private var deferred: [(element: Element, key: TextKey, width: CGFloat)] = []

    func needsShaping(_ e: Element) -> TextKey? {
        let old = e.textLayout as? TextBox
        let stampMatches = e.textStamp == e.styleStamp
        let stale = old.map { $0.themed && $0.key.host == nil && $0.paletteIdentity != self.current.identity } ?? false
        if stampMatches, let old, !old.checksHostRegistration, !stale { return nil }
        let s = e.style
        guard s.counter.isEmpty else { return nil }
        if let id = LoomHostText.id(s.spans) {
            let host = hostStatus(id, existing: old?.key.host, for: e)
            if host.matches, host.resolves || (stampMatches && old?.checksHostRegistration == true) {
                e.textStamp = e.styleStamp
                return nil
            }
            let k = key(e, s)
            let resolvedKey = host.resolves ? k : hostFallbackKey(k)
            if host.matches, old?.key == resolvedKey {
                e.textStamp = e.styleStamp
                return nil
            }
            e.invalidateLayout()
            e.dirty.insert(.layout)
            return resolvedKey
        }
        let k = key(e, s)
        if old?.key == k, !stale {
            e.textStamp = e.styleStamp
            return nil
        }
        return k
    }

    func cachedFont(_ spec: FontSpec) -> NSFont {
        lock.lock()
        let known = fonts[spec]?.0
        lock.unlock()
        return known ?? theme.font(spec)
    }

    func refreshPaintOnly(_ e: Element) {
        guard !e.dirty.contains(.layout), let old = e.textLayout as? TextBox else { return }
        let s = e.style
        guard s.counter.isEmpty else { return }
        let k: TextKey
        let id = LoomHostText.id(s.spans)
        if id != nil || old.key.host != nil {
            let host = hostStatus(id, existing: old.key.host, for: e)
            guard host.matches else {
                e.invalidateLayout()
                e.dirty.insert(.layout)
                onHostLayoutInvalidated?(e)
                return
            }
            if host.resolves {
                e.textStamp = e.styleStamp
                return
            }
            k = hostFallbackKey(key(e, s))
        } else {
            k = key(e, s)
        }
        if old.key == k {
            e.textStamp = e.styleStamp
            return
        }
        _ = box(e, key: k, width: old.width)
    }

    private static func width(_ maxWidth: CGFloat) -> CGFloat {
        maxWidth.isFinite ? max(0, maxWidth.rounded(.down)) : .greatestFiniteMagnitude
    }

    private func current(_ e: Element, width: CGFloat, maxWidth: CGFloat) -> TextBox? {
        guard e.textStamp == e.styleStamp, let b = e.textLayout as? TextBox,
              b.serves(b.key.host == nil ? width : maxWidth) else { return nil }
        if b.themed, b.key.host == nil, b.paletteIdentity != self.current.identity { return nil }
        if b.checksHostRegistration {
            guard let id = b.key.host?.id ?? LoomHostText.id(e.style.spans),
                  hostStatus(id, existing: b.key.host, for: e).matches else { return nil }
        }
        return b
    }

    private func attachHost(_ box: TextBox, to e: Element) {
        e.textLayout = box
        e.textStamp = e.styleStamp
    }

    func prepare(_ jobs: [(key: TextKey, widths: [CGFloat])], attach owners: [Element]? = nil) {
        var requests: [(TextKey, CGFloat)] = []
        var first: [TextKey: Int] = [:]
        first.reserveCapacity(jobs.count)
        var ideal = [TextBox?](repeating: nil, count: owners == nil ? 0 : jobs.count)
        var idealRequest = [Int](repeating: -1, count: ideal.count)
        var duplicates: [(job: Int, of: Int)] = []
        for (j, job) in jobs.enumerated() {
            let probed = job.widths.isEmpty
            if probed, let b = cached(job.key, width: .greatestFiniteMagnitude) {
                if owners != nil { ideal[j] = b }
                continue
            }
            if let f = first[job.key] {
                if owners != nil { duplicates.append((j, f)) }
                continue
            }
            first[job.key] = j
            if !probed, let b = cached(job.key, width: .greatestFiniteMagnitude) {
                if owners != nil { ideal[j] = b }
            } else {
                if owners != nil { idealRequest[j] = requests.count }
                requests.append((job.key, .greatestFiniteMagnitude))
            }
            for w in job.widths where cached(job.key, width: w) == nil { requests.append((job.key, w)) }
        }
        if !requests.isEmpty {
            let boxes = LoomParallel.map(requests.count) { i in layout(requests[i].0, width: requests[i].1, generation: nil) }
            for case let b? in boxes { insert(b, generation: nil) }
            if owners != nil {
                for j in 0..<idealRequest.count where idealRequest[j] >= 0 { ideal[j] = boxes[idealRequest[j]] }
            }
        }
        guard let owners else { return }
        for d in duplicates { ideal[d.job] = ideal[d.of] }
        for j in 0..<owners.count {
            guard let b = ideal[j] else { continue }
            let e = owners[j]
            guard e.awaitsMeasure else { continue }
            e.textLayout = b
            e.textStamp = e.styleStamp
        }
    }

    func isCached(_ k: TextKey, width: CGFloat) -> Bool { cached(k, width: TextSystem.width(width)) != nil }

    func cachedBox(_ k: TextKey, width: CGFloat, generation: Int? = nil) -> TextBox? {
        cached(k, width: TextSystem.width(width), generation: generation)
    }

    func takeDeferred() -> [(element: Element, key: TextKey, width: CGFloat)] {
        defer { deferred = [] }
        return deferred
    }

    private func estimate(_ e: Element, key k: TextKey, width: CGFloat) -> CGSize? {
        if let b = e.textLayout as? TextBox, b.key == k, b.serves(width) { return nil }
        guard cached(k, width: width) == nil, let ideal = cached(k, width: .greatestFiniteMagnitude), ideal.lineHeight > 0 else { return nil }
        deferred.append((e, k, width))
        var lines = max(1, Int((ideal.size.width / max(1, width)).rounded(.up)))
        if k.lineLimit > 0 { lines = min(lines, k.lineLimit) } else if k.truncates { lines = 1 }
        let spacing = k.font.lineHeightBits != 0 ? 0 : floor(ideal.lineHeight * 0.12)
        return CGSize(width: min(ideal.size.width, width), height: CGFloat(lines) * (ideal.lineHeight + spacing))
    }

    func box(_ e: Element, maxWidth: CGFloat) -> TextBox {
        let width = TextSystem.width(maxWidth)
        if let b = current(e, width: width, maxWidth: maxWidth) { hits += 1; return b }
        let (k, hosted) = resolveHost(key(e), reusing: e.textLayout as? TextBox)
        if let hosted {
            attachHost(hosted, to: e)
            return hosted
        }
        return box(e, key: k, width: width)
    }

    private func box(_ e: Element, key k: TextKey, width: CGFloat) -> TextBox {
        if let b = e.textLayout as? TextBox, b.key == k, b.serves(width), adopt(b) {
            hits += 1
            e.textStamp = e.styleStamp
            return b
        }
        e.textStamp = e.styleStamp
        if let b = cached(k, width: width) {
            hits += 1
            e.textLayout = b
            return b
        }
        let b = layout(k, width: width, generation: nil) ?? TextBox(key: k, width: width, lines: [], origins: [], size: .zero)
        mainLayouts += 1
        if b.wrapped && width < .greatestFiniteMagnitude { learn(e.node, width) }
        insert(b, generation: nil)
        e.textLayout = b
        return b
    }

    private func cached(_ k: TextKey, width: CGFloat, generation g: Int? = nil) -> TextBox? {
        let (k, hosted) = resolveHost(k, generation: g)
        if let hosted { return hosted.serves(width) ? hosted : nil }
        lock.lock()
        defer { lock.unlock() }
        var c = BoxCache()
        swap(&c, &boxCache)
        defer { swap(&c, &boxCache) }
        guard g == nil || g == generation, let i = c.index[k], let j = c.entries[Int(i)].boxes.firstIndex(where: { $0.serves(width) }) else { return nil }
        let b = c.entries[Int(i)].boxes[j]
        guard adoptLocked(b) else {
            c.entries[Int(i)].boxes.remove(at: j)
            cacheCount -= 1
            return nil
        }
        c.touch(i)
        return b
    }

    @inline(__always) private func adoptLocked(_ b: TextBox) -> Bool {
        if let host = b.key.host {
            guard let entry = hostEntryLocked(host.id) else { return false }
            return matchesHostLocked(host, id: host.id, entry: entry)
        }
        guard b.paletteIdentity != current.identity else { return true }
        guard b.themed else {
            b.paletteIdentity = current.identity
            return true
        }
        guard b.recolorable, !b.backgroundInks.contains(where: { (current.colorOrNil($0)?.alpha ?? 0) == 0 }) else { return false }
        b.recolor(current)
        return true
    }

    func adopt(_ b: TextBox) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return adoptLocked(b)
    }

    private func insert(_ b: TextBox, generation g: Int?) {
        guard b.key.host == nil else { return }
        lock.lock()
        defer { lock.unlock() }
        if let g = g, g != generation { return }
        var c = BoxCache()
        swap(&c, &boxCache)
        defer { swap(&c, &boxCache) }
        if let i = c.index[b.key] {
            if b.width == .greatestFiniteMagnitude {
                if c.entries[Int(i)].boxes.contains(where: { $0.width == .greatestFiniteMagnitude }) {
                    c.touch(i)
                    return
                }
            } else {
                let finiteLimit = liveResizing ? 1 : 2
                var finiteCount = 0
                var oldestFinite = -1
                for (j, existing) in c.entries[Int(i)].boxes.enumerated() where existing.width < .greatestFiniteMagnitude {
                    if existing.width == b.width {
                        c.touch(i)
                        return
                    }
                    if oldestFinite < 0 { oldestFinite = j }
                    finiteCount += 1
                }
                while finiteCount >= finiteLimit, oldestFinite >= 0 {
                    c.entries[Int(i)].boxes.remove(at: oldestFinite)
                    cacheCount -= 1
                    finiteCount -= 1
                    oldestFinite = c.entries[Int(i)].boxes.firstIndex(where: { $0.width < .greatestFiniteMagnitude }) ?? -1
                }
            }
            c.entries[Int(i)].boxes.append(b)
            c.touch(i)
        } else {
            let i: Int32
            if let slot = c.freeSlots.popLast() {
                i = slot
                c.entries[Int(i)].key = b.key
                c.entries[Int(i)].boxes = [b]
            } else {
                i = Int32(c.entries.count)
                c.entries.append(Entry(key: b.key, boxes: [b], older: -1, newer: -1))
            }
            c.index[b.key] = i
            c.linkNewest(i)
        }
        cacheCount += 1
        while cacheCount > cacheLimit && c.oldest >= 0 {
            let i = c.oldest
            c.unlink(i)
            if let k = c.entries[Int(i)].key { c.index[k] = nil }
            cacheCount -= c.entries[Int(i)].boxes.count
            c.entries[Int(i)].key = nil
            c.entries[Int(i)].boxes = []
            c.freeSlots.append(i)
            evictionCount += 1
        }
    }

    static func ink(_ text: String, _ e: Element) -> ColorRef? { ink(text, e, e.style) }

    static func ink(_ text: String, _ e: Element, _ s: ElementStyle) -> ColorRef? {
        if case let .spans(parsed) = s.spans, parsed.isPlain, s.markdown.isEmpty { return nil }
        if !s.spans.isNull || s.markdown == LoomRichMarkdown.mode { return e.effectiveForeground ?? .token("text") }
        guard !s.markdown.isEmpty, text.contains("[") || (s.markdownInk != nil && text.contains("**")) else { return nil }
        return e.effectiveForeground ?? .token("text")
    }

    static func hasMarkup(_ e: Element) -> Bool { !e.style.markdown.isEmpty || !e.style.spans.isNull }

    static func markup(_ e: Element) -> (string: String, links: [(range: NSRange, target: String)]) {
        if !e.style.spans.isNull { let r = spanText(e.style.spans, markdown: e.style.markdown, boldInk: e.style.markdownInk, linkWeight: e.style.markdownLink); return (r.string, r.links) }
        if e.style.markdown == LoomRichMarkdown.mode { let r = LoomRichMarkdown.parse(e.style.text); return (r.string, r.links) }
        let md = LoomMarkdown.parse(e.style.text, bold: e.style.markdown != LoomMarkdown.linksOnly)
        return (md.string, md.links)
    }

    static func spanText(_ spans: Value, markdown: String, boldInk: ColorRef?, linkWeight: String = "") -> LoomRichText {
        let parsed = LoomSpans.parse(spans)
        guard !markdown.isEmpty else { return parsed }
        let rich = markdown == LoomRichMarkdown.mode
        let bold = markdown != LoomMarkdown.linksOnly
        let ns = parsed.string as NSString
        guard parsed.runs.contains(where: { r in
            let t = ns.substring(with: r.range)
            return rich ? t.contains("*") || t.contains("[") || t.contains("`") || t.contains("~~") || t.contains("||") || t.contains("\\") : LoomMarkdown.needsParsing(t, bold: bold)
        }) else { return parsed }
        var string = ""
        var runs: [LoomRun] = []
        var location = 0
        func append(_ text: String, _ base: LoomRun, _ inner: LoomRun?) {
            let n = text.utf16.count
            guard n > 0 else { return }
            var run = base
            run.location = location
            run.length = n
            if let inner = inner {
                if let w = inner.weight { run.weight = w }
                if inner.italic { run.italic = true }
                if inner.strike { run.strike = true }
                if inner.spoiler { run.spoiler = true }
                if inner.code { run.code = true; run.mono = true; run.background = run.background ?? inner.background }
                if let l = inner.link { run.link = l }
                if inner.weight != nil, run.link == nil, let ink = boldInk { run.color = ink }
            }
            string += text
            location += n
            runs.append(run)
        }
        for base in parsed.runs {
            let t = ns.substring(with: base.range)
            if rich {
                let md = LoomRichMarkdown.parse(t)
                let inner = md.string as NSString
                for r in md.runs where NSMaxRange(r.range) <= inner.length { append(inner.substring(with: r.range), base, r) }
            } else if LoomMarkdown.needsParsing(t, bold: bold) {
                let md = LoomMarkdown.parse(t, bold: bold)
                let inner = md.string as NSString
                var marks = [LoomRun?](repeating: nil, count: inner.length)
                for r in md.bold { for i in r.location..<min(NSMaxRange(r), inner.length) { var m = marks[i] ?? LoomRun(location: 0, length: 0); m.weight = markdown; marks[i] = m } }
                for l in md.links { for i in l.range.location..<min(NSMaxRange(l.range), inner.length) { var m = marks[i] ?? LoomRun(location: 0, length: 0); m.link = l.target; if !linkWeight.isEmpty { m.weight = linkWeight }; marks[i] = m } }
                var i = 0
                while i < inner.length {
                    var j = i + 1
                    while j < inner.length, marks[j] == marks[i] { j += 1 }
                    append(inner.substring(with: NSRange(location: i, length: j - i)), base, marks[i])
                    i = j
                }
            } else {
                append(t, base, nil)
            }
        }
        return LoomRichText(string: string, runs: runs)
    }

    public static func key(text: String, like e: Element) -> TextKey {
        let s = e.style
        let text = s.spans.isNull ? text : ""
        return TextKey(text: text, font: e.effectiveFont, lineLimit: s.lineLimit, align: s.textAlign, strike: s.strikethrough, underline: s.underline, markdown: s.markdown, ink: TextSystem.ink(text, e, s), boldInk: s.markdownInk, spans: s.spans, linkWeight: s.markdownLink, truncation: s.truncation, smooth: s.smoothFonts, legacyStrike: s.legacyStrike, firstLineIndent: s.firstLineIndent, naturalAlignment: s.naturalTextAlignment)
    }

    public func warm(_ keys: [TextKey]) {
        warm(keys.map { ($0, []) }, generation: currentGeneration)
    }

    func warm(_ jobs: [(key: TextKey, widths: [CGFloat])], generation g: Int) {
        for job in jobs {
            var ideal = cached(job.key, width: .greatestFiniteMagnitude, generation: g)
            if ideal == nil {
                guard let b = layout(job.key, width: .greatestFiniteMagnitude, generation: g) else { return }
                insert(b, generation: g)
                lock.lock(); warmedCount += 1; lock.unlock()
                ideal = b
            }
            for w in job.widths where (ideal?.size.width ?? 0) > w && cached(job.key, width: w, generation: g) == nil {
                guard let b = layout(job.key, width: w, generation: g) else { return }
                insert(b, generation: g)
                lock.lock(); warmedCount += 1; lock.unlock()
            }
        }
    }

    func layout(_ k: TextKey, width: CGFloat, generation g: Int?) -> TextBox? {
        let (k, hosted) = resolveHost(k, generation: g)
        if let hosted { return hosted }
        lock.lock()
        if let g = g, g != generation {
            lock.unlock()
            return nil
        }
        let resizing = liveResizing
        let identity = current.identity
        let palette = paletteKey ?? {
            let key = LoomSharedTextBoxes.palette(current)
            paletteKey = key
            return key
        }()
        lock.unlock()
        guard !k.secret, let pool = sharedBoxes else { return shape(k, width: width, generation: g) }
        let shared = LoomSharedTextBoxes.Key(palette: palette, text: k, width: width)
        if let b = pool.get(shared), !b.themed || b.paletteIdentity == identity { return b }
        if width < .greatestFiniteMagnitude, let b = pool.get(LoomSharedTextBoxes.Key(palette: palette, text: k, width: .greatestFiniteMagnitude)), b.serves(width), !b.themed || b.paletteIdentity == identity {
            return b
        }
        guard let b = shape(k, width: width, generation: g) else { return nil }
        if b.images.isEmpty, !resizing || b.width == .greatestFiniteMagnitude {
            pool.set(b.width == .greatestFiniteMagnitude ? LoomSharedTextBoxes.Key(palette: palette, text: k, width: .greatestFiniteMagnitude) : shared, b)
        }
        return b
    }

    private func shape(_ k: TextKey, width: CGFloat, generation g: Int?) -> TextBox? {
        lock.lock()
        if let g = g, g != generation {
            lock.unlock()
            return nil
        }
        layoutCount += 1
        let theme = current
        let known = fonts[k.font]
        lock.unlock()
        let usesNativeFont = theme.nativeFont(k.font) != nil
        let nativeTruncationInk = usesNativeFont && !k.spans.isNull ? k.font.style.flatMap(theme.nativeRichTruncationInk) : nil
        let base: (NSFont, [NSAttributedString.Key: Any], CGFloat, CGFloat)
        if let f = known {
            base = f
        } else {
            let font = theme.font(k.font)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]
            let lh = floor(CTFontGetAscent(font) + CTFontGetDescent(font))
            base = (font, attrs, lh, floor(lh * 0.12))
            lock.lock()
            if g == nil || g == generation { fonts[k.font] = base }
            lock.unlock()
        }
        var attrs = base.1
        if usesNativeFont, k.lineLimit == 1, k.align == .start, !k.text.isEmpty,
           k.font.lineHeightBits == 0, k.spans.isNull, k.markdown.isEmpty, k.firstLineIndent == 0, !k.strike, !k.underline {
            let attributed = NSAttributedString(string: k.text, attributes: attrs)
            let typesetter = CTTypesetterCreateWithAttributedString(attributed)
            let truncation: CTLineTruncationType = k.truncation == 1 ? .middle : (k.truncation == 2 ? .start : .end)
            let (line, truncated, truncationSource) = TextSystem.lastAttributedLine(attributed, typesetter: typesetter, font: base.0, start: 0, maxWidth: width,
                                                                truncation: truncation, useContextColor: true)
            let size = CGSize(width: ceil(TextSystem.attributedLineWidth(line)), height: base.2 + base.3)
            let x = TextSystem.attributedLineContainsRightToLeftRuns(line) ? CGFloat(CTLineGetPenOffsetForFlush(line, 1, Double(size.width))) : 0
            let baseline = CGPoint(x: x, y: base.2 - base.3 * 2)
            let box = TextBox(key: k, width: truncated ? width : .greatestFiniteMagnitude, lines: [line],
                              origins: [baseline], size: size, usesNativeFont: true)
            box.lineHeight = base.2
            box.string = k.text as NSString
            box.paletteIdentity = theme.identity
            box.truncated = truncated
            box.truncationSource = truncationSource
            return box
        }
        if k.strike, k.legacyStrike {
            attrs[LoomLegacyStrike.key] = LoomLegacyStrike.cap(base.0)
        } else if k.strike {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        if k.underline { attrs[TextBox.underlineKey] = true }
        var parsedLinks: [(range: NSRange, target: String)] = []
        var parsedSpoilers: [NSRange] = []
        var parsedEmojis: [(range: NSRange, id: String)] = []
        var parsedImages: [(range: NSRange, image: CGImage)] = []
        var backgrounds: [(range: NSRange, color: CGColor, ascent: CGFloat, descent: CGFloat, badge: Bool, block: Bool, pad: CGFloat)] = []
        var inks: [TextInk] = []
        var backgroundInks: [ColorRef] = []
        var imageNames: [String] = []
        var hiddenBackground = false
        var quoteRanges: [(range: NSRange, quote: LoomQuote)] = []
        var string: NSAttributedString
        if case let .spans(parsed) = k.spans, parsed.isPlain, k.markdown.isEmpty {
            string = NSAttributedString(string: parsed.string, attributes: attrs)
        } else if !k.spans.isNull || k.markdown == LoomRichMarkdown.mode {
            let rich = !k.spans.isNull ? TextSystem.spanText(k.spans, markdown: k.markdown, boldInk: k.boldInk, linkWeight: k.linkWeight) : LoomRichMarkdown.parse(k.text)
            let built = richString(rich, k, attrs, base.0, theme: theme)
            string = built.string
            parsedLinks = rich.links
            parsedSpoilers = rich.spoilers
            parsedEmojis = rich.emojis
            for item in rich.images {
                if let image = theme.images?(item.name) {
                    parsedImages.append((item.range, image))
                    imageNames.append(item.name)
                }
            }
            backgrounds = built.backgrounds
            backgroundInks = built.backgroundInks
            inks = built.inks
            hiddenBackground = built.hiddenBackground
            quoteRanges = rich.quotes
        } else if !k.markdown.isEmpty, LoomMarkdown.needsParsing(k.text, bold: k.markdown != LoomMarkdown.linksOnly) {
            let md = LoomMarkdown.parse(k.text, bold: k.markdown != LoomMarkdown.linksOnly)
            let rich = NSMutableAttributedString(string: md.string, attributes: attrs)
            if !md.bold.isEmpty {
                var spec = k.font
                spec.weight = k.markdown
                let bold = theme.font(spec)
                for r in md.bold { rich.addAttribute(.font, value: bold, range: r) }
            }
            if !k.linkWeight.isEmpty, !md.links.isEmpty {
                var spec = k.font
                spec.weight = k.linkWeight
                let font = theme.font(spec)
                for l in md.links { rich.addAttribute(.font, value: font, range: l.range) }
            }
            if !md.links.isEmpty || (k.boldInk != nil && !md.bold.isEmpty) {
                let all = NSRange(location: 0, length: rich.length)
                rich.removeAttribute(NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String), range: all)
                rich.addAttribute(.foregroundColor, value: NSColor(cgColor: theme.color(k.ink, default: "text")) ?? NSColor.textColor, range: all)
                rich.addAttribute(TextBox.inkKey, value: TextSystem.ink(k.ink, "text", &inks), range: all)
                let link = NSColor(cgColor: theme.color(.token("link"), default: "accent")) ?? NSColor.linkColor
                if let boldInk = k.boldInk, let color = NSColor(cgColor: theme.color(boldInk, default: "text")) {
                    let index = TextSystem.ink(boldInk, "text", &inks)
                    for r in md.bold {
                        rich.addAttribute(.foregroundColor, value: color, range: r)
                        rich.addAttribute(TextBox.inkKey, value: index, range: r)
                    }
                }
                if !md.links.isEmpty {
                    let index = TextSystem.ink(.token("link"), "accent", &inks)
                    for l in md.links {
                        rich.addAttribute(.foregroundColor, value: link, range: l.range)
                        rich.addAttribute(TextBox.inkKey, value: index, range: l.range)
                    }
                }
            }
            parsedLinks = md.links
            string = rich
        } else {
            string = NSAttributedString(string: k.text, attributes: attrs)
        }
        let strikes = !inks.isEmpty && (k.strike || string.length > 0 && TextSystem.hasStrike(string))
        var legacyStrikes: [LoomLegacyStrike] = []
        if k.legacyStrike, string.length > 0 { (string, legacyStrikes) = LoomLegacyStrike.extract(string, base: base.0) }
        let css = k.font.lineHeightBits != 0 ? k.font.lineHeight(pointSize: base.0.pointSize) : nil
        let lineHeight = css ?? base.2
        let spacing = css == nil ? base.3 : 0
        let cssBaseline: CGFloat = css.map { l in
            let a = CTFontGetAscent(base.0), d = CTFontGetDescent(base.0)
            return (l - (a + d)) / 2 + a
        } ?? 0
        func baseline(_ k: Int) -> CGFloat {
            if css != nil { return ((CGFloat(k) * lineHeight + cssBaseline) * 2).rounded() / 2 }
            let before = k == 0 ? 0 : CGFloat(k) * lineHeight + CGFloat(k - 1) * spacing
            return floor(before + lineHeight - spacing * 2) + (k > 0 ? spacing : 0)
        }
        let firstLineIndent = min(k.firstLineIndent, max(0, width - 1))
        if quoteRanges.isEmpty, CGFloat(string.length) * base.0.pointSize * 0.12 <= width - firstLineIndent, !string.string.contains("\n") {
            let line = CTLineCreateWithAttributedString(string)
            let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
            let occupied = w + firstLineIndent
            if occupied <= width {
                let free = ceil(occupied) - occupied
                let trailing = k.align == .end || (k.naturalAlignment && TextSystem.attributedLineContainsRightToLeftRuns(line))
                let x = firstLineIndent + (k.align == .center ? free / 2 : (trailing ? free : 0))
                let cacheWidth = firstLineIndent == k.firstLineIndent ? CGFloat.greatestFiniteMagnitude : width
                let box = TextBox(key: k, width: cacheWidth, lines: [line], origins: [CGPoint(x: x, y: baseline(0))], size: CGSize(width: ceil(occupied), height: lineHeight + spacing), usesNativeFont: usesNativeFont)
                box.links = parsedLinks
                box.spoilers = parsedSpoilers
                box.emojis = parsedEmojis
                box.images = parsedImages
                box.imageScale = theme.resolvedImageScale(fallback: scale)
                box.backgrounds = backgrounds
                box.inks = inks
                box.backgroundInks = backgroundInks
                box.imageNames = imageNames
                box.hasStrike = strikes
                box.legacyStrikes = legacyStrikes
                box.hiddenBackground = hiddenBackground
                box.paletteIdentity = theme.identity
                box.string = string.string as NSString
                box.lineHeight = lineHeight
                return box
            }
        }
        let typesetter = CTTypesetterCreateWithAttributedString(string)
        let length = string.length
        var lines: [CTLine] = []
        var origins: [CGPoint] = []
        var truncated = false
        var truncationSource: CTLine?
        var start = 0
        var maxW: CGFloat = 0
        var y: CGFloat = 0
        let limit = k.lineLimit > 0 ? k.lineLimit : (k.truncates ? 1 : Int.max)
        let breakWidth = k.truncation == TextKey.balance && limit == Int.max ? TextSystem.balancedWidth(typesetter, length: length, width: width) : width
        var quoteBoxes: [TextQuote] = []
        if !quoteRanges.isEmpty {
            let q = TextSystem.quotedLines(typesetter, length: length, width: width, limit: limit, quotes: quoteRanges, lineHeight: lineHeight, spacing: spacing, truncation: Int(k.truncation), attrs: attrs)
            lines = q.lines
            origins = q.origins
            maxW = q.width
            y = q.height
            truncated = q.truncated
            truncationSource = q.source
            quoteBoxes = q.rects.map { r in
                let quote = quoteRanges[r.quote].quote
                return TextQuote(frame: r.frame, color: theme.color(quote.color, default: "accent"), secondary: quote.secondary.map { theme.color($0, default: "accent") }, tertiary: quote.tertiary.map { theme.color($0, default: "accent") }, icon: quote.icon.flatMap { theme.images?($0) })
            }
        } else {
            while start < length {
                let indent = lines.isEmpty ? firstLineIndent : 0
                let lineWidth = breakWidth - indent
                var count = CTTypesetterSuggestLineBreak(typesetter, start, Double(lineWidth))
                if count <= 0 { count = 1 }
                var line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
                let isLast = lines.count + 1 == limit && start + count < length
                if isLast {
                    let rest = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: length - start))
                    var tokenAttributes = attrs
                    if usesNativeFont && (!inks.isEmpty || nativeTruncationInk != nil) {
                        let ink: Int
                        if let nativeTruncationInk {
                            ink = TextSystem.ink(nativeTruncationInk, "text", &inks)
                        } else {
                            let cluster = max(1, CTTypesetterSuggestClusterBreak(typesetter, start, Double(lineWidth)))
                            let index = min(length - 1, start + cluster - 1)
                            ink = TextSystem.attributedTruncationInk(string, near: index)
                        }
                        tokenAttributes.removeValue(forKey: NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String))
                        tokenAttributes[.foregroundColor] = NSColor(cgColor: theme.color(inks[ink].ref, default: inks[ink].fallback))
                        tokenAttributes[TextBox.inkKey] = ink
                    }
                    tokenAttributes[TextBox.truncationTokenKey] = true
                    truncationSource = rest
                    let token = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: tokenAttributes))
                    line = CTLineCreateTruncatedLine(rest, Double(lineWidth), k.truncation == 1 ? .middle : (k.truncation == 2 ? .start : .end), token) ?? line
                    truncated = true
                }
                let w = min(width, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line)))
                maxW = max(maxW, min(width, w + indent))
                lines.append(line)
                origins.append(CGPoint(x: indent, y: baseline(lines.count - 1)))
                y += lineHeight + spacing
                start += count
                if isLast || lines.count >= limit { break }
            }
        }
        if lines.isEmpty { y = lineHeight + spacing }
        let size = CGSize(width: ceil(maxW), height: y)
        if (k.align != .start || k.naturalAlignment), quoteBoxes.isEmpty {
            for i in 0..<lines.count {
                if k.naturalAlignment && !TextSystem.attributedLineContainsRightToLeftRuns(lines[i]) { continue }
                let w = CGFloat(CTLineGetTypographicBounds(lines[i], nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(lines[i]))
                let free = size.width - w - origins[i].x
                origins[i].x += k.align == .center ? free / 2 : free
            }
        }
        let box = TextBox(key: k, width: width, lines: lines, origins: origins, size: size, usesNativeFont: usesNativeFont)
        box.links = parsedLinks
        box.spoilers = parsedSpoilers
        box.emojis = parsedEmojis
        box.images = parsedImages
        box.imageScale = theme.resolvedImageScale(fallback: scale)
        box.backgrounds = backgrounds
        box.inks = inks
        box.backgroundInks = backgroundInks
        box.imageNames = imageNames
        box.hasStrike = strikes
        box.legacyStrikes = legacyStrikes
        box.hiddenBackground = hiddenBackground
        box.paletteIdentity = theme.identity
        box.string = string.string as NSString
        box.lineHeight = lineHeight
        box.wrapped = true
        box.truncated = truncated
        box.truncationSource = truncationSource
        box.quotes = quoteBoxes
        return box
    }

    static func balancedWidth(_ typesetter: CTTypesetter, length: Int, width: CGFloat) -> CGFloat {
        func lines(_ w: CGFloat, stopAfter limit: Int) -> Int {
            var start = 0, n = 0
            while start < length && n <= limit {
                start += max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(w)))
                n += 1
            }
            return n
        }
        let target = lines(width, stopAfter: .max)
        guard target > 1, width < .greatestFiniteMagnitude else { return width }
        var low: CGFloat = 1
        var high = width
        while high - low > 1 {
            let middle = floor((low + high) / 2)
            if lines(middle, stopAfter: target) > target { low = middle } else { high = middle }
        }
        return high
    }

    static func hasEmoji(_ s: ElementStyle) -> Bool {
        let spans = s.spans
        return !spans.isNull && LoomSpans.hasEmoji(spans)
    }

    static func hasSpoilers(_ s: ElementStyle) -> Bool {
        if !s.spans.isNull { return LoomSpans.hasSpoiler(s.spans) || (s.markdown == LoomRichMarkdown.mode && s.text.contains("||")) }
        return s.markdown == LoomRichMarkdown.mode && s.text.contains("||")
    }

    public func firstBaseline(_ element: Element) -> CGFloat? {
        if let c = element.textLayout as? CounterBox { return c.baseline }
        return (element.textLayout as? TextBox)?.origins.first?.y
    }

    static func ink(_ ref: ColorRef?, _ fallback: String, _ inks: inout [TextInk]) -> Int {
        let ink = TextInk(ref: ref, fallback: fallback)
        if let i = inks.firstIndex(of: ink) { return i }
        inks.append(ink)
        return inks.count - 1
    }

    static func hasStrike(_ string: NSAttributedString) -> Bool {
        var found = false
        string.enumerateAttribute(.strikethroughStyle, in: NSRange(location: 0, length: string.length), options: []) { value, _, stop in
            if value != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    private func richString(_ rich: LoomRichText, _ k: TextKey, _ attrs: [NSAttributedString.Key: Any], _ baseFont: NSFont, theme: LoomTheme) -> (string: NSAttributedString, backgrounds: [(range: NSRange, color: CGColor, ascent: CGFloat, descent: CGFloat, badge: Bool, block: Bool, pad: CGFloat)], backgroundInks: [ColorRef], inks: [TextInk], hiddenBackground: Bool) {
        let out = NSMutableAttributedString(string: rich.string, attributes: attrs)
        let all = NSRange(location: 0, length: out.length)
        var backgrounds: [(range: NSRange, color: CGColor, ascent: CGFloat, descent: CGFloat, badge: Bool, block: Bool, pad: CGFloat)] = []
        var backgroundInks: [ColorRef] = []
        var inks: [TextInk] = []
        var hiddenBackground = false
        let colored = rich.runs.contains { $0.color != nil || $0.link != nil || $0.emoji != nil || $0.image != nil }
        if colored {
            out.removeAttribute(NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String), range: all)
            out.addAttribute(.foregroundColor, value: NSColor(cgColor: theme.color(k.ink, default: "text")) ?? NSColor.textColor, range: all)
            out.addAttribute(TextBox.inkKey, value: TextSystem.ink(k.ink, "text", &inks), range: all)
        }
        for run in rich.runs where NSMaxRange(run.range) <= out.length {
            var font = baseFont
            if run.weight != nil || run.mono || run.size != nil || run.code {
                var spec = k.font
                if let w = run.weight { spec.weight = w }
                if run.mono { spec.monospaced = true; spec.digits = nil }
                if let size = run.size { spec.size = CGFloat(size) } else if run.code { spec.size = max(1, (spec.size ?? theme.font(k.font).pointSize) - 1) }
                font = theme.font(spec)
            }
            if run.rounded, #available(macOS 10.15, *), let d = font.fontDescriptor.withDesign(.rounded), let r = NSFont(descriptor: d, size: font.pointSize) {
                font = r
            }
            if run.italic {
                let d = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic))
                font = NSFont(descriptor: d, size: font.pointSize) ?? font
            }
            if font !== baseFont { out.addAttribute(.font, value: font, range: run.range) }
            if let name = run.image {
                out.addAttribute(.foregroundColor, value: NSColor.clear, range: run.range)
                out.removeAttribute(TextBox.inkKey, range: run.range)
                if let image = theme.images?(name) {
                    let placeholder = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(out.attributedSubstring(from: run.range)), nil, nil, nil)
                    out.addAttribute(.kern, value: CGFloat(image.width) / theme.resolvedImageScale(fallback: scale) - CGFloat(placeholder), range: run.range)
                }
            } else if run.emoji != nil {
                out.addAttribute(.foregroundColor, value: NSColor.clear, range: run.range)
                out.removeAttribute(TextBox.inkKey, range: run.range)
            } else if let c = run.color {
                out.addAttribute(.foregroundColor, value: NSColor(cgColor: theme.color(c, default: "text")) ?? NSColor.textColor, range: run.range)
                out.addAttribute(TextBox.inkKey, value: TextSystem.ink(c, "text", &inks), range: run.range)
            } else if run.link != nil {
                out.addAttribute(.foregroundColor, value: NSColor(cgColor: theme.color(.token("link"), default: "accent")) ?? NSColor.linkColor, range: run.range)
                out.addAttribute(TextBox.inkKey, value: TextSystem.ink(.token("link"), "accent", &inks), range: run.range)
            }
            if run.strike { out.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: run.range) }
            if run.underline { out.addAttribute(TextBox.underlineKey, value: true, range: run.range) }
            if let bg = run.background, !bg.isLiteral, (theme.colorOrNil(bg)?.alpha ?? 0) == 0 { hiddenBackground = true }
            if let bg = run.background, let color = theme.colorOrNil(bg), color.alpha > 0 {
                let pad = run.backgroundPadding.map { CGFloat($0) } ?? TextBox.codePad
                backgrounds.append((run.range, color, CTFontGetAscent(font), CTFontGetDescent(font), run.badge, run.block, pad))
                backgroundInks.append(bg)
                if run.badge || run.block || pad == 0 { continue }
                let last = NSRange(location: NSMaxRange(run.range) - 1, length: 1)
                out.addAttribute(.kern, value: pad, range: last)
                if run.location > 0 {
                    let before = NSRange(location: run.location - 1, length: 1)
                    let k0 = (out.attribute(.kern, at: before.location, effectiveRange: nil) as? CGFloat) ?? 0
                    out.addAttribute(.kern, value: k0 + pad, range: before)
                }
            }
        }
        return (out, backgrounds, backgroundInks, inks, hiddenBackground)
    }

    public func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
        let width = TextSystem.width(maxWidth)
        if let b = current(element, width: width, maxWidth: maxWidth) { hits += 1; return b.size }
        if !element.style.counter.isEmpty { return counterBox(element).size }
        let (k, hosted) = resolveHost(key(element), reusing: element.textLayout as? TextBox)
        if let hosted {
            attachHost(hosted, to: element)
            return hosted.size
        }
        if deferring, let size = estimate(element, key: k, width: width) { return size }
        return box(element, key: k, width: width).size
    }

    func box(for k: TextKey) -> TextBox {
        if let b = cached(k, width: .greatestFiniteMagnitude) { hits += 1; return b }
        let b = layout(k, width: .greatestFiniteMagnitude, generation: nil) ?? TextBox(key: k, width: .greatestFiniteMagnitude, lines: [], origins: [], size: .zero)
        insert(b, generation: nil)
        return b
    }

    public func imageSize(_ element: Element) -> CGSize {
        let s = element.style
        let f = element.effectiveFont
        let side = f.size ?? theme.fontSizes[f.style ?? "body"]?.0 ?? 16
        if s.width == nil, s.height == nil, !s.image.isEmpty {
            let imageScale = theme.resolvedImageScale(fallback: scale)
            if let images, images.handles(s.image) {
                let key = ImageSizeKey(name: s.image, scale: imageScale)
                lock.lock()
                let cached = imageSizes[key]
                lock.unlock()
                if let cached { return cached }
                if let resolved = images.imageSize(s.image, scale: imageScale) {
                    lock.lock()
                    if imageSizes.count >= 512 { imageSizes.removeAll(keepingCapacity: true) }
                    imageSizes[key] = resolved
                    lock.unlock()
                    return resolved
                }
            } else if let img = theme.images?(s.image) {
                let check = s.checkmark
                if !check.isEmpty, let mark = theme.images?(check) {
                    return CGSize(width: CGFloat(max(img.width, mark.width)) / imageScale, height: CGFloat(max(img.height, mark.height)) / imageScale)
                }
                return CGSize(width: CGFloat(img.width) / imageScale, height: CGFloat(img.height) / imageScale)
            }
        }
        let w = s.width.flatMap { $0.isFinite ? $0 : nil }
        let h = s.height.flatMap { $0.isFinite ? $0 : nil }
        return CGSize(width: w ?? h ?? side + 4, height: h ?? w ?? side + 4)
    }
}


final class LoomSharedTextBoxes {
    struct Key: Hashable {
        let palette: Int
        let text: TextKey
        let width: CGFloat
    }

    static let shared = LoomSharedTextBoxes(limit: 1024)

    private let limit: Int
    private struct WeakBox {
        weak var box: TextBox?
    }
    private var boxes: [Key: WeakBox] = [:]
    private var order: [Key] = []
    private var head = 0
    private let lock = NSLock()

    init(limit: Int) { self.limit = limit }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return boxes.count
    }

    func get(_ key: Key) -> TextBox? {
        lock.lock()
        defer { lock.unlock() }
        return boxes[key]?.box
    }

    func set(_ key: Key, _ box: TextBox) {
        lock.lock()
        defer { lock.unlock() }
        guard boxes.updateValue(WeakBox(box: box), forKey: key) == nil else { return }
        if order.count < limit {
            order.append(key)
        } else {
            boxes[order[head]] = nil
            order[head] = key
            head = (head + 1) % limit
        }
    }

    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        boxes.removeAll()
        order.removeAll()
        head = 0
    }

    private static let paletteLock = NSLock()
    private static var lastPalette: (colors: [String: CGColor], fonts: [String: (CGFloat, String)], nativeFonts: [String: NSFont], dark: Bool, key: Int)?

    static func palette(_ theme: LoomTheme) -> Int {
        paletteLock.lock()
        defer { paletteLock.unlock() }
        if let last = lastPalette, last.dark == theme.isDark, last.colors == theme.colors, last.nativeFonts == theme.nativeFonts, last.fonts.count == theme.fontSizes.count,
           last.fonts.allSatisfy({ k, v in theme.fontSizes[k].map { $0.0 == v.0 && $0.1 == v.1 } ?? false }) {
            return last.key
        }
        let key = hash(theme)
        lastPalette = (theme.colors, theme.fontSizes, theme.nativeFonts, theme.isDark, key)
        return key
    }

    private static func hash(_ theme: LoomTheme) -> Int {
        var colorHash = 0
        for (k, c) in theme.colors {
            var h = Hasher()
            h.combine(k)
            if let comps = c.components { for v in comps { h.combine(v) } }
            colorHash = colorHash &+ h.finalize()
        }
        var fontHash = 0
        for (k, f) in theme.fontSizes {
            var h = Hasher()
            h.combine(k)
            h.combine(f.0)
            h.combine(f.1)
            fontHash = fontHash &+ h.finalize()
        }
        var h = Hasher()
        h.combine(colorHash)
        h.combine(fontHash)
        h.combine(theme.nativeFonts)
        h.combine(theme.isDark)
        return h.finalize()
    }
}
