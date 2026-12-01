import AppKit
import LoomCore

final class LoomMaterialLayer: CALayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

struct LoomMaterialKey: Hashable {
    let material: Int
    let dark: Bool
    let reduced: Bool
    let inactive: Bool

    init(material: Int, dark: Bool, reduced: Bool = LoomMaterialTemplates.reduceTransparency(), inactive: Bool = false) {
        self.material = material
        self.dark = dark
        self.reduced = reduced
        self.inactive = inactive
    }

    func with(inactive: Bool) -> LoomMaterialKey {
        LoomMaterialKey(material: material, dark: dark, reduced: reduced, inactive: inactive)
    }
}

enum LoomMaterialTemplates {
    static let side: CGFloat = 64
    static let kept: Set<String> = ["gaussianBlur", "colorSaturate"]
    static var cache: [LoomMaterialKey: Data] = [:]
    static var fills: [LoomMaterialKey: CGColor] = [:]
    static var missing: Set<LoomMaterialKey> = []
    static var reduceTransparency: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }

    static let appearanceBasedRaw = 0
    static let lightRaw = 1
    static let darkRaw = 2
    static let ultraDarkRaw = 9
    static let menuRaw = NSVisualEffectView.Material.menu.rawValue

    static func material(_ name: String) -> NSVisualEffectView.Material? {
        switch name {
        case "window": return NSVisualEffectView.Material(rawValue: appearanceBasedRaw)
        case "light": return NSVisualEffectView.Material(rawValue: lightRaw)
        case "ultraDark": return NSVisualEffectView.Material(rawValue: ultraDarkRaw)
        case "dark": return NSVisualEffectView.Material(rawValue: darkRaw)
        case "hudWindow":
            if #available(macOS 10.14, *) { return .hudWindow }
            return nil
        case "titlebar": return .titlebar
        case "menu": return .menu
        default: return nil
        }
    }

    static func isFull(_ material: Int) -> Bool { material == lightRaw || material == ultraDarkRaw || material == darkRaw || material == menuRaw }

    static func data(_ key: LoomMaterialKey) -> Data? {
        if let d = cache[key] { return d }
        guard !key.reduced, !missing.contains(key) else { return nil }
        guard let data = capture(key) else {
            if missing.count >= 16 { missing.removeAll() }
            missing.insert(key)
            return nil
        }
        return data
    }

    static func fill(_ key: LoomMaterialKey) -> CGColor? {
        if let color = fills[key] { return color }
        guard let material = NSVisualEffectView.Material(rawValue: key.material) else { return nil }
        let rect = NSRect(x: 0, y: 0, width: side, height: side)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance.loom(dark: key.dark)
        let view = NSVisualEffectView(frame: rect)
        view.wantsLayer = true
        view.material = material
        view.blendingMode = .withinWindow
        view.state = key.inactive ? .inactive : .active
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        defer { window.contentView = nil }
        guard let layer = view.layer else { return nil }
        let space = LoomRasterSpace.sRGB
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: -side / 2, y: -side / 2)
        layer.render(in: ctx)
        let alpha = CGFloat(pixel[3]) / 255
        guard alpha > 0 else { return nil }
        let color = CGColor(colorSpace: space, components: [CGFloat(pixel[0]) / 255 / alpha, CGFloat(pixel[1]) / 255 / alpha, CGFloat(pixel[2]) / 255 / alpha, 1])
        if let color {
            if fills.count >= 16 { fills.removeAll() }
            fills[key] = color
        }
        return color
    }

    private static func capture(_ key: LoomMaterialKey) -> Data? {
        guard let material = NSVisualEffectView.Material(rawValue: key.material) else { return nil }
        let rect = NSRect(x: 0, y: 0, width: side, height: side)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance.loom(dark: key.dark)
        let view = NSVisualEffectView(frame: rect)
        view.wantsLayer = true
        view.material = material
        view.blendingMode = .withinWindow
        view.state = key.inactive ? .inactive : .active
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        defer { window.contentView = nil }
        if key.inactive {
            guard let group = view.layer?.sublayers?.first, let flat = group.sublayers?.filter({ type(of: $0) == CALayer.self }), !flat.isEmpty else { return nil }
            group.removeFromSuperlayer()
            group.autoresizingMask = []
            group.sublayers = flat
            for s in flat { s.autoresizingMask = [] }
            guard let data = try? NSKeyedArchiver.archivedData(withRootObject: group, requiringSecureCoding: false) else { return nil }
            if cache.count >= 16 { cache.removeAll() }
            cache[key] = data
            return data
        }
        guard let backdrop = find(view.layer) else { return nil }
        if isFull(key.material), let group = backdrop.superlayer {
            group.removeFromSuperlayer()
            group.autoresizingMask = []
            for s in group.sublayers ?? [] { s.autoresizingMask = [] }
            guard let data = try? NSKeyedArchiver.archivedData(withRootObject: group, requiringSecureCoding: false) else { return nil }
            if cache.count >= 16 { cache.removeAll() }
            cache[key] = data
            return data
        }
        backdrop.filters = (backdrop.filters as? [NSObject])?.filter { kept.contains(String(describing: $0)) }
        backdrop.backgroundColor = nil
        backdrop.isOpaque = false
        backdrop.autoresizingMask = []
        backdrop.sublayers = nil
        backdrop.mask = nil
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: backdrop, requiringSecureCoding: false) else { return nil }
        if cache.count >= 16 { cache.removeAll() }
        cache[key] = data
        return data
    }

    private static func find(_ l: CALayer?) -> CALayer? {
        guard let l = l else { return nil }
        if NSStringFromClass(type(of: l)) == "CABackdropLayer" { return l }
        for s in l.sublayers ?? [] { if let f = find(s) { return f } }
        return nil
    }

    static func captured(_ key: LoomMaterialKey) -> Bool {
        key.reduced ? fills[key] != nil : cache[key] != nil
    }

    static func clone(_ key: LoomMaterialKey) -> CALayer? {
        if let layer = cloneExact(key) { return layer }
        return key.inactive ? cloneExact(key.with(inactive: false)) : nil
    }

    private static func cloneExact(_ key: LoomMaterialKey) -> CALayer? {
        if key.reduced {
            guard let color = fill(key) else { return nil }
            let layer = LoomMaterialLayer()
            layer.backgroundColor = color
            layer.isOpaque = true
            return layer
        }
        guard let d = data(key) else { return nil }
        let u = try? NSKeyedUnarchiver(forReadingFrom: d)
        u?.requiresSecureCoding = false
        return u?.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? CALayer
    }
}

