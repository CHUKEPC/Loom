import Accelerate
import CoreGraphics

public protocol TextMeasurer: AnyObject {
    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize
    func imageSize(_ element: Element) -> CGSize
    func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize?
    func firstBaseline(_ element: Element) -> CGFloat?
}

public extension TextMeasurer {
    func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize? { nil }
    func firstBaseline(_ element: Element) -> CGFloat? { nil }
}

public final class LayoutEngine {
    public let measurer: TextMeasurer
    private var storedMeasureCount = 0
    public private(set) var measureCount: Int {
        get { storedMeasureCount }
        set { storedMeasureCount = newValue }
    }
    public var scale: CGFloat = 2
    public var visibleResizeOnly = false
    public var resizeMargin: CGFloat = 250
    private var activeScrollV: (scroll: Element, viewport: CGFloat)? = nil
    private var activeScrollH: (scroll: Element, viewport: CGFloat)? = nil
    private var deferredResize: [Element] = []

    public var hasDeferredResize: Bool { !deferredResize.isEmpty }

    func markDeferred(_ target: Element) {
        guard !target.resizeDeferred else { return }
        target.resizeDeferred = true
        deferredResize.append(target)
    }

    public func takeDeferredResize() -> Bool {
        guard !deferredResize.isEmpty else { return false }
        for e in deferredResize {
            e.resizeDeferred = false
            if e.lazyRows != nil { e.lazyState.rowsPlaced = false }
            e.invalidateLayout()
        }
        deferredResize.removeAll(keepingCapacity: true)
        return true
    }

    func visibleBand(_ list: Element, horizontal: Bool) -> (lo: CGFloat, hi: CGFloat)? {
        guard visibleResizeOnly else { return nil }
        let active = horizontal ? activeScrollH : activeScrollV
        guard let (scroll, viewport) = active, viewport > 0 else { return nil }
        var offset = horizontal ? list.storedStyle.padding.leading : list.storedStyle.padding.top
        var node = list
        while true {
            offset += horizontal ? node.frame.minX : node.frame.minY
            guard let parent = node.layoutParent else { return nil }
            if parent === scroll { break }
            if parent.kind == (horizontal ? .hscroll : .scroll) { return nil }
            node = parent
        }
        let top = (horizontal ? scroll.scrollOffset.x : scroll.scrollOffset.y) - offset
        let margin = max(resizeMargin, viewport * 0.35)
        return (top - margin, top + viewport + margin)
    }

    public init(measurer: TextMeasurer) { self.measurer = measurer }

    public func layout(_ root: Element, in size: CGSize) {
        if root.boundaryCount > 0 { relayoutBoundaries(root) }
        let s = self.size(root, size)
        place(root, CGRect(origin: .zero, size: CGSize(width: size.width.isFinite ? size.width : s.width, height: size.height.isFinite ? size.height : s.height)))
    }

    static let textBoundaryBackoff: UInt8 = 3
    public static let panel3DWidth: CGFloat = 320

    private func relayoutBoundaries(_ root: Element) {
        var list: [LayoutBoundary] = []
        root.takeBoundaries(&list)
        var i = 0
        while i < list.count {
            let x = list[i].element
            let proposal = list[i].proposal
            i += 1
            guard x.measuredFor == nil, x.parent != nil, !x.storedStyle.hidden else { continue }
            let old = x.measured
            if size(x, proposal) == old {
                place(x, x.frame)
                continue
            }
            var p = x.parent
            if x.kind == .text, x.layoutParentKind == .hstack || x.layoutParentKind == .zstack {
                x.textBoundarySkips = LayoutEngine.textBoundaryBackoff
                while let a = p, a.kind.isTransparent || a.kind == .zstack {
                    a.measuredFor = nil
                    a.subtreeNeedsLayout = true
                    p = a.parent
                }
                if let h = p, h.kind == .hstack, let hp = h.measuredFor {
                    let hm = h.measured
                    h.measuredFor = nil
                    h.subtreeNeedsLayout = true
                    if size(h, hp) == hm {
                        place(h, h.frame)
                        continue
                    }
                    p = h.parent
                }
            }
            while let a = p {
                a.measuredFor = nil
                a.subtreeNeedsLayout = true
                p = a.parent
            }
        }
        root.returnBoundaries(&list)
    }

    public func size(_ e: Element, _ p: CGSize) -> CGSize {
        if let m = e.measuredFor {
            if m == p { return e.measured }
            if LayoutEngine.sameAnswer(e, m, p) { return e.measured }
            if e.kind == .text {
                if m.height == p.height {
                    if m.width == .infinity, p.width >= e.measured.width, LayoutEngine.naturalText(e) { return e.measured }
                } else if LayoutEngine.heightFree(e) {
                    if m.width == p.width { return e.measured }
                    if m.width == .infinity, p.width >= e.measured.width, LayoutEngine.naturalText(e) { return e.measured }
                }
            } else if e.kind == .zstack, m.width == .infinity, p.width >= e.measured.width, LayoutEngine.intrinsic(e, depth: 0) {
                return e.measured
            }
        }
        measureCount += 1
        let r: CGSize
        if let box = e.storedStyle.layoutBox {
            r = boxSize(e, p, box)
        } else {
            r = sizeIn(e, p)
        }
        e.measuredFor = p
        e.measured = r
        return r
    }

    private func boxSize(_ e: Element, _ p: CGSize, _ box: (margin: Insets?, width: CGFloat?, height: CGFloat?)) -> CGSize {
        var proposal = p
        if let m = box.margin {
            proposal.width = max(0, proposal.width - m.horizontal)
            proposal.height = max(0, proposal.height - m.vertical)
        }
        var r: CGSize
        if (box.width != nil && p.width.isFinite) || (box.height != nil && p.height.isFinite) {
            var width = e.storedStyle.width, height = e.storedStyle.height
            if let w = box.width, p.width.isFinite { width = (p.width * w).rounded(.down) }
            if let h = box.height, p.height.isFinite { height = (p.height * h).rounded(.down) }
            r = sizeIn(e, proposal, width: width, height: height)
        } else {
            r = sizeIn(e, proposal)
        }
        if let m = box.margin {
            r.width = max(0, r.width + m.horizontal)
            r.height = max(0, r.height + m.vertical)
        }
        return r
    }

    private func sizeIn(_ e: Element, _ p: CGSize) -> CGSize {
        sizeIn(e, p, width: e.storedStyle.width, height: e.storedStyle.height)
    }

    private func sizeIn(_ e: Element, _ p: CGSize, width: CGFloat?, height: CGFloat?) -> CGSize {
        let maxWidth = e.storedStyle.maxWidth, maxHeight = e.storedStyle.maxHeight, padding = e.storedStyle.padding
        var inner = p
        if let w = width, w.isFinite { inner.width = w }
        if let w = maxWidth, w.isFinite { inner.width = min(inner.width, w) }
        if let h = height, h.isFinite { inner.height = h }
        if let h = maxHeight, h.isFinite { inner.height = min(inner.height, h) }
        inner.width = max(0, inner.width - padding.horizontal)
        inner.height = max(0, inner.height - padding.vertical)
        let content = arrange(e, inner, place: false)
        var w = content.width + padding.horizontal
        var h = content.height + padding.vertical
        if let fw = width { w = fw.isFinite ? fw : (p.width.isFinite ? p.width : w) } else if maxWidth == .infinity, p.width.isFinite { w = max(w, p.width) }
        if let fh = height { h = fh.isFinite ? fh : (p.height.isFinite ? p.height : h) } else if maxHeight == .infinity, p.height.isFinite { h = max(h, p.height) }
        if let a = e.storedStyle.aspect, a > 0 {
            if height == nil, width != nil || content.height == 0 { h = w / a } else if width == nil, height != nil { w = h * a }
        }
        if let m = e.storedStyle.minWidth { w = max(w, m) }
        if let m = maxWidth, m.isFinite { w = min(w, m) }
        if let m = e.storedStyle.minHeight { h = max(h, m) }
        if let m = maxHeight, m.isFinite { h = min(h, m) }
        return CGSize(width: max(0, w), height: max(0, h))
    }

