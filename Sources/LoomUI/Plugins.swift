import AppKit
import LoomCore

public protocol LoomViewPlugin: AnyObject {
    func didRender(_ view: LoomView)
    func transform(for element: Element) -> CATransform3D?
    func mouseDown(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool
    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool
    func scrollWheel(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool
    func detach(_ view: LoomView)
    func keyDown(_ view: LoomView, event: NSEvent) -> Bool
    func keyUp(_ view: LoomView, event: NSEvent) -> Bool
    func didScroll(_ view: LoomView, _ scroll: Element)
    func hitTransform(for element: Element) -> CATransform3D?
    func contentTransform(for element: Element) -> CGAffineTransform?
    var needs: LoomPluginNeeds { get }
    var transformOrder: Int { get }
    var ownsPose: Bool { get }
    var renderOrder: Int { get }
}

public struct LoomPluginNeeds: OptionSet {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let transforms = LoomPluginNeeds(rawValue: 1)
    public static let hitMapping = LoomPluginNeeds(rawValue: 2)
}

extension LoomViewPlugin {
    public func scrollWheel(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool { false }
    public func keyDown(_ view: LoomView, event: NSEvent) -> Bool { false }
    public func keyUp(_ view: LoomView, event: NSEvent) -> Bool { false }
    public func didScroll(_ view: LoomView, _ scroll: Element) {}
    public func hitTransform(for element: Element) -> CATransform3D? { nil }
    public func contentTransform(for element: Element) -> CGAffineTransform? { nil }
    public var needs: LoomPluginNeeds { [] }
    public var transformOrder: Int { 100 }
    public var ownsPose: Bool { false }
    public var renderOrder: Int { 100 }
}

public enum LoomPlugins {
    public typealias Factory = (LoomView, Document) -> LoomViewPlugin?

    public private(set) static var factories: [Factory] = []

    public static func register(_ factory: @escaping Factory) {
        factories.append(factory)
    }

    public static func keyName(_ event: NSEvent) -> String {
        switch event.keyCode {
        case 123: return "left"
        case 124: return "right"
        case 125: return "down"
        case 126: return "up"
        case 49: return "space"
        case 36, 76: return "return"
        case 53: return "escape"
        case 48: return "tab"
        case 51: return "delete"
        default: return (event.charactersIgnoringModifiers ?? "").lowercased()
        }
    }
}

extension LoomView {
    public func plugin<T: LoomViewPlugin>(_ type: T.Type) -> T? {
        for p in plugins { if let t = p as? T { return t } }
        return nil
    }

    public func element(withId id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { e in
            if found == nil, e.style.id == id { found = e }
        }
        return found
    }

    public var contentLayer: CALayer { content }

    public func interactiveElement(at p: CGPoint) -> Element? {
        hit(runtime.root, p) { self.isInteractive($0) }?.0
    }

    func attachPlugins() {
        if !plugins.isEmpty {
            for p in plugins { p.detach(self) }
            plugins = []
            composer?.stop()
            composer = nil
            renderer.composer = nil
            hitTransforms = false
        }
        guard !LoomPlugins.factories.isEmpty else { return }
        let document = runtime.document
        for f in LoomPlugins.factories {
            if let p = f(self, document) { plugins.append(p) }
        }
        if plugins.count > 1, plugins.contains(where: { $0.renderOrder != 100 }) {
            plugins = plugins.enumerated().sorted { ($0.element.renderOrder, $0.offset) < ($1.element.renderOrder, $1.offset) }.map(\.element)
        }
        let transformers = plugins.filter { $0.needs.contains(.transforms) }.sorted { $0.transformOrder < $1.transformOrder }
        let hitters = plugins.filter { $0.needs.contains(.hitMapping) }.sorted { $0.transformOrder < $1.transformOrder }
        guard !transformers.isEmpty || !hitters.isEmpty else { return }
        let c = LoomTransformComposer(view: self, transformers: transformers, hitters: hitters)
        composer = c
        renderer.composer = transformers.isEmpty ? nil : c
        hitTransforms = !hitters.isEmpty
    }

    public func composedTransform(_ e: Element, from plugin: LoomViewPlugin, _ t: CATransform3D) -> CATransform3D {
        composer?.compose(e, from: plugin, t) ?? t
    }

    public func pluginMovedLayers() {
        syncNativesAfterPluginMove()
    }

    public func pluginHasHostedViews(in root: Element) -> Bool {
        func belongs(_ element: Element) -> Bool {
            var ancestor: Element? = element
            while let current = ancestor {
                if current === root { return true }
                ancestor = current.parent
            }
            return false
        }
        return renderer.controls.values.contains(where: belongs)
            || renderer.sprites.values.contains(where: belongs)
            || renderer.scrolls.values.contains(where: belongs)
    }

    public func takeTouchedPanels3D() -> [Element] {
        guard !renderer.touchedPanels.isEmpty else { return [] }
        defer { renderer.touchedPanels.removeAll() }
        return renderer.touchedPanels
    }

    public var composesExtras: Bool {
        guard let c = composer else { return false }
        return c.tweenCount > 0 || c.transformers.count > 1
    }

    public func hasLocalTransform(_ e: Element) -> Bool {
        Renderer.localTransform(e, e.style, pose: false) != nil
    }

    public func localTransform(_ e: Element) -> CATransform3D {
        Renderer.localTransform(e, e.style, pose: true) ?? CATransform3DIdentity
    }

    public func refreshTransform(_ e: Element) {
        guard let l = e.renderObject as? CALayer else { return }
        let t = composer?.transform(e, e.style, curve: nil) ?? localTransform(e)
        LoomView.notePose(e, !CATransform3DIsIdentity(t))
        if !CATransform3DEqualToTransform(l.transform, t) { l.transform = t }
    }

    static func untransform(_ p: CGPoint, _ t: CATransform3D, _ frame: CGRect) -> CGPoint {
        if t.m14 == 0 && t.m24 == 0 && t.m44 == 1 {
            let det = t.m11 * t.m22 - t.m12 * t.m21
            guard det != 0, det.isFinite else { return p }
            let vx = p.x - frame.midX - t.m41, vy = p.y - frame.midY - t.m42
            let ux = (vx * t.m22 - vy * t.m21) / det
            let uy = (vy * t.m11 - vx * t.m12) / det
            return CGPoint(x: frame.midX + ux, y: frame.midY + uy)
        }
        let sx = p.x - frame.midX, sy = p.y - frame.midY
        let a = t.m11 - sx * t.m14, b = t.m21 - sx * t.m24, c = sx * t.m44 - t.m41
        let d = t.m12 - sy * t.m14, e = t.m22 - sy * t.m24, f = sy * t.m44 - t.m42
        let det = a * e - b * d
        let outside = CGPoint(x: -CGFloat.greatestFiniteMagnitude, y: -CGFloat.greatestFiniteMagnitude)
        guard det != 0, det.isFinite else { return outside }
        let x = (c * e - b * f) / det, y = (a * f - c * d) / det
        guard x * t.m14 + y * t.m24 + t.m44 > 0, x.isFinite, y.isFinite else { return outside }
        return CGPoint(x: frame.midX + x, y: frame.midY + y)
    }
}
