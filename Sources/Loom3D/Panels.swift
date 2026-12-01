import AppKit
import IOSurface
import Metal
import simd
import LoomCore
import LoomUI

struct PanelPlacement {
    var transform: CATransform3D
    var visible: Bool
    var depth: Float
    var behind: Bool
    var hittable: Bool
    var texture: Bool

    static let unreachable = CATransform3D(m11: 0, m12: 0, m13: 0, m14: 0, m21: 0, m22: 0, m23: 0, m24: 0, m31: 0, m32: 0, m33: 1, m34: 0, m41: 0, m42: 0, m43: 0, m44: 1)
}

extension LoomScenePlugin {
    static let defaultPointsPerUnit: Float = 100

    func panelMatrix(_ n: Node3D, frame f: CGRect) -> M4 {
        let w = Float(max(1, size.width)), h = Float(max(1, size.height))
        let units = n.panelWidth > 0 ? n.panelWidth / Float(max(1, f.width)) : 1 / LoomScenePlugin.defaultPointsPerUnit
        let local = M4(diagonal: F4(units, -units, units, 1))
        let px = Float(f.midX), py = Float(f.midY)
        let viewport = M4(columns: (F4(w / 2, 0, 0, 0), F4(0, -h / 2, 0, 0), F4(0, 0, 0.001, 0), F4(w / 2 - px, h / 2 - py, 0, 1)))
        return viewport * viewProj * n.world * local
    }

    static func caTransform(_ m: M4) -> CATransform3D {
        let c = m.columns
        return CATransform3D(
            m11: CGFloat(c.0.x), m12: CGFloat(c.0.y), m13: CGFloat(c.0.z), m14: CGFloat(c.0.w),
            m21: CGFloat(c.1.x), m22: CGFloat(c.1.y), m23: CGFloat(c.1.z), m24: CGFloat(c.1.w),
            m31: CGFloat(c.2.x), m32: CGFloat(c.2.y), m33: CGFloat(c.2.z), m34: CGFloat(c.2.w),
            m41: CGFloat(c.3.x), m42: CGFloat(c.3.y), m43: CGFloat(c.3.z), m44: CGFloat(c.3.w))
    }

    func panelOccluded(_ centre: F3, distance: Float) -> Bool {
        let d = centre - eye
        let l = simd_length(d)
        guard l > 1e-4 else { return false }
        guard let hit = scene.pick(origin: eye, direction: d / l) else { return false }
        return simd_length(hit.point - eye) < distance - 0.02
    }

    func placePanels() {
        guard let view, !scene.panels.isEmpty || !placements.isEmpty else { return }
        var next: [ObjectIdentifier: PanelPlacement] = [:]
        next.reserveCapacity(scene.panels.count)
        var order: [(Float, Element, PanelPlacement)] = []
        var anyBehind = false
        for n in scene.panels {
            guard let e = n.element else { continue }
            let f = e.frame
            guard f.width > 0, f.height > 0 else { continue }
            let units = n.panelWidth > 0 ? n.panelWidth / Float(f.width) : 1 / LoomScenePlugin.defaultPointsPerUnit
            let corners = viewProj * n.world
            var visible = n.visible && size.width > 0 && size.height > 0
            let hw = Float(f.width) / 2 * units, hh = Float(f.height) / 2 * units
            for (x, y) in [(-hw, -hh), (hw, -hh), (-hw, hh), (hw, hh)] where (corners * F4(x, y, 0, 1)).w <= 1e-3 { visible = false }
            let centre = n.worldPosition
            let depth = simd_length(centre - eye)
            let behind: Bool
            switch n.panelDepth {
            case 1: behind = false
            case 2: behind = true
            default: behind = visible && panelOccluded(centre, distance: depth)
            }
            if behind && visible && n.panelMode == 0 { anyBehind = true }
            let t = LoomScenePlugin.caTransform(panelMatrix(n, frame: f))
            let p = PanelPlacement(transform: t, visible: visible, depth: depth, behind: behind, hittable: visible && !behind, texture: n.panelMode == 1)
            next[ObjectIdentifier(e)] = p
            order.append((depth, e, p))
        }
        placements = next
        order.sort { $0.0 > $1.0 }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var front: CGFloat = 1, back: CGFloat = -1000
        var moved = false
        for (_, e, p) in order {
            guard let l = e.renderObject as? CALayer else { continue }
            let z: CGFloat
            if p.behind {
                z = back
                back += 1
            } else {
                z = front
                front += 1
            }
            if l.zPosition != z { l.zPosition = z }
            let hidden = !p.visible
            if l.isHidden != hidden { l.isHidden = hidden }
            let t = p.texture ? LoomScenePlugin.hiddenPanel : view.composedTransform(e, from: self, p.transform)
            if !CATransform3DEqualToTransform(l.transform, t) { l.transform = t; moved = true }
        }
        panelsBehind = anyBehind
        updateBackdrop()
        CATransaction.commit()
        if moved { view.pluginMovedLayers() }
    }

    func panelTarget(_ view: LoomView, at p: CGPoint) -> Element? {
        guard usesPanels, !placements.isEmpty, var e = view.interactiveElement(at: p) else { return nil }
        while let parent = e.parent {
            if e.style.panel3d != .null { return e }
            e = parent
        }
        return nil
    }

    func updateBackdrop() {
        guard let c = container, let host = c.renderObject as? CALayer else { return }
        guard panelsBehind, (config.background >> 24) & 255 > 0 else {
            backdrop?.removeFromSuperlayer()
            backdrop = nil
            return
        }
        let b = backdrop ?? CALayer()
        backdrop = b
        if b.superlayer !== host { host.addSublayer(b) }
        b.zPosition = -10000
        b.frame = host.bounds
        let bg = config.background
        b.backgroundColor = CGColor.loomSRGB(red: CGFloat(bg & 255) / 255, green: CGFloat((bg >> 8) & 255) / 255, blue: CGFloat((bg >> 16) & 255) / 255, alpha: CGFloat((bg >> 24) & 255) / 255)
    }
}

