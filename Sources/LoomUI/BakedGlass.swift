import AppKit
import LoomCore

final class LoomBakedGlassLayer: CALayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

struct LoomBakedGlassKey: Hashable {
    let dark: Bool
    let fill: [CGFloat]
    let radius: CGFloat
    let scale: CGFloat
    let shadow: Bool
    let border: Bool
}

enum LoomBakedGlass {
    static let pad: CGFloat = 8
    static var cache: [LoomBakedGlassKey: CGImage] = [:]

    static func fill(_ spec: LoomGlassSpec, dark: Bool, card: CGColor) -> [CGFloat] {
        if dark && spec.tint == nil { return [0, 0, 0, ((0.12 + spec.tintAlpha * 0.6) * 255).rounded() / 255] }
        let base: [CGFloat] = dark ? [0.17, 0.17, 0.18] : [1, 1, 1]
        let tint = spec.tint ?? card.copy(alpha: spec.tintAlpha) ?? card
        let rgb = srgb(tint)
        let a = rgb[3]
        let mixed = (0..<3).map { base[$0] * (1 - a) + rgb[$0] * a }
        return (mixed + [dark ? 0.94 : 0.97]).map { ($0 * 255).rounded() / 255 }
    }

    private static func srgb(_ c: CGColor) -> [CGFloat] {
        let comps = (c.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil) ?? c).components ?? [1, 1, 1, 1]
        switch comps.count {
        case 2: return [comps[0], comps[0], comps[0], comps[1]]
        case 4: return comps
        default: return [1, 1, 1, 1]
        }
    }

    static func image(_ key: LoomBakedGlassKey) -> CGImage? {
        if let image = cache[key] { return image }
        let side = 2 * (pad + key.radius) + 1
        let px = Int((side * key.scale).rounded(.up))
        guard px > 0,
              let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: LoomRasterSpace.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: key.scale, y: key.scale)
        let rect = CGRect(x: pad, y: pad, width: side - 2 * pad, height: side - 2 * pad)
        let path = CGPath(roundedRect: rect, cornerWidth: key.radius, cornerHeight: key.radius, transform: nil)
        let fill = CGColor.loomSRGB(red: key.fill[0], green: key.fill[1], blue: key.fill[2], alpha: key.fill[3])
        if key.shadow {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 10, color: CGColor.loomSRGB(red: 0, green: 0, blue: 0, alpha: key.dark ? 0.32 : 0.13))
            ctx.addPath(path)
            ctx.setFillColor(fill)
            ctx.fillPath()
            ctx.restoreGState()
        }
        ctx.addPath(path)
        ctx.setFillColor(fill)
        ctx.fillPath()
        if key.border {
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            let inner = CGPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: max(0, key.radius - 0.5), cornerHeight: max(0, key.radius - 0.5), transform: nil)
            ctx.addPath(inner)
            ctx.setLineWidth(1)
            ctx.replacePathWithStrokedPath()
            ctx.clip()
            let top = CGColor.loomSRGB(red: 1, green: 1, blue: 1, alpha: key.dark ? 0.22 : 0.9)
            let bottom = CGColor.loomSRGB(red: 1, green: 1, blue: 1, alpha: key.dark ? 0.06 : 0.35)
            if let g = CGGradient(colorsSpace: LoomRasterSpace.sRGB, colors: [top, bottom] as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.minY), options: [])
            }
            ctx.restoreGState()
            ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: -0.25, dy: -0.25), cornerWidth: key.radius + 0.25, cornerHeight: key.radius + 0.25, transform: nil))
            ctx.setLineWidth(0.5)
            let rim: CGFloat = key.dark ? 1 : 0
            ctx.setStrokeColor(CGColor.loomSRGB(red: rim, green: rim, blue: rim, alpha: key.dark ? 0.08 : 0.05))
            ctx.strokePath()
        }
        guard let image = ctx.makeImage() else { return nil }
        if cache.count >= 64 { cache.removeAll() }
        cache[key] = image
        return image
    }
}

extension Renderer {
    static func bakesGlass(_ v: Value) -> Bool {
        LoomSurfaceValues.field(v, "look")?.text == "baked"
    }

    func applyBakedGlass(_ l: LoomLayer, _ e: Element, _ v: Value) {
        let spec = Renderer.glassSpec(v, e, theme: theme)
        let dark: Bool
        switch spec.appearance {
        case "dark": dark = true
        case "light": dark = false
        default: dark = theme.isDark
        }
        let size = l.bounds.size
        let radius = max(0, min(spec.radius, min(size.width, size.height) / 2)).rounded()
        let card = theme.color(ColorRef(.string("card")), default: "card")
        let key = LoomBakedGlassKey(dark: dark, fill: LoomBakedGlass.fill(spec, dark: dark, card: card), radius: radius, scale: scale, shadow: spec.shadow, border: spec.border)
        let surface = l.surfaceIfNeeded()
        let b: CALayer
        if let existing = surface.baked {
            b = existing
        } else {
            b = LoomBakedGlassLayer()
            b.anchorPoint = .zero
            surface.baked = b
        }
        if b.superlayer !== l || l.sublayers?.first !== b { l.insertSublayer(b, at: 0) }
        let frame = CGRect(origin: .zero, size: size).insetBy(dx: -LoomBakedGlass.pad, dy: -LoomBakedGlass.pad)
        if b.frame != frame { b.frame = frame }
        guard let image = LoomBakedGlass.image(key) else { return }
        if b.contents as CFTypeRef? !== image as CFTypeRef? {
            let side = 2 * (LoomBakedGlass.pad + radius) + 1
            let edge = (LoomBakedGlass.pad + radius) / side
            b.contents = image
            b.contentsScale = scale
            b.contentsCenter = CGRect(x: edge, y: edge, width: 1 / side, height: 1 / side)
        }
    }

    func dropBakedGlass(_ l: LoomLayer) {
        guard let b = l.surface?.baked else { return }
        b.removeFromSuperlayer()
        l.surface?.baked = nil
    }
}