    @inline(__always)
    static func sameAnswer(_ e: Element, _ m: CGSize, _ p: CGSize) -> Bool {
        let s = e.storedStyle
        guard m.width == p.width || s.width?.isFinite == true else { return false }
        guard m.height == p.height || s.height?.isFinite == true else { return false }
        return s.layoutBox == nil
    }

    @inline(__always)
    static func heightFree(_ e: Element) -> Bool {
        e.storedStyle.height == nil && e.storedStyle.maxHeight == nil && e.storedStyle.layoutBox == nil && e.storedStyle.counter.isEmpty
    }

    static func intrinsic(_ e: Element, depth: Int) -> Bool {
        let w = e.storedStyle.width, h = e.storedStyle.height
        let plain = e.storedStyle.rare == nil
        if let w = w, let h = h, w.isFinite, h.isFinite { return plain || e.storedStyle.layoutBox == nil }
        guard w == nil, h == nil, e.storedStyle.maxWidth == nil, e.storedStyle.maxHeight == nil, plain || e.storedStyle.layoutBox == nil else { return false }
        switch e.kind {
        case .text:
            return plain || e.storedStyle.counter.isEmpty
        case .image, .toggle, .spinner, .radialProgress, .infiniteProgress, .voiceBlob, .fireTimer, .timePicker, .codeField:
            return true
        case .zstack:
            guard depth < 4 else { return false }
            var all = true
            Element.withEach(e.layoutChildren) { c in
                if all, c.storedStyle.rare == nil || !c.storedStyle.maskContent, !intrinsic(c, depth: depth + 1) { all = false }
            }
            return all
        default:
            return false
        }
    }

    static func naturalText(_ e: Element) -> Bool {
        e.storedStyle.width == nil && e.storedStyle.maxWidth == nil && e.storedStyle.layoutBox == nil && e.storedStyle.counter.isEmpty
    }

    @inline(__always)
    static func settled(_ e: Element, _ frame: CGRect) -> Bool {
        !e.needsLayout && !e.subtreeNeedsLayout && e.frame == frame && e.storedStyle.layoutBox == nil
    }

    public func place(_ e: Element, _ frame: CGRect) {
        let frame = e.storedStyle.margin.map { m in CGRect(x: frame.minX + m.leading, y: frame.minY + m.top, width: max(0, frame.width - m.horizontal), height: max(0, frame.height - m.vertical)) } ?? frame
        if e.frame != frame {
            if e.frame != .zero, e.layoutParentKind == .list || e.layoutParentKind == .hlist { rowsResized = true }
            e.touched = true
            e.dirty.insert(.moved)
            var p = e.parent
            while let x = p, x.kind.isTransparent || !x.touched {
                x.touched = true
                p = x.parent
            }
        }
        if !e.subtreeNeedsLayout && !e.needsLayout && e.frame.size == frame.size {
            e.frame = frame
            return
        }
        e.frame = frame
        let padding = e.storedStyle.padding
        let inner = CGSize(width: max(0, frame.width - padding.horizontal), height: max(0, frame.height - padding.vertical))
        if e.kind == .text {
            _ = measurer.measureText(e, maxWidth: inner.width)
        } else {
            _ = arrange(e, inner, place: true)
        }
        e.needsLayout = false
        e.subtreeNeedsLayout = false
    }

    private func isFixedSpacer(_ c: Element, vertical: Bool) -> Bool {
        c.kind == .spacer && (vertical ? c.storedStyle.height : c.storedStyle.width)?.isFinite == true
    }

    private func isFlexible(_ c: Element, vertical: Bool) -> Bool {
        if isFixedSpacer(c, vertical: vertical) { return false }
        if c.kind == .spacer || c.storedStyle.grow > 0 { return true }
        if (vertical ? c.storedStyle.maxHeight : c.storedStyle.maxWidth) == .infinity { return true }
        return vertical && c.kind == .fits && c.layoutChildren.contains { isFlexible($0, vertical: true) }
    }

    private func fillsFitsHeight(_ c: Element, in fits: Element) -> Bool {
        if c.storedStyle.maxHeight == .infinity { return true }
        guard let parent = fits.layoutParent, parent.kind == .vstack else { return false }
        return isFlexible(c, vertical: true)
    }

    private func isRigid(_ c: Element) -> Bool {
        switch c.kind {
        case .image, .toggle, .spinner, .circle, .media, .segments, .svg, .radialProgress, .infiniteProgress, .voiceBlob, .fireTimer, .timePicker, .codeField: return true
        default: return c.storedStyle.width?.isFinite == true || c.storedStyle.widthPercent != nil
        }
    }

    static func isBaseline(_ v: Value) -> Bool {
        guard case let .string(t) = v else { return false }
        return t == "firstBaseline" || t == "baseline" || t == "lastBaseline"
    }

    private func firstBaseline(_ e: Element, _ size: CGSize, depth: Int) -> CGFloat? {
        guard depth < 16 else { return nil }
        let top = e.storedStyle.padding.top + (e.storedStyle.layoutBox?.margin?.top ?? 0)
        switch e.kind {
        case .text:
            return measurer.firstBaseline(e).map { $0 + top }
        case .vstack, .hstack, .zstack, .button, .group, .list, .hlist, .fits:
            let children = e.layoutChildren
            guard let c = e.kind == .fits ? (e.fitsChoice < children.count ? children[e.fitsChoice] : nil) : children.first, let b = firstBaseline(c, c.measured, depth: depth + 1) else { return nil }
            if e.kind == .vstack || e.kind == .list || e.kind == .fits { return top + b }
            if e.kind == .hstack || e.kind == .hlist || e.kind == .button, e.baselineAligned {
                var ascent: CGFloat = 0
                for x in children { ascent = max(ascent, firstBaseline(x, x.measured, depth: depth + 1) ?? x.measured.height) }
                return top + ascent
            }
            let inner = size.height - e.storedStyle.padding.vertical - (e.storedStyle.layoutBox?.margin?.vertical ?? 0)
            let a = e.alignment(axis: 1)
            return top + offset(a, inner - c.measured.height) + b
        default:
            return nil
        }
    }

    private func percentMain(_ c: Element, vertical: Bool, _ mainAvail: CGFloat) -> CGFloat {
        guard let box = c.storedStyle.layoutBox, (vertical ? box.height : box.width) != nil else { return .infinity }
        return mainAvail
    }

