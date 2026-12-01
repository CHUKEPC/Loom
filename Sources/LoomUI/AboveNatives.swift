import AppKit
import LoomCore

final class LoomRaisedAnchor {
    weak var element: Element?
    weak var source: CALayer?
    weak var scroll: Element?
    var offset: CGPoint = .zero
    var origin: CGPoint = .zero
    var clip: CGRect = .zero
    var fade: Double = 0
    var inScroll = false
    weak var space: CALayer?
    let layer: CALayer

    init(_ e: Element, scroll: Element? = nil) {
        element = e
        self.scroll = scroll
        layer = scroll == nil ? CALayer() : LoomScrollRaisedLayer()
        layer.anchorPoint = .zero
        layer.masksToBounds = true
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull(), "cornerRadius": NSNull(), "opacity": NSNull()]
    }
}

final class LoomScrollRaisedLayer: CALayer {}

final class LoomOverMediaMark {
    static let enabled = ProcessInfo.processInfo.environment["TG_LOOM_SCROLL_MEDIA_ORDER"] != "0"
    weak var element: Element?
    var suspended = false

    init(_ e: Element) {
        element = e
    }
}

final class LoomScrollRaisedView: NSView {
    weak var owner: LoomView?
    weak var scroll: Element?
    let content = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        content.anchorPoint = .zero
        content.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
        layer?.addSublayer(content)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func isAccessibilityElement() -> Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let owner, let scroll, !isHidden else { return nil }
        let p = convert(point, from: superview)
        return owner.renderer.scrollRaisedHit(p, scroll: scroll) ? owner : nil
    }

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

