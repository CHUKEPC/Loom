import AppKit
import Accelerate
import LoomCore

public struct LoomHSV: Equatable {
    public var hue: CGFloat
    public var saturation: CGFloat
    public var brightness: CGFloat

    public init(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        self.hue = hue
        self.saturation = saturation
        self.brightness = brightness
    }

    public init?(hex: String) {
        guard let rgb = LoomHSV.rgb(hex) else { return nil }
        let color = NSColor(deviceRed: CGFloat((rgb >> 16) & 0xff) / 255, green: CGFloat((rgb >> 8) & 0xff) / 255, blue: CGFloat(rgb & 0xff) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &v, alpha: nil)
        self.init(hue: h, saturation: s, brightness: v)
    }

    public var rgb: (red: CGFloat, green: CGFloat, blue: CGFloat) {
        let v = brightness, s = saturation
        guard s > 0 else { return (v, v, v) }
        var h = hue * 6
        if h >= 6 { h = 0 }
        let i = Int(h), f = h - CGFloat(i)
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        switch i {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }

    public var cgColor: CGColor {
        let c = rgb
        return CGColor.loomSRGB(red: c.red, green: c.green, blue: c.blue, alpha: 1)
    }

    public var hex: String {
        let c = rgb
        return loomFormatRGBHex(red: c.red, green: c.green, blue: c.blue)
    }

    static func rgb(_ s: String) -> UInt32? {
        var body = Substring(s)
        if body.hasPrefix("#") { body = body.dropFirst() }
        guard body.count >= 6 else { return nil }
        return UInt32(body.prefix(6), radix: 16)
    }
}

final class LoomColorPickerControl: LoomNativeControl {
    let picker = LoomColorPickerView()
    private let changed: (Value) -> Void
    private var applied: UInt32?

    var view: NSView { picker }

    init(_ element: Element, changed: @escaping (Value) -> Void) {
        self.changed = changed
        picker.onChange = { [weak self] hex in self?.changed(.string(hex)) }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let label = element.style.accessibilityLabel
        if label != (picker.accessibilityLabel() ?? "") { picker.setAccessibilityLabel(label.isEmpty ? nil : label) }
        guard let hex = element.style.markers.asString, let rgb = LoomHSV.rgb(hex), rgb != applied, let hsv = LoomHSV(hex: hex) else { return }
        applied = rgb
        if rgb != LoomHSV.rgb(picker.hsv.hex) || !picker.configured { picker.hsv = hsv }
        picker.configured = true
    }
}

public final class LoomColorPickerView: NSView {
    private enum Part { case color, brightness }

    static let inset: CGFloat = 42
    static let knobSide: CGFloat = 45
    static let pointerSize = CGSize(width: 12, height: 42)

    public var hsv = LoomHSV(hue: 0, saturation: 1, brightness: 1) {
        didSet {
            guard hsv != oldValue else { return }
            if hsv.brightness != oldValue.brightness { dirty.insert(.plane) }
            if hsv.hue != oldValue.hue || hsv.saturation != oldValue.saturation { dirty.insert(.bar) }
            dirty.insert(.knob)
            needsDisplay = true
        }
    }
    public var onChange: ((String) -> Void)?
    var configured = false

    private struct Dirty: OptionSet {
        let rawValue: Int
        static let plane = Dirty(rawValue: 1)
        static let bar = Dirty(rawValue: 2)
        static let knob = Dirty(rawValue: 4)
        static let all: Dirty = [.plane, .bar, .knob]
    }

    private struct DrawKey: Equatable {
        var size: CGSize
        var scale: CGFloat
        var space: CGColorSpace
    }

    private let plane = LoomColorPickerView.plainLayer()
    private let bar = LoomColorPickerView.plainLayer()
    private let knob = LoomColorPickerView.plainLayer()
    private let pointer = LoomColorPickerView.plainLayer()
    private var part: Part?
    private var lastEmitted = ""
    private var dirty: Dirty = .all
    private var drawn: DrawKey?

    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }

