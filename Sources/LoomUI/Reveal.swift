import AppKit
import LoomCore

public struct LoomRevealGeometry: Equatable {
    public var viewport: CGFloat
    public var insetTop: CGFloat
    public var insetBottom: CGFloat
    public var contentHeight: CGFloat
    public var scale: CGFloat

    public init(viewport: CGFloat, insetTop: CGFloat, insetBottom: CGFloat, contentHeight: CGFloat, scale: CGFloat) {
        self.viewport = viewport
        self.insetTop = insetTop
        self.insetBottom = insetBottom
        self.contentHeight = contentHeight
        self.scale = scale
    }

    public func centeredOffset(rowY: CGFloat, rowHeight: CGFloat) -> CGFloat? {
        let height = max(0, viewport - insetBottom)
        let document = contentHeight - insetTop - insetBottom
        guard document >= height else { return nil }
        let rowMinY = rowY - insetTop
        var y: CGFloat
        if rowHeight > height {
            y = rowMinY
        } else if rowMinY + rowHeight > height / 2 {
            y = rowMinY - floor((height - rowHeight) / 2 * scale) / scale
        } else {
            y = 0
        }
        y = (min(max(y, -insetTop), document - height)).rounded()
        y = min(y, document - viewport + insetBottom)
        return min(max(0, y + insetTop), max(0, contentHeight - viewport))
    }
}

struct LoomRevealCurve {
    static let far = LoomRevealCurve(x1: 0.5, y1: 1.0 + 0.4 / 3.0, x2: 1.0, y2: 1.0)
    let x1: CGFloat, y1: CGFloat, x2: CGFloat, y2: CGFloat

    private func bezier(_ s: CGFloat, _ p1: CGFloat, _ p2: CGFloat) -> CGFloat {
        let u = 1 - s
        return 3 * u * u * s * p1 + 3 * u * s * s * p2 + s * s * s
    }

    func progress(_ t: CGFloat) -> CGFloat {
        guard t > 0 else { return 0 }
        guard t < 1 else { return 1 }
        var lo: CGFloat = 0, hi: CGFloat = 1
        for _ in 0..<24 {
            let mid = (lo + hi) / 2
            if bezier(mid, x1, x2) < t { lo = mid } else { hi = mid }
        }
        return bezier((lo + hi) / 2, y1, y2)
    }

    var timingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: Float(x1), Float(y1), Float(x2), Float(y2))
    }
}

enum LoomRevealMode: Equatable {
    case centered(flash: Bool)
    case minimal(edge: LoomMinimalRevealAlignment.Edge, previous: String?)
}

final class LoomPendingReveal {
    let id: String
    let mode: LoomRevealMode
    var waitingForLazyRows = false
    private var placementCompletion: (() -> Void)?

    init(id: String, mode: LoomRevealMode, placementCompletion: (() -> Void)? = nil) {
        self.id = id
        self.mode = mode
        self.placementCompletion = placementCompletion
    }

    func takePlacementCompletion() -> (() -> Void)? {
        defer { placementCompletion = nil }
        return placementCompletion
    }
}

struct LoomMinimalRevealAlignment {
    enum Edge: String { case top, bottom }

    let row: Element
    let scroll: Element
    let edge: Edge
    let previous: Element?
    let presentedOffset: CGFloat?

    func animationStart() -> (offset: CGFloat, near: Bool)? {
        guard let presentedOffset else { return nil }
        let target = scroll.scrollOffset.y
        let viewport = scroll.frame.height
        if abs(presentedOffset - target) <= viewport { return (presentedOffset, true) }
        let from = presentedOffset < target ? target - viewport : target + viewport
        return (min(max(0, from), scroll.maxScrollOffset), false)
    }