final class PanelTexture {
    var surfaces: [IOSurface] = []
    var textures: [MTLTexture] = []
    var current = -1
    var pixelWidth = 0
    var pixelHeight = 0
    var scale: CGFloat = 0
    var dirty = true
    var animateUntil: Double = 0
    var rasters = 0

    var bytes: Int { pixelWidth * pixelHeight * 4 * surfaces.count }

    func ensure(width: Int, height: Int, device: MTLDevice) -> Bool {
        guard (1...16_384).contains(width), (1...16_384).contains(height) else { return false }
        if width == pixelWidth && height == pixelHeight && surfaces.count == 2 { return true }
        surfaces = []
        textures = []
        current = -1
        pixelWidth = width
        pixelHeight = height
        dirty = true
        for _ in 0..<2 {
            let props: [IOSurfacePropertyKey: Any] = [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: UInt32(0x4247_5241)]
            guard let s = IOSurface(properties: props) else { return false }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
            d.usage = .shaderRead
            guard let t = device.makeTexture(descriptor: d, iosurface: s, plane: 0) else { return false }
            surfaces.append(s)
            textures.append(t)
        }
        return true
    }

    func raster(_ layer: CALayer, size: CGSize, presentation: Bool) {
        guard surfaces.count == 2 else { return }
        let next = (current + 1) % 2
        let s = surfaces[next]
        guard s.width == pixelWidth, s.height == pixelHeight, s.bytesPerElement == 4,
              s.bytesPerRow >= pixelWidth * 4, pixelHeight <= s.allocationSize / s.bytesPerRow,
              s.lock(options: [], seed: nil) == 0 else { return }
        defer { s.unlock(options: [], seed: nil) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: s.baseAddress, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: s.bytesPerRow, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        ctx.clear(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
        ctx.scaleBy(x: CGFloat(pixelWidth) / max(1, size.width), y: -CGFloat(pixelHeight) / max(1, size.height))
        let source = presentation ? (layer.presentation() ?? layer) : layer
        source.render(in: ctx)
        current = next
        rasters += 1
    }
}

extension LoomScenePlugin {
    static let panelAnimationSeconds = 0.45
    static let panelTextureCap: [LoomTrust: Int] = [.untrusted: 8 << 20, .user: 32 << 20, .app: 64 << 20]
    static let hiddenPanel = CATransform3DMakeScale(0, 0, 1)

    func markTouchedPanels(_ view: LoomView) {
        let touched = view.takeTouchedPanels3D()
        guard !touched.isEmpty, !panelTextures.isEmpty else { return }
        let now = CACurrentMediaTime()
        for e in touched {
            guard let t = panelTextures[ObjectIdentifier(e)] else { continue }
            t.dirty = true
            t.animateUntil = now + LoomScenePlugin.panelAnimationSeconds
        }
    }

    var panelAnimating: Bool {
        guard !panelTextures.isEmpty else { return false }
        let now = CACurrentMediaTime()
        return panelTextures.values.contains { $0.animateUntil > now }
    }

    func panelDraws(scale backing: CGFloat) -> [PanelDraw] {
        guard let r = renderer, let view else { return [] }
        let textured = scene.panels.filter { $0.panelMode == 1 && $0.visible }
        if textured.isEmpty {
            if !panelTextures.isEmpty { panelTextures.removeAll() }
            return []
        }
        var area: CGFloat = 0
        for n in textured { if let e = n.element { area += e.frame.width * e.frame.height } }
        let cap = CGFloat(LoomScenePlugin.panelTextureCap[view.trust] ?? (8 << 20))
        var s = backing.isFinite ? min(max(0.25, backing), 8) : 1
        if area * s * s * 8 > cap { s = max(0.25, (cap / max(1, area * 8)).squareRoot()) }
        let now = CACurrentMediaTime()
        var out: [PanelDraw] = []
        var live = Set<ObjectIdentifier>()
        for n in textured {
            guard let e = n.element, let l = e.renderObject as? CALayer, e.frame.width >= 1, e.frame.height >= 1 else { continue }
            let id = ObjectIdentifier(e)
            live.insert(id)
            let t = panelTextures[id] ?? PanelTexture()
            panelTextures[id] = t
            let width = (e.frame.width * s).rounded(.up), height = (e.frame.height * s).rounded(.up)
            guard width >= 1, width <= 16_384, height >= 1, height <= 16_384, width * height * 8 <= cap else { continue }
            let w = Int(width), h = Int(height)
            guard t.ensure(width: w, height: h, device: r.metal.device) else { continue }
            if t.dirty || t.current < 0 || t.animateUntil > now {
                t.raster(l, size: e.frame.size, presentation: !t.dirty || t.animateUntil > now)
                t.dirty = false
            }
            guard t.current >= 0 else { continue }
            let units = n.panelWidth > 0 ? n.panelWidth / Float(e.frame.width) : 1 / LoomScenePlugin.defaultPointsPerUnit
            var m = n.world
            m.columns.0 *= Float(e.frame.width) * units
            m.columns.1 *= Float(e.frame.height) * units
            let params = UInt32(n.material == 0 ? 0 : 1) | (n.castShadow ? 4 : 0) | (n.receiveShadow ? 8 : 0) | UInt32(n.roughness) << 8
            out.append(PanelDraw(instance: Instance3D(m: m, color: n.color, params: params), texture: t.textures[t.current]))
        }
        if live.count != panelTextures.count { panelTextures = panelTextures.filter { live.contains($0.key) } }
        return out
    }
}
