import AppKit
import LoomCore

struct LoomStoryRingModel: Equatable {
    static let basicColors: [CGColor] = [LoomTheme.rgb(0x34C76F), LoomTheme.rgb(0x3DA1FD)]
    static let closeColors: [CGColor] = [LoomTheme.rgb(0x7CD636), LoomTheme.rgb(0x26B470)]
    static let liveColors: [CGColor] = [LoomTheme.rgb(0xFF3777), LoomTheme.rgb(0xFF2D55)]
    static let seenLight: [CGColor] = [LoomTheme.rgb(0xD8D8E1), LoomTheme.rgb(0xD8D8E1)]

    var count = 0
    var unseen = 0
    var active = false
    var close = false
    var live = false
    var rounded = false
    var colors = LoomStoryRingModel.basicColors
    var closeColors = LoomStoryRingModel.closeColors
    var liveColors = LoomStoryRingModel.liveColors
    var seen = LoomStoryRingModel.seenLight
    var lineWidth: CGFloat = 2
    var seenWidth: CGFloat = 1
    var spacing: CGFloat = 1
    var loading = false
    var upload: Float?

    init() {}

    init(_ v: Value, theme: LoomTheme) {
        seen = LoomStoryRingModel.defaultSeen(theme)
        guard case let .record(r) = v else { return }
        if let x = r["count"]?.asDouble, x.isFinite { count = max(0, Int(x)) }
        if let x = r["unseen"]?.asDouble, x.isFinite { unseen = max(0, min(count, Int(x))) }
        active = r["active"].map { $0.isTruthy } ?? (unseen > 0)
        close = r["close"]?.isTruthy ?? false
        live = r["live"]?.isTruthy ?? false
        rounded = r["rounded"]?.isTruthy ?? false
        if let c = LoomStoryRingModel.colors(r["colors"], theme) { colors = c }
        if let c = LoomStoryRingModel.colors(r["closeColors"], theme) { closeColors = c }
        if let c = LoomStoryRingModel.colors(r["liveColors"], theme) { liveColors = c }
        if let c = LoomStoryRingModel.colors(r["seen"], theme) { seen = c }
        if let x = r["lineWidth"]?.asDouble, x.isFinite { lineWidth = max(0, CGFloat(x)) }
        if let x = r["seenWidth"]?.asDouble, x.isFinite { seenWidth = max(0, CGFloat(x)) }
        if let x = r["spacing"]?.asDouble, x.isFinite { spacing = max(0, min(1, CGFloat(x))) }
        loading = r["loading"]?.isTruthy ?? false
        if let x = r["upload"]?.asDouble, x.isFinite { upload = Float(x) }
    }

    static func defaultSeen(_ theme: LoomTheme) -> [CGColor] {
        guard theme.isDark else { return seenLight }
        let gray = theme.color(.token("secondary"), default: "secondary")
        let c = gray.copy(alpha: 0.5) ?? gray
        return [c, c]
    }

    static func colors(_ v: Value?, _ theme: LoomTheme) -> [CGColor]? {
        guard let v else { return nil }
        if let list = v.asList {
            let out = list.compactMap { ColorRef($0).flatMap(theme.colorOrNil) }
            return out.isEmpty ? nil : out
        }
        return ColorRef(v).flatMap(theme.colorOrNil).map { [$0, $0] }
    }

    var activeColors: [CGColor] {
        live ? liveColors : close ? closeColors : colors
    }

    var ringWidth: CGFloat {
        active ? lineWidth : seenWidth
    }

    var segmented: Bool {
        let gap = 3 * spacing
        return !live && count > 1 && gap >= 2 && count < 50 && !rounded
    }

    var showsProgress: Bool {
        loading || upload != nil
    }

    var progressColors: [CGColor] {
        if upload != nil { return colors }
        if active { return close ? LoomStoryRingModel.closeColors : LoomStoryRingModel.basicColors }
        return seen
    }

    var progressWidth: CGFloat {
        upload != nil || active ? lineWidth : seenWidth
    }

    var progressValue: Float? {
        upload.map { max(0.028, min(1, $0)) }
    }

    var drawing: LoomStoryRingModel {
        var d = self
        d.loading = false
        d.upload = nil
        return d
    }

