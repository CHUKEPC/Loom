import AppKit
import LoomCore

final class LoomGlassTier {
    let host = LoomGlassHostView(frame: .zero)
    let group: LoomHostedGlassGroup
    let spacing: CGFloat
    weak var owner: LoomHostedGlassGroupSlot?
    var members: [LoomHostedGlassSlot] = []
    var retiring: [LoomHostedGlassSlot] = []
    var size: CGSize = .zero
    var pendingSize: CGSize?
    static let retireKey = "loom.glassRetire"

    init(_ group: LoomHostedGlassGroup, spacing: CGFloat) {
        self.group = group
        self.spacing = spacing
        if #available(macOS 14.0, *) { host.clipsToBounds = false }
        host.wantsLayer = true
        host.layer?.masksToBounds = false
        host.layerContentsRedrawPolicy = .never
        host.autoresizesSubviews = false
        group.view.frame = .zero
        host.addSubview(group.view)
    }
}

final class LoomHostedGlassGroupSlot {
    let spacing: CGFloat
    weak var layer: LoomLayer?
    var tiers: [LoomGlassTier] = []
    var membershipDirty = true
    private(set) var membershipWalks = 0

    init(spacing: CGFloat) {
        self.spacing = spacing
    }

    var blends: Bool { spacing > 0 }

    func beginMembershipWalk() { membershipWalks += 1 }
}

struct LoomBlendingGlassRole: Equatable {
    let isBoundary: Bool
    let isBlocked: Bool
    let hasGlass: Bool
    let isInteractive: Bool
    let paintsBetweenMembers: Bool
}

final class LoomBlendingGlassContext {
    weak var group: LoomHostedGlassGroupSlot?
    let walk: Int
    let role: LoomBlendingGlassRole

    init(group: LoomHostedGlassGroupSlot, role: LoomBlendingGlassRole) {
        self.group = group
        self.walk = group.membershipWalks
        self.role = role
    }
}

extension Renderer {
    static let glassTierLimit = 3
    private static let glassPressKey = "loom.glassGroupPress"

    func applyGlassGroup(_ l: LoomLayer, _ e: Element) {
        let spacing = e.style.glassGroup
        guard spacing >= 0, glassGroupFactory != nil, hostView != nil else {
            if let g = l.surface?.glassGroup {
                if g.blends { l.surface?.hostChanged = true }
                recycleGlassGroup(g)
                l.surface?.glassGroup = nil
            }
            return
        }
        let surface = l.surfaceIfNeeded()
        if let existing = surface.glassGroup, existing.spacing != spacing {
            if existing.blends || spacing > 0 { surface.hostChanged = true }
            recycleGlassGroup(existing)
            surface.glassGroup = nil
        }
        let slot: LoomHostedGlassGroupSlot
        if let existing = surface.glassGroup {
            slot = existing
        } else {
            slot = LoomHostedGlassGroupSlot(spacing: spacing)
            surface.glassGroup = slot
            liveGlassGroups[ObjectIdentifier(slot)] = slot
            if slot.blends { blendingGlassGroupCount += 1 }
        }
        slot.layer = l
        if slot.blends { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, tier) in slot.tiers.enumerated() { mountGlassTier(tier, at: i, in: l) }
        CATransaction.commit()
    }

    private func mountGlassTier(_ tier: LoomGlassTier, at index: Int, in l: LoomLayer) {
        guard let view = hostView, let root = view.layer as? LoomRootLayer, let hl = tier.host.layer else { return }
        root.pinned.insert(ObjectIdentifier(hl))
        if tier.host.superview !== view { view.addSubview(tier.host) }
        let subs = l.sublayers ?? []
        if tier.owner?.blends == true {
            let expected = subs.firstIndex {
                $0 !== hl && !Renderer.isUnderlay($0) && !($0 is LoomBorderLayer) &&
                    !($0 is LoomShimmerLayer) && !($0 is LoomShimmerBandLayer) && !($0 is LoomShimmerOutsideLayer)
            } ?? subs.count
            let current = subs.firstIndex { $0 === hl }
            if current.map({ $0 + 1 }) != expected {
                if expected < subs.count { l.insertSublayer(hl, below: subs[expected]) } else { l.addSublayer(hl) }
            }
        } else if hl.superlayer !== l || index >= subs.count || subs[index] !== hl {
            l.insertSublayer(hl, at: UInt32(index))
        }
        let size = l.bounds.size
        guard tier.size != size else {
            tier.pendingSize = nil
            return
        }
        if tier.owner?.blends == true, tier.size.height == size.height, tier.size.width > 0, size.width > 0 {
            tier.pendingSize = size
        } else {
            layoutGlassTier(tier, size: size)
        }
    }

