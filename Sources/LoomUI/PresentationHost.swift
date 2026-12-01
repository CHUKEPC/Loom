import AppKit
import LoomCore

public final class LoomPresentationHost: NSView {
    let foreground = CALayer()

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        foreground.frame = bounds
        foreground.zPosition = 1
        layer?.addSublayer(foreground)
    }

    public required init?(coder: NSCoder) { fatalError() }

    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }
    public override func updateLayer() {}
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
    public override func isAccessibilityElement() -> Bool { false }
}

final class LoomHostedPresentation {
    weak var element: Element?
    weak var host: LoomPresentationHost?
    weak var originalLayer: CALayer?
    var originalOffset: CGPoint = .zero

    init(element: Element, host: LoomPresentationHost) {
        self.element = element
        self.host = host
    }

    func originalFrame(in root: CALayer) -> CGRect? {
        guard let element, let originalLayer, Renderer.reaches(originalLayer, root) else { return nil }
        return originalLayer.convert(element.frame.offsetBy(dx: originalOffset.x, dy: originalOffset.y), to: root)
    }
}

extension LoomView {
    public func attachImagePlaceholder(_ layer: CALayer, to element: Element, clip options: LoomImageOptions) -> Bool {
        guard let image = element.renderObject as? ImageLayer, image.owner === element else { return false }
        image.sublayers?.first(where: { $0.name == ImageLayer.placeholderName })?.removeFromSuperlayer()
        if options.hasCorners {
            let mask = CAShapeLayer()
            mask.frame = layer.bounds
            mask.path = LoomCornerRadii(options).path(mask.bounds)
            layer.mask = mask
        }
        layer.name = ImageLayer.placeholderName
        image.addSublayer(layer)
        return true
    }

    public func setPresentationHosts(_ hosts: [(element: Element, host: LoomPresentationHost)]) {
        let previous = renderer.presentations
        var next: [ObjectIdentifier: LoomHostedPresentation] = [:]
        for (element, host) in hosts {
            let id = ObjectIdentifier(element)
            if let current = previous[id], current.element === element, current.host === host {
                next[id] = current
            } else {
                next[id] = LoomHostedPresentation(element: element, host: host)
            }
        }
        let changed = previous.values.filter { value in
            guard let element = value.element else { return false }
            return next[ObjectIdentifier(element)] !== value
        } + next.values.filter { value in
            guard let element = value.element else { return false }
            return previous[ObjectIdentifier(element)] !== value
        }
        renderer.presentations = next
        guard !changed.isEmpty else { return }
        renderer.presentationRoutesChanged = true
        LoomLayer.geometryGeneration &+= 1
        for value in changed {
            value.element?.forEachDescendant { $0.touched = true }
            var current = value.element
            while let element = current {
                element.touched = true
                current = element.parent
            }
        }
        updateForReorder(animation: 0, curve: nil)
    }

    public func unprojectedFrame(of element: Element) -> CGRect? {
        renderer.presentations[ObjectIdentifier(element)]?.originalFrame(in: renderer.root)
    }
}
