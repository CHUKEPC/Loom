import AppKit
import CoreText
import LoomCore

struct TextQuote {
    var frame: CGRect
    var color: CGColor
    var secondary: CGColor?
    var tertiary: CGColor?
    var icon: CGImage?
}

extension TextSystem {
    static let quoteRadius: CGFloat = 3
    static let quoteBar: CGFloat = 3
    static let quoteGap: CGFloat = 20

    static func quotedLines(_ typesetter: CTTypesetter, length: Int, width: CGFloat, limit: Int, quotes: [(range: NSRange, quote: LoomQuote)], lineHeight: CGFloat, spacing: CGFloat, truncation: Int, attrs: [NSAttributedString.Key: Any]) -> (lines: [CTLine], origins: [CGPoint], width: CGFloat, height: CGFloat, truncated: Bool, rects: [(frame: CGRect, quote: Int)], source: CTLine?) {
        func quote(at index: Int) -> Int? {
            guard length > 0 else { return nil }
            let p = min(index, length - 1)
            return quotes.firstIndex { NSLocationInRange(p, $0.range) }
        }
        func quote(in range: NSRange) -> Int? {
            quotes.lastIndex { NSIntersectionRange($0.range, range).length > 0 }
        }
        var lines: [CTLine] = []
        var origins: [CGPoint] = []
        var rects: [(frame: CGRect, quote: Int)] = []
        var height: CGFloat = 0
        var maxW: CGFloat = 0
        var first = true
        var wasQuoted = false
        var truncated = false
        var source: CTLine?
        var start = 0
        while true {
            var breakInset: CGFloat = 0
            var offset: CGFloat = 0
            var additional: CGFloat = 0
            var quotedSpace: CGFloat?
            if let qi = quote(at: start) {
                let space = CGFloat(quotes[qi].quote.space)
                breakInset = space * 2 + quoteGap
                offset = space * 2
                additional = breakInset
                if !wasQuoted { height += space + spacing }
                quotedSpace = space
                wasQuoted = true
            } else {
                wasQuoted = false
            }
            var originY = floor(height + lineHeight - spacing * 2)
            if !first { originY += spacing }
            let isLastAllowed = limit != Int.max && lines.count == limit - 1
            let breakWidth = width - breakInset
            let count: Int
            if isLastAllowed && start < length && breakWidth > 0 && breakWidth.isFinite {
                count = 1
            } else {
                count = CTTypesetterSuggestLineBreak(typesetter, start, Double(breakWidth))
            }
            if isLastAllowed && count > 0 {
                if first { first = false } else { height += spacing }
                let original = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: length - start))
                var measured = CGFloat(CTLineGetTypographicBounds(original, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(original))
                var line = original
                if measured >= width {
                    var tokenAttributes = attrs
                    tokenAttributes[TextBox.truncationTokenKey] = true
                    source = original
                    let token = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: tokenAttributes))
                    line = CTLineCreateTruncatedLine(original, Double(width), truncation == 1 ? .middle : (truncation == 2 ? .start : .end), token) ?? token
                    measured = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
                    truncated = true
                }
                let lineWidth = ceil(measured)
                height += lineHeight + spacing
                maxW = max(maxW, lineWidth + additional)
                lines.append(line)
                origins.append(CGPoint(x: offset, y: originY))
                break
            }
            guard count > 0 else {
                if !lines.isEmpty { height += spacing }
                break
            }
            if first { first = false } else { height += spacing }
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
            let lineWidth = ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line)))
            height += lineHeight
            maxW = max(maxW, lineWidth + additional)
            if let qi = quote(in: NSRange(location: start, length: count)) {
                let space = CGFloat(quotes[qi].quote.space) * 2
                rects.append((CGRect(x: 0, y: originY - lineHeight, width: lineWidth + max(space + quoteGap, additional), height: lineHeight + space), qi))
            }
            lines.append(line)
            origins.append(CGPoint(x: offset, y: originY))
            start += count
            if let space = quotedSpace, start >= length || quote(at: start) == nil {
                height += space + space / 2
            }
        }
        if lines.isEmpty { height = lineHeight + spacing }
        return (lines, origins, maxW, height, truncated, combine(rects), source)
    }

    static func combine(_ rects: [(frame: CGRect, quote: Int)]) -> [(frame: CGRect, quote: Int)] {
        guard rects.count > 1 else { return rects }
        var result: [(frame: CGRect, quote: Int)] = []
        var big = rects[0]
        var maxW = big.frame.width
        for i in 1..<rects.count {
            let current = rects[i]
            if current.frame.intersects(big.frame) {
                big.frame = big.frame.union(current.frame)
                if i == rects.count - 1 { result.append(big) }
            } else {
                result.append(big)
                if i == rects.count - 1 { result.append(current) } else { big = current }
            }
            maxW = max(maxW, current.frame.width)
        }
        return result.map { (CGRect(origin: $0.frame.origin, size: CGSize(width: maxW, height: $0.frame.height)), $0.quote) }
    }
}