    public init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        let root = layer!
        root.actions = LoomColorPickerView.noActions
        for l in [plane, bar, knob, pointer] { root.addSublayer(l) }
        pointer.contentsGravity = .center
        pointer.edgeAntialiasingMask = []
    }

    required init?(coder: NSCoder) { fatalError() }

    public override func updateLayer() {
        flush()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsDisplay = true }
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    private var colorHeight: CGFloat { bounds.height - 40 }
    private var barFrame: CGRect { CGRect(x: LoomColorPickerView.inset, y: bounds.height - 40, width: bounds.width - LoomColorPickerView.inset * 2, height: 29) }

    func flush() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let key = DrawKey(size: bounds.size, scale: scale, space: LoomRasterSpace.of(window))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if key != drawn {
            drawn = key
            dirty = .all
            plane.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, colorHeight))
            bar.frame = barFrame
            for l in [plane, bar, knob, pointer] where l.contentsScale != key.scale { l.contentsScale = key.scale }
            pointer.contents = LoomColorPickerView.pointerImage(scale: key.scale, space: LoomColorPickerView.deviceSpace)
        }
        layer?.backgroundColor = NSColor(white: hsv.brightness, alpha: 1).cgColor
        if dirty.contains(.plane) { drawPlane(key) }
        if dirty.contains(.bar) { drawBar(key) }
        if dirty.contains(.knob) { drawKnob(key) }
        dirty = []
        placeKnobs(key.scale)
        CATransaction.commit()
    }

    private func knobOrigin() -> CGPoint {
        let size = bounds.size
        let side = LoomColorPickerView.knobSide
        let height = size.height - 40
        let x = -side / 2 + size.width * hsv.hue
        let y = -side / 2 + height * (1 - hsv.saturation)
        return CGPoint(x: max(0, min(x, size.width - side)), y: max(0, min(y, height - side)))
    }

    private func placeKnobs(_ s: CGFloat) {
        let size = bounds.size
        let o = knobOrigin()
        let side = LoomColorPickerView.knobSide
        knob.frame = CGRect(x: (o.x * s).rounded(.down) / s, y: (o.y * s).rounded(.down) / s, width: side + 1, height: side + 1)
        let p = LoomColorPickerView.pointerSize
        let inset = LoomColorPickerView.inset
        pointer.frame = CGRect(origin: CGPoint(x: inset - p.width / 2 + (size.width - inset * 2) * (1 - hsv.brightness), y: size.height - 46), size: p)
    }

    private func drawPlane(_ key: DrawKey) {
        guard let gradient = LoomColorPickerView.gradient(plane.bounds.size, scale: key.scale, space: key.space) else { plane.contents = nil; return }
        plane.contents = gradient.dimmed(1 - hsv.brightness, space: key.space)
    }

    private func drawBar(_ key: DrawKey) {
        let frame = barFrame
        guard frame.width > 0, frame.height > 0 else { bar.contents = nil; return }
        let hsv = self.hsv
        bar.contents = LoomColorPickerView.render(frame.size, scale: key.scale, space: key.space) { ctx, size in
            let bounds = CGRect(origin: .zero, size: size)
            let path = CGMutablePath()
            path.addRoundedRect(in: bounds, cornerWidth: bounds.height / 2, cornerHeight: bounds.height / 2)
            ctx.addPath(path)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillPath()
            let inner = CGMutablePath()
            let rect = bounds.insetBy(dx: 1, dy: 1)
            inner.addRoundedRect(in: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2)
            ctx.addPath(inner)
            ctx.clip()
            let color = LoomHSV(hue: hsv.hue, saturation: hsv.saturation, brightness: 1).cgColor
            var locations: [CGFloat] = [0, 1]
            if let gradient = CGGradient(colorsSpace: LoomColorPickerView.deviceSpace, colors: [color, NSColor.black.cgColor] as CFArray, locations: &locations) {
                ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: bounds.width, y: 0), options: [])
            }
        }
    }

    private func drawKnob(_ key: DrawKey) {
        let side = LoomColorPickerView.knobSide
        let s = key.scale
        let shadow = LoomColorPickerView.shadowImage(scale: s, space: LoomColorPickerView.deviceSpace)
        let color = hsv.cgColor
        let o = knobOrigin()
        let phase = CGPoint(x: o.x - (o.x * s).rounded(.down) / s, y: o.y - (o.y * s).rounded(.down) / s)
        knob.contents = LoomColorPickerView.render(CGSize(width: side + 1, height: side + 1), scale: s, space: key.space) { ctx, _ in
            ctx.translateBy(x: phase.x, y: phase.y)
            let bounds = CGRect(x: 0, y: 0, width: side, height: side)
            ctx.setBlendMode(.copy)
            ctx.setFillColor(NSColor.clear.cgColor)
            ctx.fill(bounds)
            if let shadow { ctx.draw(shadow, in: bounds) }
            ctx.setBlendMode(.normal)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: bounds.insetBy(dx: 3, dy: 3))
            ctx.setFillColor(color)
            ctx.fillEllipse(in: bounds.insetBy(dx: 4, dy: 4))
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        part = barFrame.contains(location) || pointer.frame.contains(location) ? .brightness : .color
        pick(location, clampX: false)
        emit(force: true)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard part != nil else { return }
        pick(convert(event.locationInWindow, from: nil), clampX: true)
        emit(force: false)
    }

    public override func mouseUp(with event: NSEvent) {
        guard part != nil else { return }
        emit(force: true)
        part = nil
    }

    private func pick(_ location: CGPoint, clampX: Bool) {
        var next = hsv
        switch part {
        case .color:
            let x = clampX ? min(max(location.x, 1), bounds.width) : location.x
            next.hue = max(0, min(1, x / bounds.width))
            next.saturation = max(0, min(1, 1 - location.y / colorHeight))
        case .brightness:
            let bar = barFrame
            next.brightness = max(0, min(1, 1 - (location.x - bar.minX) / bar.width))
        case nil:
            return
        }
        hsv = next
    }

    private func emit(force: Bool) {
        let hex = hsv.hex
        guard force || hex != lastEmitted else { return }
        lastEmitted = hex
        onChange?(hex)
    }

    static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "contents": NSNull(), "contentsScale": NSNull(), "opacity": NSNull(), "backgroundColor": NSNull(), "sublayers": NSNull(), "hidden": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]

    static func plainLayer() -> CALayer {
        let l = CALayer()
        l.actions = noActions
        l.anchorPoint = .zero
        return l
    }

    static let deviceSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    static func render(_ size: CGSize, scale: CGFloat, space: CGColorSpace, _ draw: (CGContext, CGSize) -> Void) -> CGImage? {
        let w = Int((size.width * scale).rounded(.up)), h = Int((size.height * scale).rounded(.up))
        guard w > 0, h > 0, w <= 8192, h <= 8192, let ctx = LoomRasterSpace.context(width: w, height: h, space: space) else { return nil }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        draw(ctx, size)
        return ctx.makeImage()
    }

    static func drawGradient(_ ctx: CGContext, _ size: CGSize) {
        let colors = [0xff0000, 0xffff00, 0x00ff00, 0x00ffff, 0x0000ff, 0xff00ff, 0xff0000].map { rgb($0, 1) }
        var locations: [CGFloat] = [0.0, 0.16667, 0.33333, 0.5, 0.66667, 0.83334, 1.0]
        if let gradient = CGGradient(colorsSpace: deviceSpace, colors: colors as CFArray, locations: &locations) {
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: 0), options: [])
        }
        var overlayLocations: [CGFloat] = [0, 1]
        if let overlay = CGGradient(colorsSpace: deviceSpace, colors: [rgb(0xffffff, 0), rgb(0xffffff, 1)] as CFArray, locations: &overlayLocations) {
            ctx.drawLinearGradient(overlay, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
    }

    static func rgb(_ v: UInt32, _ alpha: CGFloat) -> CGColor {
        NSColor(deviceRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: alpha).cgColor
    }

    private struct GradientKey: Hashable {
        var width: CGFloat
        var height: CGFloat
        var scale: CGFloat
        var space: ObjectIdentifier
    }

    private static var gradients: [(GradientKey, PlaneBitmap)] = []

    static func gradient(_ size: CGSize, scale: CGFloat, space: CGColorSpace) -> PlaneBitmap? {
        let key = GradientKey(width: size.width, height: size.height, scale: scale, space: ObjectIdentifier(space))
        if let hit = gradients.first(where: { $0.0 == key }) { return hit.1 }
        guard let bitmap = PlaneBitmap(size, scale: scale, space: space) else { return nil }
        if gradients.count >= 4 { gradients.removeFirst() }
        gradients.append((key, bitmap))
        return bitmap
    }

    private static var shadows: [CGFloat: CGImage] = [:]
    private static var pointers: [CGFloat: CGImage] = [:]

    static func shadowImage(scale: CGFloat, space: CGColorSpace) -> CGImage? {
        if let hit = shadows[scale] { return hit }
        let image = render(CGSize(width: knobSide, height: knobSide), scale: scale, space: space) { ctx, size in
            ctx.setBlendMode(.clear)
            ctx.setFillColor(NSColor.clear.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            ctx.setBlendMode(.normal)
            ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 4.5, color: rgb(0x000000, 0.5))
            ctx.setFillColor(rgb(0x000000, 0.5))
            ctx.fillEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4))
        }
        shadows[scale] = image
        return image
    }

    static func pointerImage(scale: CGFloat, space: CGColorSpace) -> CGImage? {
        if let hit = pointers[scale] { return hit }
        let image = render(pointerSize, scale: scale, space: space) { ctx, size in
            ctx.setBlendMode(.clear)
            ctx.setFillColor(NSColor.clear.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            ctx.setBlendMode(.normal)
            let lineWidth: CGFloat = 1
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(lineWidth)
            ctx.setLineCap(.round)
            let pointerHeight: CGFloat = 6
            ctx.move(to: CGPoint(x: lineWidth / 2, y: lineWidth / 2))
            ctx.addLine(to: CGPoint(x: size.width - lineWidth / 2, y: lineWidth / 2))
            ctx.addLine(to: CGPoint(x: size.width / 2, y: lineWidth / 2 + pointerHeight))
            ctx.closePath()
            ctx.drawPath(using: .fillStroke)
            ctx.move(to: CGPoint(x: lineWidth / 2, y: size.height - lineWidth / 2))
            ctx.addLine(to: CGPoint(x: size.width / 2, y: size.height - lineWidth / 2 - pointerHeight))
            ctx.addLine(to: CGPoint(x: size.width - lineWidth / 2, y: size.height - lineWidth / 2))
            ctx.closePath()
            ctx.drawPath(using: .fillStroke)
        }
        pointers[scale] = image
        return image
    }
}

