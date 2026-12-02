import AppKit
import LoomCore

extension LoomView {
    public func deepestElement(at point: CGPoint, where match: (Element) -> Bool) -> Element? {
        hit(runtime.root, point, match)?.0
    }

    public func elements(where match: (Element) -> Bool, limit: Int = 256) -> [Element] {
        guard limit > 0 else { return [] }
        var out: [Element] = []
        func visit(_ element: Element) -> Bool {
            guard !element.style.hidden else { return false }
            if match(element) {
                out.append(element)
                if out.count == limit { return true }
            }
            for child in element.children where element.hostsChosenAlternative(child) {
                if visit(child) { return true }
            }
            return false
        }
        _ = visit(runtime.root)
        return out
    }

    public func deepestRenderedElement(at point: CGPoint, where match: (Element) -> Bool) -> Element? {
        func visit(_ e: Element) -> Element? {
            if e.style.hidden { return nil }
            for c in e.children.reversed() {
                if let hit = visit(c) { return hit }
            }
            guard !e.kind.isTransparent, e.rendered || e === runtime.root, match(e) else { return nil }
            return renderedFrame(e).contains(point) ? e : nil
        }
        return visit(runtime.root)
    }

    public func renderedFrame(_ e: Element) -> CGRect {
        if let layer = e.renderObject as? CALayer, layer.superlayer != nil, layer.isDescendant(of: content) {
            let source = layer.presentation() ?? layer
            let target = content.presentation() ?? content
            let rect = target.convert(source.bounds, from: source)
            if rect.width.isFinite && rect.height.isFinite && rect.minX.isFinite && rect.minY.isFinite { return rect }
        }
        let laid = absoluteFrame(e)
        var p = e.parent
        while let x = p {
            if x.renderObject is CALayer {
                let moved = renderedFrame(x)
                let base = absoluteFrame(x)
                return laid.offsetBy(dx: moved.minX - base.minX, dy: moved.minY - base.minY)
            }
            p = x.parent
        }
        return laid
    }

    public func outline(_ elements: [Element], color: CGColor, fill: CGColor? = nil) {
        outline([(elements, color, fill)])
    }

    public func outline(_ groups: [(elements: [Element], border: CGColor, fill: CGColor?)]) {
        let host: CALayer
        if let existing = content.sublayers?.first(where: { $0.name == "loom.inspect" }) {
            host = existing
        } else {
            host = CALayer()
            host.name = "loom.inspect"
            host.zPosition = 2000
            content.addSublayer(host)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.frame = content.bounds
        let frames: [(CGRect, CGColor, CGColor?)] = groups.flatMap { g in
            g.elements.map { (renderedFrame($0), g.border, g.fill) }.filter { $0.0.width > 0 && $0.0.height > 0 }
        }
        var layers = host.sublayers ?? []
        while layers.count < frames.count {
            let l = CALayer()
            l.borderWidth = 1
            host.addSublayer(l)
            layers.append(l)
        }
        for (i, l) in layers.enumerated() {
            if i < frames.count {
                l.isHidden = false
                l.frame = frames[i].0.integral
                l.borderColor = frames[i].1
                l.backgroundColor = frames[i].2
            } else {
                l.isHidden = true
            }
        }
        CATransaction.commit()
    }
}