    private func layoutGlassTier(_ tier: LoomGlassTier, size: CGSize) {
        tier.pendingSize = nil
        tier.size = size
        tier.host.frame = CGRect(origin: .zero, size: size)
        tier.group.layout(size: size)
    }

    private func settleGlassTierSize(_ tier: LoomGlassTier) {
        guard let size = tier.pendingSize else { return }
        let kept = CGRect(x: 0, y: 0, width: min(tier.size.width, size.width), height: size.height)
        func fits(_ frame: CGRect) -> Bool { frame.isNull || kept.contains(frame) }
        let membersFit = (tier.members + tier.retiring).allSatisfy { member in
            fits(member.placed) && fits(member.pendingPlacement?.heldFrame ?? .null)
        }
        if !membersFit { layoutGlassTier(tier, size: size) }
    }

    private func makeGlassTier(_ g: LoomHostedGlassGroupSlot) -> LoomGlassTier? {
        guard g.tiers.count < Renderer.glassTierLimit, let l = g.layer else { return nil }
        let tier: LoomGlassTier
        if let i = glassTierPool.lastIndex(where: { $0.spacing == g.spacing }) {
            tier = glassTierPool.remove(at: i)
        } else {
            guard let made = glassGroupFactory?(g.spacing) else { return nil }
            tier = LoomGlassTier(made, spacing: g.spacing)
        }
        tier.owner = g
        g.tiers.append(tier)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mountGlassTier(tier, at: g.tiers.count - 1, in: l)
        CATransaction.commit()
        return tier
    }

    func recycleGlassGroup(_ g: LoomHostedGlassGroupSlot, reattachMembers: Bool = true) {
        let tiers = g.tiers
        g.tiers = []
        for tier in tiers {
            for m in tier.retiring { finishGlassRetirement(m, in: tier) }
            let members = tier.members
            for m in members {
                leaveGlassGroup(m, from: tier)
                if reattachMembers, let owner = m.owner as? LoomLayer, owner.surface?.hostedGlass === m {
                    attachStandaloneGlass(m, owner)
                }
            }
            if let hl = tier.host.layer {
                (hostView?.layer as? LoomRootLayer)?.pinned.remove(ObjectIdentifier(hl))
            }
            tier.host.removeFromSuperview()
            tier.host.layer?.removeFromSuperlayer()
            tier.owner = nil
            tier.size = .zero
            tier.pendingSize = nil
            if glassTierPool.count < 16 { glassTierPool.append(tier) }
        }
        g.layer = nil
        liveGlassGroups[ObjectIdentifier(g)] = nil
        if g.blends {
            blendingGlassGroupCount -= 1
            if blendingGlassGroupCount == 0 { blendingGlassContexts.removeAllObjects() }
        }
    }

    func leaveGlassGroup(_ m: LoomHostedGlassSlot, from tier: LoomGlassTier) {
        if tier.owner?.blends == true {
            m.pendingPlacement?.work.cancel()
            m.pendingPlacement = nil
            m.refreshPlacement = false
            let views = [m.glass.view] + m.glass.view.subviews
            for layer in m.placedLayers + views.compactMap(\.layer) {
                for key in layer.animationKeys() ?? [] {
                    let path = (layer.animation(forKey: key) as? CAPropertyAnimation)?.keyPath ?? key
                    if LoomGlassPlacementMotion.isGeometryPath(path) {
                        layer.removeAnimation(forKey: key)
                    }
                }
            }
        }
        for layer in m.placedLayers {
            layer.removeAnimation(forKey: Self.glassPressKey + ".bounds")
            layer.removeAnimation(forKey: Self.glassPressKey + ".position")
        }
        m.placementPressScale = 1
        if m.pressTransform != nil {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tier.group.press(m.glass, transform: CATransform3DIdentity, spring: nil)
            CATransaction.commit()
            m.pressTransform = nil
        }
        tier.members.removeAll { $0 === m }
        tier.group.remove(m.glass)
        m.glass.view.frame = .zero
        m.group = nil
        m.placed = .null
        m.placedLayers = []
        m.size = .zero
        m.generation = -1
    }

