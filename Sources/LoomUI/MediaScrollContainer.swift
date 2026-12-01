import AppKit
import LoomCore

final class LoomMediaScrollContainer: NSView {
    final class Document: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            let view = super.hitTest(point)
            return view === self ? nil : view
        }
        override func isAccessibilityElement() -> Bool { false }

        weak var overlay: NSView?
        var raised: LoomScrollRaisedView?
        private var placingMedia = false
        private var restacking = false

        func addMedia(_ view: NSView) {
            placingMedia = true
            defer { placingMedia = false }
            if let raised, raised.superview === self {
                autoreleasepool { addSubview(view, positioned: .below, relativeTo: raised) }
            } else if let overlay, overlay.superview === self {
                autoreleasepool { addSubview(view, positioned: .below, relativeTo: overlay) }
            } else {
                autoreleasepool { addSubview(view) }
            }
        }

        func raisedLayer(owner: LoomView, scroll: Element) -> CALayer {
            if let raised, raised.superview === self {
                raised.scroll = scroll
                return raised.content
            }
            let v = raised ?? LoomScrollRaisedView(frame: bounds)
            v.owner = owner
            v.scroll = scroll
            v.fit(bounds)
            raised = v
            if let ceiling = raisedCeiling {
                addSubview(v, positioned: .below, relativeTo: ceiling)
            } else {
                addSubview(v)
            }
            return v.content
        }

        private var raisedCeiling: NSView? {
            subviews.first { $0 is LoomRaisedView || ($0 === overlay && overlay != nil) }
        }

        func follow(_ content: CALayer) {
            let followed = CGRect(origin: content.position, size: content.bounds.size)
            guard frame != followed else { return }
            frame = followed
            raised?.fit(bounds)
        }

        func pruneRaised(live: Bool) {
            guard let v = raised, !live, (v.content.sublayers ?? []).isEmpty else { return }
            v.removeFromSuperview()
            raised = nil
        }

        override func didAddSubview(_ subview: NSView) {
            super.didAddSubview(subview)
            guard !placingMedia, !restacking, overlay != nil || raised != nil, subview !== raised, !(subview is LoomRaisedView) else { return }
            restacking = true
            defer { restacking = false }
            if let overlay, overlay.superview === self {
                if let top = subviews.first(where: { $0 is LoomRaisedView }) {
                    if let i = subviews.firstIndex(of: overlay), let j = subviews.firstIndex(of: top), i != j - 1 {
                        addSubview(overlay, positioned: .below, relativeTo: top)
                    }
                } else if subviews.last !== overlay {
                    addSubview(overlay, positioned: .above, relativeTo: nil)
                }
            }
            guard let raised, raised.superview === self else { return }
            if let ceiling = raisedCeiling {
                guard let i = subviews.firstIndex(of: raised), let j = subviews.firstIndex(of: ceiling), i != j - 1 else { return }
                addSubview(raised, positioned: .below, relativeTo: ceiling)
            } else if subviews.last !== raised {
                addSubview(raised, positioned: .above, relativeTo: nil)
            }
        }
    }

    let document = Document()
    var followedOpacity: Float?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        document.wantsLayer = true
        addSubview(document)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self ? nil : view
    }
    override func isAccessibilityElement() -> Bool { false }

    func place(frame: CGRect, content: CALayer) {
        if self.frame != frame { self.frame = frame }
        document.follow(content)
        document.raised?.fit(document.bounds)
    }
}

extension LoomView {
    func mediaContainer(for e: Element, placed: inout Set<ObjectIdentifier>) -> (view: LoomMediaScrollContainer, content: CALayer)? {
        guard e.kind == .media || hostedViewsFollowScroll else { return nil }
        var p = e.parent
        while let x = p {
            if x.kind == .scroll {
                guard let s = x.renderObject as? ScrollLayer, !s.horizontal, s.superlayer != nil else { return nil }
                let id = ObjectIdentifier(x)
                if placed.contains(id), let c = mediaContainers[id] {
                    guard (mediaFollowsScroll && e.kind == .media) || hostedViewsFollowScroll else { return nil }
                    return (c, s.content)
                }
                guard (mediaFollowsScroll && e.kind == .media) || hostedViewsFollowScroll else { return nil }
                let container = mediaContainer(scroll: x, layer: s)
                if !placed.contains(id) {
                    placed.insert(id)
                    container.place(frame: mediaContainerFrame(x), content: s.content)
                    applyContainerScale(container, scroll: x)
                }
                return (container, s.content)
            }
            p = x.parent
        }
        return nil
    }
}

extension LoomView {
    private func mediaContainer(scroll x: Element, layer s: ScrollLayer) -> LoomMediaScrollContainer {
        let id = ObjectIdentifier(x)
        let container: LoomMediaScrollContainer
        if let c = mediaContainers[id] {
            container = c
        } else {
            container = LoomMediaScrollContainer(frame: .zero)
            mediaContainers[id] = container
            addSubview(container)
            installMediaScrollOverlay(in: container)
        }
        if s.mirrorDocument !== container.document { s.mirrorDocument = container.document }
        return container
    }

    func scrollRaisedLayerHost(_ x: Element) -> CALayer? {
        guard x.kind == .scroll, let s = x.renderObject as? ScrollLayer, !s.horizontal, s.superlayer != nil else { return nil }
        guard mediaFollowsScroll || hostedViewsFollowScroll else { return nil }
        let container = mediaContainer(scroll: x, layer: s)
        container.place(frame: mediaContainerFrame(x), content: s.content)
        applyContainerScale(container, scroll: x)
        return container.document.raisedLayer(owner: self, scroll: x)
    }

    func syncScrollRaised(animation: Double) {
        renderer.syncScrollRaised(animation: animation)
        for container in mediaContainers.values {
            guard let raised = container.document.raised else { continue }
            let scroll = raised.scroll
            let live = scroll.map { s in renderer.scrollRaised.values.contains { $0.scroll === s } } ?? false
            if live, let scroll, let layer = scroll.renderObject as? ScrollLayer, layer.superlayer != nil {
                container.place(frame: mediaContainerFrame(scroll), content: layer.content)
                applyContainerScale(container, scroll: scroll)
            }
            container.document.pruneRaised(live: live)
        }
    }

    func installMediaScrollOverlay(in container: LoomMediaScrollContainer? = nil) {
        guard let overlay = mediaScrollOverlay, let container = container ?? mediaContainers.values.first else { return }
        container.document.overlay = overlay
        if overlay.superview !== container.document {
            container.document.addSubview(overlay)
        }
    }
}
