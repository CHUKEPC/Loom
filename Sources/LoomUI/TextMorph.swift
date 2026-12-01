import AppKit
import CoreText
import LoomCore

enum TextMorphDiff {
    static let tokenCells = 40_000
    static let graphemeSpan = 48
    private static let maxBoundaryExpand = 16

    struct Grapheme {
        let location: Int
        let text: String
        let kind: Kind
    }

    enum Kind {
        case word, space, mark
    }

    struct Token {
        let first: Int
        let end: Int
        let text: String
    }

    struct Window {
        let a: NSRange
        let b: NSRange
        var delta: Int { b.length - a.length }
    }

    static func graphemes(_ s: NSString) -> [Grapheme] {
        graphemes(s, in: NSRange(location: 0, length: s.length))
    }

    static func graphemes(_ s: NSString, in range: NSRange) -> [Grapheme] {
        guard range.length > 0 else { return [] }
        var out: [Grapheme] = []
        out.reserveCapacity(range.length)
        s.enumerateSubstrings(in: range, options: .byComposedCharacterSequences) { sub, r, _, _ in
            let text = sub ?? ""
            out.append(Grapheme(location: r.location, text: text, kind: kind(text)))
        }
        return out
    }

    static func kind(_ g: String) -> Kind {
        guard let u = g.unicodeScalars.first else { return .space }
        if CharacterSet.whitespacesAndNewlines.contains(u) { return .space }
        if CharacterSet.alphanumerics.contains(u) { return .word }
        return .mark
    }

    static func isSpaceUnit(_ s: NSString, at index: Int) -> Bool {
        let c = s.character(at: index)
        if c < 0x80 {
            return c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0B || c == 0x0C
        }
        let r = s.rangeOfComposedCharacterSequence(at: index)
        return kind(s.substring(with: r)) == .space
    }

    static func tokens(_ g: [Grapheme]) -> [Token] {
        var out: [Token] = []
        var i = 0
        while i < g.count {
            switch g[i].kind {
            case .space:
                i += 1
            case .mark:
                out.append(Token(first: i, end: i + 1, text: g[i].text))
                i += 1
            case .word:
                var e = i + 1
                var text = g[i].text
                while e < g.count, g[e].kind == .word {
                    text += g[e].text
                    e += 1
                }
                out.append(Token(first: i, end: e, text: text))
                i = e
            }
        }
        return out
    }

    static func window(_ a: NSString, _ b: NSString, expandToSpace: Bool = false) -> Window {
        let lenA = a.length, lenB = b.length
        let minLen = min(lenA, lenB)
        var prefix = 0
        if minLen > 0, a.character(at: 0) == b.character(at: 0) {
            let chunk = 256
            withUnsafeTemporaryAllocation(of: unichar.self, capacity: chunk) { ba in
                withUnsafeTemporaryAllocation(of: unichar.self, capacity: chunk) { bb in
                    let pa = ba.baseAddress!, pb = bb.baseAddress!
                    while prefix < minLen {
                        let n = min(chunk, minLen - prefix)
                        a.getCharacters(pa, range: NSRange(location: prefix, length: n))
                        b.getCharacters(pb, range: NSRange(location: prefix, length: n))
                        var k = 0
                        while k < n, pa[k] == pb[k] { k += 1 }
                        prefix += k
                        if k < n { break }
                    }
                }
            }
        }
        if prefix == lenA && prefix == lenB {
            return Window(a: NSRange(location: lenA, length: 0), b: NSRange(location: lenB, length: 0))
        }
        let maxSuffix = minLen - prefix
        var suffix = 0
        if maxSuffix > 0, a.character(at: lenA - 1) == b.character(at: lenB - 1) {
            let chunk = 256
            withUnsafeTemporaryAllocation(of: unichar.self, capacity: chunk) { ba in
                withUnsafeTemporaryAllocation(of: unichar.self, capacity: chunk) { bb in
                    let pa = ba.baseAddress!, pb = bb.baseAddress!
                    while suffix < maxSuffix {
                        let n = min(chunk, maxSuffix - suffix)
                        a.getCharacters(pa, range: NSRange(location: lenA - suffix - n, length: n))
                        b.getCharacters(pb, range: NSRange(location: lenB - suffix - n, length: n))
                        var k = 0
                        while k < n, pa[n - 1 - k] == pb[n - 1 - k] { k += 1 }
                        suffix += k
                        if k < n { break }
                    }
                }
            }
        }
        var start = prefix
        var endA = lenA - suffix
        var endB = lenB - suffix
        while start > 0 {
            var next = start
            if start < lenA { next = min(next, a.rangeOfComposedCharacterSequence(at: start).location) }
            if start < lenB { next = min(next, b.rangeOfComposedCharacterSequence(at: start).location) }
            let prevA = a.rangeOfComposedCharacterSequence(at: start - 1)
            if NSMaxRange(prevA) > start { next = min(next, prevA.location) }
            let prevB = b.rangeOfComposedCharacterSequence(at: start - 1)
            if NSMaxRange(prevB) > start { next = min(next, prevB.location) }
            if next == start { break }
            start = next
        }
        while endA < lenA && endB < lenB {
            var step = 0
            let ra = a.rangeOfComposedCharacterSequence(at: endA)
            if ra.location < endA { step = max(step, NSMaxRange(ra) - endA) }
            let rb = b.rangeOfComposedCharacterSequence(at: endB)
            if rb.location < endB { step = max(step, NSMaxRange(rb) - endB) }
            if endA > start {
                let pa = a.rangeOfComposedCharacterSequence(at: endA - 1)
                if NSMaxRange(pa) > endA { step = max(step, NSMaxRange(pa) - endA) }
            }
            if endB > start {
                let pb = b.rangeOfComposedCharacterSequence(at: endB - 1)
                if NSMaxRange(pb) > endB { step = max(step, NSMaxRange(pb) - endB) }
            }
            if step == 0 { break }
            let clamped = min(step, min(lenA - endA, lenB - endB))
            if clamped == 0 { break }
            endA += clamped
            endB += clamped
        }
        func belongs(_ s: NSString, range: NSRange) -> Bool {
            let k = kind(s.substring(with: range))
            return expandToSpace ? k != .space : k == .word
        }
        if start > 0 {
            let prev = a.rangeOfComposedCharacterSequence(at: start - 1)
            if belongs(a, range: prev) {
                let touchA = start < lenA && belongs(a, range: a.rangeOfComposedCharacterSequence(at: start))
                let touchB = start < lenB && belongs(b, range: b.rangeOfComposedCharacterSequence(at: start))
                if touchA || touchB {
                    var steps = 0
                    while start > 0, steps < maxBoundaryExpand {
                        let r = a.rangeOfComposedCharacterSequence(at: start - 1)
                        guard belongs(a, range: r) else { break }
                        start = r.location
                        steps += 1
                    }
                }
            }
        }
        if endA < lenA && endB < lenB {
            let next = a.rangeOfComposedCharacterSequence(at: endA)
            if belongs(a, range: next) {
                let touchA = endA > start && belongs(a, range: a.rangeOfComposedCharacterSequence(at: endA - 1))
                let touchB = endB > start && belongs(b, range: b.rangeOfComposedCharacterSequence(at: endB - 1))
                if touchA || touchB {
                    var steps = 0
                    while endA < lenA && endB < lenB, steps < maxBoundaryExpand {
                        let r = a.rangeOfComposedCharacterSequence(at: endA)
                        guard belongs(a, range: r) else { break }
                        let step = min(r.length, min(lenA - endA, lenB - endB))
                        guard step > 0 else { break }
                        endA += step
                        endB += step
                        steps += 1
                    }
                }
            }
        }
        return Window(a: NSRange(location: start, length: endA - start), b: NSRange(location: start, length: endB - start))
    }

