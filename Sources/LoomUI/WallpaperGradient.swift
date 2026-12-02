import AppKit
import LoomCore

struct LoomWallpaperPatternArgs {
    var size: CGSize?
    var tiled: Bool
    var blend: Bool
    var opacity: Float
    var fromBottom: Bool
}

final class LoomWallpaperLayer: CALayer {
    var colors: [[Float]] = []
    var phase: Int?
    var pixelSize: CGSize = .zero
    private(set) var patternName = ""
    private(set) var patternImage: CGImage?
    private var patternRequest: LoomImageRequest?
    private var patternGeneration = 0
    var patternArgs: LoomWallpaperPatternArgs?

    override init() {
        super.init()
        contentsGravity = .resize
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        patternRequest?.cancel()
    }

    override func action(forKey event: String) -> CAAction? { NSNull() }

    func sourcePattern(_ name: String, source: LoomImageSource, size: CGSize, scale: CGFloat) -> CGImage? {
        if name == patternName { return patternImage }
        dropPattern()
        patternName = name
        let generation = patternGeneration
        var synchronous = true
        let request = source.loadImage(name, size: size, scale: scale) { [weak self] image, _ in
            guard let self, self.patternGeneration == generation else { return }
            self.patternImage = image
            if !synchronous { self.redrawPattern() }
        }
        synchronous = false
        if patternGeneration == generation { patternRequest = request } else { request?.cancel() }
        return patternImage
    }

    func dropPattern() {
        guard !patternName.isEmpty || patternRequest != nil else { return }
        patternRequest?.cancel()
        patternRequest = nil
        patternName = ""
        patternImage = nil
        patternArgs = nil
        patternGeneration += 1
    }

    private func redrawPattern() {
        guard let args = patternArgs else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        LoomWallpaperBackground.applyPattern(self, image: patternImage, size: args.size ?? LoomWallpaperBackground.pointSize(patternImage, scale: contentsScale), tiled: args.tiled, blend: args.blend, opacity: args.opacity, fromBottom: args.fromBottom)
        CATransaction.commit()
    }
}

enum LoomWallpaperGradient {
    static let basePositions: [CGPoint] = [
        CGPoint(x: 0.80, y: 0.10),
        CGPoint(x: 0.60, y: 0.20),
        CGPoint(x: 0.35, y: 0.25),
        CGPoint(x: 0.25, y: 0.60),
        CGPoint(x: 0.20, y: 0.90),
        CGPoint(x: 0.40, y: 0.80),
        CGPoint(x: 0.65, y: 0.75),
        CGPoint(x: 0.75, y: 0.40),
    ]

    static func positions(_ phase: Int) -> [CGPoint] {
        let p = ((phase % 8) + 8) % 8
        return (0 ..< 4).map { basePositions[(2 * $0 + p) % 8] }
    }

    static func imageSize(_ size: CGSize) -> CGSize {
        var s = size
        if s.width > 16 { s = CGSize(width: 16, height: ceil(s.height * 16 / max(s.width, 1))) }
        if s.height > 16 { s = CGSize(width: ceil(s.width * 16 / max(s.height, 1)), height: 16) }
        return CGSize(width: floor(s.width), height: floor(s.height))
    }

    static let sRGB = LoomRasterSpace.sRGB

    static func rgb(_ color: CGColor) -> [Float] {
        let c = color.colorSpace?.name == CGColorSpace.sRGB ? color : (color.converted(to: sRGB, intent: .defaultIntent, options: nil) ?? color)
        let p = c.components ?? [0, 0, 0]
        if p.count >= 3 { return [Float(p[0]), Float(p[1]), Float(p[2])] }
        return [Float(p[0]), Float(p[0]), Float(p[0])]
    }

    private struct Key: Hashable {
        let width: Int
        let height: Int
        let colors: [[Float]]
        let from: Int
        let to: Int
        let duration: Double
    }

    private static var stills: [Key: CGImage] = [:]
    private static var morphs: [Key: [CGImage]] = [:]

    static func purgeImages() {
        stills.removeAll()
        morphs.removeAll()
    }

    static func still(size: CGSize, colors: [[Float]], phase: Int) -> CGImage? {
        let key = Key(width: Int(size.width), height: Int(size.height), colors: colors, from: phase, to: phase, duration: 0)
        if let hit = stills[key] { return hit }
        guard let made = image(size: size, colors: colors, positions: positions(phase)) else { return nil }
        if stills.count >= 16 { stills.removeAll() }
        stills[key] = made
        return made
    }