    static func gradient(_ colors: [CGColor]) -> CGGradient? {
        guard !colors.isEmpty else { return nil }
        let space = CGColorSpaceCreateDeviceRGB()
        if colors.count == 2 {
            var locations: [CGFloat] = [0, 1]
            return CGGradient(colorsSpace: space, colors: colors as CFArray, locations: &locations)
        }
        return CGGradient(colorsSpace: space, colors: (colors.count == 1 ? [colors[0], colors[0]] : colors) as CFArray, locations: nil)
    }

    func segments(size: CGSize) -> (seen: CGPath, unseen: CGPath)? {
        guard segmented else { return nil }
        let lineWidth = ringWidth
        let gap = 3 * spacing
        let diameter = size.width
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        let radius = (diameter - lineWidth) * 0.5
        guard radius > 0 else { return nil }
        let angularSpacing = gap / radius
        let circleLength = CGFloat.pi * 2 * radius
        let segmentLength = (circleLength - gap * CGFloat(count)) / CGFloat(count)
        let segmentAngle = segmentLength / radius
        guard segmentLength >= 1 else { return nil }
        func arcs(_ range: Range<Int>) -> CGPath {
            let path = CGMutablePath()
            for i in range {
                let start = CGFloat(i) * (angularSpacing + segmentAngle) - CGFloat.pi * 0.5 + angularSpacing * 0.5
                path.move(to: CGPoint(x: center.x + cos(start) * radius, y: center.y + sin(start) * radius))
                path.addArc(center: center, radius: radius, startAngle: start, endAngle: start + segmentAngle, clockwise: false)
            }
            return path
        }
        return (arcs(0 ..< count - unseen), arcs(count - unseen ..< count))
    }

    func outline(size: CGSize) -> CGPath {
        let lineWidth = ringWidth
        let diameter = size.width
        let rect = CGRect(origin: CGPoint(x: size.width * 0.5 - diameter * 0.5, y: size.height * 0.5 - diameter * 0.5), size: size).insetBy(dx: lineWidth * 0.5, dy: lineWidth * 0.5)
        if rounded {
            let corner = min(floor(diameter * 0.33), min(rect.width, rect.height) / 2)
            return CGPath(roundedRect: rect, cornerWidth: max(0, corner), cornerHeight: max(0, corner), transform: nil)
        }
        return CGPath(ellipseIn: rect, transform: nil)
    }

    func draw(in ctx: CGContext, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let lineWidth = ringWidth
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        let start = CGPoint(x: 0, y: 0), end = CGPoint(x: 0, y: size.height)
        if let parts = segments(size: size) {
            let passes: [(CGPath, [CGColor])] = [
                (parts.seen, seen),
                (parts.unseen, activeColors),
            ] + (unseen > 0 ? [(parts.seen, activeColors.map { $0.copy(alpha: 1 - spacing) ?? $0 })] : [])
            for (path, colors) in passes where !path.isEmpty {
                ctx.saveGState()
                ctx.addPath(path)
                ctx.replacePathWithStrokedPath()
                ctx.clip()
                if let g = LoomStoryRingModel.gradient(colors) {
                    ctx.drawLinearGradient(g, start: start, end: end, options: [])
                }
                ctx.restoreGState()
            }
            return
        }
        ctx.saveGState()
        ctx.addPath(outline(size: size))
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        if let g = LoomStoryRingModel.gradient(live || active ? activeColors : seen) {
            ctx.drawLinearGradient(g, start: start, end: end, options: [])
        }
        ctx.restoreGState()
    }
}

private final class StoryRingDrawLayer: CALayer {
    var model = LoomStoryRingModel()