    private func arrange(_ e: Element, _ inner: CGSize, place: Bool) -> CGSize {
        let padding = e.storedStyle.padding
        let origin = CGPoint(x: padding.leading, y: padding.top)
        switch e.kind {
        case .vstack:
            return stack(e, inner, vertical: true, spacing: e.storedStyle.spacing ?? 8, place: place, origin: origin)
        case .list:
            return list(e, inner, place: place, origin: origin)
        case .hlist:
            return list(e, inner, place: place, origin: origin, horizontal: true)
        case .hstack, .button:
            return stack(e, inner, vertical: false, spacing: e.storedStyle.spacing ?? (e.kind == .button ? 6 : 8), place: place, origin: origin)
        case .scene3D where e.storedStyle.scene3d != .null:
            if place, e.storedStyle.panel3d != .null {
                Element.forEachPanel3D(in: e) { p in
                    let s = self.size(p, CGSize(width: LayoutEngine.panel3DWidth, height: .infinity))
                    self.place(p, CGRect(origin: .zero, size: s))
                }
            }
            return CGSize(width: inner.width.isFinite ? inner.width : 320, height: inner.height.isFinite ? inner.height : 320)
        case .zstack, .group, .conditional, .forEach, .bind, .scene3D:
            let children = e.layoutChildren
            guard !children.isEmpty else { return .zero }
            return withUnsafeTemporaryAllocation(of: CGSize.self, capacity: children.count) { sizes in
                overlay(e, children, inner, place: place, origin: origin, sizes: sizes)
            }
        case .fits:
            let children = e.layoutChildren
            guard !children.isEmpty else { return .zero }
            var choice = children.count - 1
            var chosen = CGSize.zero
            for (i, c) in children.enumerated() {
                let cs = self.size(c, CGSize(width: inner.width, height: .infinity))
                if i == children.count - 1 || !inner.width.isFinite || cs.width <= inner.width + 0.5 {
                    choice = i
                    chosen = cs
                    break
                }
            }
            if inner.height.isFinite {
                let c = children[choice]
                if fillsFitsHeight(c, in: e) {
                    chosen = CGSize(width: self.size(c, CGSize(width: inner.width, height: inner.height)).width, height: inner.height)
                } else if chosen.height > inner.height + 0.5 {
                    chosen = self.size(c, CGSize(width: inner.width, height: inner.height))
                }
            }
            if place {
                if e.fitsChoice != choice { e.fitsChoice = choice }
                for (i, c) in children.enumerated() {
                    if i == choice {
                        let w = c.storedStyle.maxWidth == .infinity && inner.width.isFinite ? inner.width : min(chosen.width, inner.width.isFinite ? inner.width : chosen.width)
                        self.place(c, CGRect(x: origin.x, y: origin.y, width: w, height: chosen.height))
                    } else {
                        self.place(c, CGRect(x: origin.x, y: origin.y, width: 0, height: 0))
                    }
                }
            }
            return chosen
        case .segments:
            if let m = measurer.measureControl(e, maxWidth: inner.width) { return m }
            let count = CGFloat(max(1, e.storedStyle.stepCount))
            return CGSize(width: count * 68 + 6, height: e.storedStyle.compact ? 30 : 40)
        case .scroll:
            let prevScrollV = activeScrollV
            if visibleResizeOnly, inner.height.isFinite { activeScrollV = (e, inner.height) }
            defer { activeScrollV = prevScrollV }
            let children = e.layoutChildren
            let p = CGSize(width: inner.width, height: .infinity)
            var y: CGFloat = e.contentInsetTop
            var w: CGFloat = 0
            let bottom = place && inner.height.isFinite && e.anchorsBottom
            if bottom {
                var total = e.contentInsetTop + e.contentInsetBottom
                var fills = false
                for c in children {
                    total += self.size(c, p).height
                    if c.storedStyle.maxHeight == .infinity { fills = true }
                }
                let lead = fills ? 0 : max(0, inner.height - total)
                y += lead
                e.contentLead = lead
            }
            for c in children {
                let cs = self.size(c, p)
                let fillsViewport = c.storedStyle.maxHeight == .infinity && inner.height.isFinite
                let h = fillsViewport ? max(cs.height, inner.height - y - e.contentInsetBottom) : cs.height
                if place { self.place(c, CGRect(x: origin.x, y: origin.y + y, width: inner.width.isFinite ? max(cs.width, c.storedStyle.maxWidth == .infinity ? inner.width : cs.width) : cs.width, height: h)) }
                y += h
                w = max(w, cs.width)
            }
            if place {
                let oldMax = max(0, e.contentSize.height - e.frame.height)
                let over = e.elasticOffsets ? (e.scrollOffset.y < 0 ? e.scrollOffset.y : max(0, e.scrollOffset.y - oldMax)) : 0
                e.contentSize = CGSize(width: w, height: y + e.contentInsetBottom + e.storedStyle.padding.vertical)
                let maxY = max(0, e.contentSize.height - e.frame.height)
                if over < 0 {
                    e.scrollOffset.y = over
                } else if over > 0 {
                    e.scrollOffset.y = maxY + over
                } else if bottom && e.sticksToBottom {
                    e.scrollOffset.y = maxY
                } else {
                    e.scrollOffset.y = min(max(0, e.scrollOffset.y), maxY)
                    if bottom && e.scrollOffset.y >= maxY - 0.5 { e.sticksToBottom = true }
                }
            }
            return CGSize(width: inner.width.isFinite ? inner.width : w, height: inner.height.isFinite ? inner.height : y)
        case .hscroll where e.storedStyle.pager:
            return pager(e, inner, place: place, origin: origin)
        case .hscroll:
            let prevScrollH = activeScrollH
            if visibleResizeOnly, inner.width.isFinite { activeScrollH = (e, inner.width) }
            defer { activeScrollH = prevScrollH }
            let children = e.layoutChildren
            let p = CGSize(width: .infinity, height: inner.height)
            var x: CGFloat = 0
            var h: CGFloat = 0
            for c in children {
                let cs = self.size(c, p)
                let ch = c.storedStyle.maxHeight == .infinity && inner.height.isFinite ? inner.height : cs.height
                if place { self.place(c, CGRect(x: origin.x + x, y: origin.y, width: cs.width, height: ch)) }
                x += cs.width
                h = max(h, ch)
            }
            if place {
                e.contentSize = CGSize(width: x + e.storedStyle.padding.horizontal, height: (inner.height.isFinite ? inner.height : h) + e.storedStyle.padding.vertical)
                let maxX = max(0, e.contentSize.width - e.frame.width)
                reveal(e, maxX: maxX)
                e.scrollOffset.x = min(max(0, e.scrollOffset.x), maxX)
                e.scrollOffset.y = 0
            }
            return CGSize(width: inner.width.isFinite ? inner.width : x, height: inner.height.isFinite ? inner.height : h)
        case .grid:
            return grid(e, inner, place: place, origin: origin)
        case .wrap:
            return wrap(e, inner, place: place, origin: origin)
        case .text:
            return measurer.measureText(e, maxWidth: inner.width)
        case .image:
            return measurer.imageSize(e)
        case .svg:
            guard let v = e.storedStyle.vector else { return .zero }
            let natural = v.size
            let ratio = natural.height > 0 ? natural.width / natural.height : 1
            if let w = e.storedStyle.width, w.isFinite, e.storedStyle.height == nil, inner.width.isFinite { return CGSize(width: inner.width, height: ratio > 0 ? inner.width / ratio : natural.height) }
            if let h = e.storedStyle.height, h.isFinite, e.storedStyle.width == nil, inner.height.isFinite { return CGSize(width: inner.height * ratio, height: inner.height) }
            return natural
        case .media:
            if e.storedStyle.height == nil, let m = measurer.measureControl(e, maxWidth: inner.width) { return m }
            return .zero
        case .spacer:
            return .zero
        case .divider:
            let horizontal = e.layoutParent?.kind != .hstack
            return horizontal ? CGSize(width: inner.width.isFinite ? inner.width : 0, height: 1) : CGSize(width: 1, height: inner.height.isFinite ? inner.height : 16)
        case .toggle:
            return CGSize(width: 44, height: 24)
        case .spinner:
            return CGSize(width: 20, height: 20)
        case .radialProgress, .infiniteProgress, .voiceBlob:
            return CGSize(width: 40, height: 40)
        case .waveform:
            return CGSize(width: inner.width.isFinite ? inner.width : 200, height: 34)
        case .storyRing:
            return CGSize(width: 40, height: 40)
        case .fireTimer:
            return CGSize(width: 50, height: 50)
        case .pieChart:
            return CGSize(width: inner.width.isFinite ? inner.width : 200, height: 200)
        case .chart:
            let w = inner.width.isFinite ? inner.width : 320
            if let m = measurer.measureControl(e, maxWidth: w) { return m }
            if e.storedStyle.chartOptions != .null {
                let opts = ChartOptions.parse(e.storedStyle.chartOptions)
                if !opts.error.isEmpty { return CGSize(width: w, height: 338) }
                if opts.loading {
                    return CGSize(width: w, height: ChartLegendLayout.skeletonHeight(width: w, seriesCount: opts.skeletonSeries))
                }
            }
            return CGSize(width: w, height: ChartLegendLayout.chartPlotHeight)
        case .chartPreview:
            return CGSize(width: inner.width.isFinite ? inner.width : 320, height: ChartLegendLayout.previewHeight)
        case .chartLegend:
            let w = inner.width.isFinite ? inner.width : 320
            if let m = measurer.measureControl(e, maxWidth: w) { return m }
            let titles = ChartLegendLayout.titles(from: e.storedStyle.series)
            return CGSize(width: w, height: ChartLegendLayout.frames(width: w, titles: titles).height)
        case .searchField:
            return CGSize(width: inner.width.isFinite ? inner.width : 200, height: 30)
        case .timePicker:
            return CGSize(width: 120, height: 30)
        case .colorPicker:
            return CGSize(width: inner.width.isFinite ? inner.width : 350, height: 122)
        case .codeField:
            return CGSize(width: CGFloat(e.storedStyle.columns) * 48 + 12, height: 40)
        case .tokenField:
            let w = inner.width.isFinite ? inner.width : 200
            return measurer.measureControl(e, maxWidth: w) ?? CGSize(width: w, height: 30)
        case .slider:
            return CGSize(width: inner.width.isFinite ? inner.width : 160, height: 22)
        case .stepSlider:
            return CGSize(width: inner.width.isFinite ? inner.width : 160, height: max(0, (e.storedStyle.stepsTitled ? 70 : 40) - e.storedStyle.padding.vertical))
        case .progress:
            return CGSize(width: inner.width.isFinite ? inner.width : 160, height: 6)
        case .textField:
            if let m = measurer.measureControl(e, maxWidth: inner.width) { return m }
            return CGSize(width: inner.width.isFinite ? inner.width : 200, height: 28)
        case .rect, .circle, .particles:
            let w = inner.width.isFinite ? inner.width : 0
            let h = inner.height.isFinite ? inner.height : 0
            if e.kind == .circle, e.storedStyle.width == nil || e.storedStyle.height == nil { let d = min(w, h == 0 ? w : h); return CGSize(width: d, height: d) }
            return CGSize(width: w, height: h)
        }
    }