    func attachStandaloneGlass(_ slot: LoomHostedGlassSlot, _ l: LoomLayer) {
        guard let view = hostView, let root = view.layer as? LoomRootLayer, let spec = slot.spec else { return }
        let host = slot.host
        guard let hl = slot.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.pinned.insert(ObjectIdentifier(hl))
        if slot.glass.view.superview !== host { host.addSubview(slot.glass.view) }
        if host.superview !== view { view.addSubview(host) }
        if hl.superlayer !== l || l.sublayers?.first !== hl { l.insertSublayer(hl, at: 0) }
        let size = l.bounds.size
        host.frame = CGRect(origin: .zero, size: size)
        slot.glass.update(spec, size: size, transition: nil)
        slot.size = size
        slot.generation = themeGeneration
        CATransaction.commit()
    }

    static func translationOnly(_ t: CATransform3D) -> Bool {
        t.m11 == 1 && t.m12 == 0 && t.m13 == 0 && t.m14 == 0 && t.m21 == 0 && t.m22 == 1 && t.m23 == 0 && t.m24 == 0 && t.m31 == 0 && t.m32 == 0 && t.m33 == 1 && t.m34 == 0 && t.m43 == 0 && t.m44 == 1
    }

    func enclosingPooledGlassGroup(_ e: Element, _ l: LoomLayer, _ v: Value) -> LoomHostedGlassGroupSlot? {
        guard !liveGlassGroups.isEmpty else { return nil }
        if LoomSurfaceValues.field(v, "clip")?.isTruthy == true || LoomGlassTouch.isInteractive(e) { return nil }
        if case .record = e.style.mask { return nil }
        var p = e.parent
        var depth = 0
        while let x = p, depth < 64 {
            if x.style.glassGroup > 0 { return nil }
            if x.style.glassGroup >= 0, let gl = x.renderObject as? LoomLayer, let g = gl.surface?.glassGroup {
                var c: CALayer? = l
                while let cl = c, cl !== gl {
                    if cl.isHidden || cl.opacity < 1 || cl.mask != nil || (cl !== l && cl.masksToBounds) || !Renderer.translationOnly(cl.transform) || !CATransform3DIsIdentity(cl.sublayerTransform) || cl.animationKeys()?.isEmpty == false { return nil }
                    c = cl.superlayer
                }
                return c === gl ? g : nil
            }
            if LoomGlassTouch.isInteractive(x) { return nil }
            p = x.parent
            depth += 1
        }
        return nil
    }

    func glassGroupFrame(_ m: LoomHostedGlassSlot, in tier: LoomGlassTier) -> CGRect? {
        guard let o = m.owner, let gl = tier.owner?.layer else { return nil }
        if tier.owner?.blends == true { return snap(Self.unpressedGlassFrame(o, in: gl)) }
        let frame = o.convert(o.bounds, to: gl)
        let scale = m.placementPressScale
        guard scale != 1 else { return frame }
        let anchor = m.placementPressAnchor
        return CGRect(x: anchor.x + (frame.minX - anchor.x) * scale,
                      y: anchor.y + (frame.minY - anchor.y) * scale,
                      width: frame.width * scale, height: frame.height * scale)
    }

    static func unpressedGlassFrame(_ layer: CALayer, in group: CALayer) -> CGRect {
        var frame = layer.bounds
        var source = layer
        var current: CALayer? = layer
        while let candidate = current, candidate !== group {
            guard let parent = candidate.superlayer else { break }
            if let pressed = candidate as? LoomLayer, pressed.pressTransform != nil {
                if source !== pressed { frame = source.convert(frame, to: pressed) }
                let geometry = LoomGlassPlacementGeometry(pressed)
                let style = pressed.owner.flatMap { localTransform($0, $0.style, pose: true) } ?? CATransform3DIdentity
                frame = frame.offsetBy(dx: geometry.origin.x - geometry.bounds.minX + style.m41,
                                       dy: geometry.origin.y - geometry.bounds.minY + style.m42)
                source = parent
            }
            current = parent
        }
        return source === group ? frame : source.convert(frame, to: group)
    }

    private static func draws(_ x: CALayer) -> Bool {
        guard x is LoomLayer else { return true }
        if x.contents != nil || x.borderWidth > 0 || x.shadowOpacity > 0 { return true }
        if let bg = x.backgroundColor, bg.alpha > 0 { return true }
        return false
    }