    override init() {
        super.init()
        anchorPoint = .zero
        needsDisplayOnBoundsChange = true
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func action(forKey event: String) -> CAAction? { NSNull() }

    override func draw(in ctx: CGContext) {
        if !contentsAreFlipped() {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        model.draw(in: ctx, size: bounds.size)
    }
}

private final class StoryRingQuietShape: CAShapeLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

private final class StoryRingQuietReplicator: CAReplicatorLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

private final class StoryRingQuietGradient: CAGradientLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

private final class StoryRingProgressLayer: CALayer {
    enum Value: Equatable {
        case indefinite
        case progress(Float)
    }

    struct Params: Equatable {
        var size: CGSize
        var lineWidth: CGFloat
        var radius: CGFloat
        var value: Value
    }

    private(set) var params: Params?
    let upload = StoryRingQuietShape()
    let dash = StoryRingQuietShape()
    let replicator = StoryRingQuietReplicator()

    override init() {
        super.init()
        anchorPoint = .zero
        upload.fillColor = nil
        upload.strokeColor = NSColor.white.cgColor
        upload.lineCap = .round
        dash.fillColor = nil
        dash.strokeColor = NSColor.white.cgColor
        dash.lineCap = .round
        dash.lineJoin = .round
        dash.strokeEnd = 0.0333
        let count = 1.0 / dash.strokeEnd
        let angle = (2.0 * Double.pi) / Double(count)
        replicator.addSublayer(dash)
        replicator.instanceCount = Int(count)
        replicator.instanceTransform = CATransform3DMakeRotation(CGFloat(angle), 0, 0, 1)
        replicator.transform = CATransform3DMakeRotation(-.pi / 2, 0, 0, 1)
        replicator.instanceDelay = 0.025
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func action(forKey event: String) -> CAAction? { NSNull() }

    func reset() {
        params = nil
        dash.path = nil
        upload.path = nil
    }

    func update(_ next: Params, animated: Bool) {
        guard next != params else {
            ensureAnimations(animated: false)
            return
        }
        if params?.size != next.size || params?.radius != next.radius {
            reset()
        }
        params = next
        dash.lineWidth = next.lineWidth
        upload.lineWidth = next.lineWidth
        let bounds = CGRect(origin: .zero, size: next.size)
        let circle = CGRect(x: (next.size.width - next.radius * 2) * 0.5, y: (next.size.height - next.radius * 2) * 0.5, width: next.radius * 2, height: next.radius * 2)
        if upload.path == nil {
            upload.path = CGPath(ellipseIn: circle, transform: nil)
            upload.frame = bounds
        }
        if dash.path == nil {
            dash.path = CGPath(ellipseIn: circle, transform: nil)
            replicator.frame = bounds
            dash.frame = bounds
        }
        ensureAnimations(animated: animated)
    }

    func ensureAnimations(animated: Bool) {
        guard let params else { return }
        switch params.value {
        case let .progress(value):
            if replicator.superlayer != nil { replicator.removeFromSuperlayer() }
            if upload.superlayer == nil { addSublayer(upload) }
            let target = CGFloat(value)
            if upload.strokeEnd != target {
                if animated {
                    let a = CABasicAnimation(keyPath: "strokeEnd")
                    a.fromValue = upload.presentation()?.strokeEnd ?? upload.strokeEnd
                    a.toValue = target
                    a.duration = 0.3
                    a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    upload.add(a, forKey: "strokeEnd")
                }
                upload.strokeEnd = target
            }
            if upload.animation(forKey: "rotation") == nil {
                let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
                rotation.duration = 2
                rotation.fromValue = NSNumber(value: Float(0))
                rotation.toValue = NSNumber(value: Float(Double.pi * 2))
                rotation.repeatCount = .infinity
                rotation.timingFunction = CAMediaTimingFunction(name: .linear)
                upload.add(rotation, forKey: "rotation")
            }
        case .indefinite:
            if upload.superlayer != nil { upload.removeFromSuperlayer() }
            if replicator.superlayer == nil { addSublayer(replicator) }
            if replicator.animation(forKey: "rotation") == nil {
                let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
                rotation.duration = 4
                rotation.fromValue = NSNumber(value: -Double.pi / 2)
                rotation.toValue = NSNumber(value: -Double.pi / 2 + Double.pi * 2)
                rotation.repeatCount = .infinity
                rotation.timingFunction = CAMediaTimingFunction(name: .linear)
                replicator.add(rotation, forKey: "rotation")
            }
            if dash.animation(forKey: "dash") == nil {
                let animation = CAKeyframeAnimation(keyPath: "strokeStart")
                animation.keyTimes = [0, 0.45, 0.55, 1]
                animation.values = [dash.strokeStart, dash.strokeEnd, dash.strokeEnd, dash.strokeStart]
                animation.timingFunction = CAMediaTimingFunction(name: .linear)
                animation.duration = 2.5
                animation.repeatCount = .infinity
                dash.add(animation, forKey: "dash")
            }
        }
    }
}

final class StoryRingLayer: LoomLayer {
    private let ring = StoryRingDrawLayer()
    private var colorLayer: StoryRingQuietGradient?
    private var progress: StoryRingProgressLayer?
    private(set) var model: LoomStoryRingModel?
    private(set) var draws = 0

    override func commonInit() {
        super.commonInit()
        masksToBounds = false
        addSublayer(ring)
    }

    var showsProgress: Bool { colorLayer != nil }

    var ringLayer: CALayer { ring }

    func reset() {
        model = nil
        ring.model = LoomStoryRingModel()
        ring.contents = nil
        ring.opacity = 1
        ring.removeAllAnimations()
        colorLayer?.removeFromSuperlayer()
        colorLayer = nil
        progress = nil
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        apply(LoomStoryRingModel(e.style.storyRing, theme: theme))
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        if let model, ring.frame.size != bounds.size {
            layoutRing(model, animated: false)
        }
    }

    func apply(_ next: LoomStoryRingModel) {
        let animated = model != nil
        let previous = model
        model = next
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if previous?.drawing != next.drawing || ring.frame.size != bounds.size {
            ring.model = next.drawing
            if ring.frame != bounds { ring.frame = bounds }
            ring.contentsScale = contentsScale
            ring.setNeedsDisplay()
            draws += 1
        }
        layoutRing(next, animated: animated && previous?.upload != nil && next.upload != nil && previous?.upload != next.upload && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if previous?.showsProgress != next.showsProgress {
            fade(next.showsProgress, animated: animated)
        }
        CATransaction.commit()
    }

    private func layoutRing(_ m: LoomStoryRingModel, animated: Bool) {
        if ring.frame != bounds {
            ring.frame = bounds
            ring.setNeedsDisplay()
        }
        guard m.showsProgress else { return }
        let colorLayer: StoryRingQuietGradient
        if let current = self.colorLayer {
            colorLayer = current
        } else {
            colorLayer = StoryRingQuietGradient()
            colorLayer.anchorPoint = .zero
            colorLayer.opacity = 0
            self.colorLayer = colorLayer
            addSublayer(colorLayer)
        }
        colorLayer.colors = m.progressColors
        colorLayer.startPoint = CGPoint(x: 0, y: 0)
        colorLayer.endPoint = CGPoint(x: 0, y: 1)
        let size = CGSize(width: bounds.width, height: bounds.width)
        colorLayer.frame = CGRect(origin: .zero, size: size)
        let progress: StoryRingProgressLayer
        if let current = self.progress {
            progress = current
        } else {
            progress = StoryRingProgressLayer()
            self.progress = progress
            colorLayer.mask = progress
        }
        progress.frame = CGRect(origin: .zero, size: size)
        let radius = (size.width - m.lineWidth) * 0.5
        progress.update(.init(size: size, lineWidth: m.progressWidth, radius: radius, value: m.progressValue.map { .progress($0) } ?? .indefinite), animated: animated)
    }

    private func fade(_ shows: Bool, animated: Bool) {
        let ringTarget: Float = shows ? 0 : 1
        animateOpacity(ring, to: ringTarget, animated: animated)
        if shows {
            if let colorLayer { animateOpacity(colorLayer, to: 1, animated: animated) }
        } else if let colorLayer {
            self.colorLayer = nil
            self.progress = nil
            if animated {
                animateOpacity(colorLayer, to: 0, animated: true) { [weak colorLayer] in
                    colorLayer?.removeFromSuperlayer()
                }
            } else {
                colorLayer.removeFromSuperlayer()
            }
        }
    }

    private func animateOpacity(_ layer: CALayer, to value: Float, animated: Bool, completion: (() -> Void)? = nil) {
        let from = layer.presentation()?.opacity ?? layer.opacity
        layer.opacity = value
        guard animated, from != value else {
            completion?()
            return
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = value
        a.duration = 0.2
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(a, forKey: "storyRingOpacity")
        CATransaction.commit()
    }
}