    static func lcs(_ a: [String], _ b: [String], cells: Int) -> [(Int, Int)] {
        var head = 0
        while head < a.count, head < b.count, a[head] == b[head] { head += 1 }
        var tail = 0
        while tail < a.count - head, tail < b.count - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        var out: [(Int, Int)] = (0..<head).map { ($0, $0) }
        let n = a.count - head - tail, m = b.count - head - tail
        if n > 0, m > 0, n * m <= cells {
            let w = m + 1
            var t = [Int32](repeating: 0, count: (n + 1) * w)
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    t[i * w + j] = a[head + i] == b[head + j] ? t[(i + 1) * w + j + 1] + 1 : max(t[(i + 1) * w + j], t[i * w + j + 1])
                }
            }
            var i = 0, j = 0
            while i < n, j < m {
                if a[head + i] == b[head + j] {
                    out.append((head + i, head + j))
                    i += 1
                    j += 1
                } else if t[(i + 1) * w + j] >= t[i * w + j + 1] {
                    i += 1
                } else {
                    j += 1
                }
            }
        }
        for k in 0..<tail { out.append((a.count - tail + k, b.count - tail + k)) }
        return out
    }

    static func pairs(in a: NSString, _ b: NSString, rangeA: NSRange, rangeB: NSRange, into result: inout [Int: Int]) {
        guard rangeA.length > 0, rangeB.length > 0 else { return }
        let ga = graphemes(a, in: rangeA), gb = graphemes(b, in: rangeB)
        let ta = tokens(ga), tb = tokens(gb)
        var head = 0
        while head < ta.count, head < tb.count, ta[head].text == tb[head].text {
            for k in 0..<(ta[head].end - ta[head].first) {
                result[ga[ta[head].first + k].location] = gb[tb[head].first + k].location
            }
            head += 1
        }
        var tail = 0
        while tail < ta.count - head, tail < tb.count - head,
              ta[ta.count - 1 - tail].text == tb[tb.count - 1 - tail].text {
            tail += 1
        }
        let midEndA = ta.count - tail, midEndB = tb.count - tail
        func gap(_ ra: Range<Int>, _ rb: Range<Int>) {
            guard !ra.isEmpty, !rb.isEmpty else { return }
            let xa = ra.flatMap { ta[$0].first..<ta[$0].end }, xb = rb.flatMap { tb[$0].first..<tb[$0].end }
            guard xa.count <= graphemeSpan, xb.count <= graphemeSpan else { return }
            let m = lcs(xa.map { ga[$0].text }, xb.map { gb[$0].text }, cells: graphemeSpan * graphemeSpan)
            guard m.count * 2 >= max(xa.count, xb.count) else { return }
            for (i, j) in m { result[ga[xa[i]].location] = gb[xb[j]].location }
        }
        if head < midEndA || head < midEndB {
            var pa = head, pb = head
            if head < midEndA, head < midEndB {
                let sa = (head..<midEndA).map { ta[$0].text }
                let sb = (head..<midEndB).map { tb[$0].text }
                for (mi, mj) in lcs(sa, sb, cells: tokenCells) {
                    let i = head + mi, j = head + mj
                    gap(pa..<i, pb..<j)
                    for k in 0..<(ta[i].end - ta[i].first) {
                        result[ga[ta[i].first + k].location] = gb[tb[j].first + k].location
                    }
                    pa = i + 1
                    pb = j + 1
                }
            }
            gap(pa..<midEndA, pb..<midEndB)
        }
        for t in 0..<tail {
            let i = midEndA + t, j = midEndB + t
            for k in 0..<(ta[i].end - ta[i].first) {
                result[ga[ta[i].first + k].location] = gb[tb[j].first + k].location
            }
        }
    }

    static func pairs(_ a: NSString, _ b: NSString) -> [Int: Int] {
        let w = window(a, b, expandToSpace: false)
        var result: [Int: Int] = [:]
        result.reserveCapacity(min(a.length, b.length))
        func pairUnchanged(_ range: NSRange, shift: Int) {
            guard range.length > 0 else { return }
            a.enumerateSubstrings(in: range, options: .byComposedCharacterSequences) { sub, r, _, _ in
                guard let sub, kind(sub) != .space else { return }
                result[r.location] = r.location + shift
            }
        }
        pairUnchanged(NSRange(location: 0, length: w.a.location), shift: 0)
        pairs(in: a, b, rangeA: w.a, rangeB: w.b, into: &result)
        let tailA = NSMaxRange(w.a)
        pairUnchanged(NSRange(location: tailA, length: a.length - tailA), shift: w.delta)
        return result
    }
}

final class TextMorph {
    static let maxGlyphs = 600
    static let maxBands = 160
    static let duration = 0.32
    static let timing = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
    static let easeOut = CAMediaTimingFunction(name: .easeOut)

    let container: CALayer
    let target: UInt64
    let size: CGSize
    let total: Double
    let counts: Counts
    weak var host: TextLayer?
    private(set) var ended = false

    #if DEBUG
    static var live = 0
    #endif

    struct Side {
        let box: TextBox
        let color: CGColor
        let bounds: CGRect
        let inset: Insets
        let align: Align
    }

    struct Counts: Equatable {
        var moved = 0
        var removed = 0
        var inserted = 0
        var lines = 0
    }

    private init(container: CALayer, target: UInt64, size: CGSize, total: Double, counts: Counts) {
        self.container = container
        self.target = target
        self.size = size
        self.total = total
        self.counts = counts
        #if DEBUG
        TextMorph.live += 1
        #endif
    }

    deinit {
        #if DEBUG
        TextMorph.live -= 1
        #endif
    }

    static func make(from old: Side, to new: Side, shift: CGPoint, scale: CGFloat, space: CGColorSpace, curve: LoomCurve?) -> TextMorph? {
        if LoomGlyphAtlas.supports(old.box), LoomGlyphAtlas.supports(new.box),
           glyphCount(old.box) + glyphCount(new.box) <= maxGlyphs + maxGlyphs / 2,
           let m = glyphs(from: old, to: new, shift: shift, scale: scale, space: space, curve: curve) {
            return m
        }
        let window = TextMorphDiff.window(old.box.string, new.box.string, expandToSpace: true)
        if let m = windowed(from: old, to: new, window: window, shift: shift, scale: scale, space: space, curve: curve) {
            return m
        }
        return lines(from: old, to: new, window: window, shift: shift, scale: scale, space: space, curve: curve)
    }

    private static func glyphCount(_ box: TextBox) -> Int {
        box.lines.reduce(0) { $0 + CTLineGetGlyphCount($1) }
    }