    static func morph(size: CGSize, colors: [[Float]], from: Int, to: Int, duration: Double) -> [CGImage] {
        let key = Key(width: Int(size.width), height: Int(size.height), colors: colors, from: from, to: to, duration: duration)
        if let hit = morphs[key] { return hit }
        let made = frames(size: size, colors: colors, from: from, to: to, duration: duration)
        if morphs.count >= 8 { morphs.removeAll() }
        morphs[key] = made
        return made
    }

    static func image(size: CGSize, colors: [[Float]], positions: [CGPoint]) -> CGImage? {
        let width = Int(max(1, size.width)), height = Int(max(1, size.height))
        guard let ctx = LoomRasterSpace.context(width: width, height: height), let data = ctx.data else { return nil }
        let count = min(colors.count, positions.count)
        var points = [Float](repeating: 0, count: count * 5)
        for i in 0 ..< count {
            points[i * 5] = Float(positions[i].x)
            points[i * 5 + 1] = Float(1.0 - positions[i].y)
            points[i * 5 + 2] = colors[i].count > 0 ? colors[i][0] : 0
            points[i * 5 + 3] = colors[i].count > 1 ? colors[i][1] : 0
            points[i * 5 + 4] = colors[i].count > 2 ? colors[i][2] : 0
        }
        points.withUnsafeBufferPointer { fill(data.assumingMemoryBound(to: UInt8.self), rowBytes: ctx.bytesPerRow, width: width, height: height, points: $0.baseAddress!, count: count) }
        return ctx.makeImage()
    }

    private static func fill(_ bytes: UnsafeMutablePointer<UInt8>, rowBytes: Int, width: Int, height: Int, points: UnsafePointer<Float>, count: Int) {
        var y = 0
        while y < height {
            let directPixelY = Float(y) / Float(height)
            let centerDistanceY = directPixelY - 0.5
            let centerDistanceY2 = centerDistanceY * centerDistanceY
            let line = bytes.advanced(by: rowBytes * y)
            var x = 0
            while x < width {
                let directPixelX = Float(x) / Float(width)
                let centerDistanceX = directPixelX - 0.5
                let centerDistance = sqrt(centerDistanceX * centerDistanceX + centerDistanceY2)
                let swirlFactor = 0.35 * centerDistance
                let theta = swirlFactor * swirlFactor * 0.8 * 8.0
                let sinTheta = sin(theta), cosTheta = cos(theta)
                let pixelX = max(0.0, min(1.0, 0.5 + centerDistanceX * cosTheta - centerDistanceY * sinTheta))
                let pixelY = max(0.0, min(1.0, 0.5 + centerDistanceX * sinTheta + centerDistanceY * cosTheta))
                var distanceSum: Float = 0, r: Float = 0, g: Float = 0, b: Float = 0
                var i = 0
                while i < count {
                    let c = points + i * 5
                    let dx = pixelX - c[0], dy = pixelY - c[1]
                    var distance = max(0.0, 0.92 - sqrt(dx * dx + dy * dy))
                    distance = distance * distance * distance
                    distanceSum += distance
                    r += distance * c[2]
                    g += distance * c[3]
                    b += distance * c[4]
                    i += 1
                }
                let p = line + x * 4
                p[0] = UInt8(min(b / distanceSum * 255.0, 255))
                p[1] = UInt8(min(g / distanceSum * 255.0, 255))
                p[2] = UInt8(min(r / distanceSum * 255.0, 255))
                p[3] = 0xff
                x += 1
            }
            y += 1
        }
    }

    static func curve(_ x: CGFloat) -> CGFloat {
        let x1: CGFloat = 0.23, y1: CGFloat = 1.0, x2: CGFloat = 0.32, y2: CGFloat = 1.0
        func a(_ a1: CGFloat, _ a2: CGFloat) -> CGFloat { 1.0 - 3.0 * a2 + 3.0 * a1 }
        func b(_ a1: CGFloat, _ a2: CGFloat) -> CGFloat { 3.0 * a2 - 6.0 * a1 }
        func c(_ a1: CGFloat) -> CGFloat { 3.0 * a1 }
        func bezier(_ t: CGFloat, _ a1: CGFloat, _ a2: CGFloat) -> CGFloat { ((a(a1, a2) * t + b(a1, a2)) * t + c(a1)) * t }
        func slope(_ t: CGFloat, _ a1: CGFloat, _ a2: CGFloat) -> CGFloat { 3.0 * a(a1, a2) * t * t + 2.0 * b(a1, a2) * t + c(a1) }
        var t = x
        for _ in 0 ..< 4 {
            let s = slope(t, x1, x2)
            if s == 0 { break }
            t -= (bezier(t, x1, x2) - x) / s
        }
        let value = bezier(t, y1, y2)
        return value >= 0.997 ? 1.0 : value
    }

