import AppKit

struct LoomLegacyStrike: Equatable {
    static let key = NSAttributedString.Key("LoomLegacyStrike")

    let range: NSRange
    let cap: CGFloat
    let ink: Int?
    let color: CGColor?

    static func cap(_ font: NSFont) -> NSNumber {
        NSNumber(value: Double(CTFontGetCapHeight(font as CTFont)))
    }

    static func extract(_ string: NSAttributedString, base: NSFont) -> (NSAttributedString, [LoomLegacyStrike]) {
        let all = NSRange(location: 0, length: string.length)
        var found = false
        string.enumerateAttributes(in: all, options: []) { attributes, _, stop in
            if attributes[.strikethroughStyle] != nil || attributes[key] != nil {
                found = true
                stop.pointee = true
            }
        }
        guard found else { return (string, []) }
        let out = string.mutableCopy() as! NSMutableAttributedString
        out.enumerateAttributes(in: all, options: []) { attributes, range, _ in
            guard attributes[.strikethroughStyle] != nil || attributes[key] != nil else { return }
            out.removeAttribute(.strikethroughStyle, range: range)
            out.addAttribute(key, value: cap(attributes[.font] as? NSFont ?? base), range: range)
        }
        var strikes: [LoomLegacyStrike] = []
        out.enumerateAttributes(in: all, options: []) { attributes, range, _ in
            guard let cap = attributes[key] as? NSNumber else { return }
            strikes.append(LoomLegacyStrike(range: range, cap: CGFloat(cap.doubleValue), ink: attributes[TextBox.inkKey] as? Int, color: color(attributes[.foregroundColor])))
        }
        return (out, strikes)
    }

    private static func color(_ value: Any?) -> CGColor? {
        guard let value else { return nil }
        if let value = value as? NSColor { return value.cgColor }
        if CFGetTypeID(value as CFTypeRef) == CGColor.typeID { return (value as! CGColor) }
        return nil
    }
}

extension TextBox {
    func drawLegacyStrikes(color: CGColor, in ctx: CGContext) {
        let colors = inkColors
        for (line, o) in zip(lines, origins) {
            let r = CTLineGetStringRange(line)
            let lineRange = NSRange(location: r.location, length: r.length)
            for strike in legacyStrikes {
                let range = NSIntersectionRange(strike.range, lineRange)
                guard range.length > 0 else { continue }
                let lower = floor(CTLineGetOffsetForStringIndex(line, range.location, nil))
                var upper = ceil(CTLineGetOffsetForStringIndex(line, min(NSMaxRange(range), NSMaxRange(lineRange)), nil))
                if lower > 0, upper == 0 {
                    upper = ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line)))
                }
                if lower == 0, !NSLocationInRange(CTLineGetStringIndexForPosition(line, CGPoint(x: lower, y: 0)), range) { continue }
                let fill = strike.ink.flatMap { i in colors.flatMap { i < $0.count ? $0[i] : nil } } ?? strike.color ?? color
                ctx.setFillColor(fill)
                ctx.fill(CGRect(x: o.x + min(lower, upper), y: o.y - strike.cap / 2, width: abs(upper - lower), height: 1))
            }
        }
        ctx.setFillColor(color)
    }
}