    private static func isLTR(_ line: CTLine) -> Bool {
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let status = CTRunGetStatus(run)
            if status.contains(.rightToLeft) || status.contains(.nonMonotonic) { return false }
        }
        return true
    }

    private static func matchingEdgeLines(_ rangesA: [CFRange], _ rangesB: [CFRange], head: Int, tailA: Int, delta: Int) -> (prefix: Int, suffix: Int) {
        var prefix = 0
        while prefix < rangesA.count, prefix < rangesB.count {
            let ra = rangesA[prefix], rb = rangesB[prefix]
            guard ra.location == rb.location, ra.length == rb.length, ra.location + ra.length <= head else { break }
            prefix += 1
        }
        var suffix = 0
        while suffix < rangesA.count - prefix, suffix < rangesB.count - prefix {
            let ra = rangesA[rangesA.count - 1 - suffix]
            let rb = rangesB[rangesB.count - 1 - suffix]
            guard ra.location >= tailA, rb.location == ra.location + delta, rb.length == ra.length else { break }
            suffix += 1
        }
        return (prefix, suffix)
    }

    private static func lineCut(_ box: TextBox, after i: Int, at: CGPoint, pixels: Int, scale: CGFloat) -> Int {
        let o = TextLayer.outset
        var a0: CGFloat = 0, d0: CGFloat = 0, l0: CGFloat = 0
        CTLineGetTypographicBounds(box.lines[i], &a0, &d0, &l0)
        let bottom = at.y + box.origins[i].y + o.height + d0
        var a1: CGFloat = 0, d1: CGFloat = 0, l1: CGFloat = 0
        CTLineGetTypographicBounds(box.lines[i + 1], &a1, &d1, &l1)
        let top = at.y + box.origins[i + 1].y + o.height - a1
        return max(0, min(pixels, Int((((bottom + top) / 2) * scale).rounded())))
    }

    private static func moveLayer(_ l: CALayer, from: CGPoint, duration: Double, curve: LoomCurve?) {
        guard from != l.position else { return }
        let anim: CAAnimation
        if let curve {
            anim = curve.animation(keyPath: "position", from: NSValue(point: from), to: NSValue(point: l.position))
        } else {
            let basic = CABasicAnimation(keyPath: "position")
            basic.fromValue = NSValue(point: from)
            basic.toValue = NSValue(point: l.position)
            basic.duration = duration
            basic.timingFunction = TextMorph.timing
            anim = basic
        }
        l.add(anim, forKey: "morph.position")
    }

    private static func layers(_ bounds: CGRect, scale: CGFloat) -> (container: CALayer, outgoing: CALayer, moving: CALayer, incoming: CALayer) {
        let container = LetterLayer()
        container.frame = bounds
        container.contentsScale = scale
        let outgoing = LetterLayer(), moving = LetterLayer(), incoming = LetterLayer()
        for l in [outgoing, moving, incoming] {
            l.frame = container.bounds
            container.addSublayer(l)
        }
        return (container, outgoing, moving, incoming)
    }

    private static func delayed(_ a: CABasicAnimation, _ delay: Double) -> CAAnimation {
        guard delay > 0 else { return a }
        a.beginTime = delay
        a.fillMode = .backwards
        let group = CAAnimationGroup()
        group.animations = [a]
        group.duration = delay + a.duration
        return group
    }

    private static func fade(_ l: CALayer, from: Float, to: Float, duration d: Double, delay: Double = 0) {
        l.opacity = to
        let o = CABasicAnimation(keyPath: "opacity")
        o.fromValue = from
        o.toValue = to
        o.duration = d
        o.timingFunction = easeOut
        l.add(delayed(o, delay), forKey: "morph.opacity")
    }

    private static func transform(_ l: CALayer, from: CATransform3D, to: CATransform3D, duration d: Double, delay: Double = 0) {
        l.transform = to
        let t = CABasicAnimation(keyPath: "transform")
        t.fromValue = NSValue(caTransform3D: from)
        t.toValue = NSValue(caTransform3D: to)
        t.duration = d
        t.timingFunction = timing
        l.add(delayed(t, delay), forKey: "morph.transform")
    }

    private static func blur(_ l: CALayer, from: CGFloat, to: CGFloat, duration: Double) {
        l.filters = [LoomBlur.filter(to)]
        l.add(LoomBlur.basic(from: from, to: to, duration: duration, timing: easeOut), forKey: LoomBlur.animationKey)
    }

    static func glyphs(from old: Side, to new: Side, shift: CGPoint, scale rawScale: CGFloat, space: CGColorSpace, curve: LoomCurve?) -> TextMorph? {
        guard let a = LoomGlyphAtlas.make(box: old.box, color: old.color, bounds: old.bounds, scale: rawScale, inset: old.inset, align: old.align, space: space, limit: maxGlyphs),
              let b = LoomGlyphAtlas.make(box: new.box, color: new.color, bounds: new.bounds, scale: rawScale, inset: new.inset, align: new.align, space: space, limit: maxGlyphs - a.glyphs.count) else { return nil }
        let scale = max(1, rawScale)
        let pairs = TextMorphDiff.pairs(old.box.string, new.box.string)
        var newAt: [Int: Int] = [:]
        newAt.reserveCapacity(b.glyphs.count)
        for (j, g) in b.glyphs.enumerated() where newAt[g.location] == nil { newAt[g.location] = j }
        var partner = [Int](repeating: -1, count: a.glyphs.count)
        var taken = [Bool](repeating: false, count: b.glyphs.count)
        for (i, g) in a.glyphs.enumerated() {
            guard let l = pairs[g.location], let j = newAt[l], !taken[j] else { continue }
            partner[i] = j
            taken[j] = true
        }
        let sameInk = CFEqual(old.color, new.color)
        let duration = min(0.6, max(0.15, curve?.duration ?? TextMorph.duration))
        let fades = max(duration, TextMorph.duration)
        let fadeOut = fades * 0.35
        let fadeIn = fades * 0.55
        let lead = fades * 0.3
        let lines = max(old.box.lines.count, new.box.lines.count)
        let step = lines > 1 ? min(0.025, fades * 0.4 / Double(lines - 1)) : 0
        let (container, outgoing, moving, incoming) = layers(new.bounds, scale: scale)

        func glyph(_ atlas: LoomGlyphAtlas, _ g: LoomGlyphAtlas.Glyph, _ into: CALayer) -> CALayer {
            let l = LetterLayer()
            l.contents = atlas.image
            l.contentsScale = scale
            l.contentsRect = g.cell
            l.frame = g.frame
            into.addSublayer(l)
            return l
        }
        func fills(_ side: Side, _ atlas: LoomGlyphAtlas, _ list: [(rect: CGRect, color: CGColor)], _ into: CALayer, shift: CGPoint = .zero, leaving: Bool) {
            guard side.box.key.host != nil else { return }
            for fill in list {
                let l = LetterLayer()
                l.frame = fill.rect.offsetBy(dx: atlas.at.x + shift.x, dy: atlas.at.y + shift.y)
                l.backgroundColor = fill.color
                into.addSublayer(l)
                if leaving {
                    fade(l, from: 1, to: 0, duration: fadeOut)
                } else {
                    fade(l, from: 0, to: 1, duration: fadeIn, delay: lead)
                }
            }
        }
        func move(_ l: CALayer, from: CGPoint) {
            moveLayer(l, from: from, duration: duration, curve: curve)
        }

        let shrink = CATransform3DScale(CATransform3DMakeTranslation(0, -2, 0), 0.82, 0.82, 1)
        let lift = CATransform3DScale(CATransform3DMakeTranslation(0, 3, 0), 0.88, 0.88, 1)
        var counts = Counts()
        counts.lines = lines
        fills(old, a, old.box.backgroundFills, outgoing, shift: shift, leaving: true)
        for (i, g) in a.glyphs.enumerated() {
            let j = partner[i]
            let from = CGPoint(x: g.frame.midX + shift.x, y: g.frame.midY + shift.y)
            if j >= 0 {
                let target = b.glyphs[j]
                let identical = sameInk && g.style == target.style && abs(g.frame.width - target.frame.width) < 0.01 && abs(g.frame.height - target.frame.height) < 0.01
                let l = glyph(b, target, moving)
                move(l, from: CGPoint(x: target.frame.midX + g.ink.x - target.ink.x + shift.x, y: target.frame.midY + g.ink.y - target.ink.y + shift.y))
                counts.moved += 1
                if !identical {
                    let ghost = glyph(a, g, moving)
                    ghost.position = CGPoint(x: g.frame.midX + target.ink.x - g.ink.x, y: g.frame.midY + target.ink.y - g.ink.y)
                    move(ghost, from: from)
                    fade(ghost, from: 1, to: 0, duration: duration)
                    fade(l, from: 0, to: 1, duration: duration)
                }
            } else {
                let l = glyph(a, g, outgoing)
                if shift != .zero { l.position = from }
                let delay = Double(g.line) * step
                fade(l, from: 1, to: 0, duration: fadeOut, delay: delay)
                transform(l, from: CATransform3DIdentity, to: shrink, duration: fadeOut, delay: delay)
                counts.removed += 1
            }
        }
        fills(old, a, old.box.fills, outgoing, shift: shift, leaving: true)
        fills(new, b, new.box.backgroundFills, incoming, leaving: false)
        var latest = 0.0
        for j in b.glyphs.indices where !taken[j] {
            let g = b.glyphs[j]
            let l = glyph(b, g, incoming)
            let delay = lead + Double(g.line) * step
            fade(l, from: 0, to: 1, duration: fadeIn, delay: delay)
            transform(l, from: lift, to: CATransform3DIdentity, duration: fadeIn, delay: delay)
            latest = max(latest, delay + fadeIn)
            counts.inserted += 1
        }
        fills(new, b, new.box.fills, incoming, leaving: false)
        if outgoing.sublayers?.isEmpty == false { blur(outgoing, from: 0, to: 2.5, duration: fadeOut + Double(lines - 1) * step) }
        if counts.inserted > 0 { blur(incoming, from: 3, to: 0, duration: latest) }
        let settle = curve.map { c -> Double in
            if case .spring = c.kind { return max(duration, c.duration) }
            return c.duration + c.delay
        } ?? duration
        let total = max(settle, latest, fadeOut + Double(max(0, lines - 1)) * step)
        return TextMorph(container: container, target: new.box.serial, size: new.bounds.size, total: total, counts: counts)
    }

    private static func bands(_ box: TextBox, at: CGPoint, pixels: Int, scale: CGFloat) -> [(top: Int, bottom: Int)] {
        let o = TextLayer.outset
        var edges: [Int] = [0]
        var previousBottom: CGFloat?
        for (i, line) in box.lines.enumerated() where i < box.origins.count {
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let baseline = at.y + box.origins[i].y + o.height
            if let bottom = previousBottom {
                let cut = Int((((bottom + baseline - ascent) / 2) * scale).rounded())
                if cut > edges[edges.count - 1], cut < pixels { edges.append(cut) }
            }
            previousBottom = baseline + descent
        }
        edges.append(pixels)
        let group = max(1, (edges.count - 1 + maxBands - 1) / maxBands)
        var out: [(top: Int, bottom: Int)] = []
        var k = 0
        while k < edges.count - 1 {
            let e = min(edges.count - 1, k + group)
            out.append((edges[k], edges[e]))
            k = e
        }
        return out
    }

    private static func bandEdges(_ box: TextBox, lines range: Range<Int>, at: CGPoint, pixels: Int, scale: CGFloat) -> [(top: Int, bottom: Int)] {
        guard !range.isEmpty else { return [] }
        let startEdge = range.lowerBound == 0 ? 0 : lineCut(box, after: range.lowerBound - 1, at: at, pixels: pixels, scale: scale)
        var edges: [Int] = [startEdge]
        edges.reserveCapacity(range.count + 1)
        for i in range.lowerBound..<(range.upperBound - 1) {
            let cut = lineCut(box, after: i, at: at, pixels: pixels, scale: scale)
            if cut > edges[edges.count - 1], cut < pixels { edges.append(cut) }
        }
        let endEdge = range.upperBound == box.lines.count ? pixels : max(edges[edges.count - 1], lineCut(box, after: range.upperBound - 1, at: at, pixels: pixels, scale: scale))
        if endEdge > edges[edges.count - 1] { edges.append(endEdge) }
        guard edges.count >= 2 else { return [] }
        let group = max(1, (edges.count - 1 + maxBands - 1) / maxBands)
        var out: [(top: Int, bottom: Int)] = []
        var k = 0
        while k < edges.count - 1 {
            let e = min(edges.count - 1, k + group)
            out.append((edges[k], edges[e]))
            k = e
        }
        return out
    }

    private static func trimSpaces(_ s: NSString, start: Int, end: Int) -> (Int, Int) {
        var a = start, b = end
        while a < b, TextMorphDiff.isSpaceUnit(s, at: a) {
            let r = s.rangeOfComposedCharacterSequence(at: a)
            a = min(b, max(a + 1, NSMaxRange(r)))
        }
        while b > a, TextMorphDiff.isSpaceUnit(s, at: b - 1) {
            let r = s.rangeOfComposedCharacterSequence(at: b - 1)
            b = max(a, min(b - 1, r.location))
        }
        return (a, b)
    }

    static func windowed(from old: Side, to new: Side, window: TextMorphDiff.Window, shift: CGPoint, scale rawScale: CGFloat, space: CGColorSpace, curve: LoomCurve?) -> TextMorph? {
        guard LoomGlyphAtlas.supports(old.box), LoomGlyphAtlas.supports(new.box),
              !old.box.truncated, !new.box.truncated,
              CFEqual(old.color, new.color),
              old.box.key.font == new.box.key.font,
              old.box.origins.count >= old.box.lines.count,
              new.box.origins.count >= new.box.lines.count,
              window.a.length + window.b.length <= maxGlyphs * 3 else { return nil }
        let oldCount = old.box.lines.count, newCount = new.box.lines.count
        let rangesA = old.box.lines.map { CTLineGetStringRange($0) }
        let rangesB = new.box.lines.map { CTLineGetStringRange($0) }
        let head = window.a.location
        let tailA = NSMaxRange(window.a), tailB = NSMaxRange(window.b)
        let delta = window.delta
        let matched = matchingEdgeLines(rangesA, rangesB, head: head, tailA: tailA, delta: delta)
        let prefixLines = matched.prefix
        let suffixLines = matched.suffix
        let midBStart = prefixLines
        let midBEnd = newCount - suffixLines
        let midAStart = prefixLines
        let midAEnd = oldCount - suffixLines

        var useWholeMidAtlas = false
        for j in midBStart..<midBEnd where !isLTR(new.box.lines[j]) {
            useWholeMidAtlas = true
            break
        }
        if !useWholeMidAtlas {
            for i in midAStart..<midAEnd where !isLTR(old.box.lines[i]) {
                useWholeMidAtlas = true
                break
            }
        }

        let atlasRangeA: NSRange
        let atlasRangeB: NSRange
        if useWholeMidAtlas {
            if midAStart < midAEnd {
                let s = rangesA[midAStart].location
                let e = rangesA[midAEnd - 1].location + rangesA[midAEnd - 1].length
                atlasRangeA = NSRange(location: s, length: max(0, e - s))
            } else {
                atlasRangeA = NSRange(location: head, length: 0)
            }
            if midBStart < midBEnd {
                let s = rangesB[midBStart].location
                let e = rangesB[midBEnd - 1].location + rangesB[midBEnd - 1].length
                atlasRangeB = NSRange(location: s, length: max(0, e - s))
            } else {
                atlasRangeB = NSRange(location: head, length: 0)
            }
            guard atlasRangeA.length + atlasRangeB.length <= maxGlyphs * 3 else { return nil }
        } else {
            atlasRangeA = window.a
            atlasRangeB = window.b
        }

        let oldRes: LoomGlyphAtlas.BuildResult = atlasRangeA.length == 0
            ? .empty
            : LoomGlyphAtlas.makeResult(box: old.box, color: old.color, bounds: old.bounds, scale: rawScale, inset: old.inset, align: old.align, space: space, limit: maxGlyphs, range: atlasRangeA)
        let atlasA: LoomGlyphAtlas?
        let usedOld: Int
        switch oldRes {
        case .atlas(let a): atlasA = a; usedOld = a.glyphs.count
        case .empty: atlasA = nil; usedOld = 0
        case .failed: return nil
        }

        let newRes: LoomGlyphAtlas.BuildResult = atlasRangeB.length == 0
            ? .empty
            : LoomGlyphAtlas.makeResult(box: new.box, color: new.color, bounds: new.bounds, scale: rawScale, inset: new.inset, align: new.align, space: space, limit: maxGlyphs - usedOld, range: atlasRangeB)
        let atlasB: LoomGlyphAtlas?
        switch newRes {
        case .atlas(let b): atlasB = b
        case .empty: atlasB = nil
        case .failed: return nil
        }

        guard let newImage = TextRasterizer.draw(new.box, color: new.color, size: new.bounds.size, scale: rawScale, inset: new.inset, align: new.align, space: space) else { return nil }

        let scale = max(1, rawScale)
        let o = TextLayer.outset
        let oldAt = TextLayer.origin(old.box, bounds: old.bounds, inset: old.inset, align: old.align)
        let newAt = TextLayer.origin(new.box, bounds: new.bounds, inset: new.inset, align: new.align)
        let imgW = newImage.width, imgH = newImage.height
        let wf = CGFloat(imgW), hf = CGFloat(imgH)

        let duration = min(0.6, max(0.15, curve?.duration ?? TextMorph.duration))
        let fades = max(duration, TextMorph.duration)
        let fadeOut = fades * 0.35
        let fadeIn = fades * 0.55
        let lead = fades * 0.3
        let (container, outgoing, moving, incoming) = layers(new.bounds, scale: scale)

        struct SliceSpec {
            let left: Int
            let right: Int
            let top: Int
            let bottom: Int
            let dx: CGFloat
            let dy: CGFloat
        }

        var slices: [SliceSpec] = []
        var uncoveredNew: [CGRect] = []
        var prevCut = 0

        func collectWholeLines(oldStart: Int, newStart: Int, count: Int) {
            guard count > 0 else { return }
            var k = 0
            while k < count {
                let ia0 = oldStart + k, ib0 = newStart + k
                let dx0 = (newAt.x + new.box.origins[ib0].x) - (oldAt.x + old.box.origins[ia0].x + shift.x)
                let dy0 = (newAt.y + new.box.origins[ib0].y) - (oldAt.y + old.box.origins[ia0].y + shift.y)
                var end = k + 1
                while end < count {
                    let ia = oldStart + end, ib = newStart + end
                    let dx = (newAt.x + new.box.origins[ib].x) - (oldAt.x + old.box.origins[ia].x + shift.x)
                    let dy = (newAt.y + new.box.origins[ib].y) - (oldAt.y + old.box.origins[ia].y + shift.y)
                    if abs(dx - dx0) >= 0.01 || abs(dy - dy0) >= 0.01 { break }
                    end += 1
                }
                let firstNew = newStart + k
                let lastNew = newStart + end - 1
                let top = firstNew == 0 ? 0 : max(prevCut, lineCut(new.box, after: firstNew - 1, at: newAt, pixels: imgH, scale: scale))
                let bottom = lastNew + 1 == newCount ? imgH : max(top, lineCut(new.box, after: lastNew, at: newAt, pixels: imgH, scale: scale))
                prevCut = bottom
                if bottom > top {
                    slices.append(SliceSpec(left: 0, right: imgW, top: top, bottom: bottom, dx: dx0, dy: dy0))
                }
                k = end
            }
        }

        collectWholeLines(oldStart: 0, newStart: 0, count: prefixLines)

        let newStr = new.box.string
        let hasHostFills = new.box.key.host != nil && (!new.box.fills.isEmpty || !new.box.backgroundFills.isEmpty)

        if !useWholeMidAtlas, midBStart < midBEnd {
            var oldCursor = midAStart
            let maxSlices = maxGlyphs
            for j in midBStart..<midBEnd {
                let top = j == 0 ? 0 : max(prevCut, lineCut(new.box, after: j - 1, at: newAt, pixels: imgH, scale: scale))
                let bottom = j + 1 == newCount ? imgH : max(top, lineCut(new.box, after: j, at: newAt, pixels: imgH, scale: scale))
                prevCut = bottom
                guard bottom > top else { continue }
                let lineB = new.box.lines[j]
                let originB = new.box.origins[j]
                let lineStartB = rangesB[j].location
                let lineEndB = lineStartB + rangesB[j].length

                func pixelX(_ x: CGFloat) -> Int {
                    max(0, min(imgW, Int(((newAt.x + originB.x + x + o.width) * scale).rounded())))
                }

                func leftCut(_ pStartB: Int, atLineStart: Bool) -> Int {
                    if atLineStart { return 0 }
                    var ws = pStartB
                    while ws > lineStartB, TextMorphDiff.isSpaceUnit(newStr, at: ws - 1) {
                        let r = newStr.rangeOfComposedCharacterSequence(at: ws - 1)
                        ws = max(lineStartB, min(ws - 1, r.location))
                    }
                    let x1 = CTLineGetOffsetForStringIndex(lineB, pStartB, nil)
                    if ws < pStartB {
                        let x0 = CTLineGetOffsetForStringIndex(lineB, ws, nil)
                        return pixelX((x0 + x1) * 0.5)
                    }
                    return pixelX(x1)
                }

                func rightCut(_ pEndB: Int, atLineEnd: Bool) -> Int {
                    if atLineEnd { return imgW }
                    var ws = pEndB
                    while ws < lineEndB, TextMorphDiff.isSpaceUnit(newStr, at: ws) {
                        let r = newStr.rangeOfComposedCharacterSequence(at: ws)
                        ws = min(lineEndB, max(ws + 1, NSMaxRange(r)))
                    }
                    let x0 = CTLineGetOffsetForStringIndex(lineB, pEndB, nil)
                    if ws > pEndB {
                        let x1 = CTLineGetOffsetForStringIndex(lineB, ws, nil)
                        return pixelX((x0 + x1) * 0.5)
                    }
                    return pixelX(x0)
                }

                var coveredLeft = 0
                var coveredRight = imgW

                func emitPart(uB: Int, vB: Int, sliceOffset: Int, isLeft: Bool) -> Bool {
                    guard vB > uB else { return true }
                    let (inkStartB, inkEndB) = trimSpaces(newStr, start: uB, end: vB)
                    guard inkStartB < inkEndB else { return true }
                    let inkStartA = inkStartB - sliceOffset
                    let inkEndA = inkEndB - sliceOffset
                    while oldCursor > 0, rangesA[oldCursor - 1].location + rangesA[oldCursor - 1].length > inkStartA {
                        oldCursor -= 1
                    }
                    while oldCursor < oldCount, rangesA[oldCursor].location + rangesA[oldCursor].length <= inkStartA {
                        oldCursor += 1
                    }
                    while oldCursor < oldCount, rangesA[oldCursor].location < inkEndA {
                        let i = oldCursor
                        let rA = rangesA[i]
                        let ovStartA = max(inkStartA, rA.location)
                        let ovEndA = min(inkEndA, rA.location + rA.length)
                        let (pStartB, pEndB) = trimSpaces(newStr, start: ovStartA + sliceOffset, end: ovEndA + sliceOffset)
                        if pStartB < pEndB {
                            let lp = leftCut(pStartB, atLineStart: pStartB == inkStartB && uB == lineStartB)
                            let rp = rightCut(pEndB, atLineEnd: pEndB == inkEndB && vB == lineEndB)
                            if rp > lp {
                                if slices.count >= maxSlices { return false }
                                let pStartA = pStartB - sliceOffset
                                let x0B = CTLineGetOffsetForStringIndex(lineB, pStartB, nil)
                                let x0A = CTLineGetOffsetForStringIndex(old.box.lines[i], pStartA, nil)
                                let dx = (newAt.x + originB.x + x0B) - (oldAt.x + old.box.origins[i].x + x0A + shift.x)
                                let dy = (newAt.y + originB.y) - (oldAt.y + old.box.origins[i].y + shift.y)
                                slices.append(SliceSpec(left: lp, right: rp, top: top, bottom: bottom, dx: dx, dy: dy))
                                if isLeft {
                                    coveredLeft = max(coveredLeft, rp)
                                } else {
                                    coveredRight = min(coveredRight, lp)
                                }
                            }
                        }
                        if rA.location + rA.length <= inkEndA {
                            oldCursor += 1
                        } else {
                            break
                        }
                    }
                    return true
                }

                if lineStartB < head {
                    guard emitPart(uB: lineStartB, vB: min(lineEndB, head), sliceOffset: 0, isLeft: true) else { return nil }
                }
                if lineEndB > tailB {
                    guard emitPart(uB: max(lineStartB, tailB), vB: lineEndB, sliceOffset: delta, isLeft: false) else { return nil }
                }
                if hasHostFills, lineStartB < tailB && lineEndB > head {
                    let gapLeft = coveredLeft
                    let gapRight = coveredRight
                    if gapRight > gapLeft {
                        uncoveredNew.append(CGRect(
                            x: -o.width + CGFloat(gapLeft) / scale,
                            y: -o.height + CGFloat(top) / scale,
                            width: CGFloat(gapRight - gapLeft) / scale,
                            height: CGFloat(bottom - top) / scale
                        ))
                    }
                }
            }
        } else if useWholeMidAtlas, midBStart < midBEnd {
            let top = midBStart == 0 ? 0 : max(prevCut, lineCut(new.box, after: midBStart - 1, at: newAt, pixels: imgH, scale: scale))
            let bottom = midBEnd == newCount ? imgH : max(top, lineCut(new.box, after: midBEnd - 1, at: newAt, pixels: imgH, scale: scale))
            prevCut = bottom
            if hasHostFills, bottom > top {
                uncoveredNew.append(CGRect(x: -o.width, y: -o.height + CGFloat(top) / scale, width: CGFloat(imgW) / scale, height: CGFloat(bottom - top) / scale))
            }
        }

        collectWholeLines(oldStart: midAEnd, newStart: midBEnd, count: suffixLines)

        var counts = Counts()
        counts.lines = max(oldCount, newCount)

        for s in slices {
            let l = LetterLayer()
            l.contents = newImage
            l.contentsScale = scale
            l.contentsRect = CGRect(x: CGFloat(s.left) / wf, y: CGFloat(s.top) / hf, width: CGFloat(s.right - s.left) / wf, height: CGFloat(s.bottom - s.top) / hf)
            l.frame = CGRect(x: -o.width + CGFloat(s.left) / scale, y: -o.height + CGFloat(s.top) / scale, width: CGFloat(s.right - s.left) / scale, height: CGFloat(s.bottom - s.top) / scale)
            moving.addSublayer(l)
            if abs(s.dx) >= 0.01 || abs(s.dy) >= 0.01 {
                moveLayer(l, from: CGPoint(x: l.position.x - s.dx, y: l.position.y - s.dy), duration: duration, curve: curve)
                counts.moved += 1
            }
        }

        var pairs: [Int: Int] = [:]
        if atlasA != nil, atlasB != nil {
            TextMorphDiff.pairs(in: old.box.string, new.box.string, rangeA: atlasRangeA, rangeB: atlasRangeB, into: &pairs)
        }

        let glyphsA = atlasA?.glyphs ?? []
        let glyphsB = atlasB?.glyphs ?? []
        var newAtLoc: [Int: Int] = [:]
        newAtLoc.reserveCapacity(glyphsB.count)
        for (j, g) in glyphsB.enumerated() where newAtLoc[g.location] == nil { newAtLoc[g.location] = j }
        var partner = [Int](repeating: -1, count: glyphsA.count)
        var taken = [Bool](repeating: false, count: glyphsB.count)
        for (i, g) in glyphsA.enumerated() {
            guard let l = pairs[g.location], let j = newAtLoc[l], !taken[j] else { continue }
            partner[i] = j
            taken[j] = true
        }

        var editMinLine = Int.max
        var editMaxLine = 0
        for g in glyphsA {
            editMinLine = min(editMinLine, g.line)
            editMaxLine = max(editMaxLine, g.line)
        }
        for g in glyphsB {
            editMinLine = min(editMinLine, g.line)
            editMaxLine = max(editMaxLine, g.line)
        }
        let editLines = editMinLine <= editMaxLine ? (editMaxLine - editMinLine + 1) : 1
        let baseLine = editMinLine <= editMaxLine ? editMinLine : 0
        let step = editLines > 1 ? min(0.025, fades * 0.4 / Double(editLines - 1)) : 0

        func glyph(_ atlas: LoomGlyphAtlas, _ g: LoomGlyphAtlas.Glyph, _ into: CALayer) -> CALayer {
            let l = LetterLayer()
            l.contents = atlas.image
            l.contentsScale = scale
            l.contentsRect = g.cell
            l.frame = g.frame
            into.addSublayer(l)
            return l
        }

        func clippedFills(_ list: [(rect: CGRect, color: CGColor)], at: CGPoint, clips: [CGRect], into: CALayer, shift: CGPoint = .zero, leaving: Bool) {
            guard !list.isEmpty, !clips.isEmpty else { return }
            for fill in list {
                let shifted = fill.rect.offsetBy(dx: at.x + shift.x, dy: at.y + shift.y)
                for clip in clips {
                    let hit = shifted.intersection(clip)
                    guard !hit.isNull, hit.width > 0.1, hit.height > 0.1 else { continue }
                    let l = LetterLayer()
                    l.frame = hit
                    l.backgroundColor = fill.color
                    into.addSublayer(l)
                    if leaving {
                        fade(l, from: 1, to: 0, duration: fadeOut)
                    } else {
                        fade(l, from: 0, to: 1, duration: fadeIn, delay: lead)
                    }
                }
            }
        }

        var uncoveredOld: [CGRect] = []
        if old.box.key.host != nil, !old.box.fills.isEmpty || !old.box.backgroundFills.isEmpty, let a = atlasA {
            var perLine: [Int: CGRect] = [:]
            for g in a.glyphs {
                let r = g.frame.offsetBy(dx: shift.x, dy: shift.y)
                perLine[g.line] = perLine[g.line]?.union(r) ?? r
            }
            uncoveredOld = perLine.values.map { $0.insetBy(dx: -2, dy: -4) }
        }

        clippedFills(old.box.backgroundFills, at: oldAt, clips: uncoveredOld, into: outgoing, shift: shift, leaving: true)

        let shrink = CATransform3DScale(CATransform3DMakeTranslation(0, -2, 0), 0.82, 0.82, 1)
        let lift = CATransform3DScale(CATransform3DMakeTranslation(0, 3, 0), 0.88, 0.88, 1)

        if let a = atlasA {
            for (i, g) in glyphsA.enumerated() {
                let j = partner[i]
                let from = CGPoint(x: g.frame.midX + shift.x, y: g.frame.midY + shift.y)
                if j >= 0, let b = atlasB {
                    let target = glyphsB[j]
                    let identical = g.style == target.style && abs(g.frame.width - target.frame.width) < 0.01 && abs(g.frame.height - target.frame.height) < 0.01
                    let l = glyph(b, target, moving)
                    moveLayer(l, from: CGPoint(x: target.frame.midX + g.ink.x - target.ink.x + shift.x, y: target.frame.midY + g.ink.y - target.ink.y + shift.y), duration: duration, curve: curve)
                    counts.moved += 1
                    if !identical {
                        let ghost = glyph(a, g, moving)
                        ghost.position = CGPoint(x: g.frame.midX + target.ink.x - g.ink.x, y: g.frame.midY + target.ink.y - g.ink.y)
                        moveLayer(ghost, from: from, duration: duration, curve: curve)
                        fade(ghost, from: 1, to: 0, duration: duration)
                        fade(l, from: 0, to: 1, duration: duration)
                    }
                } else {
                    let l = glyph(a, g, outgoing)
                    if shift != .zero { l.position = from }
                    let delay = Double(max(0, g.line - baseLine)) * step
                    fade(l, from: 1, to: 0, duration: fadeOut, delay: delay)
                    transform(l, from: CATransform3DIdentity, to: shrink, duration: fadeOut, delay: delay)
                    counts.removed += 1
                }
            }
        }

        clippedFills(old.box.fills, at: oldAt, clips: uncoveredOld, into: outgoing, shift: shift, leaving: true)
        clippedFills(new.box.backgroundFills, at: newAt, clips: uncoveredNew, into: incoming, leaving: false)

        var latest = 0.0
        if let b = atlasB {
            for j in glyphsB.indices where !taken[j] {
                let g = glyphsB[j]
                let l = glyph(b, g, incoming)
                let delay = lead + Double(max(0, g.line - baseLine)) * step
                fade(l, from: 0, to: 1, duration: fadeIn, delay: delay)
                transform(l, from: lift, to: CATransform3DIdentity, duration: fadeIn, delay: delay)
                latest = max(latest, delay + fadeIn)
                counts.inserted += 1
            }
        }

        clippedFills(new.box.fills, at: newAt, clips: uncoveredNew, into: incoming, leaving: false)

        if outgoing.sublayers?.isEmpty == false { blur(outgoing, from: 0, to: 2.5, duration: fadeOut + Double(max(0, editLines - 1)) * step) }
        if counts.inserted > 0 { blur(incoming, from: 3, to: 0, duration: latest) }

        let settle = curve.map { c -> Double in
            if case .spring = c.kind { return max(duration, c.duration) }
            return c.duration + c.delay
        } ?? duration
        let removeEnd = counts.removed > 0 ? fadeOut + Double(max(0, editLines - 1)) * step : 0
        let total = max(settle, latest, removeEnd)
        return TextMorph(container: container, target: new.box.serial, size: new.bounds.size, total: total, counts: counts)
    }

    static func lines(from old: Side, to new: Side, window: TextMorphDiff.Window? = nil, shift: CGPoint, scale rawScale: CGFloat, space: CGColorSpace, curve: LoomCurve? = nil) -> TextMorph? {
        let usable: (TextBox) -> Bool = { $0.emojis.isEmpty && $0.spoilers.isEmpty && !$0.lines.isEmpty }
        guard usable(old.box), usable(new.box) else { return nil }
        let scale = max(1, rawScale)
        let o = TextLayer.outset
        let oldAt = TextLayer.origin(old.box, bounds: old.bounds, inset: old.inset, align: old.align)
        let newAt = TextLayer.origin(new.box, bounds: new.bounds, inset: new.inset, align: new.align)

        var prefixLines = 0
        var suffixLines = 0
        if let window, !old.box.truncated, !new.box.truncated, CFEqual(old.color, new.color), old.box.key.font == new.box.key.font,
           old.box.origins.count >= old.box.lines.count, new.box.origins.count >= new.box.lines.count {
            let rangesA = old.box.lines.map { CTLineGetStringRange($0) }
            let rangesB = new.box.lines.map { CTLineGetStringRange($0) }
            let matched = matchingEdgeLines(rangesA, rangesB, head: window.a.location, tailA: NSMaxRange(window.a), delta: window.delta)
            prefixLines = matched.prefix
            suffixLines = matched.suffix
        }

        let oldCount = old.box.lines.count, newCount = new.box.lines.count
        let midA = prefixLines..<(oldCount - suffixLines)
        let midB = prefixLines..<(newCount - suffixLines)

        guard let b = TextRasterizer.draw(new.box, color: new.color, size: new.bounds.size, scale: rawScale, inset: new.inset, align: new.align, space: space) else { return nil }
        let a: CGImage?
        if midA.isEmpty {
            a = nil
        } else {
            guard let drawn = TextRasterizer.draw(old.box, color: old.color, size: old.bounds.size, scale: rawScale, inset: old.inset, align: old.align, space: space) else { return nil }
            a = drawn
        }

        let (container, outgoing, moving, incoming) = layers(new.bounds, scale: scale)

        func band(_ image: CGImage, _ r: (top: Int, bottom: Int), _ into: CALayer, _ offset: CGPoint) -> CALayer {
            let l = LetterLayer()
            l.contents = image
            l.contentsScale = scale
            let h = CGFloat(image.height)
            l.contentsRect = CGRect(x: 0, y: CGFloat(r.top) / h, width: 1, height: CGFloat(r.bottom - r.top) / h)
            l.frame = CGRect(x: -o.width + offset.x, y: -o.height + CGFloat(r.top) / scale + offset.y, width: CGFloat(image.width) / scale, height: CGFloat(r.bottom - r.top) / scale)
            into.addSublayer(l)
            return l
        }

        if prefixLines == 0, suffixLines == 0, let a {
            let ra = bands(old.box, at: oldAt, pixels: a.height, scale: scale)
            let rb = bands(new.box, at: newAt, pixels: b.height, scale: scale)
            let lines = max(ra.count, rb.count)
            let step = lines > 1 ? min(0.03, 0.3 / Double(lines - 1)) : 0
            let fadeOut = 0.14, fadeIn = 0.22, lead = 0.1
            let rise = CATransform3DMakeTranslation(0, 3, 0), sink = CATransform3DMakeTranslation(0, -3, 0)
            for (i, r) in ra.enumerated() {
                let l = band(a, r, outgoing, shift)
                fade(l, from: 1, to: 0, duration: fadeOut, delay: Double(i) * step)
                transform(l, from: CATransform3DIdentity, to: sink, duration: fadeOut, delay: Double(i) * step)
            }
            for (i, r) in rb.enumerated() {
                let l = band(b, r, incoming, .zero)
                fade(l, from: 0, to: 1, duration: fadeIn, delay: lead + Double(i) * step)
                transform(l, from: rise, to: CATransform3DIdentity, duration: fadeIn, delay: lead + Double(i) * step)
            }
            let total = lead + Double(max(0, lines - 1)) * step + fadeIn
            return TextMorph(container: container, target: new.box.serial, size: new.bounds.size, total: total, counts: Counts(moved: 0, removed: ra.count, inserted: rb.count, lines: lines))
        }

        let duration = min(0.6, max(0.15, curve?.duration ?? TextMorph.duration))
        var counts = Counts()
        counts.lines = max(oldCount, newCount)
        var prevCut = 0

        func addFixed(oldStart: Int, newStart: Int, count: Int) {
            guard count > 0 else { return }
            var k = 0
            while k < count {
                let ia0 = oldStart + k, ib0 = newStart + k
                let dx0 = (newAt.x + new.box.origins[ib0].x) - (oldAt.x + old.box.origins[ia0].x + shift.x)
                let dy0 = (newAt.y + new.box.origins[ib0].y) - (oldAt.y + old.box.origins[ia0].y + shift.y)
                var end = k + 1
                while end < count {
                    let ia = oldStart + end, ib = newStart + end
                    let dx = (newAt.x + new.box.origins[ib].x) - (oldAt.x + old.box.origins[ia].x + shift.x)
                    let dy = (newAt.y + new.box.origins[ib].y) - (oldAt.y + old.box.origins[ia].y + shift.y)
                    if abs(dx - dx0) >= 0.01 || abs(dy - dy0) >= 0.01 { break }
                    end += 1
                }
                let firstNew = newStart + k
                let lastNew = newStart + end - 1
                let top = firstNew == 0 ? 0 : max(prevCut, lineCut(new.box, after: firstNew - 1, at: newAt, pixels: b.height, scale: scale))
                let bottom = lastNew + 1 == newCount ? b.height : max(top, lineCut(new.box, after: lastNew, at: newAt, pixels: b.height, scale: scale))
                prevCut = bottom
                if bottom > top {
                    let l = band(b, (top, bottom), moving, .zero)
                    if abs(dx0) >= 0.01 || abs(dy0) >= 0.01 {
                        moveLayer(l, from: CGPoint(x: l.position.x - dx0, y: l.position.y - dy0), duration: duration, curve: curve)
                        counts.moved += 1
                    }
                }
                k = end
            }
        }

        addFixed(oldStart: 0, newStart: 0, count: prefixLines)
        let ra = a.map { bandEdges(old.box, lines: midA, at: oldAt, pixels: $0.height, scale: scale) } ?? []
        let rb = bandEdges(new.box, lines: midB, at: newAt, pixels: b.height, scale: scale)
        if let lastMid = rb.last { prevCut = max(prevCut, lastMid.bottom) }
        addFixed(oldStart: midA.upperBound, newStart: midB.upperBound, count: suffixLines)

        let changedBands = max(ra.count, rb.count)
        let step = changedBands > 1 ? min(0.03, 0.3 / Double(changedBands - 1)) : 0
        let fadeOut = 0.14, fadeIn = 0.22, lead = 0.1
        let rise = CATransform3DMakeTranslation(0, 3, 0), sink = CATransform3DMakeTranslation(0, -3, 0)
        if let a {
            for (i, r) in ra.enumerated() {
                let l = band(a, r, outgoing, shift)
                fade(l, from: 1, to: 0, duration: fadeOut, delay: Double(i) * step)
                transform(l, from: CATransform3DIdentity, to: sink, duration: fadeOut, delay: Double(i) * step)
            }
        }
        for (i, r) in rb.enumerated() {
            let l = band(b, r, incoming, .zero)
            fade(l, from: 0, to: 1, duration: fadeIn, delay: lead + Double(i) * step)
            transform(l, from: rise, to: CATransform3DIdentity, duration: fadeIn, delay: lead + Double(i) * step)
        }
        counts.removed = ra.count
        counts.inserted = rb.count
        let settle = curve.map { c -> Double in
            if case .spring = c.kind { return max(duration, c.duration) }
            return c.duration + c.delay
        } ?? duration
        let fadeEnd = changedBands > 0 ? lead + Double(max(0, changedBands - 1)) * step + fadeIn : 0
        let total = max(settle, fadeEnd)
        return TextMorph(container: container, target: new.box.serial, size: new.bounds.size, total: total, counts: counts)
    }

    func run() {
        let clock = CABasicAnimation(keyPath: "opacity")
        clock.fromValue = 1
        clock.toValue = 1
        clock.duration = total
        clock.delegate = TextMorphEnd(self)
        container.add(clock, forKey: "morph.clock")
        DispatchQueue.main.asyncAfter(deadline: .now() + total + 0.25) { [weak self] in
            self?.end()
        }
    }

    func end() {
        if let h = host, h.morph === self {
            h.endMorph()
        } else {
            finish()
        }
    }

    func finish() {
        guard !ended else { return }
        ended = true
        host = nil
        container.removeFromSuperlayer()
    }
}

final class TextMorphEnd: NSObject, CAAnimationDelegate {
    private weak var morph: TextMorph?

    init(_ morph: TextMorph) {
        self.morph = morph
    }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        morph?.end()
    }
}

extension LoomView {
    public func textMorph(_ element: Element) -> (moved: Int, removed: Int, inserted: Int, lines: Int, duration: Double)? {
        guard let m = (element.renderObject as? TextLayer)?.morph, !m.ended else { return nil }
        return (m.counts.moved, m.counts.removed, m.counts.inserted, m.counts.lines, m.total)
    }
}
