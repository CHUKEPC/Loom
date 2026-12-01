import CoreGraphics

public struct GridGeometry: Equatable {
    public var columns: Int
    public var cellWidth: CGFloat
    public var spacing: CGFloat
    public var rowSpacing: CGFloat
    public var width: CGFloat
    public var cellHeight: CGFloat

    public static func of(_ e: Element, width: CGFloat) -> GridGeometry {
        let s = e.storedStyle
        let spacing = s.spacing ?? 8
        let rowSpacing = s.rowSpacing ?? spacing
        var w = width.isFinite ? width : CGFloat(s.columns) * 80 + spacing * CGFloat(s.columns - 1)
        if let fixed = s.width, fixed.isFinite { w = min(w, max(0, fixed - s.padding.horizontal)) }
        var n = s.columns
        if s.minCellWidth > 0 { n = max(1, min(64, Int(((w + spacing) / (s.minCellWidth + spacing)).rounded(.down)))) }
        let cell = max(0, (w - spacing * CGFloat(n - 1)) / CGFloat(n))
        return GridGeometry(columns: n, cellWidth: cell, spacing: spacing, rowSpacing: rowSpacing, width: w, cellHeight: s.cellHeight)
    }

    @inline(__always)
    public func x(column: Int) -> CGFloat { CGFloat(column) * (cellWidth + spacing) }
}