public enum LoomMaterialWarmup {
    public static func warm(_ name: String, dark: Bool) {
        guard let material = LoomMaterialTemplates.material(name) else { return }
        _ = LoomMaterialTemplates.data(LoomMaterialKey(material: material.rawValue, dark: dark))
    }
}

final class LoomMaterial {
    let root = LoomMaterialLayer()
    let tint = LoomMaterialLayer()
    private(set) var key: LoomMaterialKey?
    private(set) var backdrop: CALayer?
    var followsWindow = false
    var activeTint: CGColor?
    var inactiveTint: CGColor?
    private var size: CGSize = .zero
    private var radius: CGFloat = -1
    private var masks: (tint: LoomMaterialLayer, backdrop: LoomMaterialLayer)?
    private var host: LoomMaterialLayer?
    var scaledShapeMask = false

    init() {
        root.anchorPoint = .zero
        root.masksToBounds = true
        tint.anchorPoint = .zero
        root.addSublayer(tint)
    }

    private var full: Bool { key.map { $0.inactive || LoomMaterialTemplates.isFull($0.material) } ?? false }

    func configure(key: LoomMaterialKey, tint color: CGColor, inactiveTint flat: CGColor? = nil) {
        defer {
            let shown = key.inactive && LoomMaterialTemplates.captured(key) ? flat ?? color : color
            if tint.backgroundColor != shown { tint.backgroundColor = shown }
        }
        guard key != self.key else { return }
        self.key = key
        backdrop?.removeFromSuperlayer()
        backdrop = LoomMaterialTemplates.clone(key)
        if let b = backdrop {
            b.delegate = LoomActionlessDelegate.shared
            b.autoresizingMask = []
            b.anchorPoint = .zero
            b.frame = CGRect(origin: .zero, size: size)
            for s in full ? b.sublayers ?? [] : [] {
                s.delegate = LoomActionlessDelegate.shared
                s.anchorPoint = .zero
                s.frame = b.frame
            }
            (host ?? root).insertSublayer(b, at: 0)
        }
    }