    private func overlay(_ e: Element, _ children: [Element], _ inner: CGSize, place: Bool, origin: CGPoint, sizes: UnsafeMutableBufferPointer<CGSize>) -> CGSize {
        var size = CGSize.zero
        var i = 0
        Element.withEach(children) { c in
            defer { i += 1 }
            if c.storedStyle.maskContent { sizes[i] = .zero; return }
            let cs = self.size(c, inner)
            sizes[i] = cs
            size.width = max(size.width, cs.width)
            size.height = max(size.height, cs.height)
        }
        if place {
            let ax = e.alignment(axis: 0)
            let ay = e.alignment(axis: 1)
            let box = CGSize(width: inner.width.isFinite ? inner.width : size.width, height: inner.height.isFinite ? inner.height : size.height)
            let round = e.storedStyle.pixelCenter && e.storedStyle.roundCenter
            let roundX = e.storedStyle.pixelCenter && e.storedStyle.roundCenterX
            for (c, cs) in zip(children, sizes) {
                if c.storedStyle.maskContent {
                    _ = self.size(c, box)
                    self.place(c, CGRect(origin: origin, size: box))
                    continue
                }
                let w = c.storedStyle.maxWidth == .infinity ? box.width : min(cs.width, inner.width.isFinite ? max(cs.width, 0) : cs.width)
                let h = c.storedStyle.maxHeight == .infinity ? box.height : cs.height
                if let own = c.storedStyle.alignSelfValue {
                    self.place(c, CGRect(x: origin.x + offset(Align(own, axis: 0), inner.width - w), y: origin.y + offset(Align(own, axis: 1), inner.height - h), width: w, height: h))
                    continue
                }
                let availableY = inner.height - h
                let y: CGFloat
                if roundX, ay == .center, availableY.isFinite {
                    y = availableY - (availableY / 2 * scale).rounded(.down) / scale
                } else {
                    y = offset(ay, availableY, round: round)
                }
                self.place(c, CGRect(x: origin.x + offset(ax, inner.width - w, round: round || roundX), y: origin.y + y, width: w, height: h))
            }
        }
        return size
    }

    static func pageSlot(_ page: Int, selected: Int) -> Int {
        selected + max(-1, min(1, page - selected))
    }

    private func pager(_ e: Element, _ inner: CGSize, place: Bool, origin: CGPoint) -> CGSize {
        let pages = e.layoutChildren
        var natural = CGSize.zero
        if !inner.width.isFinite || !inner.height.isFinite {
            for c in pages {
                let cs = size(c, inner)
                natural = CGSize(width: max(natural.width, cs.width), height: max(natural.height, cs.height))
            }
        }
        let w = inner.width.isFinite ? inner.width : natural.width
        let h = inner.height.isFinite ? inner.height : natural.height
        guard place, !pages.isEmpty else { return CGSize(width: w, height: h) }
        let selected = e.selectedPage
        let shown = e.pagerShown
        if shown >= 0, shown != selected, shown < pages.count {
            let shift = CGFloat(LayoutEngine.pageSlot(shown, selected: selected) - shown) * w
            if e.revealAnimationFrom.isNaN { e.revealAnimationFrom = e.scrollOffset.x }
            e.revealAnimationFrom += shift
            e.setPagerShift(shift)
            e.pagerKeep = shown
            e.pagerOffset = 0
        }
        e.pagerShown = selected
        let proposal = CGSize(width: w, height: h)
        for (i, c) in pages.enumerated() {
            let slot = CGRect(origin: CGPoint(x: origin.x + CGFloat(LayoutEngine.pageSlot(i, selected: selected)) * w, y: origin.y), size: proposal)
            if visibleResizeOnly, !e.pageAttached(c), deferDetachedPage(c, slot) { continue }
            _ = size(c, proposal)
            self.place(c, slot)
        }
        e.contentSize = CGSize(width: CGFloat(pages.count) * w + e.storedStyle.padding.horizontal, height: h + e.storedStyle.padding.vertical)
        let maxX = max(0, e.contentSize.width - e.frame.width)
        e.scrollOffset = CGPoint(x: min(max(0, CGFloat(selected) * w - e.pagerOffset), maxX), y: 0)
        return CGSize(width: w, height: h)
    }

    private func deferDetachedPage(_ c: Element, _ slot: CGRect) -> Bool {
        let target = c.storedStyle.margin.map { m in CGRect(x: slot.minX + m.leading, y: slot.minY + m.top, width: max(0, slot.width - m.horizontal), height: max(0, slot.height - m.vertical)) } ?? slot
        guard c.frame.size != .zero, c.frame.size != target.size else { return false }
        markDeferred(c)
        if c.frame.origin != target.origin {
            c.frame.origin = target.origin
            c.touched = true
            c.dirty.insert(.moved)
            var p = c.parent
            while let x = p, x.kind.isTransparent || !x.touched {
                x.touched = true
                p = x.parent
            }
        }
        return true
    }

