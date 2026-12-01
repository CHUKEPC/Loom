import AppKit
import LoomCore

final class LoomBelowView: NSView {
    let content = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        autoresizingMask = [.width, .height]
        layer?.masksToBounds = true
        layer?.zPosition = LoomView.belowPlaneZ
        content.anchorPoint = .zero
        content.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
        layer?.addSublayer(content)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func menu(for event: NSEvent) -> NSMenu? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { nil }

    func fit(_ bounds: CGRect) {
        if frame != bounds { frame = bounds }
        let inner = CGRect(origin: .zero, size: bounds.size)
        if content.frame != inner {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.frame = inner
            CATransaction.commit()
        }
    }
}

extension Renderer {
    func routeLowered(_ e: Element, host: CALayer, offset: CGPoint, forced: Bool, visible: CGRect?, revisit: Bool) -> Bool {
        let id = ObjectIdentifier(e)
        let existing = lowered[id]
        if let a = existing, host === a.layer { return false }
        guard e.style.belowNatives, !e.style.aboveNatives, !walkingLifted, let top = loweredTarget(e, existing) else {
            guard let a = existing else { return false }
            unrouteLowered(e, a)
            walk(e, host: host, offset: offset, forced: true, visible: visible, revisit: revisit)
            return true
        }
        let anchor: LoomRaisedAnchor
        if let a = existing {
            anchor = a
        } else {
            if e.rendered || e.renderObject != nil { detach(e) }
            anchor = LoomRaisedAnchor(e)
            top.addSublayer(anchor.layer)
            lowered[id] = anchor
        }
        if anchor.layer.superlayer !== top { top.addSublayer(anchor.layer) }
        anchor.source = host
        anchor.offset = offset
        anchor.fade = Renderer.ownFade(e)?.duration ?? 0
        placeRaised(anchor)
        walk(e, host: anchor.layer, offset: .zero, forced: forced || existing == nil, visible: nil, revisit: revisit)
        return true
    }

    private func loweredTarget(_ e: Element, _ existing: LoomRaisedAnchor?) -> CALayer? {
        var p = e.parent
        while let x = p {
            if x.kind.isScroll || x.kind == .list || x.kind == .hlist || x.isLazy || x.style.aboveNatives || x.style.belowNatives { return nil }
            p = x.parent
        }
        return existing?.layer.superlayer ?? loweredHost?()
    }

    private func unrouteLowered(_ e: Element, _ a: LoomRaisedAnchor) {
        detach(e)
        a.layer.removeFromSuperlayer()
        lowered[ObjectIdentifier(e)] = nil
    }

    func syncLowered(animation: Double) {
        guard !lowered.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (id, a) in lowered {
            if let e = a.element, e.rendered, placeRaised(a) { continue }
            lowered[id] = nil
            Renderer.dropRaised(a.layer, animation: animation, fade: a.fade)
        }
        CATransaction.commit()
    }
}

extension LoomView {
    static let belowPlaneZ: CGFloat = -1000

    func belowLayerHost() -> CALayer? {
        if let v = belowView { return v.content }
        let v = LoomBelowView(frame: bounds)
        v.fit(bounds)
        belowView = v
        addSubview(v, positioned: .below, relativeTo: nil)
        return v.content
    }

    func syncBelowView(animation: Double) {
        renderer.syncLowered(animation: animation)
        guard let v = belowView else { return }
        if renderer.lowered.isEmpty {
            if pruneBelowView() { return }
            scheduleBelowPrune(after: animation, tries: 20)
            return
        }
        v.fit(bounds)
    }

    private func scheduleBelowPrune(after delay: Double, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.05) { [weak self] in
            guard let self, self.belowView != nil, self.renderer.lowered.isEmpty, !self.pruneBelowView(), tries > 0 else { return }
            self.scheduleBelowPrune(after: 0.1, tries: tries - 1)
        }
    }

    @discardableResult
    func pruneBelowView() -> Bool {
        guard let v = belowView, renderer.lowered.isEmpty, (v.content.sublayers ?? []).isEmpty else { return belowView == nil }
        v.removeFromSuperview()
        belowView = nil
        return true
    }
}