final class LoomRaisedView: NSView {
    weak var owner: LoomView?
    weak var scroll: Element?
    weak var space: CALayer?
    let content = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.masksToBounds = true
        content.anchorPoint = .zero
        content.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
        layer?.addSublayer(content)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func isAccessibilityElement() -> Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let owner = owner, !isHidden else { return nil }
        if let v = super.hitTest(point), v !== self { return v }
        let p = convert(point, from: superview)
        return owner.renderer.raisedHit(p, in: content) ? owner : nil
    }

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
    static func reaches(_ l: CALayer, _ top: CALayer) -> Bool {
        var x: CALayer? = l
        while let y = x {
            if y === top { return true }
            x = y.superlayer
        }
        return false
    }

    func routeRaised(_ e: Element, host: CALayer, offset: CGPoint, forced: Bool, visible: CGRect?, revisit: Bool) -> Bool {
        let id = ObjectIdentifier(e)
        if !e.style.aboveNatives, (!overMedia.isEmpty && overMedia[id]?.element === e) || (!scrollRaised.isEmpty && scrollRaised[id] != nil) {
            return routeOverMedia(e, host: host, offset: offset, forced: forced, visible: visible, revisit: revisit)
        }
        var rerouted = false
        if !scrollRaised.isEmpty, let a = scrollRaised[id] {
            unroute(e, a)
            rerouted = true
        }
        let existing = raised[id]
        if let a = existing, host === a.layer { return false }
        guard e.style.aboveNatives, !walkingLifted, let (top, space) = raisedTarget(e, existing) else {
            if let a = existing {
                unroute(e, a)
            } else if !rerouted {
                return false
            }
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
            raised[id] = anchor
        }
        if anchor.layer.superlayer !== top { top.addSublayer(anchor.layer) }
        anchor.inScroll = space != nil
        anchor.space = space
        anchor.source = host
        anchor.offset = offset
        anchor.fade = Renderer.ownFade(e)?.duration ?? 0
        placeRaised(anchor)
        walk(e, host: anchor.layer, offset: .zero, forced: forced || existing == nil, visible: nil, revisit: revisit)
        return true
    }

    private func routeOverMedia(_ e: Element, host: CALayer, offset: CGPoint, forced: Bool, visible: CGRect?, revisit: Bool) -> Bool {
        let id = ObjectIdentifier(e)
        var rerouted = false
        if !raised.isEmpty, let a = raised[id] {
            unroute(e, a)
            rerouted = true
        }
        var existing = scrollRaised[id]
        if let a = existing, host === a.layer { return false }
        var overMediaLift = false
        if !overMedia.isEmpty, let mark = overMedia[id], mark.element === e {
            mark.suspended = !Renderer.staysOverMedia(e)
            overMediaLift = !mark.suspended
        }
        let lifted = !walkingLifted && overMediaLift
        let scroll = lifted ? Renderer.raisingScroll(e) : nil
        if let a = existing, a.scroll !== scroll {
            unroute(e, a)
            existing = nil
            rerouted = true
        }
        guard let scroll, let top = existing?.layer.superlayer ?? scrollRaisedHost?(scroll) else {
            if let a = existing { unroute(e, a) } else if !rerouted { return false }
            walk(e, host: host, offset: offset, forced: true, visible: visible, revisit: revisit)
            return true
        }
        let anchor: LoomRaisedAnchor
        if let a = existing {
            anchor = a
        } else {
            if e.rendered || e.renderObject != nil { detach(e) }
            anchor = LoomRaisedAnchor(e, scroll: scroll)
            top.addSublayer(anchor.layer)
            scrollRaised[id] = anchor
        }
        anchor.source = host
        anchor.offset = offset
        anchor.fade = Renderer.ownFade(e)?.duration ?? 0
        if existing == nil { placeScrollRaised(anchor, animation: 0) }
        walk(e, host: anchor.layer, offset: .zero, forced: forced || existing == nil, visible: nil, revisit: revisit)
        return true
    }

    private func raisedTarget(_ e: Element, _ existing: LoomRaisedAnchor?) -> (CALayer, CALayer?)? {
        var scroll: Element?
        var inList = false
        var p = e.parent
        while let x = p {
            if x.kind == .list {
                guard !inList, scroll == nil, raisedScrollHost != nil, liftsOverMedia, followsMedia else { return nil }
                inList = true
            } else if x.kind.isScroll || x.kind == .hlist {
                guard scroll == nil, x.kind == .scroll else { return nil }
                scroll = x
            }
            p = x.parent
        }
        guard let x = scroll else {
            guard !inList, existing?.inScroll != true, let top = existing?.layer.superlayer ?? raisedHost?() else { return nil }
            return (top, nil)
        }
        guard let host = raisedScrollHost, let s = x.renderObject as? ScrollLayer, !s.horizontal else { return nil }
        if let a = existing, a.inScroll, a.space === s.content, let top = a.layer.superlayer { return (top, s.content) }
        guard let top = host(x) else { return nil }
        return (top, s.content)
    }

    private func unroute(_ e: Element, _ a: LoomRaisedAnchor) {
        let id = ObjectIdentifier(e)
        detach(e)
        a.layer.removeFromSuperlayer()
        raised[id] = nil
        scrollRaised[id] = nil
    }

    static func raisingScroll(_ e: Element) -> Element? {
        var p = e.parent
        var found: Element?
        while let x = p {
            if found == nil {
                if x.kind == .hscroll || x.kind == .hlist { return nil }
                if x.kind == .scroll {
                    guard let s = x.renderObject as? ScrollLayer, !s.horizontal, !x.style.aboveNatives else { return nil }
                    found = x
                }
            } else if x.style.aboveNatives {
                return nil
            }
            p = x.parent
        }
        return found
    }

    static func liftStops(_ parent: Element) -> Bool {
        parent.isLazy || parent.kind.isScroll || parent.kind == .list || parent.kind == .hlist
    }

    static func keepsLiftedContent(_ s: ElementStyle) -> Bool {
        s.pressScale == 1 && s.opacity >= 1 && s.scale == 1 && s.scaleX == 1 && s.scaleY == 1 && s.rotation == 0
            && s.transform == .null && s.rotation3D == .null && s.cube == .null
    }

    static func outermostLiftBlocker(_ media: Element) -> Element? {
        var found: Element?
        var current = media
        while let parent = current.parent, !liftStops(parent) {
            if !keepsLiftedContent(parent.style) { found = parent }
            current = parent
        }
        return found
    }

    static func staysOverMedia(_ e: Element) -> Bool {
        var current = e
        while let parent = current.parent, !liftStops(parent) {
            if !keepsLiftedContent(parent.style) { return false }
            var after = false
            for s in parent.children {
                if after, !s.style.hidden, containsMedia(s) { return false }
                if s === current { after = true }
            }
            current = parent
        }
        return true
    }

    static func containsMedia(_ e: Element) -> Bool {
        if e.kind == .media { return true }
        for c in e.children where containsMedia(c) { return true }
        return false
    }

    private func unmarkOverMedia(_ s: Element) {
        let id = ObjectIdentifier(s)
        guard overMedia[id]?.element === s else { return }
        overMedia[id] = nil
        s.touched = true
    }

    func markOverMedia(_ media: Element) {
        var rect = media.frame.offsetBy(dx: media.style.offsetX, dy: media.style.offsetY)
        var current = media
        var inScroll: Bool?
        var blocker = Renderer.outermostLiftBlocker(media)
        while let parent = current.parent, !Renderer.liftStops(parent) {
            let siblings = parent.children
            if siblings.count > 1, parent.kind != .fits, siblings.last !== current, let index = siblings.firstIndex(where: { $0 === current }) {
                var start = index + 1
                if blocker == nil {
                    for i in stride(from: siblings.count - 1, to: index, by: -1) where !siblings[i].style.hidden && Renderer.containsMedia(siblings[i]) {
                        start = i + 1
                        break
                    }
                }
                let kept = blocker == nil ? start : siblings.count
                if !overMedia.isEmpty, kept > index + 1 {
                    for s in siblings[(index + 1)..<kept] { unmarkOverMedia(s) }
                }
                if blocker == nil {
                    for s in siblings[start...] {
                        let style = s.style
                        guard !style.hidden, s.kind != .spacer else { continue }
                        let frame = s.frame.offsetBy(dx: style.offsetX, dy: style.offsetY)
                        guard frame.width > 0, frame.height > 0, frame.intersects(rect) else { continue }
                        let id = ObjectIdentifier(s)
                        if overMedia[id]?.element === s { continue }
                        if inScroll == nil { inScroll = Renderer.raisingScroll(media) != nil }
                        guard inScroll == true else { return }
                        overMedia[id] = LoomOverMediaMark(s)
                        s.touched = true
                    }
                }
            }
            if !parent.kind.isTransparent {
                rect = rect.offsetBy(dx: parent.frame.minX + parent.style.offsetX, dy: parent.frame.minY + parent.style.offsetY)
            }
            if parent === blocker { blocker = nil }
            current = parent
        }
        if overMedia.count >= overMediaPrune {
            overMedia = overMedia.filter { $0.value.element != nil }
            overMediaPrune = max(256, overMedia.count * 2)
        }
    }

    @discardableResult
    func placeScrollRaised(_ a: LoomRaisedAnchor, animation: Double) -> Bool {
        guard let e = a.element, let scroll = a.scroll, let space = (scroll.renderObject as? ScrollLayer)?.content,
              let source = a.source, Renderer.reaches(source, space), a.layer.superlayer != nil else { return false }
        let origin = space.convert(a.offset, from: source)
        var clip = space.bounds
        var radius: CGFloat = 0
        var p = e.parent
        while let x = p, x !== scroll {
            if x.style.clip, let l = x.renderObject as? CALayer, Renderer.reaches(l, space) {
                clip = l.convert(l.bounds, to: space)
                radius = min(x.style.cornerRadius, min(clip.width, clip.height) / 2)
                break
            }
            p = x.parent
        }
        if clip.isNull { clip = .zero }
        a.origin = origin
        a.clip = clip
        let bounds = CGRect(x: clip.minX - origin.x, y: clip.minY - origin.y, width: clip.width, height: clip.height)
        let l = a.layer
        if l.bounds != bounds { l.bounds = bounds }
        if l.cornerRadius != radius { l.cornerRadius = radius }
        if l.position != clip.origin {
            let from = l.presentation()?.position ?? l.position
            l.position = clip.origin
            if animation > 0 {
                let move = CABasicAnimation(keyPath: "position")
                move.fromValue = NSValue(point: from)
                move.toValue = NSValue(point: clip.origin)
                move.duration = animation
                move.timingFunction = CAMediaTimingFunction(name: .easeOut)
                l.add(move, forKey: "position")
            }
        }
        return true
    }

    func syncScrollRaised(animation: Double) {
        guard !scrollRaised.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (id, a) in scrollRaised {
            if let e = a.element, e.rendered, placeScrollRaised(a, animation: animation) { continue }
            scrollRaised[id] = nil
            Renderer.dropRaised(a.layer, animation: animation, fade: a.fade)
        }
        CATransaction.commit()
    }

    func scrollRaisedHit(_ p: CGPoint, scroll: Element) -> Bool {
        for a in scrollRaised.values where a.scroll === scroll {
            guard let e = a.element, e.rendered, a.clip.contains(p) else { continue }
            if Renderer.paintedHit(e, CGPoint(x: p.x - a.origin.x, y: p.y - a.origin.y)) { return true }
        }
        return false
    }

    func scrollRaisedFrame(_ l: CALayer, frame: CGRect) -> CGRect? {
        var x: CALayer? = l
        while let y = x {
            if y === root { return nil }
            if y is LoomScrollRaisedLayer, let a = scrollRaised.values.first(where: { $0.layer === y }) {
                guard let space = (a.scroll?.renderObject as? ScrollLayer)?.content else { return nil }
                let r = l.convert(frame, to: a.layer).offsetBy(dx: a.origin.x, dy: a.origin.y)
                return space.convert(r, to: root)
            }
            x = y.superlayer
        }
        return nil
    }

    @discardableResult
    func placeRaised(_ a: LoomRaisedAnchor) -> Bool {
        guard let e = a.element, let source = a.source else { return false }
        let space: CALayer
        if a.inScroll {
            guard let s = a.space else { return false }
            space = s
        } else {
            space = root
        }
        guard Renderer.reaches(source, space) else { return false }
        let origin = space.convert(a.offset, from: source)
        var clip = space.bounds
        var radius: CGFloat = 0
        var p = e.parent
        while let x = p {
            if x.style.clip, let l = x.renderObject as? CALayer, Renderer.reaches(l, space) {
                clip = l.convert(l.bounds, to: space).intersection(space.bounds)
                radius = min(x.style.cornerRadius, min(clip.width, clip.height) / 2)
                break
            }
            p = x.parent
        }
        if clip.isNull { clip = .zero }
        a.origin = origin
        a.clip = clip
        let bounds = CGRect(x: clip.minX - origin.x, y: clip.minY - origin.y, width: clip.width, height: clip.height)
        let l = a.layer
        if l.bounds != bounds { l.bounds = bounds }
        if l.position != clip.origin { l.position = clip.origin }
        if l.cornerRadius != radius { l.cornerRadius = radius }
        return true
    }

    func syncRaised(animation: Double) {
        guard !raised.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (id, a) in raised {
            if let e = a.element, e.rendered, placeRaised(a) { continue }
            raised[id] = nil
            Renderer.dropRaised(a.layer, animation: animation, fade: a.fade)
        }
        CATransaction.commit()
    }

    static func dropRaised(_ l: CALayer, animation: Double, fade: Double) {
        let retiring = max(fade, (l.sublayers ?? []).compactMap { $0.animation(forKey: "retire")?.duration }.max() ?? 0)
        if retiring > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + retiring + 0.02) { l.removeFromSuperlayer() }
            return
        }
        guard animation > 0, l.sublayers?.isEmpty == false else {
            l.removeFromSuperlayer()
            return
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = l.presentation()?.opacity ?? l.opacity
        fade.toValue = 0
        fade.duration = animation
        CATransaction.begin()
        CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
        l.opacity = 0
        l.add(fade, forKey: "retire")
        CATransaction.commit()
    }

    func raisedFrame(_ l: CALayer, frame: CGRect) -> CGRect? {
        var x: CALayer? = l
        while let y = x {
            if y === root { return nil }
            for a in raised.values where a.layer === y {
                let r = l.convert(frame, to: a.layer).offsetBy(dx: a.origin.x, dy: a.origin.y)
                guard a.inScroll else { return r }
                return a.space?.convert(r, to: root)
            }
            for a in lowered.values where a.layer === y {
                return l.convert(frame, to: a.layer).offsetBy(dx: a.origin.x, dy: a.origin.y)
            }
            x = y.superlayer
        }
        return nil
    }

    func raisedHit(_ p: CGPoint, in top: CALayer) -> Bool {
        for a in raised.values where a.layer.superlayer === top {
            guard let e = a.element, e.rendered, a.clip.contains(p) else { continue }
            if Renderer.paintedHit(e, CGPoint(x: p.x - a.origin.x, y: p.y - a.origin.y)) { return true }
        }
        return false
    }

    static func paintedHit(_ e: Element, _ p: CGPoint) -> Bool {
        let s = e.style
        if s.hitThrough || s.hidden || s.opacity <= 0 { return false }
        if e.kind.isTransparent { return e.children.contains { paintedHit($0, p) } }
        var p = p
        if e.hitFlags & LoomView.hitPosed != 0 {
            guard let q = LoomView.unpose(e, p) else { return false }
            p = q
        }
        let f = e.frame
        if s.clip && !f.contains(p) { return false }
        let inner = CGPoint(x: p.x - f.minX, y: p.y - f.minY)
        if e.children.contains(where: { paintedHit($0, inner) }) { return true }
        guard f.contains(p) else { return false }
        return paintsItself(e)
    }

    static func paintsItself(_ e: Element) -> Bool {
        let s = e.style
        switch e.kind {
        case .spacer:
            return false
        case .vstack, .hstack, .zstack, .list, .hlist, .grid, .wrap, .fits:
            return s.background != nil || s.borderWidth > 0 || s.shadow > 0 || s.hasEffects || s.onTap != nil
        default:
            return true
        }
    }
}