    private func reveal(_ e: Element, maxX: CGFloat) {
        let id = e.style.text
        guard !id.isEmpty else { return }
        let content = e.contentSize.width
        let last = e.revealed
        guard last.id != id || last.width != content else { return }
        let viewport = e.frame.width
        guard viewport > 0, let target = LayoutEngine.descendant(of: e, id: id) else { return }
        e.revealed = (id, content)
        guard content >= viewport else { return }
        var f = target.frame
        var p = target.layoutParent
        while let x = p, x !== e {
            f = f.offsetBy(dx: x.frame.minX, dy: 0)
            p = x.layoutParent
        }
        let visible = e.scrollOffset.x
        let offset: CGFloat
        if e.storedStyle.justify == "center" {
            offset = min(max(f.midX - viewport / 2, 0), maxX)
            guard offset != visible else { return }
            if last.id != nil { e.revealAnimationFrom = visible }
        } else {
            if f.minX >= visible - 0.5 && f.maxX <= visible + viewport + 0.5 { return }
            var x = f.minX
            if f.width <= viewport {
                x = f.maxX > viewport / 2 ? f.minX - ((viewport - f.width) / 2).rounded(.down) : 0
            }
            offset = min(max(x, 0), maxX).rounded()
            guard offset != visible else { return }
        }
        e.scrollOffset.x = offset
        var q: Element? = e
        while let y = q { y.touched = true; q = y.parent }
    }

    static func descendant(of e: Element, id: String) -> Element? {
        for c in e.layoutChildren {
            if c.storedStyle.id == id { return c }
            if let d = descendant(of: c, id: id) { return d }
        }
        return nil
    }

    private func offset(_ a: Align, _ free: CGFloat, pixel: Bool = false, round: Bool = false) -> CGFloat {
        guard free.isFinite, free > 0 else { return 0 }
        switch a {
        case .start, .stretch: return 0
        case .center: return round ? (free / 2).rounded() : pixel ? (free / 2 * scale).rounded(.down) / scale : (free / 2).rounded(.down)
        case .end: return free
        }
    }

    private func stack(_ e: Element, _ inner: CGSize, vertical: Bool, spacing: CGFloat, place: Bool, origin: CGPoint) -> CGSize {
        let children = e.layoutChildren
        guard !children.isEmpty else { return .zero }
        return withUnsafeTemporaryAllocation(of: CGSize.self, capacity: children.count) { sizes in
            sizes.initialize(repeating: .zero)
            return withUnsafeTemporaryAllocation(of: Int.self, capacity: children.count) { indices in
                stack(e, children, inner, vertical: vertical, spacing: spacing, place: place, origin: origin, sizes: sizes, indices: indices)
            }
        }
    }

    private func stack(_ e: Element, _ children: [Element], _ inner: CGSize, vertical: Bool, spacing: CGFloat, place: Bool, origin: CGPoint, sizes: UnsafeMutableBufferPointer<CGSize>, indices: UnsafeMutableBufferPointer<Int>) -> CGSize {
        let mainAvail = vertical ? inner.height : inner.width
        let crossAvail = vertical ? inner.width : inner.height
        let totalSpacing = spacing * CGFloat(children.count - 1)
        var flexCount = 0
        var used: CGFloat = totalSpacing
        var percentFill = false

        func proposal(main: CGFloat) -> CGSize {
            vertical ? CGSize(width: crossAvail, height: main) : CGSize(width: main, height: crossAvail)
        }
        func main(_ s: CGSize) -> CGFloat { vertical ? s.height : s.width }

        let count = children.count
        if vertical || !mainAvail.isFinite {
            var i = 0
            Element.withEach(children) { c in
                defer { i += 1 }
                if isFlexible(c, vertical: vertical) && mainAvail.isFinite { indices[flexCount] = i; flexCount += 1; return }
                let pm = percentMain(c, vertical: vertical, mainAvail)
                if pm.isFinite { percentFill = true }
                sizes[i] = size(c, proposal(main: pm))
                if c.kind == .spacer && !isFixedSpacer(c, vertical: vertical) { indices[flexCount] = i; flexCount += 1 }
                used += main(sizes[i])
            }
        } else {
            var shrinkCount = 0
            func shrinkable(_ k: Int) -> Int { indices[count - 1 - k] }
            var i = 0
            while i < count {
                let c = children[i]
                defer { i += 1 }
                if isFlexible(c, vertical: false) { indices[flexCount] = i; flexCount += 1; continue }
                if isRigid(c) {
                    let pm = percentMain(c, vertical: false, mainAvail)
                    if pm.isFinite { percentFill = true }
                    sizes[i] = size(c, proposal(main: pm))
                    used += sizes[i].width
                } else {
                    indices[count - 1 - shrinkCount] = i
                    shrinkCount += 1
                }
            }
            var idealSum: CGFloat = 0
            for k in 0..<shrinkCount {
                let i = shrinkable(k)
                let w = size(children[i], proposal(main: .infinity)).width
                sizes[i].width = w
                idealSum += w
            }
            let left = max(0, mainAvail - used)
            if idealSum <= left {
                for k in 0..<shrinkCount {
                    let i = shrinkable(k)
                    sizes[i] = size(children[i], proposal(main: sizes[i].width))
                    used += sizes[i].width
                }
            } else if shrinkCount == 1 {
                let i = shrinkable(0)
                sizes[i] = size(children[i], proposal(main: min(sizes[i].width, left.rounded(.down))))
                used += sizes[i].width
            } else {
                var remaining = left
                let order = (0..<shrinkCount).sorted {
                    let a = children[shrinkable($0)].storedStyle.priority, b = children[shrinkable($1)].storedStyle.priority
                    return a != b ? a > b : sizes[shrinkable($0)].width < sizes[shrinkable($1)].width
                }
                var count = order.count
                func priorityAt(_ position: Int) -> CGFloat { children[shrinkable(order[position])].storedStyle.priority }
                var grouped = true
                var position = 0
                while grouped && position < order.count {
                    let p = priorityAt(position)
                    if p.isNaN || (position > 0 && priorityAt(position - 1) < p) { grouped = false }
                    position += 1
                }
                let ascending: [CGFloat] = grouped ? [] : (0..<order.count).map(priorityAt).filter { !$0.isNaN }.sorted()
                var groupEnd = 0
                position = 0
                for k in order {
                    defer { position += 1 }
                    let i = shrinkable(k)
                    let priority = children[i].storedStyle.priority
                    let lowerRest: Int
                    if grouped {
                        if position == groupEnd {
                            groupEnd += 1
                            while groupEnd < order.count && priorityAt(groupEnd) == priority { groupEnd += 1 }
                        }
                        lowerRest = order.count - groupEnd
                    } else if priority.isNaN {
                        lowerRest = 0
                    } else {
                        var lo = 0, hi = ascending.count
                        while lo < hi {
                            let mid = (lo + hi) / 2
                            if ascending[mid] < priority { lo = mid + 1 } else { hi = mid }
                        }
                        lowerRest = lo
                    }
                    let share = lowerRest > 0 && lowerRest == count - 1 ? remaining : (remaining / CGFloat(count)).rounded(.down)
                    sizes[i] = size(children[i], proposal(main: min(sizes[i].width, share)))
                    remaining -= sizes[i].width
                    used += sizes[i].width
                    count -= 1
                }
            }
        }

        if mainAvail.isFinite {
            func weight(_ c: Element) -> CGFloat { max(c.storedStyle.grow, c.kind == .spacer || c.storedStyle.grow == 0 ? 1 : 0) }
            var spacers: CGFloat = 0
            var total: CGFloat = 0
            for k in 0..<flexCount {
                let c = children[indices[k]]
                spacers += c.kind == .spacer && vertical ? main(sizes[indices[k]]) : 0
                total += weight(c)
            }
            var free = max(0, mainAvail - used + spacers)
            let ceilShares = e.storedStyle.ceilShares
            let free0 = free, total0 = total
            for k in 0..<flexCount where total > 0 {
                let i = indices[k]
                let w = weight(children[i])
                let share = ceilShares ? (free0 * w / total0).rounded(.up) : (free * w / total).rounded(.down)
                let s = size(children[i], proposal(main: share))
                let m = children[i].kind == .spacer ? share : max(main(s), share)
                sizes[i] = vertical ? CGSize(width: s.width, height: m) : CGSize(width: m, height: s.height)
                free -= m
                total -= w
            }
            var sum: CGFloat = 0
            var k = 0
            while k < count {
                sum += main(sizes[k])
                k += 1
            }
            used = totalSpacing + sum
        }

        var cross: CGFloat = 0
        var j = 0
        while j < count {
            cross = max(cross, vertical ? sizes[j].width : sizes[j].height)
            j += 1
        }
        var contentMain = used
        if percentFill, used < mainAvail { contentMain = mainAvail }
        var baselines: [CGFloat]? = nil
        var ascent: CGFloat = 0
        if !vertical, e.baselineAligned {
            var b = [CGFloat](repeating: 0, count: children.count)
            var descent: CGFloat = 0
            for (i, c) in children.enumerated() {
                b[i] = firstBaseline(c, sizes[i], depth: 0) ?? sizes[i].height
                ascent = max(ascent, b[i])
                descent = max(descent, sizes[i].height - b[i])
            }
            baselines = b
            cross = max(cross, ascent + descent)
        }

        if place {
            let align = e.alignment(axis: vertical ? 0 : 1)
            let crossBox = crossAvail.isFinite ? crossAvail : cross
            let free = mainAvail.isFinite ? mainAvail - used : 0
            var pos: CGFloat = 0
            var gap = spacing
            if free > 0.5 && flexCount == 0 {
                switch e.storedStyle.justify {
                case "start", "top", "leading": pos = 0
                case "end", "bottom", "trailing": pos = free
                case "spaceBetween": if children.count > 1 { gap += free / CGFloat(children.count - 1) } else { pos = 0 }
                default: pos = e.storedStyle.pixelCenter ? (e.storedStyle.roundCenter ? (free / 2).rounded() : (free / 2 * scale).rounded(.down) / scale) : (free / 2).rounded(.down)
                }
            }
            let pixel = e.storedStyle.pixelCenter
            let roundCenter = pixel && e.storedStyle.roundCenter
            var i = 0
            Element.withEach(children) { c in
                var s = sizes[i]
                i += 1
                let own = c.storedStyle.alignSelfValue.map { Align($0, axis: vertical ? 0 : 1) } ?? align
                let fill = own == .stretch || (vertical ? c.storedStyle.maxWidth : c.storedStyle.maxHeight) == .infinity || c.kind == .divider
                if vertical {
                    if fill { s.width = crossBox }
                    let x = offset(own, crossBox - s.width, pixel: pixel, round: roundCenter)
                    let r = CGRect(x: origin.x + x, y: origin.y + pos, width: s.width, height: s.height)
                    if !LayoutEngine.settled(c, r) { self.place(c, r) }
                    pos += s.height + gap
                } else if let b = baselines, c.storedStyle.alignSelfValue == nil {
                    self.place(c, CGRect(x: origin.x + pos, y: origin.y + ascent - b[i - 1], width: s.width, height: s.height))
                    pos += s.width + gap
                } else {
                    if fill { s.height = crossBox }
                    let y = offset(own, crossBox - s.height, pixel: pixel, round: roundCenter)
                    let r = CGRect(x: origin.x + pos, y: origin.y + y, width: s.width, height: s.height)
                    if !LayoutEngine.settled(c, r) { self.place(c, r) }
                    pos += s.width + gap
                }
            }
        }
        return vertical ? CGSize(width: cross, height: contentMain) : CGSize(width: contentMain, height: cross)
    }