    static func frames(size: CGSize, colors: [[Float]], from: Int, to: Int, duration: Double) -> [CGImage] {
        let start = positions(from), end = positions(to)
        let maxFrame = Int(duration * 30)
        guard maxFrame > 1 else { return [] }
        var images: [CGImage] = []
        images.reserveCapacity(maxFrame)
        var previousStep: CGFloat?
        for frameIndex in 0 ..< maxFrame {
            let t = curve(CGFloat(frameIndex) / CGFloat(maxFrame - 1))
            let globalStep = Int(t * CGFloat(maxFrame))
            let stepT = min(1, CGFloat(globalStep) / CGFloat(maxFrame - 1))
            if stepT == previousStep, let previous = images.last {
                images.append(previous)
                continue
            }
            let morphed = (0 ..< start.count).map { i in
                CGPoint(x: start[i].x * (1 - stepT) + end[i].x * stepT, y: start[i].y * (1 - stepT) + end[i].y * stepT)
            }
            if let image = image(size: size, colors: colors, positions: morphed) {
                images.append(image)
                previousStep = stepT
            }
        }
        return images
    }

    static func apply(_ layer: LoomWallpaperLayer, rgb: [[Float]], phase: Int, duration: Double) {
        let size = imageSize(layer.bounds.size)
        guard size.width > 0, size.height > 0 else { return }
        let sameColors = rgb == layer.colors
        let sameSize = size == layer.pixelSize
        if sameColors, sameSize, layer.phase == phase { return }
        if let previous = layer.phase, sameColors, sameSize, duration > 0.001 {
            let images = morph(size: size, colors: rgb, from: previous, to: phase, duration: duration)
            layer.phase = phase
            guard let last = images.last else { return }
            layer.contents = last
            let a = CAKeyframeAnimation(keyPath: "contents")
            a.values = images
            a.duration = duration
            a.calculationMode = .linear
            a.isRemovedOnCompletion = true
            layer.removeAnimation(forKey: "contents")
            layer.add(a, forKey: "contents")
            return
        }
        layer.colors = rgb
        layer.pixelSize = size
        layer.phase = phase
        layer.contents = still(size: size, colors: rgb, phase: phase)
    }
}

final class LoomWallpaperPart: CALayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomWallpaperLinear: CAGradientLayer {
    var key: [CGFloat] = []
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

extension LoomWallpaperLayer {
    var linear: LoomWallpaperLinear? { sublayers?.first(where: { $0 is LoomWallpaperLinear }) as? LoomWallpaperLinear }
    var tiles: [LoomWallpaperPart] { (sublayers ?? []).compactMap { $0 as? LoomWallpaperPart } }
}

enum LoomWallpaperBackground {
    static let stops = 9

    static func pointSize(_ image: CGImage?, scale: CGFloat) -> CGSize {
        guard let image else { return .zero }
        let s = max(1, scale)
        return CGSize(width: CGFloat(image.width) / s, height: CGFloat(image.height) / s)
    }

    static func setFrame(_ layer: CALayer, _ frame: CGRect, curve: LoomCurve?) {
        guard layer.frame != frame else { return }
        guard let curve, layer.bounds.width > 0, layer.bounds.height > 0 else {
            layer.frame = frame
            return
        }
        let presented = layer.animation(forKey: "position") != nil || layer.animation(forKey: "bounds") != nil ? (layer.presentation() ?? layer) : layer
        let position = presented.position
        let bounds = presented.bounds
        layer.frame = frame
        if position != layer.position { layer.add(curve.animation(keyPath: "position", from: NSValue(point: position)), forKey: "position") }
        if bounds.size != layer.bounds.size { layer.add(curve.animation(keyPath: "bounds", from: NSValue(rect: bounds)), forKey: "bounds") }
    }
    static let device = CGColorSpaceCreateDeviceRGB()