    func target(in view: LoomView) -> (offset: CGFloat, canAnimate: Bool) {
        let frame = view.absoluteFrame(row)
        let viewport = view.absoluteFrame(scroll)
        let insetTop = scroll.contentInsetTop
        let insetBottom = scroll.contentInsetBottom
        let height = max(0, viewport.height - insetBottom)
        let documentHeight = max(viewport.height, scroll.contentSize.height - insetTop - insetBottom)

        let rowMinY = (frame.minY - viewport.minY + scroll.scrollOffset.y - insetTop).rounded()
        let previousHeight = previous?.frame.height ?? 0
        let relativeInset = edge == .top ? -previousHeight : previousHeight
        let edgeY = edge == .top ? rowMinY : rowMinY - (height - frame.height)
        let roundedY = min(max(edgeY + relativeInset, -insetTop), documentHeight - height).rounded()
        let clippedY = min(roundedY, documentHeight - viewport.height + insetBottom)
        let addition = edge == .top ? -insetTop : 0
        let offset = clippedY + addition + insetTop
        return (min(max(0, offset), scroll.maxScrollOffset), offset >= 0)
    }
}

final class LoomRevealDelegate: NSObject, CAAnimationDelegate {
    private let completion: (Bool) -> Void
    init(_ completion: @escaping (Bool) -> Void) { self.completion = completion }
    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) { completion(flag) }
}

extension ScrollLayer {
    func cancelReveal(keepMotion: Bool = false) {
        guard revealFrom != nil else { return }
        revealFrom = nil
        minimalRevealActive = false
        pendingRevealFlash?.removeFromSuperlayer()
        pendingRevealFlash = nil
        if !keepMotion {
            for key in content.animationKeys() ?? [] where key.hasPrefix(LoomView.revealKey) {
                content.removeAnimation(forKey: key)
                mirror?.removeAnimation(forKey: key)
                followHub?.note(self)
            }
            for sub in content.sublayers ?? [] where sub.zPosition == 1 {
                for key in sub.animationKeys() ?? [] where key.hasPrefix(ScrollLayer.pinPrefix + LoomView.revealKey) { sub.removeAnimation(forKey: key) }
            }
        }
        lastOffset = CGPoint(x: -1, y: -1)
    }
}

extension LoomView {
    static let revealKey = "reveal"
    static var revealSerial = 0
    static let revealFlashName = "loom.reveal.flash"
    static let revealDuration: Double = 0.35