    func setInactive(_ inactive: Bool) {
        guard followsWindow, let key, key.inactive != inactive else { return }
        let base = activeTint ?? tint.backgroundColor ?? LoomTheme.rgb(0, 0)
        configure(key: key.with(inactive: inactive), tint: base, inactiveTint: inactiveTint)
    }

    func layout(size: CGSize, radius: CGFloat, curve: LoomCurve?) {
        let r = max(0, min(radius, min(size.width, size.height) / 2))
        guard size != self.size || r != self.radius else { return }
        let animate = curve != nil && self.size != .zero
        self.size = size
        self.radius = r
        let rect = CGRect(origin: .zero, size: size)
        for l in [root, tint, backdrop, host, masks?.tint, masks?.backdrop].compactMap({ $0 }) + (full ? backdrop?.sublayers ?? [] : []) {
            if animate, let c = curve {
                l.add(c.animation(keyPath: "bounds", from: NSValue(rect: (l.presentation() ?? l).bounds)), forKey: "bounds")
            }
            l.frame = rect
        }
        if animate, let c = curve, root.cornerRadius != r {
            root.add(c.animation(keyPath: "cornerRadius", from: (root.presentation() ?? root).cornerRadius), forKey: "cornerRadius")
        }
        root.cornerRadius = r
    }

    func mask(_ image: CGImage?) {
        guard let image else {
            if masks != nil {
                tint.mask = nil
                host?.mask = nil
                masks = nil
            }
            if let h = host {
                if let b = backdrop { root.insertSublayer(b, at: 0) }
                h.removeFromSuperlayer()
                host = nil
            }
            return
        }
        let pair = masks ?? (LoomMaterialLayer(), LoomMaterialLayer())
        masks = pair
        let h: LoomMaterialLayer
        if let existing = host {
            h = existing
        } else {
            h = LoomMaterialLayer()
            h.anchorPoint = .zero
            h.frame = CGRect(origin: .zero, size: size)
            root.insertSublayer(h, below: tint)
            if let b = backdrop { h.addSublayer(b) }
            host = h
        }
        for m in [pair.tint, pair.backdrop] {
            if m.anchorPoint != .zero { m.anchorPoint = .zero }
            if m.bounds.size != size { m.frame = CGRect(origin: .zero, size: size) }
            if m.contentsGravity != .resizeAspect { m.contentsGravity = .resizeAspect }
            if (m.contents as AnyObject?) !== image { m.contents = image }
        }
        if tint.mask !== pair.tint { tint.mask = pair.tint }
        if h.mask !== pair.backdrop { h.mask = pair.backdrop }
    }

    func reset() {
        mask(nil)
        followsWindow = false
        activeTint = nil
        inactiveTint = nil
        scaledShapeMask = false
        if root.maskedCorners != LoomCornerRadii.all { root.maskedCorners = LoomCornerRadii.all }
        root.removeFromSuperlayer()
        root.removeAllAnimations()
        tint.removeAllAnimations()
        backdrop?.removeAllAnimations()
    }
}

enum LoomMaterialEdge {
    case template
    case material
    case layer

    init(_ backdrop: Value) {
        switch LoomSurfaceValues.field(backdrop, "edge")?.text {
        case "material": self = .material
        case "layer": self = .layer
        default: self = .template
        }
    }