final class PlaneBitmap {
    let width: Int
    let height: Int
    let rowBytes: Int
    let bytes: Data
    let image: CGImage

    init?(_ size: CGSize, scale: CGFloat, space: CGColorSpace) {
        let w = Int((size.width * scale).rounded(.up)), h = Int((size.height * scale).rounded(.up))
        guard w > 0, h > 0, w <= 8192, h <= 8192, let ctx = LoomRasterSpace.context(width: w, height: h, space: space), let data = ctx.data else { return nil }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        LoomColorPickerView.drawGradient(ctx, size)
        guard let image = ctx.makeImage() else { return nil }
        width = w
        height = h
        rowBytes = ctx.bytesPerRow
        bytes = Data(bytes: data, count: ctx.bytesPerRow * h)
        self.image = image
    }

    func dimmed(_ alpha: CGFloat, space: CGColorSpace) -> CGImage? {
        let ia = Int((max(0, min(1, alpha)) * 255).rounded())
        if ia == 0 { return image }
        let k = Int16(255 - ia)
        guard let ctx = LoomRasterSpace.context(width: width, height: height, space: space), let out = ctx.data else { return nil }
        let ok: Bool = bytes.withUnsafeBytes { src in
            var s = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: src.baseAddress!), height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: rowBytes)
            var d = vImage_Buffer(data: out, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: ctx.bytesPerRow)
            let matrix: [Int16] = [k, 0, 0, 0, 0, k, 0, 0, 0, 0, k, 0, 0, 0, 0, 255]
            let bias: [Int32] = [127, 127, 127, 127]
            return vImageMatrixMultiply_ARGB8888(&s, &d, matrix, 255, nil, bias, vImage_Flags(kvImageNoFlags)) == kvImageNoError
        }
        return ok ? ctx.makeImage() : nil
    }
}