    static func linearColors(top: CGColor, bottom: CGColor) -> ([CGColor], [NSNumber]?) {
        guard let from = bottom.converted(to: device, intent: .defaultIntent, options: nil)?.components, from.count == 4,
              let to = top.converted(to: device, intent: .defaultIntent, options: nil)?.components, to.count == 4 else {
            return ([bottom, top], nil)
        }
        var colors: [CGColor] = []
        var locations: [NSNumber] = []
        for i in 0 ..< stops {
            let f = CGFloat(i) / CGFloat(stops - 1)
            var c = (0 ..< 4).map { from[$0] + (to[$0] - from[$0]) * f }
            guard let color = CGColor(colorSpace: device, components: &c) else { return ([bottom, top], nil) }
            colors.append(color)
            locations.append(NSNumber(value: Double(f)))
        }
        return (colors, locations)
    }

    static func points(size: CGSize, rotation: CGFloat) -> (CGPoint, CGPoint) {
        let angle = rotation * .pi / 180
        let x = size.width * sin(angle) / size.height
        let y = cos(angle)
        let length = x * x + y * y
        let dx = x / length / 2, dy = y / length / 2
        return (CGPoint(x: 0.5 - dx, y: 0.5 + dy), CGPoint(x: 0.5 + dx, y: 0.5 - dy))
    }

    static func applyLinear(_ layer: LoomWallpaperLayer, top: CGColor, bottom: CGColor, rotation: CGFloat, curve: LoomCurve? = nil) {
        let g: LoomWallpaperLinear
        if let existing = layer.linear {
            g = existing
        } else {
            g = LoomWallpaperLinear()
            layer.insertSublayer(g, at: 0)
        }
        setFrame(g, layer.bounds, curve: curve)
        let key = (top.components ?? []) + (bottom.components ?? []) + [rotation, layer.bounds.width, layer.bounds.height]
        guard key != g.key, layer.bounds.width > 0, layer.bounds.height > 0 else { return }
        g.key = key
        let (colors, locations) = linearColors(top: top, bottom: bottom)
        g.colors = colors
        g.locations = locations
        let (a, b) = points(size: layer.bounds.size, rotation: rotation)
        g.startPoint = a
        g.endPoint = b
    }

    static func tileRects(bounds: CGSize, image: CGSize, tiled: Bool) -> [CGRect] {
        let frame = CGSize(width: bounds.width, height: max(500, bounds.height))
        guard image.width > 0, image.height > 0, frame.width > 0 else { return [] }
        func fitted() -> CGSize {
            let s = min(frame.width / max(1, image.width), frame.height / max(1, image.height))
            return CGSize(width: floor(image.width * s), height: floor(image.height * s))
        }
        func filled() -> CGRect {
            let s = max(frame.width / max(1, image.width), frame.height / max(1, image.height))
            let size = CGSize(width: ceil(image.width * s), height: ceil(image.height * s))
            return CGRect(x: round((frame.width - size.width) / 2), y: round((frame.height - size.height) / 2), width: size.width, height: size.height)
        }
        let tile = fitted()
        guard tiled, tile.width > 0, tile.width < frame.width else { return [filled()] }
        var rects: [CGRect] = []
        var x: CGFloat = 0
        while x < frame.width, rects.count < 256 {
            rects.append(CGRect(x: x, y: (frame.height - tile.height) / 2, width: tile.width, height: tile.height))
            x += tile.width
        }
        return rects
    }

    static func applyPattern(_ layer: LoomWallpaperLayer, image: CGImage?, size: CGSize, tiled: Bool, blend: Bool, opacity: Float, fromBottom: Bool, curve: LoomCurve? = nil) {
        var parts = layer.tiles
        guard let image = image else {
            parts.forEach { $0.removeFromSuperlayer() }
            return
        }
        let height = layer.bounds.height
        let rects = tileRects(bounds: layer.bounds.size, image: size, tiled: tiled).map { r in
            fromBottom ? CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height) : r
        }
        while parts.count > rects.count { parts.removeLast().removeFromSuperlayer() }
        while parts.count < rects.count {
            let p = LoomWallpaperPart()
            p.contentsGravity = .resize
            layer.addSublayer(p)
            parts.append(p)
        }
        let filter: Any? = blend ? "softLightBlendMode" : nil
        for (p, r) in zip(parts, rects) {
            setFrame(p, r, curve: curve)
            if (p.contents as AnyObject?) !== image { p.contents = image }
            if (p.compositingFilter as? String) != (filter as? String) { p.compositingFilter = filter }
            if p.opacity != opacity { p.opacity = opacity }
        }
    }
}