extension TextBox {
    func drawQuotes(in ctx: CGContext) {
        let radius = TextSystem.quoteRadius
        for q in quotes {
            let frame = q.frame
            ctx.setFillColor(q.color.copy(alpha: q.color.alpha * 0.1) ?? q.color)
            ctx.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()
            if let icon = q.icon {
                let size = CGSize(width: CGFloat(icon.width) / imageScale, height: CGFloat(icon.height) / imageScale)
                let rect = CGRect(origin: CGPoint(x: frame.maxX - 4 - size.width, y: frame.minY + 4), size: size)
                ctx.saveGState()
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.translateBy(x: -rect.midX, y: -rect.midY)
                ctx.clip(to: rect, mask: icon)
                ctx.setFillColor(q.color)
                ctx.fill(rect)
                ctx.restoreGState()
            }
            ctx.saveGState()
            TextBox.drawQuoteBar(ctx, frame: frame, radius: radius, lineWidth: TextSystem.quoteBar, tint: q.color, secondary: q.secondary, tertiary: q.tertiary)
            ctx.restoreGState()
        }
    }

    static func drawQuoteBar(_ ctx: CGContext, frame: CGRect, radius: CGFloat, lineWidth: CGFloat, tint: CGColor, secondary: CGColor?, tertiary: CGColor?) {
        let bar = CGRect(x: frame.minX, y: frame.minY, width: lineWidth, height: frame.height)
        ctx.move(to: CGPoint(x: bar.minX, y: bar.minY + radius))
        ctx.addArc(tangent1End: CGPoint(x: bar.minX, y: bar.minY), tangent2End: CGPoint(x: bar.minX + radius, y: bar.minY), radius: radius)
        ctx.addLine(to: CGPoint(x: bar.minX + radius, y: bar.maxY))
        ctx.addArc(tangent1End: CGPoint(x: bar.minX, y: bar.maxY), tangent2End: CGPoint(x: bar.minX, y: bar.maxY - radius), radius: radius)
        ctx.closePath()
        ctx.clip()
        guard let secondary else {
            ctx.setFillColor(tint)
            ctx.fill(bar)
            return
        }
        let monochrome = abs(secondary.alpha - 0.2) < 0.001
        let dashHeight: CGFloat = tertiary != nil ? 6 : 9
        let dashOffset: CGFloat = tertiary != nil ? (monochrome ? -2 : 0) : (monochrome ? -4 : 5)
        if monochrome {
            ctx.setFillColor(tint.copy(alpha: tint.alpha * 0.2) ?? tint)
            ctx.fill(bar)
            ctx.setFillColor(tint)
        } else {
            ctx.setFillColor(tint)
            ctx.fill(bar)
            ctx.setFillColor(secondary)
        }
        func dashes() {
            ctx.translateBy(x: frame.minX, y: frame.minY + dashOffset)
            var offset: CGFloat = 0
            while offset < frame.height {
                ctx.move(to: CGPoint(x: 0, y: 3))
                ctx.addLine(to: CGPoint(x: lineWidth, y: 0))
                ctx.addLine(to: CGPoint(x: lineWidth, y: dashHeight))
                ctx.addLine(to: CGPoint(x: 0, y: dashHeight + 3))
                ctx.closePath()
                ctx.fillPath()
                ctx.translateBy(x: 0, y: 18)
                offset += 18
            }
        }
        ctx.saveGState()
        dashes()
        ctx.restoreGState()
        if let tertiary {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: dashHeight)
            ctx.setFillColor(monochrome ? (tint.copy(alpha: 0.4) ?? tint) : tertiary)
            dashes()
            ctx.restoreGState()
        }
    }
}