    func glassOccluded(_ target: CALayer, frame f: CGRect, in gl: CALayer, tiers: [LoomGlassTier]) -> Bool {
        var hosts = Set<ObjectIdentifier>(), members = Set<ObjectIdentifier>()
        for t in tiers {
            if let hl = t.host.layer { hosts.insert(ObjectIdentifier(hl)) }
            for m in t.members { if let o = m.owner { members.insert(ObjectIdentifier(o)) } }
        }
        var done = false, hit = false
        func visit(_ x: CALayer) {
            if done || hit { return }
            if x === target { done = true; return }
            if x.isHidden || hosts.contains(ObjectIdentifier(x)) { return }
            let r = x.convert(x.bounds, to: gl)
            if !members.contains(ObjectIdentifier(x)), Renderer.draws(x), r.intersects(f) { hit = true; return }
            guard x is LoomLayer else { return }
            if x.masksToBounds, !r.intersects(f), !target.isDescendant(of: x) { return }
            for s in x.sublayers ?? [] {
                visit(s)
                if done || hit { return }
            }
        }
        for s in gl.sublayers ?? [] {
            visit(s)
            if done || hit { break }
        }
        return hit || !done
    }

    func joinGlassGroup(_ slot: LoomHostedGlassSlot, _ g: LoomHostedGlassGroupSlot, owner l: LoomLayer) -> LoomGlassTier? {
        guard let gl = g.layer else { return nil }
        if let current = slot.group, current.owner === g {
            slot.owner = l
            return current
        }
        var chosen: LoomGlassTier?
        if g.blends {
            chosen = g.tiers.first
        } else {
            let f = l.convert(l.bounds, to: gl)
            let gap = g.spacing + 0.5
            for tier in g.tiers where !tier.members.contains(where: { !$0.placed.isNull && $0.placed.insetBy(dx: -gap, dy: -gap).intersects(f) }) {
                chosen = tier
                break
            }
            if chosen == nil, g.tiers.count >= Renderer.glassTierLimit { return nil }
            if glassOccluded(l, frame: f, in: gl, tiers: g.tiers) { return nil }
        }
        if chosen == nil { chosen = makeGlassTier(g) }
        guard let tier = chosen else { return nil }
        if let old = slot.group {
            leaveGlassGroup(slot, from: old)
        } else {
            if let hl = slot.layer { (hostView?.layer as? LoomRootLayer)?.pinned.remove(ObjectIdentifier(hl)) }
            slot.standaloneHost?.removeFromSuperview()
            slot.layer?.removeFromSuperlayer()
        }
        tier.group.add(slot.glass)
        tier.members.append(slot)
        slot.group = tier
        slot.placed = .null
        slot.placedLayers = []
        slot.owner = l
        return tier
    }

    func placeGlassMember(_ m: LoomHostedGlassSlot, in tier: LoomGlassTier) {
        if tier.owner?.blends == true {
            placeBlendingGlassMember(m, in: tier)
            return
        }
        guard let f = glassGroupFrame(m, in: tier), f != m.placed else { return }
        m.placed = f
        m.placedLayers = tier.group.place(m.glass, frame: f, transition: nil)
    }

