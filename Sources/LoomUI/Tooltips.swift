import AppKit
import QuartzCore
import LoomCore

extension LoomView: NSViewToolTipOwner {
    public func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        tooltipTexts[tag] ?? ""
    }

    public var tooltipRegions: [(rect: CGRect, text: String)] {
        zip(tooltipRects, tooltipTags).map { ($0, tooltipTexts[$1] ?? "") }
    }

    func refreshTooltipDocument() {
        tooltipNodes = Self.findTooltipNodes(in: runtime.document)
        if !tooltipTags.isEmpty { setTooltips([]) }
    }

    func deferTooltipSync() {
        tooltipSyncDue = CACurrentMediaTime() + 0.15
        guard !tooltipSyncScheduled else { return }
        tooltipSyncScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.fireDeferredTooltipSync() }
    }

    private func fireDeferredTooltipSync() {
        let wait = tooltipSyncDue - CACurrentMediaTime()
        if wait > 0.005 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.fireDeferredTooltipSync() }
            return
        }
        tooltipSyncScheduled = false
        if hasTooltips { syncTooltips() }
    }

    func syncTooltips() {
        guard runtime.realizedTooltipCount > 0 else {
            if !tooltipTags.isEmpty { setTooltips([]) }
            return
        }
        var found: [(CGRect, String)] = []
        collectTooltips(runtime.root, toRoot: .identity, clip: bounds, into: &found)
        setTooltips(found)
    }

    private static func findTooltipNodes(in document: Document) -> Set<Int32>? {
        guard document.nodes.contains(where: { $0.prop(.tooltip) != nil }) else { return nil }
        var visited = Set<Int32>()
        var found = Set<Int32>()
        func visit(_ index: Int32) {
            guard visited.insert(index).inserted else { return }
            let node = document.nodes[Int(index)]
            for child in node.children { visit(child) }
            if node.prop(.tooltip) != nil || node.children.contains(where: { found.contains($0) }) {
                found.insert(index)
            }
        }
        visit(document.root)
        return found.isEmpty ? nil : found
    }

    private func collectTooltips(_ e: Element, toRoot: CGAffineTransform, clip: CGRect, into found: inout [(CGRect, String)]) {
        guard tooltipNodes?.contains(e.node) == true else { return }
        if e.style.hidden || e.style.opacity <= 0 { return }
        if e.kind.isTransparent {
            if let rows = e.lazyRows {
                let pin = e.pinnedRow
                if let span = e.realizedSpan {
                    for index in span {
                        guard let row = rows[index], row !== pin?.row else { continue }
                        collectTooltips(row, toRoot: toRoot, clip: clip, into: &found)
                    }
                }
                if let pin { collectTooltips(pin.row, toRoot: CGAffineTransform(translationX: 0, y: pin.dy).concatenating(toRoot), clip: clip, into: &found) }
                return
            }
            for c in e.children { collectTooltips(c, toRoot: toRoot, clip: clip, into: &found) }
            return
        }
        let shown = LoomView.pose(e).map { $0.concatenating(toRoot) } ?? toRoot
        let frame = e.frame.applying(shown)
        let visible = frame.intersection(clip)
        let onScreen = !visible.isNull && visible.width > 0 && visible.height > 0
        guard onScreen || LoomView.escapesFrame(e) else { return }
        let text = e.style.tooltip
        if onScreen, !text.isEmpty { found.append((visible, text)) }
        guard !e.children.isEmpty else { return }
        var inner = CGPoint(x: e.frame.minX, y: e.frame.minY)
        var childClip = clip
        if e.kind.isScroll {
            inner.x -= e.scrollOffset.x
            inner.y -= e.scrollOffset.y
            childClip = visible
        } else if e.style.clip {
            childClip = visible
        }
        let childToRoot = CGAffineTransform(translationX: inner.x, y: inner.y).concatenating(shown)
        for c in e.children { collectTooltips(c, toRoot: childToRoot, clip: childClip, into: &found) }
    }

    private func setTooltips(_ found: [(CGRect, String)]) {
        var prefix = 0
        while prefix < found.count, prefix < tooltipRects.count, found[prefix].0 == tooltipRects[prefix] {
            tooltipTexts[tooltipTags[prefix]] = found[prefix].1
            prefix += 1
        }
        guard prefix != found.count || prefix != tooltipRects.count else { return }
        for tag in tooltipTags[prefix...] {
            removeToolTip(tag)
            tooltipTexts.removeValue(forKey: tag)
        }
        tooltipTags.removeSubrange(prefix...)
        tooltipRects.removeSubrange(prefix...)
        for (rect, text) in found[prefix...] {
            tooltipRects.append(rect)
            let tag = addToolTip(rect, owner: self, userData: nil)
            tooltipTags.append(tag)
            tooltipTexts[tag] = text
        }
    }
}
