import AppKit

final class LoomCardFlip {
    static let duration: Double = 0.4
    static let minimumScale: CGFloat = 0.9
    static let maximumShade: CGFloat = 0.55
    static let shadeColor = NSColor(red: 0, green: 0x3a / 255.0, blue: 0x80 / 255.0, alpha: 1).cgColor
    private static var key = 0

    static func continuousCorners(_ layer: CALayer) -> Bool {
        if #available(macOS 10.15, *) { return layer.cornerCurve == .continuous }
        return false
    }

    private final class Face: CALayer {
        override init() {
            super.init()
            edgeAntialiasingMask = []
        }
        override init(layer: Any) { super.init(layer: layer) }
        required init?(coder: NSCoder) { fatalError() }
        override func action(forKey event: String) -> CAAction? { NSNull() }
    }

    private weak var host: CALayer?
    private let container = Face()
    private let incoming = Face()
    private var savedFrame: CGRect = .zero
    private var savedIndex: UInt32 = 0
    private weak var savedSuperlayer: CALayer?

    static func snapshot(_ layer: CALayer) -> CGImage? {
        let bounds = layer.bounds
        let scale = max(1, layer.contentsScale)
        let width = Int((bounds.width * scale).rounded(.up)), height = Int((bounds.height * scale).rounded(.up))
        guard width > 0, height > 0,
              let ctx = LoomRasterSpace.context(width: width, height: height) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        if layer.contentsAreFlipped() || layer.isGeometryFlipped || layer.superlayer?.contentsAreFlipped() == true {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
        layer.render(in: ctx)
        return ctx.makeImage()
    }

    static func running(on layer: CALayer) -> LoomCardFlip? {
        objc_getAssociatedObject(layer, &key) as? LoomCardFlip
    }

    static func finish(on layer: CALayer) {
        running(on: layer)?.finish()
    }

    func containsHost(in parent: CALayer, frame: CGRect) -> Bool {
        container.superlayer === parent && savedFrame == frame
    }

    @discardableResult
    static func start(host: CALayer, from snapshot: CGImage, cornerRadius: CGFloat, continuousCorners: Bool) -> LoomCardFlip? {
        finish(on: host)
        guard let superlayer = host.superlayer, let index = superlayer.sublayers?.firstIndex(where: { $0 === host }) else { return nil }
        let flip = LoomCardFlip()
        flip.begin(host: host, superlayer: superlayer, index: UInt32(index), snapshot: snapshot, cornerRadius: cornerRadius, continuousCorners: continuousCorners)
        objc_setAssociatedObject(host, &key, flip, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return flip
    }

    private func face(_ bounds: CGRect, radius: CGFloat, continuous: Bool) -> (Face, Face) {
        let face = Face()
        face.frame = bounds
        face.isDoubleSided = false
        face.masksToBounds = true
        face.cornerRadius = radius
        if #available(macOS 10.15, *) { face.cornerCurve = .circular }
        let shade = Face()
        shade.frame = bounds
        shade.backgroundColor = LoomCardFlip.shadeColor
        shade.cornerRadius = radius
        if #available(macOS 10.15, *) { shade.cornerCurve = .continuous }
        shade.opacity = 0
        return (face, shade)
    }

    private func begin(host: CALayer, superlayer: CALayer, index: UInt32, snapshot: CGImage, cornerRadius: CGFloat, continuousCorners: Bool) {
        self.host = host
        savedSuperlayer = superlayer
        savedIndex = index
        savedFrame = host.frame
        let bounds = CGRect(origin: .zero, size: savedFrame.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.frame = savedFrame
        container.masksToBounds = false
        var perspective = CATransform3DIdentity
        perspective.m34 = -1.0 / 650.0
        container.sublayerTransform = perspective
        let (outgoing, outgoingShade) = face(bounds, radius: cornerRadius, continuous: continuousCorners)
        let image = Face()
        image.frame = bounds
        image.contents = snapshot
        image.contentsScale = host.contentsScale
        image.contentsGravity = .resize
        outgoing.addSublayer(image)
        outgoing.addSublayer(outgoingShade)
        let (_, incomingShade) = face(bounds, radius: cornerRadius, continuous: continuousCorners)
        incoming.frame = bounds
        incoming.isDoubleSided = false
        incoming.masksToBounds = true
        incoming.cornerRadius = cornerRadius
        if #available(macOS 10.15, *) { incoming.cornerCurve = .circular }
        superlayer.insertSublayer(container, at: index + 1)
        host.removeFromSuperlayer()
        host.frame = bounds
        incoming.addSublayer(host)
        incoming.addSublayer(incomingShade)
        container.addSublayer(outgoing)
        container.addSublayer(incoming)
        CATransaction.commit()

        let steps = 60
        let shades = (0 ... steps).map { NSNumber(value: Double(sin(CGFloat($0) / CGFloat(steps) * .pi) * LoomCardFlip.maximumShade)) }
        let scales = (0 ... steps).map { NSNumber(value: Double(1 - sin(CGFloat($0) / CGFloat(steps) * .pi) * (1 - LoomCardFlip.minimumScale))) }
        let timing = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.finish() }
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = scales
        scale.duration = LoomCardFlip.duration
        scale.timingFunction = timing
        container.add(scale, forKey: "flipScale")
        for (index, entry) in [(outgoing, outgoingShade), (incoming, incomingShade)].enumerated() {
            let shade = CAKeyframeAnimation(keyPath: "opacity")
            shade.values = shades
            shade.duration = LoomCardFlip.duration
            shade.timingFunction = timing
            entry.1.add(shade, forKey: "flipShade")
            let from: CGFloat = index == 0 ? 0 : -.pi
            let to: CGFloat = index == 0 ? .pi : 0
            entry.0.transform = CATransform3DMakeRotation(to, 0, 1, 0)
            let rotation = CABasicAnimation(keyPath: "transform.rotation.y")
            rotation.fromValue = NSNumber(value: Double(from))
            rotation.toValue = NSNumber(value: Double(to))
            rotation.duration = LoomCardFlip.duration
            rotation.timingFunction = timing
            entry.0.add(rotation, forKey: "flipRotation")
        }
        CATransaction.commit()
    }

    func finish() {
        guard let host = host else { container.removeFromSuperlayer(); return }
        self.host = nil
        objc_setAssociatedObject(host, &LoomCardFlip.key, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let moved = host.frame != CGRect(origin: .zero, size: savedFrame.size)
        let target = moved ? host.frame : savedFrame
        host.removeFromSuperlayer()
        if let superlayer = savedSuperlayer, container.superlayer === superlayer, let index = superlayer.sublayers?.firstIndex(where: { $0 === container }) {
            superlayer.insertSublayer(host, at: UInt32(index))
        } else {
            savedSuperlayer?.insertSublayer(host, at: min(savedIndex, UInt32(savedSuperlayer?.sublayers?.count ?? 0)))
        }
        host.frame = target
        container.removeFromSuperlayer()
        CATransaction.commit()
    }
}