    private func placeBlendingGlassMember(_ member: LoomHostedGlassSlot, in tier: LoomGlassTier) {
        guard let frame = glassGroupFrame(member, in: tier),
              let layer = member.owner, let group = tier.owner?.layer else { return }
        defer { member.refreshPlacement = false }
        if frame == member.placed {
            if member.refreshPlacement {
                let heldFrame = member.pendingPlacement?.heldFrame ?? frame
                member.placedLayers = tier.group.place(member.glass, frame: heldFrame, transition: nil)
            }
            return
        }
        let joining = member.placed.isNull
        var heldFrame = member.pendingPlacement?.heldFrame ?? member.placed
        member.pendingPlacement?.work.cancel()
        member.pendingPlacement = nil
        member.placed = frame
        if layer.superlayer === group, layer.animationKeys()?.isEmpty != false {
            member.placedLayers = tier.group.place(member.glass, frame: frame, transition: nil)
            return
        }
        let clock = glassPlacementClock
        let now = clock()
        guard let placement = blendingGlassMotion(from: layer, to: group, joining: joining, now: now) else {
            member.placedLayers = tier.group.place(member.glass, frame: frame, transition: nil)
            return
        }
        let motion = placement.motion
        if joining {
            heldFrame = placement.initialFrame
            member.placedLayers = tier.group.place(member.glass, frame: placement.initialFrame, transition: nil)
            guard placement.initialFrame != frame else { return }
        }
        guard motion.start > now else {
            member.placedLayers = tier.group.place(member.glass, frame: frame, transition: motion.transition(at: now))
            return
        }
        if !joining, let ghost = member.placedLayers.first, let presentation = ghost.presentation() {
            let visible = LoomGlassPlacementGeometry.frame(presentation)
            if visible != LoomGlassPlacementGeometry.frame(ghost) {
                heldFrame = visible
                member.placedLayers = tier.group.place(member.glass, frame: visible, transition: nil)
            }
        }
        let key = placement.key
        let work = DispatchWorkItem { [weak member, weak tier, weak source = placement.layer] in
            guard let member, let tier, member.group === tier, member.placed == frame else { return }
            member.pendingPlacement = nil
            let transition: LoomGlassTransition?
            if let source, let layer = member.owner, LoomGlassPlacementMotion.hasUnitLayerSpeed(from: layer),
               let animation = source.animation(forKey: key), motion.matches(animation) {
                transition = motion.transition(at: clock())
            } else {
                transition = nil
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            member.placedLayers = tier.group.place(member.glass, frame: frame, transition: transition)
            CATransaction.commit()
        }
        member.pendingPlacement = (work, heldFrame, heldGlassPressAnchors(from: layer, to: group, now: now))
        scheduleGlassPlacement(max(0, motion.start - clock()), work)
    }

    private func blendingGlassRole(_ e: Element) -> LoomBlendingGlassRole {
        let s = e.style
        let glass = LoomSurfaceValues.field(s.backdrop, "material")?.text == "glass"
        let clipsGlass = glass && LoomSurfaceValues.field(s.backdrop, "clip")?.isTruthy == true
        let drawnCornersClip = LoomCornerRadii(s.corners, fallback: s.cornerRadius)?.drawn == true
        let keyframes = s.keyframes?.values
        let hasMotionKeyframes = keyframes.map { tracks in
            tracks["opacity"] != nil || tracks["scale"] != nil || tracks["scaleX"] != nil ||
                tracks["scaleY"] != nil || tracks["rotation"] != nil || tracks["x"] != nil || tracks["y"] != nil
        } ?? false
        let hasBackgroundKeyframes = s.keyframes?.colors["background"] != nil
        let hasBlurKeyframes = keyframes?["blur"] != nil
        let hasShadowKeyframes = keyframes?["shadowOpacity"] != nil
        let declaresBackground: Bool
        if let document = (hostView as? LoomView)?.runtime.document,
           document.nodes.indices.contains(Int(e.node)) {
            let node = document.nodes[Int(e.node)]
            declaresBackground = node.prop(.background) != nil || node.prop(.hoverColor) != nil || node.prop(.pressColor) != nil
        } else {
            declaresBackground = false
        }
        let isBlocked = s.hidden || s.clip || drawnCornersClip || clipsGlass ||
            s.mask != .null || s.maskContent || s.shader != .null ||
            s.opacity < 1 || hasMotionKeyframes ||
            s.scale != 1 || s.scaleX != 1 || s.scaleY != 1 || s.rotation != 0 ||
            s.rotation3D != .null || s.transform != .null || s.anchor != .null || s.cube != .null ||
            declaresBackground || s.background != nil || s.hoverColor != nil || s.pressColor != nil || hasBackgroundKeyframes ||
            s.gradient != .null || (!glass && s.backdrop != .null) || s.blur != 0 || hasBlurKeyframes || !s.blend.isEmpty ||
            s.borderWidth != 0 || s.borderSides != .null || s.dash != .null || s.stroke != .null ||
            s.shadow != 0 || s.shadowStyle != .null || hasShadowKeyframes ||
            s.rasterize != .null || s.particles != .null || s.replicate != .null || !s.pathData.isEmpty ||
            s.aboveNatives || s.belowNatives || raised[ObjectIdentifier(e)] != nil || lowered[ObjectIdentifier(e)] != nil || scrollRaised[ObjectIdentifier(e)] != nil || lifted === e ||
            s.physics != .null || s.body != .null ||
            e.kind.isScroll || e.kind == .list || e.kind == .hlist || s.pager || e.kind == .particles
        let paintsBetweenMembers: Bool
        switch e.kind {
        case .rect, .circle, .divider, .image, .svg: paintsBetweenMembers = true
        default: paintsBetweenMembers = false
        }
        return LoomBlendingGlassRole(isBoundary: s.glassGroup >= 0, isBlocked: isBlocked,
                                    hasGlass: glass, isInteractive: LoomGlassTouch.isInteractive(e), paintsBetweenMembers: paintsBetweenMembers)
    }

    func nearestBlendingGlassGroup(_ e: Element) -> LoomHostedGlassGroupSlot? {
        var parent = e.parent
        while let element = parent {
            if element.style.glassGroup >= 0 {
                guard let group = (element.renderObject as? LoomLayer)?.surface?.glassGroup, group.blends else { return nil }
                return group
            }
            parent = element.parent
        }
        return nil
    }

    func observeBlendingGlassChange(_ e: Element, structureChanged: Bool = false) {
        guard blendingGlassGroupCount > 0, composer == nil else { return }
        let cached = blendingGlassContexts.object(forKey: e)
        if cached == nil, isPlainGlassGroupLeaf(e) { return }
        let previous = cached.flatMap { $0.group?.membershipWalks == $0.walk ? $0 : nil }
        let group = nearestBlendingGlassGroup(e)
        if previous?.group !== group { previous?.group?.membershipDirty = true }
        guard let group, !group.membershipDirty else { return }
        if structureChanged || previous?.group !== group {
            group.membershipDirty = true
            return
        }
        let role = blendingGlassRole(e)
        if previous?.role != role || (e.dirty.contains(.children) && !role.isBoundary) {
            group.membershipDirty = true
        }
    }

    func detachFromBlendingGlassTree(_ e: Element) {
        guard blendingGlassGroupCount > 0 else { return }
        if let previous = blendingGlassContexts.object(forKey: e) {
            if previous.group?.membershipWalks == previous.walk { previous.group?.membershipDirty = true }
            blendingGlassContexts.removeObject(forKey: e)
        }
    }

    private func isPlainGlassGroupLeaf(_ e: Element) -> Bool {
        !e.kind.isTransparent && e.children.isEmpty && e.style.backdrop == .null && e.style.glassGroup < 0
    }

    private func reconcileBlendingGlass(_ group: LoomHostedGlassGroupSlot) {
        group.membershipDirty = false
        guard let layer = group.layer, let owner = layer.owner, owner.renderObject === layer else { return }
        var ordered: [LoomHostedGlassSlot] = []
        if composer == nil {
            group.beginMembershipWalk()
            func visit(_ e: Element, blocked: Bool) {
                if isPlainGlassGroupLeaf(e) {
                    blendingGlassContexts.removeObject(forKey: e)
                    return
                }
                let role = blendingGlassRole(e)
                blendingGlassContexts.setObject(LoomBlendingGlassContext(group: group, role: role), forKey: e)
                guard e.rendered || e.kind.isTransparent, !e.style.hidden else { return }
                let layer = e.renderObject as? LoomLayer
                let member = !blocked && !role.isBlocked && role.hasGlass && layer?.owner === e ? layer?.surface?.hostedGlass : nil
                if let member { ordered.append(member) }
                if role.isBoundary { return }
                let blocksChildren = blocked || role.isBlocked || role.isInteractive || role.paintsBetweenMembers || (role.hasGlass && member == nil)
                for child in e.children { visit(child, blocked: blocksChildren) }
            }
            for child in owner.children { visit(child, blocked: false) }
        }

        if let tier = group.tiers.first {
            let reached = Set(ordered.map(ObjectIdentifier.init))
            for member in tier.members where !reached.contains(ObjectIdentifier(member)) {
                leaveGlassGroup(member, from: tier)
                if let layer = member.owner as? LoomLayer, let element = layer.owner, element.renderObject === layer {
                    applyGlass(layer, element)
                }
            }
        }
        for member in ordered {
            if let layer = member.owner as? LoomLayer { _ = joinGlassGroup(member, group, owner: layer) }
        }
        if let tier = group.tiers.first { orderBlendingGlass(tier, ordered.filter { $0.group === tier }) }
    }

    private func orderBlendingGlass(_ tier: LoomGlassTier, _ ordered: [LoomHostedGlassSlot]) {
        guard !tier.members.elementsEqual(ordered, by: { $0 === $1 }) else { return }
        guard tier.group.setOrder((ordered + tier.retiring).map(\.glass)) else {
            tier.owner?.membershipDirty = true
            return
        }
        tier.members = ordered
    }

    func replaceBlendingGlass(_ old: LoomHostedGlassSlot, with member: LoomHostedGlassSlot, in tier: LoomGlassTier) {
        let ordered = tier.members.map { $0 === old ? member : $0 }
        let pressed = old.pressTransform
        leaveGlassGroup(old, from: tier)
        recycleHostedGlass(old)
        tier.group.add(member.glass)
        tier.members.append(member)
        member.group = tier
        if let pressed {
            member.pressTransform = pressed
            tier.group.press(member.glass, transform: pressed, spring: nil)
        }
        orderBlendingGlass(tier, ordered)
    }

    func retireBlendingGlass(_ member: LoomHostedGlassSlot, element: Element, root: Element) {
        guard let tier = member.group, tier.owner?.blends == true, !member.placed.isNull,
              LoomSurfaceValues.field(element.style.backdrop, "fadesOut")?.isTruthy == true,
              let fade = glassExitFade(element, root: root) else {
            recycleHostedGlass(member)
            return
        }
        member.pendingPlacement?.work.cancel()
        member.pendingPlacement = nil
        member.refreshPlacement = false
        tier.members.removeAll { $0 === member }
        tier.retiring.append(member)
        tier.owner?.membershipDirty = true
        member.owner = nil
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak member, weak tier] in
            guard let self, let member, let tier else { return }
            self.finishGlassRetirement(member, in: tier)
        }
        for layer in member.placedLayers {
            let animation = fade(layer.presentation()?.opacity ?? layer.opacity)
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: LoomGlassTier.retireKey)
        }
        CATransaction.commit()
    }

    func finishGlassRetirement(_ member: LoomHostedGlassSlot, in tier: LoomGlassTier) {
        guard let index = tier.retiring.firstIndex(where: { $0 === member }) else { return }
        tier.retiring.remove(at: index)
        for layer in member.placedLayers { layer.removeAnimation(forKey: LoomGlassTier.retireKey) }
        recycleHostedGlass(member)
    }

    private func glassExitFade(_ e: Element, root: Element) -> ((Float) -> CAAnimation)? {
        var current: Element? = e
        while let x = current {
            if let kind = Renderer.exitKind(x) {
                let motion = Renderer.motion(kind, owner: x)
                let curve = Renderer.sideCurve(kind)
                return { from in
                    Renderer.sideOpacity(from: from, to: 0, curve: curve, duration: motion.duration, timing: motion.timing)
                }
            }
            if x === root { break }
            current = x.parent
        }
        if let own = Renderer.ownFade(root) {
            return { from in own.animation(keyPath: "opacity", from: from, to: Float(0)) }
        }
        guard animation > 0 else { return nil }
        let duration = animation
        return { from in
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = 0
            fade.duration = duration
            return fade
        }
    }

    func placeGlassGroups(blendingOnly: Bool = false) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for group in liveGlassGroups.values where group.blends && group.membershipDirty {
            reconcileBlendingGlass(group)
            mountBlendingGlassTier(group.layer)
        }
        for (layer, slot, spec) in pendingBlendingGlass {
            if let element = layer.owner, element.renderObject === layer, layer.surface?.hostedGlass === slot {
                placeHostedGlass(slot, on: layer, element: element, spec: spec)
            }
        }
        pendingBlendingGlass.removeAll(keepingCapacity: true)
        for g in liveGlassGroups.values where !blendingOnly || g.blends {
            for tier in g.tiers {
                for m in tier.members { placeGlassMember(m, in: tier) }
                if tier.pendingSize != nil { settleGlassTierSize(tier) }
            }
        }
        CATransaction.commit()
    }

    func mountBlendingGlassTier(_ layer: LoomLayer?) {
        guard let layer, let group = layer.surface?.glassGroup, group.blends, let tier = group.tiers.first else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mountGlassTier(tier, at: 0, in: layer)
        CATransaction.commit()
    }

    func pressGlassGroups(_ layer: CALayer, scale: CGFloat, on: Bool) {
        let transform = on ? CATransform3DMakeScale(scale, scale, 1) : CATransform3DIdentity
        for group in liveGlassGroups.values {
            guard let groupLayer = group.layer, layer.isDescendant(of: groupLayer) else { continue }
            for tier in group.tiers {
                if group.blends {
                    Self.pressGlassMembers(of: layer, in: tier, transform: transform, spring: .pressScale)
                } else {
                    pressPlacedGlassMembers(of: layer, in: tier, group: groupLayer, scale: on ? scale : 1)
                }
            }
        }
    }

    private func pressPlacedGlassMembers(of layer: CALayer, in tier: LoomGlassTier, group: CALayer, scale: CGFloat) {
        for member in tier.members {
            guard let owner = member.owner, owner === layer || owner.isDescendant(of: layer),
                  member.placementPressScale != scale else { continue }
            let previous = member.placedLayers.map { ($0, ($0.presentation() ?? $0).bounds, ($0.presentation() ?? $0).position) }
            member.placementPressAnchor = layer.convert(CGPoint(x: layer.bounds.midX, y: layer.bounds.midY), to: group)
            member.placementPressScale = scale
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            placeGlassMember(member, in: tier)
            CATransaction.commit()
            for (ghost, bounds, position) in previous where member.placedLayers.contains(where: { $0 === ghost }) {
                Self.springGlassPlacement(ghost, "bounds", from: NSValue(rect: bounds), to: NSValue(rect: ghost.bounds))
                Self.springGlassPlacement(ghost, "position", from: NSValue(point: position), to: NSValue(point: ghost.position))
            }
        }
    }

    private static func springGlassPlacement(_ layer: CALayer, _ keyPath: String, from: NSValue, to: NSValue) {
        let animation = CASpringAnimation(keyPath: keyPath)
        animation.mass = 5
        animation.stiffness = 900
        animation.damping = 88
        animation.duration = animation.settlingDuration
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.speed = Float(animation.duration / 0.3)
        animation.fromValue = from
        animation.toValue = to
        layer.add(animation, forKey: glassPressKey + "." + keyPath)
    }

    private static func glassPressAnchor(of layer: CALayer, in group: CALayer) -> CGPoint? {
        guard let parent = layer.superlayer else { return nil }
        var position = layer.position
        if let owner = (layer as? LoomLayer)?.owner, !LoomGlassTouch.isInteractive(owner),
           let style = localTransform(owner, owner.style, pose: true) {
            position.x += style.m41
            position.y += style.m42
        }
        return parent.convert(position, to: group)
    }

    private func heldGlassPressAnchors(from member: CALayer, to group: CALayer, now: CFTimeInterval) -> [ObjectIdentifier: CGPoint] {
        var path: [(layer: CALayer, anchorDelta: CGPoint, originDelta: CGPoint)] = []
        var current: CALayer? = member
        while let layer = current, layer !== group {
            let model = LoomGlassPlacementGeometry(layer)
            var held = model
            for key in layer.animationKeys() ?? [] {
                guard let animation = layer.animation(forKey: key), let geometry = LoomGlassPlacementMotion.geometry(animation),
                      !geometry.isAdditive else { continue }
                let fresh = LoomGlassPlacementMotion.installationTime(of: animation).map { $0 >= (glassMotionPassStart ?? .infinity) } ?? false
                guard let motion = LoomGlassPlacementMotion(animation, geometry: geometry, on: layer, now: now, justInstalled: fresh) else { continue }
                held.sample(geometry, on: layer, startsLater: fresh || now <= motion.start)
            }
            path.append((layer, CGPoint(x: held.position.x - model.position.x, y: held.position.y - model.position.y),
                         CGPoint(x: held.origin.x - model.origin.x - (held.bounds.minX - model.bounds.minX),
                                 y: held.origin.y - model.origin.y - (held.bounds.minY - model.bounds.minY))))
            current = layer.superlayer
        }
        var anchors: [ObjectIdentifier: CGPoint] = [:]
        var delta = CGPoint.zero
        for entry in path.reversed() {
            if let element = (entry.layer as? LoomLayer)?.owner,
               element.style.pressScale != 1 || LoomGlassTouch.isInteractive(element),
               let anchor = Self.glassPressAnchor(of: entry.layer, in: group) {
                anchors[ObjectIdentifier(entry.layer)] = CGPoint(x: anchor.x + delta.x + entry.anchorDelta.x,
                                                                  y: anchor.y + delta.y + entry.anchorDelta.y)
            }
            delta.x += entry.originDelta.x
            delta.y += entry.originDelta.y
        }
        return anchors
    }

    static func pressGlassMembers(of layer: CALayer, in tier: LoomGlassTier, transform: CATransform3D, spring: LoomSpring?) {
        guard let group = tier.owner?.layer, let modelAnchor = glassPressAnchor(of: layer, in: group) else { return }
        let id = ObjectIdentifier(layer)
        let released = CATransform3DIsIdentity(transform)
        for member in tier.members where !member.placed.isNull {
            guard let owner = member.owner, owner === layer || owner.isDescendant(of: layer) else { continue }
            var target = transform
            if !released {
                let anchor: CGPoint
                let frame: CGRect
                if let pending = member.pendingPlacement {
                    guard let heldAnchor = pending.pressAnchors[id] else { continue }
                    anchor = heldAnchor
                    frame = pending.heldFrame
                } else {
                    anchor = modelAnchor
                    frame = member.placed
                }
                target.m41 += (target.m11 - 1) * (frame.midX - anchor.x)
                target.m42 += (target.m22 - 1) * (frame.midY - anchor.y)
            }
            guard !CATransform3DEqualToTransform(member.pressTransform ?? CATransform3DIdentity, target) else { continue }
            member.pressTransform = released ? nil : target
            tier.group.press(member.glass, transform: target, spring: spring)
        }
    }
}

extension CALayer {
    func isDescendant(of ancestor: CALayer) -> Bool {
        var c = superlayer
        while let x = c {
            if x === ancestor { return true }
            c = x.superlayer
        }
        return false
    }
}