extension LoomView {
    func raisedLayerHost() -> CALayer? {
        if let v = raisedView { return v.content }
        let v = LoomRaisedView(frame: bounds)
        v.owner = self
        v.fit(bounds)
        raisedView = v
        addSubview(v)
        return v.content
    }

    func syncRaisedView(animation: Double) {
        renderer.syncRaised(animation: animation)
        if !scrollRaisedViews.isEmpty { pruneScrollRaisedViews(retry: true) }
        guard let v = raisedView else { return }
        if renderer.raised.isEmpty {
            if pruneRaisedView() { return }
            schedulePrune(after: animation, tries: 20)
        }
        v.fit(bounds)
        raiseAboveNatives()
    }

    private func schedulePrune(after delay: Double, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.05) { [weak self] in
            guard let self, self.raisedView != nil, self.renderer.raised.isEmpty, !self.pruneRaisedView(), tries > 0 else { return }
            self.schedulePrune(after: 0.1, tries: tries - 1)
        }
    }

    @discardableResult
    func pruneRaisedView() -> Bool {
        guard let v = raisedView, renderer.raised.isEmpty, v.subviews.isEmpty, (v.content.sublayers ?? []).isEmpty else { return raisedView == nil }
        v.removeFromSuperview()
        raisedView = nil
        return true
    }

    func raiseAboveNatives() {
        guard let v = raisedView, v.superview === self else { return }
        let lift = subviews.last { $0 is LoomLiftView }
        if let lift {
            guard let i = subviews.firstIndex(of: v), let j = subviews.firstIndex(of: lift), i != j - 1 else { return }
            addSubview(v, positioned: .below, relativeTo: lift)
        } else if subviews.last !== v {
            addSubview(v, positioned: .above, relativeTo: nil)
        }
    }

    func raisedParent(for e: Element) -> NSView? {
        guard !renderer.raised.isEmpty, raisedView != nil || !scrollRaisedViews.isEmpty else { return nil }
        var p: Element? = e
        while let x = p {
            if x.style.aboveNatives, let a = renderer.raised[ObjectIdentifier(x)] {
                if let v = raisedView, scrollRaisedViews.isEmpty { return v }
                let top = a.layer.superlayer
                if let v = raisedView, top === v.content { return v }
                return scrollRaisedViews.values.first { top === $0.content }
            }
            p = x.parent
        }
        return nil
    }

    func raisedScrollLayerHost(for x: Element) -> CALayer? {
        guard mediaFollowsScroll || hostedViewsFollowScroll, x.kind == .scroll, let s = x.renderObject as? ScrollLayer, !s.horizontal else { return nil }
        let id = ObjectIdentifier(x)
        if let v = scrollRaisedViews[id], v.superview != nil, v.space === s.content { return v.content }
        let container: LoomMediaScrollContainer
        if let c = mediaContainers[id] {
            container = c
        } else {
            container = LoomMediaScrollContainer(frame: .zero)
            mediaContainers[id] = container
            addSubview(container)
            installMediaScrollOverlay(in: container)
        }
        placeScrollContainer(container, scroll: x, layer: s)
        scrollRaisedViews[id]?.removeFromSuperview()
        let v = LoomRaisedView(frame: container.document.bounds)
        v.owner = self
        v.scroll = x
        v.space = s.content
        v.fit(container.document.bounds)
        container.document.addSubview(v)
        scrollRaisedViews[id] = v
        return v.content
    }

    private func placeScrollContainer(_ c: LoomMediaScrollContainer, scroll x: Element, layer s: ScrollLayer) {
        if s.mirrorDocument !== c.document { s.mirrorDocument = c.document }
        c.place(frame: renderer.layerFrame(x, in: renderer.root) ?? .zero, content: s.content)
    }

    func placeScrollRaisedViews(_ placed: inout Set<ObjectIdentifier>) {
        for (id, v) in scrollRaisedViews {
            guard let c = mediaContainers[id], v.superview === c.document else { continue }
            if !placed.contains(id), let x = v.scroll, let s = x.renderObject as? ScrollLayer, s.superlayer != nil, s.content === v.space {
                placed.insert(id)
                placeScrollContainer(c, scroll: x, layer: s)
            }
            v.fit(c.document.bounds)
            if c.document.subviews.last !== v { c.document.addSubview(v, positioned: .above, relativeTo: nil) }
            if c.superview === self { keepAboveNatives(c) }
        }
    }

    private func keepAboveNatives(_ c: NSView) {
        let ceiling = raisedView.flatMap { $0.superview === self ? $0 : nil } ?? subviews.first { $0 is LoomLiftView }
        if let ceiling {
            guard let i = subviews.firstIndex(of: c), let j = subviews.firstIndex(of: ceiling), i != j - 1 else { return }
            addSubview(c, positioned: .below, relativeTo: ceiling)
        } else if subviews.last !== c {
            addSubview(c, positioned: .above, relativeTo: nil)
        }
    }

    func pruneScrollRaisedViews(retry: Bool) {
        var waiting = false
        for (id, v) in scrollRaisedViews {
            guard !renderer.raised.values.contains(where: { $0.layer.superlayer === v.content }) else { continue }
            guard v.subviews.isEmpty, (v.content.sublayers ?? []).isEmpty else {
                waiting = true
                continue
            }
            v.removeFromSuperview()
            scrollRaisedViews[id] = nil
        }
        guard waiting, retry else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.pruneScrollRaisedViews(retry: false)
        }
    }
}