    private func list(_ e: Element, _ inner: CGSize, place: Bool, origin: CGPoint, horizontal: Bool = false) -> CGSize {
        if !horizontal && e.storedStyle.gridMode {
            if e.children.count == 1, let c = e.children.first, c.isLazy, !c.storedStyle.hidden { return lazyGrid(e, c, inner, place: place, origin: origin) }
            return eagerGrid(e, inner, place: place, origin: origin)
        }
        let spacing = e.storedStyle.spacing ?? 0
        let width = horizontal ? inner.height : inner.width
        let proposal = horizontal ? CGSize(width: .infinity, height: width) : CGSize(width: width, height: .infinity)
        var y: CGFloat = 0
        var maxW: CGFloat = 0
        var first = true

        func put(_ c: Element) {
            let s = size(c, proposal)
            let main = horizontal ? s.width : s.height, cross = horizontal ? s.height : s.width
            if place { self.place(c, LayoutEngine.listRect(origin, main: y, length: main, cross: width.isFinite ? width : cross, horizontal: horizontal)) }
            y += main
            maxW = max(maxW, cross)
        }

        let single = e.children.count == 1 && e.children[0].isLazy
        let sections = !single && width.isFinite
        let band = visibleBand(e, horizontal: horizontal)

        func visit(_ c: Element) {
            if c.storedStyle.hidden {
                if c.lazyRows != nil {
                    c.lazyState.offsetsPlaced = false
                    if sections { c.offsetsValid = false }
                }
                return
            }
            if let rows = c.lazyRows {
                let n = rows.count
                let st = c.lazyState
                let base = first ? y : y + spacing
                if sections && n > 0 && c.offsetsValid && st.rowOffsets.count == n && st.rowHeights.count == n {
                    if st.listBase != base { shift(c, by: base - st.listBase) }
                    if fastLazy(c, spacing: spacing, proposal: proposal, width: width, place: place, origin: origin, horizontal: horizontal, band: band) {
                        if !place { deferPlacement(e, c) }
                        first = false
                        y = c.totalHeight
                        return
                    }
                }
                st.invalidateCreatedRange()
                var offsets: [CGFloat] = []
                var heights: [CGFloat] = []
                swap(&offsets, &st.rowOffsets)
                swap(&heights, &st.rowHeights)
                let resized = offsets.count != n || heights.count != n
                if offsets.count != n { offsets = [CGFloat](repeating: 0, count: n) }
                if heights.count != n { heights = [CGFloat](repeating: 0, count: n) }
                var estimated = st.estimatedRowHeight
                for i in 0..<n {
                    if !first { y += spacing }
                    first = false
                    offsets[i] = y
                    if let row = rows[i] {
                        let start = y
                        for rc in row.layoutChildren { put(rc) }
                        let h = y - start
                        heights[i] = LayoutEngine.stored(h)
                        if estimated == 0 { estimated = h }
                    } else {
                        let h = heights[i]
                        y += LayoutEngine.measured(h) ? h : (estimated > 0 ? estimated : 44)
                    }
                }
                swap(&offsets, &st.rowOffsets)
                swap(&heights, &st.rowHeights)
                st.estimatedRowHeight = estimated
                st.offsetsPlaced = true
                if n > 0 || resized { st.rowsPlaced = false }
                if sections {
                    listWalks += 1
                    st.listBase = base
                    st.listFollowed = true
                    c.offsetsValid = true
                    c.reflowFrom = Int.max
                    c.reflowThrough = -1
                    c.totalHeight = n > 0 ? y : base
                }
            } else if c.kind.isTransparent {
                for cc in c.children { visit(cc) }
            } else {
                if !first { y += spacing }
                first = false
                if let b = band, c.frame != .zero {
                    let len = horizontal ? c.frame.width : c.frame.height
                    if y + len < b.lo || y > b.hi {
                        if place {
                            c.needsLayout = true
                            c.subtreeNeedsLayout = true
                            markDeferred(e)
                        }
                        y += len
                        maxW = max(maxW, horizontal ? c.frame.height : c.frame.width)
                        return
                    }
                }
                put(c)
            }
        }

        if single, let c = e.children.first, c.offsetsValid, !c.storedStyle.hidden, c.rowOffsets.count == c.rowCount, c.lazyState.listBase == 0, fastLazy(c, spacing: spacing, proposal: proposal, width: width, place: place, origin: origin, horizontal: horizontal, band: band) {
            if !place { deferPlacement(e, c) }
            let cross = width.isFinite ? width : maxW
            return horizontal ? CGSize(width: c.totalHeight, height: cross) : CGSize(width: cross, height: c.totalHeight)
        }
        for c in e.children { visit(c) }
        if single, let c = e.children.first {
            listWalks += 1
            c.lazyState.listBase = 0
            c.lazyState.listFollowed = false
            c.offsetsValid = true
            c.reflowFrom = Int.max
            c.reflowThrough = -1
            c.totalHeight = y
        }
        let cross = width.isFinite ? width : maxW
        return horizontal ? CGSize(width: y, height: cross) : CGSize(width: cross, height: y)
    }