private extension Array where Element: Comparable {
    @inline(__always)
    func upperBound(of value: Element) -> Int {
        var lo = 0
        var hi = count
        while lo < hi {
            let mid = lo + ((hi - lo) >> 1)
            if self[mid] <= value { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    @inline(__always)
    func lowerBound(of value: Element) -> Int {
        var lo = 0
        var hi = count
        while lo < hi {
            let mid = lo + ((hi - lo) >> 1)
            if self[mid] < value { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}

extension Element {
    @inline(__always)
    public var isLazyGrid: Bool { gridGeometry != nil && isLazy }

    public func gridSectionStart(_ i: Int) -> (start: Int, header: Bool) {
        guard let s = sectionRows, !s.isEmpty else { return (0, false) }
        let a = s.upperBound(of: i)
        guard a > 0 else { return (0, false) }
        let h = s[a - 1]
        return h == i ? (i, true) : (h + 1, false)
    }

    public func gridColumn(_ i: Int) -> Int? {
        guard let g = gridGeometry else { return nil }
        let (start, header) = gridSectionStart(i)
        return header ? nil : (i - start) % g.columns
    }

    public func gridRowStart(_ i: Int) -> Int {
        guard let g = gridGeometry else { return i }
        let (start, header) = gridSectionStart(i)
        return header ? i : start + (i - start) / g.columns * g.columns
    }

    public func gridCellRect(_ i: Int) -> CGRect? {
        guard let g = gridGeometry, i >= 0, i < rowOffsets.count, rowHeights.count == rowOffsets.count else { return nil }
        let h = LayoutEngine.measured(rowHeights[i]) ? rowHeights[i] : rowHeightEstimate
        guard let col = gridColumn(i) else { return CGRect(x: 0, y: rowOffsets[i], width: g.width, height: h) }
        return CGRect(x: g.x(column: col), y: rowOffsets[i], width: g.cellWidth, height: h)
    }

    public func lazyIndex(atMain y: CGFloat) -> Int? {
        let offsets = rowOffsets
        guard !offsets.isEmpty, offsets.count == rowCount else { return nil }
        return max(0, offsets.upperBound(of: y) - 1)
    }

    public func gridIndex(at p: CGPoint) -> Int? {
        guard let g = gridGeometry else { return nil }
        let offsets = rowOffsets
        guard !offsets.isEmpty else { return nil }
        let last = max(0, offsets.upperBound(of: p.y) - 1)
        let start = gridRowStart(last)
        if gridSectionStart(start).header { return start }
        let col = max(0, min(g.columns - 1, Int((p.x + g.spacing / 2) / (g.cellWidth + g.spacing))))
        return min(start + col, last)
    }
}

extension LayoutEngine {
    func gridHeight(_ c: Element, _ i: Int, estimate: CGFloat) -> CGFloat {
        let h = c.lazyState.rowHeights[i]
        return LayoutEngine.measured(h) ? h : estimate
    }

    func fillGrid(_ c: Element, from: Int, _ g: GridGeometry) {
        let s = c.lazyState
        let n = s.rowHeights.count
        if s.rowOffsets.count != n { s.rowOffsets = [CGFloat](repeating: 0, count: n) }
        guard n > 0 else {
            c.totalHeight = 0
            return
        }
        let estimate = g.cellHeight > 0 ? g.cellHeight : c.rowHeightEstimate
        let rowStart = from <= 0 ? 0 : c.gridRowStart(min(from, n - 1))
        var y: CGFloat = 0
        if rowStart > 0 {
            let prevStart = c.gridRowStart(rowStart - 1)
            var h: CGFloat = 0
            for k in prevStart..<rowStart { h = max(h, gridHeight(c, k, estimate: estimate)) }
            y = s.rowOffsets[prevStart] + h + g.rowSpacing
        }
        let sections = s.sectionRows ?? []
        var next = sections.lowerBound(of: rowStart)
        let cols = g.columns
        let uniform = g.cellHeight > 0
        var col = 0
        var rowH: CGFloat = 0
        do {
            let hs = s.rowHeights
            var os: [CGFloat] = []
            swap(&os, &s.rowOffsets)
            defer { swap(&os, &s.rowOffsets) }
            do {
                var i = rowStart
                while i < n {
                    if next < sections.count && sections[next] == i {
                        if col > 0 {
                            y += rowH + g.rowSpacing
                            col = 0
                        }
                        os[i] = y
                        let h = hs[i]
                        y += (h.bitPattern != 0 ? h : estimate) + g.rowSpacing
                        next += 1
                        i += 1
                        continue
                    }
                    if uniform && next >= sections.count && col == 0 {
                        let rows = (n - i + cols - 1) / cols
                        let pitch = g.cellHeight + g.rowSpacing
                        var k = 0
                        while k < n - i {
                            os[i + k] = y + CGFloat(k / cols) * pitch
                            k += 1
                        }
                        y += CGFloat(rows) * pitch
                        i = n
                        break
                    }
                    if col == 0 { rowH = 0 }
                    os[i] = y
                    let h = hs[i]
                    rowH = max(rowH, h.bitPattern != 0 ? h : estimate)
                    col += 1
                    if col == cols {
                        y += rowH + g.rowSpacing
                        col = 0
                    }
                    i += 1
                }
            }
        }
        if col > 0 { y += rowH + g.rowSpacing }
        c.totalHeight = max(0, y - g.rowSpacing)
    }

    func lazyGrid(_ e: Element, _ c: Element, _ inner: CGSize, place: Bool, origin: CGPoint) -> CGSize {
        let g = GridGeometry.of(e, width: inner.width)
        let s = c.lazyState
        let count = s.lazyRows?.count ?? 0
        if s.rowHeights.count != count { s.replaceRowHeights([CGFloat](repeating: 0, count: count)) }
        let prev = s.grid
        let geometryChanged = prev != g
        if geometryChanged { s.grid = g }
        let uniform = g.cellHeight > 0
        let axisUnchanged = prev.map { $0.columns == g.columns && $0.rowSpacing == g.rowSpacing && $0.cellHeight == g.cellHeight } == true && uniform && (s.sectionRows?.isEmpty ?? true)
        let refillAll = (!axisUnchanged && geometryChanged) || !c.offsetsValid || s.rowOffsets.count != count
        let cellProposal = CGSize(width: g.cellWidth, height: uniform ? g.cellHeight : .infinity)
        let headerProposal = CGSize(width: g.width, height: .infinity)
        let cellsChanged = geometryChanged || !s.rowsPlaced || s.placedWidth != g.width || s.placedProposal != cellProposal
        let full = refillAll || cellsChanged || (place && s.placedOrigin != origin)
        if full { s.invalidateCreatedRange() }
        let measureAll = refillAll || !s.rowsPlaced
        let band = visibleBand(e, horizontal: false)
        let measureBand = (c.offsetsValid && s.rowOffsets.count == count && (prev?.columns ?? g.columns) == g.columns) ? band : nil
        var changedFrom = Int.max
        let estimate0 = c.estimatedRowHeight
        let estimate = uniform ? g.cellHeight : (estimate0 > 0 ? estimate0 : 44)
        for row in c.children {
            if !measureAll && !row.subtreeNeedsLayout { continue }
            guard let i = row.locals.last?.asInt, i >= 0, i < count else { continue }
            if let b = measureBand, row !== s.pinnedRow {
                let y0 = s.rowOffsets[i]
                let h0 = gridHeight(c, i, estimate: estimate)
                if y0 + h0 < b.lo || y0 > b.hi {
                    if place {
                        row.needsLayout = true
                        row.subtreeNeedsLayout = true
                        markDeferred(c)
                    }
                    continue
                }
            }
            if place && !refillAll && !row.subtreeNeedsLayout && LayoutEngine.measured(s.rowHeights[i]) { continue }
            let header = c.gridSectionStart(i).header
            var h: CGFloat = 0
            if uniform && !header {
                h = g.cellHeight
            } else {
                for rc in row.layoutChildren { h += size(rc, header ? headerProposal : cellProposal).height }
            }
            if c.estimatedRowHeight == 0 && h > 0 && !header { c.estimatedRowHeight = h }
            let old = s.rowHeights[i]
            if !LayoutEngine.measured(old) || abs(old - h) >= 0.5 {
                if LayoutEngine.measured(old) && abs(old - h) >= 0.5 { rowsResized = true }
                let wasEstimate = !LayoutEngine.measured(old) && abs((estimate0 > 0 ? estimate0 : 44) - h) < 0.5
                s.setRowHeight(i, LayoutEngine.stored(h))
                if !wasEstimate { changedFrom = min(changedFrom, i) }
            }
        }
        if estimate0 == 0 && c.estimatedRowHeight != 0 { changedFrom = 0 }
        let forced = c.reflowFrom
        if forced != Int.max {
            changedFrom = min(changedFrom, forced)
            c.reflowFrom = Int.max
            c.reflowThrough = -1
        }
        if refillAll { changedFrom = 0 }
        if changedFrom != Int.max {
            s.invalidateCreatedRange()
            fillGrid(c, from: changedFrom, g)
            c.offsetsValid = true
            listWalks += 1
            s.placeFrom = min(s.placeFrom, c.gridRowStart(min(changedFrom, max(0, count - 1))))
            if !place && !e.needsLayout {
                e.needsLayout = true
                var p = e.parent
                while let a = p, !a.subtreeNeedsLayout {
                    a.subtreeNeedsLayout = true
                    p = a.parent
                }
            }
        }
        if place {
            let offsets = s.rowOffsets
            let start = full ? 0 : s.placeFrom
            let placeEstimate = uniform ? g.cellHeight : (c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44)
            for row in c.children {
                guard let i = row.locals.last?.asInt, i >= 0, i < count else { continue }
                guard full || i >= start || row.subtreeNeedsLayout else { continue }
                if let b = band, row !== s.pinnedRow {
                    let y0 = offsets[i]
                    let h0 = gridHeight(c, i, estimate: placeEstimate)
                    if y0 + h0 < b.lo || y0 > b.hi {
                        row.needsLayout = true
                        row.subtreeNeedsLayout = true
                        markDeferred(c)
                        continue
                    }
                }
                let col = c.gridColumn(i)
                let x = origin.x + (col.map { g.x(column: $0) } ?? 0)
                let w = col == nil ? g.width : g.cellWidth
                var y = origin.y + offsets[i]
                for rc in row.layoutChildren {
                    let sz = size(rc, col == nil ? headerProposal : cellProposal)
                    let r = CGRect(x: x, y: y, width: rc.storedStyle.width == nil ? w : min(sz.width, w), height: sz.height)
                    if !LayoutEngine.settled(rc, r) { self.place(rc, r) }
                    y += sz.height
                }
                row.subtreeNeedsLayout = false
                row.needsLayout = false
            }
            s.rowsPlaced = true
            s.placeFrom = Int.max
            s.placedOrigin = origin
            s.placedWidth = g.width
            s.placedProposal = cellProposal
        }
        return CGSize(width: g.width, height: c.totalHeight)
    }

    func eagerGrid(_ e: Element, _ inner: CGSize, place: Bool, origin: CGPoint) -> CGSize {
        let g = GridGeometry.of(e, width: inner.width)
        let cells = e.layoutChildren
        let proposal = CGSize(width: g.cellWidth, height: g.cellHeight > 0 ? g.cellHeight : .infinity)
        var y: CGFloat = 0
        var k = 0
        while k < cells.count {
            let end = min(cells.count, k + g.columns)
            var h: CGFloat = 0
            for j in k..<end { h = max(h, g.cellHeight > 0 ? g.cellHeight : size(cells[j], proposal).height) }
            if place {
                for j in k..<end {
                    let sz = size(cells[j], proposal)
                    let c = cells[j]
                    let w = c.storedStyle.width == nil ? g.cellWidth : min(sz.width, g.cellWidth)
                    self.place(c, CGRect(x: origin.x + g.x(column: j - k), y: origin.y + y, width: w, height: sz.height))
                }
            }
            y += h + g.rowSpacing
            k = end
        }
        return CGSize(width: g.width, height: max(0, y - g.rowSpacing))
    }
}

extension Element {
    public var unrealisedRevealId: String? {
        guard kind == .hscroll else { return nil }
        let id = style.text
        guard !id.isEmpty, revealed.id != id, LayoutEngine.descendant(of: self, id: id) == nil else { return nil }
        return id
    }
}