    static func masksLayer(_ backdrop: Value) -> Bool {
        LoomMaterialEdge(backdrop) == .layer
    }
}

extension Renderer {
    func applyMaterial(_ l: LoomLayer, _ e: Element) {
        let v = e.style.backdrop
        guard let name = LoomSurfaceValues.field(v, "material")?.text, let material = LoomMaterialTemplates.material(name) else {
            if let m = l.surface?.material {
                recycleMaterial(m)
                l.surface?.material = nil
            }
            return
        }
        let dark: Bool
        switch LoomSurfaceValues.field(v, "appearance")?.text {
        case "dark": dark = true
        case "light": dark = false
        default: dark = theme.isDark
        }
        let follows = LoomSurfaceValues.field(v, "followsWindow")?.isTruthy == true
        let key = LoomMaterialKey(material: material.rawValue, dark: dark, inactive: follows && windowInactive)
        let surface = l.surfaceIfNeeded()
        let m: LoomMaterial
        if let existing = surface.material {
            m = existing
        } else if var list = materialPool[key], let reused = list.popLast() {
            materialPool[key] = list.isEmpty ? nil : list
            m = reused
            surface.material = m
        } else {
            m = LoomMaterial()
            surface.material = m
        }
        if m.root.superlayer !== l { l.insertSublayer(m.root, at: 0) }
        if m.followsWindow != follows {
            m.followsWindow = follows
            if follows { followingMaterials.add(m) } else { followingMaterials.remove(m) }
        }
        let tintValue = LoomSurfaceValues.field(v, "tint") ?? .null
        let tint: CGColor
        if tintValue == .null, LoomMaterialTemplates.isFull(material.rawValue) {
            tint = LoomTheme.rgb(0, 0)
        } else if let c = materialTint, c.value == tintValue, c.generation == themeGeneration {
            tint = c.color
        } else {
            tint = tintValue == .null ? LoomTheme.rgb(0, 0.2) : theme.color(ColorRef(tintValue), default: "clear")
            materialTint = (tintValue, themeGeneration, tint)
        }
        m.activeTint = tint
        m.inactiveTint = follows && tintValue == .null && !LoomMaterialTemplates.isFull(material.rawValue) ? LoomTheme.rgb(0, 0) : nil
        m.configure(key: key, tint: tint, inactiveTint: m.inactiveTint)
        m.root.loomCopyCornerCurve(from: l)
        let edge = LoomMaterialEdge(v)
        let corners = edge == .template ? LoomCornerRadii.all : l.modelMaskedCorners
        if m.root.maskedCorners != corners { m.root.maskedCorners = corners }
        m.layout(size: l.bounds.size, radius: edge == .template ? e.style.cornerRadius : l.modelCornerRadius, curve: l.animating ? l.curve : nil)
        m.mask(edge == .layer ? nil : Renderer.maskImage(e.style.mask, theme))
        if edge != .template, let shape = l.mask as? LoomPathLayer {
            if shape.contentsScale != l.contentsScale { shape.contentsScale = l.contentsScale }
            m.scaledShapeMask = true
        } else if m.scaledShapeMask {
            m.scaledShapeMask = false
            if let shape = l.mask as? LoomPathLayer, shape.contentsScale != 1 { shape.contentsScale = 1 }
        }
    }

    func setWindowInactive(_ inactive: Bool) {
        guard inactive != windowInactive else { return }
        windowInactive = inactive
        guard followingMaterials.count > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for m in followingMaterials.allObjects { m.setInactive(inactive) }
        CATransaction.commit()
    }

    func recycleMaterial(_ m: LoomMaterial) {
        followingMaterials.remove(m)
        m.reset()
        guard let key = m.key, (materialPool[key]?.count ?? 0) < 16 else { return }
        materialPool[key, default: []].append(m)
    }
}

extension LoomView {
    func syncWindowMaterials() {
        renderer.setWindowInactive(window.map { !($0.isKeyWindow || ($0.isMainWindow && NSApplication.shared.isActive) || !$0.canBecomeKey) } ?? false)
    }
}