    private func deferPlacement(_ e: Element, _ c: Element) {
        guard c.lazyState.placeFrom != Int.max, !e.needsLayout else { return }
        e.needsLayout = true
        var p = e.parent
        while let a = p, !a.subtreeNeedsLayout {
            a.subtreeNeedsLayout = true
            p = a.parent
        }
    }

    private func shift(_ c: Element, by d: CGFloat) {
        let s = c.lazyState
        s.invalidateCreatedRange()
        var offsets: [CGFloat] = []
        swap(&offsets, &s.rowOffsets)
        var i = 0
        while i < offsets.count {
            offsets[i] += d
            i += 1
        }
        swap(&offsets, &s.rowOffsets)
        s.listBase += d
        s.totalHeight += d
        s.rowsPlaced = false
    }

    @inline(__always)
    static func listRect(_ origin: CGPoint, main: CGFloat, length: CGFloat, cross: CGFloat, horizontal: Bool) -> CGRect {
        horizontal ? CGRect(x: origin.x + main, y: origin.y, width: length, height: cross) : CGRect(x: origin.x, y: origin.y + main, width: cross, height: length)
    }

    public internal(set) var listWalks = 0
    private var storedRowsResized = false
    public var rowsResized: Bool {
        get { storedRowsResized }
        set { storedRowsResized = newValue }
    }

    @inline(__always)
    static func stored(_ h: CGFloat) -> CGFloat { h == 0 ? -0.0 : h }

    @inline(__always)
    public static func measured(_ h: CGFloat) -> Bool { h.bitPattern != 0 }


    private func fastLazy(_ c: Element, spacing: CGFloat, proposal: CGSize, width: CGFloat, place: Bool, origin: CGPoint, horizontal: Bool, band: (lo: CGFloat, hi: CGFloat)? = nil) -> Bool {
        let s = c.lazyState
        let full = c.estimatedRowHeight == 0 || !s.rowsPlaced || s.placedProposal != proposal || (place && (s.placedOrigin != origin || s.placedWidth != width))
        let count = s.lazyRows?.count ?? 0
        guard s.rowHeights.count == count, s.rowOffsets.count == count else { return false }
        if full { s.invalidateCreatedRange() }
        let activeBand = c.estimatedRowHeight > 0 ? band : nil
        var placements: [(Element, Int, CGFloat, CGFloat)] = []
        var changed: [(Int, CGFloat)] = []
        var firstRow: (Int, CGFloat) = (Int.max, 0)
        var processed: [Element] = []
        let estimate = c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44
        for row in c.children {
            if !full && !row.subtreeNeedsLayout { continue }
            guard let i = row.locals.last?.asInt, i >= 0, i < count else { return false }
            if let b = activeBand, row !== s.pinnedRow {
                let y0 = s.rowOffsets[i]
                let rh = s.rowHeights[i]
                let h0 = LayoutEngine.measured(rh) ? rh : estimate
                if y0 + h0 < b.lo || y0 > b.hi {
                    if place {
                        row.needsLayout = true
                        row.subtreeNeedsLayout = true
                        markDeferred(c)
                    }
                    continue
                }
            }
            if place { processed.append(row) }
            var h: CGFloat = 0
            for rc in row.layoutChildren {
                let sz = size(rc, proposal)
                let main = horizontal ? sz.width : sz.height
                placements.append((rc, i, h, main))
                h += main
            }
            let old = s.rowHeights[i]
            let expected = LayoutEngine.measured(old) ? old : estimate
            if abs(h - expected) < 0.5 && (h != 0 || LayoutEngine.measured(old)) {
                s.setRowHeight(i, LayoutEngine.stored(h))
            } else {
                changed.append((i, LayoutEngine.stored(h)))
                if LayoutEngine.measured(old) && abs(h - old) >= 0.5 { rowsResized = true }
            }
            if c.estimatedRowHeight == 0 && h > 0 && i < firstRow.0 { firstRow = (i, h) }
        }
        if c.estimatedRowHeight == 0 && firstRow.1 > 0 {
            c.estimatedRowHeight = firstRow.1
            if abs(firstRow.1 - 44) >= 0.5 {
                for (i, h) in changed { s.setRowHeight(i, h) }
                c.reflowFrom = Int.max
                c.reflowThrough = -1
                s.invalidateCreatedRange()
                refill(c, spacing: spacing)
                if place {
                    let offsets = s.rowOffsets
                    for (rc, i, y, h) in placements { self.place(rc, LayoutEngine.listRect(origin, main: offsets[i] + y, length: h, cross: width.isFinite ? width : (horizontal ? rc.measured.height : rc.measured.width), horizontal: horizontal)) }
                    finishPlacement(s, processed, origin: origin, width: width, proposal: proposal)
                } else {
                    s.rowsPlaced = false
                }
                return true
            }
        }
        var from = Int.max, through = -1
        for (i, h) in changed {
            s.setRowHeight(i, h)
            from = Swift.min(from, i)
            through = Swift.max(through, i)
        }
        let forced = c.reflowFrom
        if forced != Int.max {
            let last = c.reflowThrough
            c.reflowFrom = Int.max
            c.reflowThrough = -1
            from = Swift.min(from, Swift.min(forced, count - 1))
            through = Swift.max(through, Swift.min(last, count - 1))
        }
        if from != Int.max && from >= 0 {
            s.invalidateCreatedRange()
            var startY = s.listBase
            if from > 0 {
                let h = s.rowHeights[from - 1]
                startY = s.rowOffsets[from - 1] + (LayoutEngine.measured(h) ? h : estimate) + spacing
            }
            let last = Swift.max(through, from)
            let shifted = reflow(c, from: from, startY: startY, through: last, spacing: spacing)
            s.placeFrom = Swift.min(s.placeFrom, from)
            s.placeThrough = shifted ? Int.max : Swift.max(s.placeThrough, last)
        }
        if place {
            let offsets = s.rowOffsets
            for (rc, i, y, h) in placements { self.place(rc, LayoutEngine.listRect(origin, main: offsets[i] + y, length: h, cross: width.isFinite ? width : (horizontal ? rc.measured.height : rc.measured.width), horizontal: horizontal)) }
            if !full && s.placeFrom != Int.max {
                let start = s.placeFrom
                let stop = s.placeThrough
                for row in c.children where !row.subtreeNeedsLayout {
                    guard let i = row.locals.last?.asInt, i >= start, i <= stop, i < count else { continue }
                    if let b = activeBand, row !== s.pinnedRow {
                        let y0 = offsets[i]
                        let rh = s.rowHeights[i]
                        let h0 = LayoutEngine.measured(rh) ? rh : estimate
                        if y0 + h0 < b.lo || y0 > b.hi {
                            row.needsLayout = true
                            row.subtreeNeedsLayout = true
                            markDeferred(c)
                            continue
                        }
                    }
                    var y: CGFloat = 0
                    for rc in row.layoutChildren {
                        let sz = size(rc, proposal)
                        let main = horizontal ? sz.width : sz.height
                        self.place(rc, LayoutEngine.listRect(origin, main: offsets[i] + y, length: main, cross: width.isFinite ? width : (horizontal ? rc.measured.height : rc.measured.width), horizontal: horizontal))
                        y += main
                    }
                }
            }
            finishPlacement(s, processed, origin: origin, width: width, proposal: proposal)
        }
        return true
    }