    static func revealSpring(_ keyPath: String) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: keyPath)
        a.mass = 3
        a.stiffness = 1000
        a.damping = 500
        a.initialVelocity = 0
        a.duration = 0.5
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        return a
    }

    public func pulseFocus(id: String, since: CFTimeInterval) {
        if hasPendingUpdate { updateNow() }
        guard let layer = element(id: id)?.renderObject as? LoomLayer else { return }
        let animation = LoomView.revealSpring("opacity")
        animation.fromValue = layer.presentation()?.opacity ?? layer.opacity
        animation.toValue = 0.5
        animation.autoreverses = true
        animation.beginTime = layer.convertTime(since, from: nil)
        layer.add(animation, forKey: LoomView.revealFlashName)
    }

    private func scrollAncestor(_ e: Element) -> Element? {
        var p = e.layoutParent
        while let x = p, x.kind != .scroll { p = x.layoutParent }
        return p
    }

    func revealRowFrame(_ row: Element) -> CGRect {
        var frame = absoluteFrame(row)
        guard let parent = row.layoutParent, let i = parent.layoutChildren.firstIndex(where: { $0 === row }), i + 1 < parent.layoutChildren.count else { return frame }
        let next = parent.layoutChildren[i + 1]
        if next.kind == .divider || (next.kind == .spacer && next.frame.height == 1) {
            frame = frame.union(absoluteFrame(next))
        }
        return frame
    }

    public func contentOffset(of id: String, in scroll: Element) -> CGFloat? {
        func find(_ e: Element) -> Element? {
            for c in e.children {
                if c.style.id == id { return c }
                if let d = find(c) { return d }
            }
            return nil
        }
        updateNow()
        if find(scroll) == nil, runtime.realizeRow(withId: id) != nil { updateNow() }
        guard let row = find(scroll), !row.style.hidden else { return nil }
        return absoluteFrame(row).minY - absoluteFrame(scroll).minY + scroll.scrollOffset.y
    }

    @discardableResult
    public func reveal(id: String, animated: Bool = true, flash: Bool = true) -> Bool {
        cancelPendingMinimalReveal()
        updateNow()
        if element(id: id) == nil, runtime.realizeRow(withId: id) != nil { updateNow() }
        guard let row = element(id: id), !row.style.hidden else { return false }
        guard let scroll = scrollAncestor(row) else {
            if flash { flashRow(row, in: nil, delay: 0) }
            return true
        }
        let layer = scroll.renderObject as? ScrollLayer
        layer?.cancelReveal(keepMotion: true)
        let frame = revealRowFrame(row)
        let rowY = frame.minY - absoluteFrame(scroll).minY + scroll.scrollOffset.y
        let geometry = LoomRevealGeometry(viewport: scroll.frame.height, insetTop: scroll.contentInsetTop, insetBottom: scroll.contentInsetBottom, contentHeight: scroll.contentSize.height, scale: window?.backingScaleFactor ?? 2)
        guard let target = geometry.centeredOffset(rowY: rowY, rowHeight: frame.height), target != scroll.scrollOffset.y else {
            if flash { flashRow(row, in: scroll, delay: 0) }
            return true
        }
        guard animated, let layer else {
            self.scroll(scroll, toOffset: target, animated: false)
            if flash { flashRow(row, in: scroll, delay: 0) }
            return true
        }
        let current = scroll.scrollOffset.y + layer.residualOffsetY()
        let viewport = scroll.frame.height
        let near = abs(current - target) <= viewport
        let from = near ? current : min(max(0, current < target ? target - viewport : target + viewport), scroll.maxScrollOffset)
        if !near { layer.dropResiduals() }
        let p0 = near ? layer.content.position.y : -from
        layer.revealFrom = CGPoint(x: scroll.scrollOffset.x, y: from)
        layer.revealTarget = target
        releaseHeldPositionForNavigation(scroll)
        navigateScroll(scroll, by: target - scroll.scrollOffset.y)
        guard scroll.scrollOffset.y == target else {
            layer.cancelReveal(keepMotion: true)
            let sc = max(1, layer.contentsScale)
            let p1 = (-target * sc).rounded() / sc
            if p0 != p1 {
                let a = CABasicAnimation(keyPath: "position")
                a.fromValue = NSValue(point: CGPoint(x: 0, y: p0 - p1))
                a.toValue = NSValue(point: .zero)
                a.isAdditive = true
                a.duration = LoomView.revealDuration
                a.timingFunction = LoomRevealCurve.far.timingFunction
                layer.addResidual(a, from: -p0, to: -p1)
                layer.navigate(bottom: false, target: scroll.scrollOffset.y, duration: LoomView.revealDuration, timing: LoomRevealCurve.far.timingFunction)
            }
            if flash { flashRow(row, in: scroll, delay: 0) }
            return true
        }
        animateReveal(row, in: scroll, layer: layer, target: target, fromPosition: p0, near: near, flash: flash)
        return true
    }

    private func revealMinimally(id: String, edge: LoomMinimalRevealAlignment.Edge, previous: String?) {
        updateForMinimalReveal()
        guard let row = element(id: id), !row.style.hidden, let scroll = scrollAncestor(row) else { return }
        let frame = absoluteFrame(row)
        let viewport = absoluteFrame(scroll)
        let rowY = frame.minY - viewport.minY + scroll.scrollOffset.y - scroll.contentInsetTop
        let roundedBottom = rowY.rounded() + frame.height + scroll.contentInsetTop - scroll.scrollOffset.y
        if frame.minY >= viewport.minY, frame.maxY <= viewport.maxY,
           scroll.contentInsetBottom == 0 || roundedBottom <= viewport.height - scroll.contentInsetBottom { return }

        if let previous, element(id: previous) == nil, runtime.realizeRow(withId: previous) != nil { updateNow() }
        let previousRow = previous.flatMap { element(id: $0) }
        let layer = scroll.renderObject as? ScrollLayer
        let startPosition = layer?.content.position.y ?? 0
        let presented = layer.map { scroll.scrollOffset.y + $0.residualOffsetY() }
        let alignment = LoomMinimalRevealAlignment(row: row, scroll: scroll, edge: edge, previous: previousRow, presentedOffset: presented)
        let target = alignment.target(in: self).offset
        guard target != scroll.scrollOffset.y else { return }

        layer?.cancelReveal(keepMotion: true)
        releaseHeldPositionForNavigation(scroll)
        navigateScroll(scroll, by: target - scroll.scrollOffset.y, aligning: alignment)
        guard let layer, layer.minimalRevealActive, let start = alignment.animationStart() else { return }
        let settledTarget = scroll.scrollOffset.y
        animateReveal(row, in: scroll, layer: layer, target: settledTarget, fromPosition: start.near ? startPosition : -start.offset, near: start.near, flash: false)
    }

    private func animateReveal(_ row: Element, in scroll: Element, layer: ScrollLayer, target: CGFloat, fromPosition p0: CGFloat, near: Bool, flash: Bool) {
        let animation: CABasicAnimation
        if near {
            animation = LoomView.revealSpring("position")
            animation.speed = Float(animation.duration / LoomView.revealDuration)
        } else {
            animation = CABasicAnimation(keyPath: "position")
            animation.duration = LoomView.revealDuration
            animation.timingFunction = LoomRevealCurve.far.timingFunction
        }
        let s = max(1, layer.contentsScale)
        animation.fromValue = NSValue(point: CGPoint(x: 0, y: (p0 * s).rounded() / s - (-target * s).rounded() / s))
        animation.toValue = NSValue(point: .zero)
        animation.isAdditive = true
        animation.isRemovedOnCompletion = true
        animation.delegate = LoomRevealDelegate { [weak self, weak layer, weak scroll] _ in
            guard let self, let layer, let scroll, layer.revealFrom != nil, !(layer.content.animationKeys() ?? []).contains(where: { $0.hasPrefix(LoomView.revealKey) }) else { return }
            layer.pendingRevealFlash = nil
            layer.cancelReveal()
            self.applyScroll(scroll)
        }
        LoomView.revealSerial &+= 1
        layer.addContentAnimation(animation, forKey: LoomView.revealKey + String(LoomView.revealSerial))
        layer.navigate(bottom: false, target: scroll.scrollOffset.y, duration: LoomView.revealDuration, timing: LoomRevealCurve.far.timingFunction)
        if flash {
            let pending = flashRow(row, in: scroll, delay: near ? 0 : LoomView.revealDuration)
            if !near { layer.pendingRevealFlash = pending }
        }
    }

    public func revealWhenReady(id: String, flash: Bool = true) {
        pendingReveal = LoomPendingReveal(id: id, mode: .centered(flash: flash))
        schedulePendingReveal()
    }

    public func revealMinimalWhenReady(id: String, edge: String, previous: String? = nil) {
        revealMinimalWhenReady(id: id, edge: edge, previous: previous, placementCompletion: nil)
    }

    public func revealMinimalWhenReady(id: String, edge: String, previous: String? = nil, placementCompletion: (() -> Void)?) {
        cancelPendingMinimalReveal()
        guard let edge = LoomMinimalRevealAlignment.Edge(rawValue: edge) else {
            placementCompletion?()
            return
        }
        pendingReveal = LoomPendingReveal(id: id, mode: .minimal(edge: edge, previous: previous), placementCompletion: placementCompletion)
        schedulePendingReveal()
    }

    func cancelPendingMinimalReveal() {
        if case .minimal? = pendingReveal?.mode { pendingReveal = nil }
    }

    func recheckPendingMinimalReveal() {
        guard let pending = pendingReveal, case .minimal = pending.mode else { return }
        guard element(id: pending.id) != nil || runtime.realizeRow(withId: pending.id) != nil else {
            pendingReveal = nil
            return
        }
        pending.waitingForLazyRows = false
    }

    func schedulePendingReveal() {
        guard !pendingRevealScheduled, let pending = pendingReveal else { return }
        switch pending.mode {
        case .centered:
            guard element(id: pending.id) != nil else { return }
        case .minimal:
            guard !pending.waitingForLazyRows || element(id: pending.id) != nil else { return }
        }
        pendingRevealScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let wasPlacing = self.isPlacingMinimalReveal
            defer { self.isPlacingMinimalReveal = wasPlacing }
            if self.pendingReveal === pending, case .minimal = pending.mode {
                self.isPlacingMinimalReveal = true
                self.updateForMinimalReveal()
            }
            self.pendingRevealScheduled = false
            guard let current = self.pendingReveal, current.id == pending.id, current.mode == pending.mode else {
                self.schedulePendingReveal()
                return
            }
            switch current.mode {
            case let .centered(flash):
                self.pendingReveal = nil
                if !self.reveal(id: current.id, flash: flash), self.pendingReveal == nil { self.pendingReveal = current }
            case let .minimal(edge, previous):
                guard current === pending else { self.schedulePendingReveal(); return }
                guard self.element(id: current.id) != nil || (!current.waitingForLazyRows && self.runtime.realizeRow(withId: current.id) != nil) else {
                    current.waitingForLazyRows = true
                    return
                }
                let placementCompletion = current.takePlacementCompletion()
                self.pendingReveal = nil
                self.revealMinimally(id: current.id, edge: edge, previous: previous)
                placementCompletion?()
            }
        }
    }

    private func revealCard(_ row: Element, below scroll: Element?) -> Element? {
        var p = row.layoutParent
        while let x = p, x !== scroll {
            if x.style.clip && x.style.cornerRadius > 0 { return x }
            p = x.layoutParent
        }
        return nil
    }

    @discardableResult
    private func flashRow(_ row: Element, in scroll: Element?, delay: Double) -> CALayer {
        let host: CALayer
        var frame = revealRowFrame(row)
        if let card = revealCard(row, below: scroll), let layer = card.renderObject as? LoomLayer, !(layer is FlatLayer) {
            host = layer
            let cardFrame = absoluteFrame(card)
            frame = CGRect(x: 0, y: frame.minY - cardFrame.minY, width: cardFrame.width, height: frame.height)
        } else if let scroll, let layer = scroll.renderObject as? ScrollLayer {
            host = layer.content
            let scrollFrame = absoluteFrame(scroll)
            frame = CGRect(x: 0, y: frame.minY - scrollFrame.minY + scroll.scrollOffset.y, width: scroll.frame.width, height: frame.height)
        } else {
            host = content
            frame.origin.x = 0
            frame.size.width = bounds.width
        }
        let flash = CALayer()
        flash.actions = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "backgroundColor": NSNull()]
        flash.frame = frame
        flash.backgroundColor = theme.colorOrNil(.token("focus")) ?? theme.color(nil, default: "accent").copy(alpha: 0.4)
        flash.opacity = 0
        flash.zPosition = 999
        flash.name = LoomView.revealFlashName
        (host as? LoomLayer)?.revealFlash = flash
        host.addSublayer(flash)
        let animation = LoomView.revealSpring("opacity")
        animation.fromValue = 0
        animation.toValue = 0.5
        animation.autoreverses = true
        animation.isRemovedOnCompletion = true
        animation.fillMode = .forwards
        if delay > 0 {
            animation.beginTime = flash.convertTime(CACurrentMediaTime(), from: nil) + delay
            animation.fillMode = .both
        }
        animation.delegate = LoomRevealDelegate { [weak flash] _ in flash?.removeFromSuperlayer() }
        flash.add(animation, forKey: "opacity")
        return flash
    }
}