    private func finishPlacement(_ s: ScrollState, _ processed: [Element], origin: CGPoint, width: CGFloat, proposal: CGSize) {
        for row in processed {
            row.subtreeNeedsLayout = false
            row.needsLayout = false
        }
        s.rowsPlaced = true
        s.placeFrom = Int.max
        s.placeThrough = -1
        s.placedOrigin = origin
        s.placedWidth = width
        s.placedProposal = proposal
    }

    private func refill(_ c: Element, spacing: CGFloat) {
        let n = c.rowCount
        guard n > 0, c.rowHeights.count == n else { return }
        let estimate = Double(c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44)
        var ext = [Double](repeating: 0, count: n + 1)
        var offsets = [CGFloat](repeating: 0, count: n)
        c.rowHeights.withUnsafeBufferPointer { hs in
            hs.baseAddress!.withMemoryRebound(to: Double.self, capacity: n) { h in
                ext.withUnsafeMutableBufferPointer { e in
                    let x = e.baseAddress! + 1
                    var threshold = 0.25, one = 1.0
                    vDSP_vthrscD(h, 1, &threshold, &one, x, 1, vDSP_Length(n))
                    var scale = -0.5 * estimate, bias = 0.5 * estimate + Double(spacing)
                    vDSP_vsmsaD(x, 1, &scale, &bias, x, 1, vDSP_Length(n))
                    vDSP_vaddD(x, 1, h, 1, x, 1, vDSP_Length(n))
                    offsets.withUnsafeMutableBufferPointer { o in
                        o.baseAddress!.withMemoryRebound(to: Double.self, capacity: n) { out in
                            vDSP_vrsumD(e.baseAddress!, 1, &one, out, 1, vDSP_Length(n))
                        }
                    }
                }
            }
        }
        let base = c.lazyState.listBase
        if base != 0 {
            var b = Double(base)
            offsets.withUnsafeMutableBufferPointer { o in
                o.baseAddress!.withMemoryRebound(to: Double.self, capacity: n) { p in vDSP_vsaddD(p, 1, &b, p, 1, vDSP_Length(n)) }
            }
        }
        c.rowOffsets = offsets
        c.totalHeight = offsets[n - 1] + CGFloat(ext[n]) - spacing
        if let first = c.rowHeights.firstIndex(where: { $0 == 0 && LayoutEngine.measured($0) }) {
            reflow(c, from: first, startY: offsets[first], through: n - 1, spacing: spacing)
        }
    }

    @discardableResult
    private func reflow(_ c: Element, from: Int, startY: CGFloat, through: Int, spacing: CGFloat) -> Bool {
        let heights = c.rowHeights
        let estimate = c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44
        let st = c.lazyState
        let count = st.rowOffsets.count
        guard count == heights.count, from >= 0, from < count, through >= from else { return false }
        let end = min(through, count - 1) + 1
        var offsets: [CGFloat] = []
        swap(&offsets, &st.rowOffsets)
        var total = c.totalHeight
        var shifted = false
        heights.withUnsafeBufferPointer { hs in
            offsets.withUnsafeMutableBufferPointer { os in
                var y = startY
                var i = from
                while i < end {
                    os[i] = y
                    let h = hs[i]
                    y += (h.bitPattern != 0 ? h : estimate) + spacing
                    i += 1
                }
                guard end < count else {
                    total = y - spacing
                    return
                }
                var shift = Double(y - os[end])
                guard shift != 0 else { return }
                shifted = true
                total += CGFloat(shift)
                os.baseAddress!.withMemoryRebound(to: Double.self, capacity: count) { p in
                    vDSP_vsaddD(p + end, 1, &shift, p + end, 1, vDSP_Length(count - end))
                }
            }
        }
        swap(&offsets, &st.rowOffsets)
        c.totalHeight = total
        return shifted
    }

    private func grid(_ e: Element, _ inner: CGSize, place: Bool, origin: CGPoint) -> CGSize {
        let children = e.layoutChildren
        let n = e.storedStyle.columns
        let spacing = e.storedStyle.spacing ?? 8
        let width = inner.width.isFinite ? inner.width : CGFloat(n) * 80
        let colW = max(0, (width - spacing * CGFloat(n - 1)) / CGFloat(n))
        var y: CGFloat = 0
        var row = 0
        while row * n < children.count {
            let slice = children[(row * n)..<min(children.count, row * n + n)]
            var h: CGFloat = 0
            var sizes: [CGSize] = []
            for c in slice {
                let s = size(c, CGSize(width: colW, height: .infinity))
                sizes.append(s)
                h = max(h, s.height)
            }
            if place {
                for (k, c) in slice.enumerated() {
                    let x = CGFloat(k) * (colW + spacing)
                    self.place(c, CGRect(x: origin.x + x, y: origin.y + y, width: colW, height: c.storedStyle.maxHeight == .infinity ? h : max(sizes[k].height, h)))
                }
            }
            y += h + spacing
            row += 1
        }
        return CGSize(width: width, height: max(0, y - spacing))
    }

    private func wrap(_ e: Element, _ inner: CGSize, place: Bool, origin: CGPoint) -> CGSize {
        let children = e.layoutChildren
        let spacing = e.storedStyle.spacing ?? 6
        let limit = inner.width.isFinite ? inner.width : .greatestFiniteMagnitude
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, maxW: CGFloat = 0
        for c in children {
            let s = size(c, CGSize(width: inner.width, height: .infinity))
            if x > 0 && x + s.width > limit {
                y += lineH + spacing
                x = 0
                lineH = 0
            }
            if place { self.place(c, CGRect(x: origin.x + x, y: origin.y + y, width: s.width, height: s.height)) }
            x += s.width + spacing
            lineH = max(lineH, s.height)
            maxW = max(maxW, x - spacing)
        }
        return CGSize(width: maxW, height: y + lineH)
    }
}

extension Align {
    init(_ v: Value, axis: Int) {
        if case let .string(raw) = v, let known = Align.common(raw, axis: axis) {
            self = known
            return
        }
        let t = v.text.lowercased()
        if t.isEmpty { self = .start; return }
        if t == "center" || t == "middle" { self = .center; return }
        if t == "stretch" || t == "fill" { self = .stretch; return }
        if axis == 0 {
            self = t.contains("leading") || t.contains("start") || t.contains("left") ? .start : (t.contains("trailing") || t.contains("end") || t.contains("right") ? .end : .center)
        } else {
            self = t.contains("top") ? .start : (t.contains("bottom") ? .end : (t.hasSuffix("leading") || t.hasSuffix("trailing") ? .center : .center))
        }
    }

    private static func common(_ raw: String, axis: Int) -> Align? {
        switch raw {
        case "": return .start
        case "center", "middle": return .center
        case "stretch", "fill": return .stretch
        case "leading": return axis == 0 ? .start : .center
        case "trailing": return axis == 0 ? .end : .center
        case "top": return axis == 0 ? .center : .start
        case "bottom": return axis == 0 ? .center : .end
        case "topLeading": return .start
        case "topTrailing": return axis == 0 ? .end : .start
        case "bottomLeading": return axis == 0 ? .start : .end
        case "bottomTrailing": return .end
        default: return nil
        }
    }
}
