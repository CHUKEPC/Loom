import AppKit
import LoomCore

final class LoomActionlessDelegate: NSObject, CALayerDelegate {
    static let shared = LoomActionlessDelegate()

    func action(for layer: CALayer, forKey event: String) -> CAAction? {
        NSNull()
    }
}

@inline(__always)
func loomFloorPixels(_ value: CGFloat, scale: CGFloat) -> CGFloat {
    let s = max(1, scale)
    return (value * s).rounded(.down) / s
}

class LoomLayer: CALayer {
    private final var ownerLink: ElementLink?
    final var owner: Element? {
        get { ownerLink?.element }
        set { ownerLink = newValue?.link }
    }
    final var themeSlot: Int32 = -1
    final var themeBits: ThemeBits = []
    final var animating = false
    final var geometryOnly = false
    final var animatesFromModel = false
    final var surface: LoomSurface?
    final var curve: LoomCurve?
    final var colorCurve: LoomCurve?
    final var pixelSteps = false
    final var zIndexed = false
    final var keyframes: LoomKeyframes?
    weak var revealFlash: CALayer?
    var rasterSpace = LoomRasterSpace.sRGB
    var groupBackground: CGColor?
    var drawnBox: LoomDrawnBox?
    final var followStamps: [String: LoomFollowStamp] = [:]
    final var followHub: LoomFollowHub?
    var hosted: LoomHostedLayer?
    final private(set) var appliedGravity: CALayerContentsGravity?

    override var contentsGravity: CALayerContentsGravity {
        get { super.contentsGravity }
        set {
            super.contentsGravity = newValue
            appliedGravity = newValue
        }
    }
    var hostedKey: String?
    var hostedPlaying = false
    var hostedVisibleSince: CFTimeInterval = 0
    weak var hostedPlaybackAncestor: Element?
    var hostedRect = CGRect.null
    var hostedGeneration = -1
    weak var hostedScrollContent: CALayer?
    static var geometryGeneration = 0
    var hasEffectSublayers = false
    var mayMove = false
    var hasFilters = false
    var pressTransform: CATransform3D?
    private(set) var modelOpacity: Float = 1
    private(set) var modelCornerRadius: CGFloat = 0
    private(set) var modelShadowOpacity: Float = 0
    private(set) var modelMasksToBounds = false
    private(set) var modelHasMask = false
    private(set) var modelCornerContinuous = false
    private(set) var modelMaskedCorners: CACornerMask = LoomCornerRadii.all

    func setCornerCurve(continuous: Bool) {
        guard continuous != modelCornerContinuous else { return }
        modelCornerContinuous = continuous
        loomContinuousCorners = continuous
    }

    func setMaskedCorners(_ mask: CACornerMask) {
        guard mask != modelMaskedCorners else { return }
        modelMaskedCorners = mask
        maskedCorners = mask
    }

    override var mask: CALayer? {
        get { super.mask }
        set {
            if let old = animatedImageMask, old !== newValue { old.setOwnerFlip(false, on: self) }
            super.mask = newValue
            modelHasMask = newValue != nil
        }
    }

    final func renderWithoutMask(in context: CGContext) {
        let mask = super.mask
        super.mask = nil
        render(in: context)
        super.mask = mask
    }

    final var slicedImageMask: LoomSlicedImageMask? {
        modelHasMask ? super.mask as? LoomSlicedImageMask : nil
    }

    final var animatedImageMask: LoomSlicedImageMask? {
        guard let mask = slicedImageMask, mask.previousOwnerFlip != nil else { return nil }
        return mask
    }

    override func add(_ anim: CAAnimation, forKey key: String?) {
        super.add(anim, forKey: key)
        guard let key else { return }
        animatedImageMask?.follow(anim, forKey: key)
        noteFollowable(anim, forKey: key)
    }

    override func removeAnimation(forKey key: String) {
        let followed = forgetFollowable(forKey: key)
        super.removeAnimation(forKey: key)
        animatedImageMask?.removeAnimation(forKey: key)
        if followed { followHub?.note(self) }
    }

    override func removeAllAnimations() {
        let followed = forgetAllFollowable()
        super.removeAllAnimations()
        animatedImageMask?.removeAllAnimations()
        if followed { followHub?.note(self) }
    }

    override var opacity: Float {
        get { super.opacity }
        set {
            if newValue != modelOpacity, let hub = followHub, hub.active, superlayer != nil { hub.note(self) }
            super.opacity = newValue
            modelOpacity = newValue
        }
    }

    override var cornerRadius: CGFloat {
        get { super.cornerRadius }
        set {
            super.cornerRadius = newValue
            modelCornerRadius = newValue
        }
    }

    override var shadowOpacity: Float {
        get { super.shadowOpacity }
        set {
            super.shadowOpacity = newValue
            modelShadowOpacity = newValue
        }
    }

    override var masksToBounds: Bool {
        get { super.masksToBounds }
        set {
            super.masksToBounds = newValue
            modelMasksToBounds = newValue
        }
    }
    private(set) var customTiming = false

    override var speed: Float {
        didSet { customTiming = speed != 1 || anchorPoint != CGPoint(x: 0.5, y: 0.5) }
    }

    override var anchorPoint: CGPoint {
        didSet { customTiming = speed != 1 || anchorPoint != CGPoint(x: 0.5, y: 0.5) }
    }

    override init() {
        super.init()
        commonInit()
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError() }

    func commonInit() {
        if anchorPoint != CGPoint(x: 0.5, y: 0.5) { anchorPoint = CGPoint(x: 0.5, y: 0.5) }
    }

    var motionActionless: Bool { false }

    override func action(forKey event: String) -> CAAction? {
        guard animating else { return NSNull() }
        if let c = colorCurve, LoomLayer.colorKeys.contains(event) { return curvedAction(forKey: event, curve: c) }
        guard let curve = curve else { return NSNull() }
        if geometryOnly && event != "position" && event != "bounds" { return NSNull() }
        if pixelSteps, event == "transform" || event == "position", let action = pixelStepAction(forKey: event, curve: curve) { return action }
        return curvedAction(forKey: event, curve: curve)
    }

    var shader: LoomShaderState?
    var contentHost: CALayer { shader?.source ?? surface?.childHost ?? self }

    func configure(_ e: Element, theme: LoomTheme) {}
    func layoutContent() {}
    var hasState: Bool { false }
}

final class FieldLayer: LoomLayer {
    struct Key: Equatable {
        let text: String
        let placeholder: String
        let secure: Bool
        let foreground: CGColor?
        let size: CGSize
        let scale: CGFloat
    }

    private(set) var preview: LoomLayer?
    var previewKey: Key?

    func show(_ p: LoomNativePreview, key: Key) {
        previewKey = key
        let l: LoomLayer
        if let existing = preview {
            l = existing
        } else {
            l = LoomLayer()
            l.anchorPoint = .zero
            addSublayer(l)
            preview = l
        }
        l.contentsScale = key.scale
        l.frame = p.frame
        l.contents = p.image
        l.isHidden = p.image == nil
    }

    func clearPreview() {
        previewKey = nil
        preview?.removeFromSuperlayer()
        preview = nil
    }

    var previewFrame: CGRect? {
        guard let p = preview, previewKey != nil else { return nil }
        return p.frame
    }
}

final class TextRasterizer {
    static let shared = TextRasterizer()
    private let queue = DispatchQueue(label: "loom.text", qos: .userInitiated, attributes: .concurrent)
    struct Key: Hashable {
        let box: UInt64
        let ink: Int
        let color: CGColor
        let size: CGSize
        let scale: CGFloat
        let inset: Insets
        let align: Align
        let space: CGColorSpace
        let mode: UInt8

        func hash(into h: inout Hasher) {
            h.combine(box)
            h.combine(size.width)
            h.combine(size.height)
            h.combine(mode)
        }

        static func == (l: Key, r: Key) -> Bool {
            l.box == r.box && l.ink == r.ink && l.size == r.size && l.scale == r.scale && l.inset == r.inset && l.align == r.align && l.mode == r.mode
                && (l.color === r.color || l.color == r.color) && (l.space === r.space || l.space == r.space)
        }
    }

    struct Plan {
        let key: Key
        let size: CGSize
        let inset: Insets
        let align: Align
        let mode: UInt8

        static func gravity(_ mode: UInt8) -> CALayerContentsGravity {
            mode == 1 ? .left : (mode == 2 ? .right : .center)
        }
    }

    private let cache = LoomImageCache<Key>(byteLimit: 32 << 20, countLimit: 4000)
    var cacheBytes: Int { cache.bytes }
    var asyncEnabled = false
    private(set) var rendered = 0

    static func key(_ box: TextBox, _ color: CGColor, _ size: CGSize, _ scale: CGFloat, _ inset: Insets, _ align: Align, _ space: CGColorSpace, mode: UInt8 = 0) -> Key {
        Key(box: box.serial, ink: box.inkVersion, color: color, size: size, scale: scale, inset: inset, align: align, space: space, mode: mode)
    }

    static func plan(_ box: TextBox, color: CGColor, size: CGSize, scale: CGFloat, inset: Insets, align: Align, space: CGColorSpace, ink: (() -> CGRect?)? = nil) -> Plan {
        let o = TextLayer.outset
        if box.key.host == nil, align == .start || align == .end {
            let sideInset = align == .start ? inset.leading : inset.trailing
            if size.width >= ceil(sideInset + box.size.width + o.width) + 1, size.width - inset.horizontal >= box.size.width - 0.5 {
                let resolved = ink.map { $0() } ?? box.ink()
                let edgePad = (box.key.smooth ? 1.5 : 0.5) / max(1, scale)
                if align == .start {
                    let leftSafe = resolved.map { inset.leading + $0.minX >= edgePad } ?? (inset.leading >= o.width)
                    if leftSafe {
                        let rightExtent = resolved.map { max(box.size.width, $0.maxX) } ?? box.size.width
                        let cw = ceil(inset.leading + rightExtent + o.width)
                        if cw + 1 <= size.width {
                            let compactSize = CGSize(width: cw, height: size.height)
                            let compactInset = Insets(top: inset.top, leading: inset.leading, bottom: inset.bottom, trailing: 0)
                            let k = key(box, color, compactSize, scale, compactInset, .start, space, mode: 1)
                            return Plan(key: k, size: compactSize, inset: compactInset, align: .start, mode: 1)
                        }
                    }
                } else {
                    let rightSafe = resolved.map { inset.trailing + (box.size.width - $0.maxX) >= edgePad } ?? (inset.trailing >= o.width)
                    if rightSafe {
                        let leftOverhang = resolved.map { max(0, -$0.minX) } ?? 0
                        let cw = ceil(inset.trailing + box.size.width + leftOverhang + o.width)
                        if cw + 1 <= size.width {
                            let compactSize = CGSize(width: cw, height: size.height)
                            let compactInset = Insets(top: inset.top, leading: 0, bottom: inset.bottom, trailing: inset.trailing)
                            let k = key(box, color, compactSize, scale, compactInset, .end, space, mode: 2)
                            return Plan(key: k, size: compactSize, inset: compactInset, align: .end, mode: 2)
                        }
                    }
                }
            }
        }
        let k = key(box, color, size, scale, inset, align, space, mode: 0)
        return Plan(key: k, size: size, inset: inset, align: align, mode: 0)
    }

    func store(_ key: Key, _ image: CGImage, box: TextBox) {
        box.rasterized = true
        if let host = box.key.host as? RegisteredHostTextIdentity {
            if image.bytesPerRow * image.height <= 256 * 1024 {
                host.raster = (key, image)
            }
            return
        }
        cache.set(key, image, owner: box.rasterOwner)
    }

    func purge() { cache.removeAll() }

    func removeOrphans() { cache.removeOrphans() }

    func waitForPending() { queue.sync(flags: .barrier) {} }

    static func draw(_ box: TextBox, color: CGColor, size: CGSize, scale: CGFloat, inset: Insets, align: Align, space: CGColorSpace, selection: (range: NSRange, color: CGColor)? = nil, spoiler: TextBox.SpoilerMode = .hidden) -> CGImage? {
        let o = TextLayer.outset
        guard size.width > 0, size.height > 0, let (bw, bh) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale) else { return nil }
        let pw = bw + Int(o.width * 2 * scale), ph = bh + Int(o.height * 2 * scale)
        guard pw <= LoomRuntimeLimits.bitmapSide, ph <= LoomRuntimeLimits.bitmapSide, pw * ph <= LoomRuntimeLimits.bitmapPixels else { return nil }
        guard let bitmap = LoomBitmap(width: pw, height: ph, space: space) else { return nil }
        let ctx = bitmap.context
        ctx.translateBy(x: 0, y: CGFloat(ph))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: o.width, y: o.height)
        TextLayer.drawText(box, in: ctx, bounds: CGRect(origin: .zero, size: size), color: color, inset: inset, align: align, backingScale: scale, selection: selection, spoiler: spoiler)
        return bitmap.makeImage()
    }

    static func crop(_ box: TextBox, size: CGSize, scale: CGFloat, inset: Insets, align: Align, pw: Int, ph: Int) -> (x: Int, y: Int)? {
        guard LoomBitmap.rowBytes(pw) * ph < LoomBitmap.ownedLimit, let ink = box.ink(), !ink.isEmpty else { return nil }
        let o = TextLayer.outset
        let at = TextLayer.origin(box, bounds: CGRect(origin: .zero, size: size), inset: inset, align: align)
        let pad = box.smoothFonts(at: scale) ? TextBox.inkPad + 1 : TextBox.inkPad
        let minX = Int(((ink.minX + at.x + o.width) * scale).rounded(.down)) - pad
        let maxX = Int(((ink.maxX + at.x + o.width) * scale).rounded(.up)) + pad
        let minY = Int(((ink.minY + at.y + o.height) * scale).rounded(.down)) - pad
        let maxY = Int(((ink.maxY + at.y + o.height) * scale).rounded(.up)) + pad
        let mx = max(0, min(minX, pw - maxX)), my = max(0, min(minY, ph - maxY))
        guard mx > 0 || my > 0, pw - 2 * mx > 0, ph - 2 * my > 0 else { return nil }
        return (mx, my)
    }

    static func raster(_ box: TextBox, color: CGColor, size: CGSize, scale: CGFloat, inset: Insets, align: Align, space: CGColorSpace) -> CGImage? {
        let o = TextLayer.outset
        guard size.width > 0, size.height > 0, let (bw, bh) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale) else { return nil }
        let pw = bw + Int(o.width * 2 * scale), ph = bh + Int(o.height * 2 * scale)
        guard pw <= LoomRuntimeLimits.bitmapSide, ph <= LoomRuntimeLimits.bitmapSide, pw * ph <= LoomRuntimeLimits.bitmapPixels else { return nil }
        if size == PickerEmojiRaster.size, let image = PickerEmojiRaster.raster(box, color: color, scale: scale, inset: inset, width: pw, height: ph, space: space) {
            return image
        }
        guard let c = crop(box, size: size, scale: scale, inset: inset, align: align, pw: pw, ph: ph) else {
            return draw(box, color: color, size: size, scale: scale, inset: inset, align: align, space: space)
        }
        guard let bitmap = LoomBitmap(width: pw - 2 * c.x, height: ph - 2 * c.y, space: space) else { return nil }
        let ctx = bitmap.context
        ctx.translateBy(x: CGFloat(-c.x), y: CGFloat(ph - c.y))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: o.width, y: o.height)
        TextLayer.drawText(box, in: ctx, bounds: CGRect(origin: .zero, size: size), color: color, inset: inset, align: align, backingScale: scale)
        return bitmap.makeImage()
    }

    static func raster(_ plan: Plan, box: TextBox, color: CGColor, scale: CGFloat) -> CGImage? {
        if plan.mode == 0 {
            return raster(box, color: color, size: plan.size, scale: scale, inset: plan.inset, align: plan.align, space: plan.key.space)
        }
        let o = TextLayer.outset
        guard plan.size.width > 0, plan.size.height > 0, let (pw, bh) = LoomRuntimeLimits.bitmap(width: plan.size.width, height: plan.size.height, scale: scale) else { return nil }
        let ph = bh + Int(o.height * 2 * scale)
        guard pw <= LoomRuntimeLimits.bitmapSide, ph <= LoomRuntimeLimits.bitmapSide, pw * ph <= LoomRuntimeLimits.bitmapPixels else { return nil }
        var my = 0
        if LoomBitmap.rowBytes(pw) * ph < LoomBitmap.ownedLimit, let ink = box.ink(), !ink.isEmpty {
            let at = TextLayer.origin(box, bounds: CGRect(origin: .zero, size: plan.size), inset: plan.inset, align: plan.align)
            let pad = box.smoothFonts(at: scale) ? TextBox.inkPad + 1 : TextBox.inkPad
            let minY = Int(((ink.minY + at.y + o.height) * scale).rounded(.down)) - pad
            let maxY = Int(((ink.maxY + at.y + o.height) * scale).rounded(.up)) + pad
            let candidate = max(0, min(minY, ph - maxY))
            if candidate > 0, ph - 2 * candidate > 0 { my = candidate }
        }
        guard let bitmap = LoomBitmap(width: pw, height: ph - 2 * my, space: plan.key.space) else { return nil }
        let ctx = bitmap.context
        ctx.translateBy(x: 0, y: CGFloat(ph - my))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: 0, y: o.height)
        TextLayer.drawText(box, in: ctx, bounds: CGRect(origin: .zero, size: plan.size), color: color, inset: plan.inset, align: plan.align, backingScale: scale)
        return bitmap.makeImage()
    }

    private struct Job {
        let plan: Plan
        let box: TextBox
        let color: CGColor
        let scale: CGFloat
        let completion: (CGImage?) -> Void
    }

    private var batch: [Job] = []
    private var syncDepth = 0
    private var syncJobs: [Job] = []

    func beginSync() { syncDepth += 1 }

    func endSync() { endSync(useRasterWorkers: false) }

    func endThemeSync() { endSync(useRasterWorkers: true) }

    @inline(__always) private func endSync(useRasterWorkers: Bool) {
        syncDepth -= 1
        guard syncDepth == 0, !syncJobs.isEmpty else { return }
        var taken: [Job] = []
        swap(&taken, &syncJobs)
        let jobs = taken
        var unique: [Key: Int] = [:]
        unique.reserveCapacity(jobs.count)
        var first: [Int] = []
        var slot: [Int] = []
        for (i, j) in jobs.enumerated() {
            if let k = unique[j.plan.key] {
                slot.append(k)
            } else {
                unique[j.plan.key] = first.count
                slot.append(first.count)
                first.append(i)
            }
        }
        let images: [CGImage?]
        if useRasterWorkers, first.count >= 8 {
            images = LoomParallel.mapOnWorkers(first.count, queue: queue) { [first] k in
                let j = jobs[first[k]]
                return TextRasterizer.raster(j.plan, box: j.box, color: j.color, scale: j.scale)
            }
        } else {
            images = LoomParallel.map(first.count) { k in
                let j = jobs[first[k]]
                return TextRasterizer.raster(j.plan, box: j.box, color: j.color, scale: j.scale)
            }
        }
        for (k, i) in first.enumerated() {
            if let image = images[k] { store(jobs[i].plan.key, image, box: jobs[i].box) }
        }
        for (i, j) in jobs.enumerated() { j.completion(images[slot[i]]) }
    }

    func cached(_ box: TextBox, color: CGColor, size: CGSize, scale: CGFloat, inset: Insets, align: Align, space: CGColorSpace) -> CGImage? {
        guard box.rasterized else { return nil }
        return hit(TextRasterizer.key(box, color, size, scale, inset, align, space), box: box)
    }

    func hit(_ key: Key, box: TextBox) -> CGImage? {
        if let host = box.key.host as? RegisteredHostTextIdentity {
            guard let raster = host.raster, raster.key == key else { return nil }
            return raster.image
        }
        guard box.rasterized, let hit = cache.get(key, owner: box.rasterOwner) else { return nil }
        return hit
    }

    func render(_ box: TextBox, color: CGColor, size: CGSize, scale: CGFloat, inset: Insets, align: Align, space: CGColorSpace, async: Bool, completion: @escaping (CGImage?) -> Void) {
        let key = TextRasterizer.key(box, color, size, scale, inset, align, space)
        if let image = hit(key, box: box) {
            completion(image)
            return
        }
        miss(Plan(key: key, size: size, inset: inset, align: align, mode: 0), box: box, color: color, scale: scale, async: async, completion: completion)
    }

    func miss(_ plan: Plan, box: TextBox, color: CGColor, scale: CGFloat, async: Bool, completion: @escaping (CGImage?) -> Void) {
        rendered += 1
        let background = async && !box.rastersOnMain
        if !background && syncDepth > 0 && !box.rastersOnMain {
            let job = Job(plan: plan, box: box, color: color, scale: scale, completion: completion)
            var jobs: [Job] = []
            swap(&jobs, &syncJobs)
            jobs.append(job)
            swap(&jobs, &syncJobs)
            return
        }
        if !background {
            let image = TextRasterizer.raster(plan, box: box, color: color, scale: scale)
            if let image = image { store(plan.key, image, box: box) }
            completion(image)
            return
        }
        let job = Job(plan: plan, box: box, color: color, scale: scale, completion: completion)
        var jobs: [Job] = []
        swap(&jobs, &batch)
        jobs.append(job)
        swap(&jobs, &batch)
    }

    func flushBatch() {
        guard !batch.isEmpty else { return }
        var taken: [Job] = []
        swap(&taken, &batch)
        let jobs = taken
        queue.async {
            let buffer = UnsafeMutableBufferPointer<CGImage?>.allocate(capacity: jobs.count)
            buffer.initialize(repeating: nil)
            DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
                let j = jobs[i]
                buffer[i] = TextRasterizer.raster(j.plan, box: j.box, color: j.color, scale: j.scale)
            }
            let images = Array(buffer)
            buffer.deinitialize()
            buffer.deallocate()
            DispatchQueue.main.async {
                for (j, image) in zip(jobs, images) {
                    if let image = image { self.store(j.plan.key, image, box: j.box) }
                }
                LoomFrameCommit.deliver(refreshingShaders: true) {
                    for (j, image) in zip(jobs, images) { j.completion(image) }
                }
            }
        }
    }
}

final class TextLayer: LoomLayer {
    var box: TextBox?
    var color: CGColor = LoomTheme.rgb(0)
    var stateColor: CGColor?
    override var hasState: Bool { stateColor != nil }
    var inset = Insets()
    var align: Align = .start
    var renderedKey: TextRasterizer.Key?
    var generation = 0
    var selection: (range: NSRange, color: CGColor)? {
        didSet {
            if let selection, let oldValue, selection.range == oldValue.range, selection.color == oldValue.color, image != nil { return }
            renderedKey = nil
            refresh()
        }
    }

    static let outset = CGSize(width: 2, height: 3)

    private(set) var revealed = false
    private var dust: [CAEmitterLayer] = []
    private var revealing: CALayer?
    var dustFrozen = false {
        didSet {
            guard dustFrozen != oldValue else { return }
            for d in dust { SpoilerDust.freeze(d, dustFrozen) }
        }
    }

    weak var renderer: Renderer?
    private struct EmojiSlot {
        var layer: CALayer
        var key: String
        var request: LoomImageRequest?
        var media: LoomInlineMedia?
        var playable = false
    }
    private var emoji: [EmojiSlot] = []

    override func commonInit() {
        super.commonInit()
        contentsGravity = .center
    }

    private(set) var glyphs: CALayer?

    private(set) weak var displayedBox: TextBox?

    var image: Any? {
        get { (glyphs ?? self).contents }
        set {
            (glyphs ?? self).contents = newValue
            let next = newValue == nil ? nil : box
            if displayedBox !== next {
                displayedBox = next
                (renderer?.hostView as? LoomView)?.invalidateRenderedText()
            }
        }
    }

    private func liftGlyphs(_ lift: Bool) {
        guard lift != (glyphs != nil) else { return }
        if lift {
            let g = LoomLayer()
            g.anchorPoint = .zero
            g.contentsGravity = contentsGravity
            g.contentsScale = contentsScale
            g.frame = bounds
            g.contents = contents
            contents = nil
            addSublayer(g)
            glyphs = g
        } else if let g = glyphs {
            glyphs = nil
            contentsGravity = g.contentsGravity
            contents = g.contents
            g.removeFromSuperlayer()
        }
    }

    private var gravityMode: UInt8 = 0

    private func applyGravity(_ mode: UInt8) {
        guard mode != gravityMode else { return }
        gravityMode = mode
        (glyphs ?? self).contentsGravity = TextRasterizer.Plan.gravity(mode)
    }

    private var cachedInkBox: UInt64?
    private var cachedInk: CGRect?

    private func boxInk(_ box: TextBox) -> CGRect? {
        let id = box.serial
        if cachedInkBox == id { return cachedInk }
        let r = box.ink()
        cachedInkBox = id
        cachedInk = r
        return r
    }

    private var live: LiveTextLayer?
    private var spareLive: LiveTextLayer?
    private(set) var roll: TextRoll?
    private var rollPlayed: Double = 0
    private(set) var letters: LoomLetters?
    private var lettersSaved: Any?
    private(set) var morph: TextMorph?
    private var shown: (size: CGSize, origin: CGPoint)?

    static var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func beginLetters() -> LoomLetters? {
        if let l = letters { return l }
        endMorph()
        guard let box, bounds.width > 0, bounds.height > 0, selection == nil, emoji.isEmpty, dust.isEmpty, revealing == nil, roll == nil, shader == nil else { return nil }
        guard let l = LoomLetters(box: box, color: color, bounds: bounds, scale: contentsScale, inset: inset, align: align, space: rasterSpace) else { return nil }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        generation += 1
        lettersSaved = contents
        contents = nil
        live?.isHidden = true
        glyphs?.isHidden = true
        addSublayer(l.container)
        CATransaction.commit()
        l.host = self
        letters = l
        return l
    }

    func endLetters() {
        guard let l = letters else { return }
        letters = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.finish()
        live?.isHidden = false
        glyphs?.isHidden = false
        if let saved = lettersSaved {
            if contents == nil { contents = saved }
        } else if live == nil, image == nil {
            renderedKey = nil
            syncOnce = true
            refresh()
        }
        lettersSaved = nil
        CATransaction.commit()
    }

    static func drawsLive(_ box: TextBox, color: CGColor, space: CGColorSpace) -> Bool {
        guard space !== LoomRasterSpace.sRGB || !box.emojis.isEmpty, box.spoilers.isEmpty, box.images.isEmpty, box.backgrounds.isEmpty, box.quotes.isEmpty, LoomRasterSpace.isChromatic(color), let ink = box.singleInk else { return false }
        if let ink, !box.emojis.isEmpty ? !TextLayer.sameInk(ink, color) : true { return false }
        return true
    }

    static var drawsIntoStores = true

    static func storable(_ box: TextBox) -> Bool {
        drawsIntoStores && box.spoilers.isEmpty && box.images.isEmpty && box.backgrounds.isEmpty && box.quotes.isEmpty && box.emojis.isEmpty && box.singleInk != nil
    }

    private var textChanges: UInt8 = 0
    var changesText: Bool { textChanges >= 2 }

    private func storesLive(_ box: TextBox) -> Bool {
        guard !changesText, TextLayer.storable(box) else { return false }
        if let drawn = live?.box, drawn !== box, drawn.key.text != box.key.text || drawn.key.spans != box.key.spans {
            textChanges += 1
            if changesText { return false }
        }
        if let other = box.liveLayer, other !== self, other.box === box, let k = other.live?.key,
           k.ink == box.inkVersion, k.scale == contentsScale,
           (k.color === color || k.color == color), (k.space === rasterSpace || k.space == rasterSpace) {
            if (other.bounds.size == bounds.size && other.inset == inset && other.align == align) || k == liveSpec(box).key {
                return false
            }
        }
        box.liveLayer = self
        return true
    }

    var hasGlyphs: Bool { image != nil || live != nil }

    static func sameInk(_ a: CGColor, _ b: CGColor) -> Bool {
        let space = LoomRasterSpace.sRGB
        guard let x = a.converted(to: space, intent: .defaultIntent, options: nil)?.components, let y = b.converted(to: space, intent: .defaultIntent, options: nil)?.components, x.count == y.count else { return false }
        return zip(x, y).allSatisfy { abs($0 - $1) < 0.5 / 255 }
    }

    static func liveFrame(_ box: TextBox, bounds: CGRect, inset: Insets, align: Align, ink: CGRect?? = nil) -> (frame: CGRect, at: CGPoint) {
        let o = TextLayer.outset
        let full = bounds.insetBy(dx: -o.width, dy: -o.height)
        let at = TextLayer.origin(box, bounds: bounds, inset: inset, align: align)
        var r = CGRect(origin: at, size: box.size)
        if let ink = ink ?? box.ink(), !ink.isEmpty { r = r.union(ink.offsetBy(dx: at.x, dy: at.y)) }
        r = r.insetBy(dx: -o.width, dy: -o.height)
        let minX = r.minX.rounded(.down), minY = r.minY.rounded(.down)
        let snapped = CGRect(x: minX, y: minY, width: r.maxX.rounded(.up) - minX, height: r.maxY.rounded(.up) - minY).intersection(full)
        return (snapped.isNull || snapped.isEmpty ? full : snapped, at)
    }

    private func liveSpec(_ box: TextBox) -> (frame: CGRect, offset: CGPoint, key: LiveTextLayer.Key) {
        let (frame, at) = TextLayer.liveFrame(box, bounds: bounds, inset: inset, align: align, ink: .some(boxInk(box)))
        let offset = CGPoint(x: at.x - frame.minX, y: at.y - frame.minY)
        let key = LiveTextLayer.Key(box: box.serial, ink: box.inkVersion, color: color, size: frame.size, scale: contentsScale, offset: offset, space: rasterSpace)
        return (frame, offset, key)
    }

    private func showLive(_ box: TextBox, below overlay: CALayer? = nil) {
        let l: LiveTextLayer
        if let current = live {
            l = current
        } else {
            l = spareLive ?? LiveTextLayer()
            spareLive = nil
            if let overlay {
                insertSublayer(l, below: overlay)
            } else {
                addSublayer(l)
            }
            live = l
        }
        if contents != nil { contents = nil }
        if l.contentsScale != contentsScale { l.contentsScale = contentsScale }
        if l.box === box, l.boundsSize == bounds.size, l.inset == inset, l.align == align,
           let k = l.key, k.ink == box.inkVersion, k.scale == contentsScale,
           (k.color === color || k.color == color), (k.space === rasterSpace || k.space == rasterSpace) {
            return
        }
        let spec = liveSpec(box)
        l.boundsSize = bounds.size
        l.inset = inset
        l.align = align
        if l.frame != spec.frame { l.frame = spec.frame }
        guard spec.key != l.key || l.box !== box else { return }
        l.key = spec.key
        l.box = box
        l.color = color
        l.offset = spec.offset
        l.version &+= 1
        l.setNeedsDisplay()
        if displayedBox !== box {
            displayedBox = box
            (renderer?.hostView as? LoomView)?.invalidateRenderedText()
        }
    }

    func speculation() -> (size: CGSize, scale: CGFloat, space: CGColorSpace)? {
        guard let box, glyphs == nil, live == nil, shader == nil, selection == nil, box.spoilers.isEmpty, box.emojis.isEmpty, emoji.isEmpty, dust.isEmpty, bounds.width > 0, bounds.height > 0 else { return nil }
        return (bounds.size, contentsScale, rasterSpace)
    }

    private func dropLive() {
        guard let l = live else { return }
        l.removeFromSuperlayer()
        live = nil
        if let b = l.box, b.liveLayer === self { b.liveLayer = nil }
        l.clear()
        spareLive = l
    }

    func reset() {
        endLetters()
        dropMorph()
        dropLive()
        roll?.remove()
        roll = nil
        rollPlayed = 0
        textChanges = 0
        configured = false
        syncOnce = false
        glyphs?.removeFromSuperlayer()
        glyphs = nil
        if revealed { (renderer?.hostView as? LoomView)?.textVisibilityGeneration &+= 1 }
        revealed = false
        removeDust()
        removeEmoji()
        revealing?.removeFromSuperlayer()
        revealing = nil
        displayedBox = nil
        (renderer?.hostView as? LoomView)?.invalidateRenderedText()
        box = nil
        cachedInkBox = nil
        cachedInk = nil
        if appliedGravity != .center { contentsGravity = .center }
        gravityMode = 0
        if contents != nil { contents = nil }
        renderedKey = nil
        generation += 1
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let newBox = e.textLayout as? TextBox
        let c = stateColor ?? theme.color(e.effectiveForeground, default: "text")
        if selection != nil, newBox?.string != box?.string { selection = nil }
        if revealed, newBox?.string != box?.string || newBox?.spoilers != box?.spoilers { revealed = false }
        let style = e.style
        let transition = style.contentTransition
        if !transition.isEmpty, configured, newBox?.string != box?.string {
            if transition != "textMorph" || !startMorph(from: box, to: newBox, color: c, inset: style.padding, align: style.textAlign) {
                add(TextLayer.contentTransition(transition), forKey: kCATransition)
            }
            syncOnce = true
        }
        box = newBox
        configured = true
        color = c
        inset = style.padding
        align = style.textAlign
        if style.roll != .null || roll != nil { updateRoll(TextRollSpec(style.roll)) }
        liftGlyphs(roll != nil || hasEffectSublayers && sublayers?.contains { $0 is LoomGradientLayer || $0 is LoomPathLayer } == true)
        glyphs?.opacity = roll == nil ? 1 : 0
        refresh()
    }

    override func layoutContent() {
        if let g = glyphs, g.frame != bounds { g.frame = bounds }
        placeRoll()
        refresh()
    }

    private func placeRoll() {
        guard let roll, let box else { return }
        let o = TextLayer.origin(box, bounds: bounds, inset: inset, align: align)
        if roll.container.frame.origin != o { roll.container.frame = CGRect(origin: o, size: roll.size) }
    }

    private func updateRoll(_ spec: TextRollSpec?) {
        if let current = roll, current.string != box?.string || current.size != box?.size {
            current.remove()
            roll = nil
        }
        guard let spec, let box else {
            endRoll()
            return
        }
        if spec.pending {
            if roll == nil { startRoll(box, spec) }
            return
        }
        guard spec.at > 0 else {
            endRoll()
            return
        }
        guard spec.at != rollPlayed else { return }
        rollPlayed = spec.at
        let start = spec.at + spec.delay
        guard start + spec.duration > CACurrentMediaTime() else {
            endRoll()
            return
        }
        if roll == nil { startRoll(box, spec) }
        guard let current = roll else { return }
        current.play(at: start, duration: spec.duration, timing: spec.timing) { [weak self, weak current] in
            guard let self, let current, self.roll === current else { return }
            self.endRoll()
        }
    }

    private func startRoll(_ box: TextBox, _ spec: TextRollSpec) {
        guard let made = TextRoll(box: box, color: color, turns: spec.turns, scale: contentsScale, space: rasterSpace) else { return }
        roll = made
        addSublayer(made.container)
        placeRoll()
    }

    private func endRoll() {
        guard let current = roll else { return }
        roll = nil
        current.remove()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glyphs?.opacity = 1
        liftGlyphs(hasEffectSublayers && sublayers?.contains { $0 is LoomGradientLayer || $0 is LoomPathLayer } == true)
        CATransaction.commit()
        refresh()
    }

    private func startMorph(from old: TextBox?, to new: TextBox?, color newColor: CGColor, inset newInset: Insets, align newAlign: Align) -> Bool {
        dropMorph()
        guard let old, let new, let shown, !TextLayer.reducesMotion(), superlayer != nil, bounds.width > 0, bounds.height > 0,
              selection == nil, emoji.isEmpty, dust.isEmpty, revealing == nil, roll == nil, shader == nil, letters == nil, glyphs == nil, !revealed else { return false }
        let moving = animation(forKey: "position") != nil
        let shift = moving ? CGPoint.zero : CGPoint(x: shown.origin.x - frame.minX, y: shown.origin.y - frame.minY)
        let from = TextMorph.Side(box: old, color: color, bounds: CGRect(origin: .zero, size: shown.size), inset: inset, align: align)
        let to = TextMorph.Side(box: new, color: newColor, bounds: CGRect(origin: .zero, size: bounds.size), inset: newInset, align: newAlign)
        guard let m = TextMorph.make(from: from, to: to, shift: shift, scale: contentsScale, space: rasterSpace, curve: animating ? curve : nil) else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dropLive()
        contents = nil
        renderedKey = nil
        generation += 1
        addSublayer(m.container)
        if clipBeforeMorph == nil {
            clipBeforeMorph = masksToBounds
        }
        masksToBounds = true
        if abs(shown.size.height - bounds.height) > 0.5 {
            let slack: CGFloat = 8
            let reveal = CALayer()
            reveal.backgroundColor = CGColor(gray: 0, alpha: 1)
            reveal.anchorPoint = .zero
            reveal.frame = CGRect(x: -bounds.width, y: -slack, width: bounds.width * 3, height: bounds.height + slack)
            let from = NSValue(rect: CGRect(x: 0, y: 0, width: bounds.width * 3, height: shown.size.height + slack))
            let to = NSValue(rect: reveal.bounds)
            let grow: CAAnimation
            if animating, let curve {
                grow = curve.animation(keyPath: "bounds", from: from, to: to)
            } else {
                let basic = CABasicAnimation(keyPath: "bounds")
                basic.fromValue = from
                basic.toValue = to
                basic.duration = 0.2
                basic.timingFunction = CAMediaTimingFunction(name: .easeOut)
                grow = basic
            }
            reveal.add(grow, forKey: "bounds")
            m.container.mask = reveal
        }
        CATransaction.commit()
        m.host = self
        morph = m
        self.shown = (bounds.size, frame.origin)
        m.run()
        return true
    }

    private var clipBeforeMorph: Bool?

    private func dropMorph() {
        guard let m = morph else { return }
        morph = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        m.finish()
        if let clip = clipBeforeMorph {
            masksToBounds = clip
            clipBeforeMorph = nil
        }
        CATransaction.commit()
    }

    func endMorph() {
        guard morph != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dropMorph()
        renderedKey = nil
        syncOnce = true
        refresh()
        CATransaction.commit()
    }

    static func contentTransition(_ name: String) -> CATransition {
        let t = CATransition()
        t.duration = 0.22
        t.timingFunction = CAMediaTimingFunction(name: .easeOut)
        switch name {
        case "pushUp":
            t.type = .push
            t.subtype = .fromBottom
        case "push", "pushDown":
            t.type = .push
            t.subtype = .fromTop
        default:
            t.type = .fade
        }
        return t
    }

    private var syncOnce = false
    private var configured = false

    func refresh() {
        if let l = letters {
            if let box, l.matches(box, color, bounds.size, contentsScale, inset, align) { return }
            endLetters()
        }
        if let m = morph {
            if let box, box.serial == m.target, bounds.size == m.size { return }
            dropMorph()
            renderedKey = nil
            syncOnce = true
        }
        let sync = syncOnce
        syncOnce = false
        shown = box != nil && bounds.width > 0 && bounds.height > 0 ? (bounds.size, frame.origin) : nil
        guard let box = box, bounds.width > 0, bounds.height > 0 else {
            dropLive()
            image = nil
            renderedKey = nil
            return
        }
        if let g = glyphs, g.contentsScale != contentsScale { g.contentsScale = contentsScale }
        if !box.emojis.isEmpty || !emoji.isEmpty { updateEmoji(box) }
        if selection != nil || !box.spoilers.isEmpty || box.hostDecoration?.clipsGlyphsToSelection == true {
            applyGravity(0)
            generation += 1
            renderedKey = nil
            if box.hostDecoration?.drawsLiveWithConcealedSpoilers == true, selection == nil, !revealed,
               revealing == nil, glyphs == nil, shader == nil, roll == nil, emoji.isEmpty {
                showLive(box, below: dust.first)
            } else {
                dropLive()
                image = TextRasterizer.draw(box, color: color, size: bounds.size, scale: contentsScale, inset: inset, align: align, space: rasterSpace, selection: selection, spoiler: revealed && revealing == nil ? .shown : .hidden)
            }
            updateDust(box)
            return
        }
        if !dust.isEmpty { removeDust() }
        if glyphs == nil, shader == nil,
           TextLayer.drawsLive(box, color: color, space: rasterSpace) || (renderer?.prefersSharedTextRasters != true && storesLive(box)) {
            generation += 1
            renderedKey = nil
            showLive(box)
            return
        }
        let leavesLive = live != nil
        if leavesLive {
            dropLive()
            renderedKey = nil
        }
        let plan = TextRasterizer.plan(box, color: color, size: bounds.size, scale: contentsScale, inset: inset, align: align, space: rasterSpace, ink: { self.boxInk(box) })
        applyGravity(plan.mode)
        guard plan.key != renderedKey else { return }
        renderedKey = plan.key
        generation += 1
        if let hit = TextRasterizer.shared.hit(plan.key, box: box) {
            image = hit
            return
        }
        let g = generation
        TextRasterizer.shared.miss(plan, box: box, color: color, scale: contentsScale, async: TextRasterizer.shared.asyncEnabled && !sync && !leavesLive) { image in
            guard self.generation == g else { return }
            self.image = image
        }
    }

    static func origin(_ box: TextBox, bounds: CGRect, inset: Insets, align: Align) -> CGPoint {
        let content = CGRect(x: inset.leading, y: inset.top, width: bounds.width - inset.horizontal, height: bounds.height - inset.vertical)
        let dx: CGFloat
        switch align {
        case .center: dx = box.key.smooth && box.key.host == nil ? (content.width - box.size.width) / 2 : ((content.width - box.size.width) / 2).rounded()
        case .end: dx = content.width - box.size.width
        default: dx = 0
        }
        let dy = max(0, ((content.height - box.size.height) / 2).rounded())
        return CGPoint(x: content.minX + max(0, dx), y: content.minY + dy)
    }

    static func drawText(_ box: TextBox, in ctx: CGContext, bounds: CGRect, color: CGColor, inset: Insets, align: Align, backingScale: CGFloat = 1, selection: (range: NSRange, color: CGColor)? = nil, spoiler: TextBox.SpoilerMode = .hidden) {
        let o = origin(box, bounds: bounds, inset: inset, align: align)
        ctx.saveGState()
        ctx.translateBy(x: bounds.minX + o.x, y: bounds.minY + o.y)
        box.draw(in: ctx, color: color, height: box.size.height, backingScale: backingScale, selection: selection, spoiler: spoiler)
        ctx.restoreGState()
    }

    private func updateDust(_ box: TextBox) {
        guard !revealed, !box.spoilers.isEmpty else {
            if !dust.isEmpty { removeDust() }
            return
        }
        let o = TextLayer.origin(box, bounds: bounds, inset: inset, align: align)
        let rects = box.spoilerRects().map { $0.offsetBy(dx: o.x, dy: o.y) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        while dust.count > rects.count { dust.removeLast().removeFromSuperlayer() }
        if dust.isEmpty, let r = renderer {
            r.spoilerLayers.add(self)
            dustFrozen = r.dustFrozen
        }
        while dust.count < rects.count {
            let d = SpoilerDust.make()
            SpoilerDust.freeze(d, dustFrozen)
            addSublayer(d)
            dust.append(d)
        }
        let dustColor = box.hostSpoilerColor ?? color
        for (d, r) in zip(dust, rects) { SpoilerDust.update(d, rect: r, color: dustColor) }
        CATransaction.commit()
    }

    private func updateEmoji(_ box: TextBox) {
        guard !box.emojis.isEmpty else {
            removeEmoji()
            return
        }
        let o = TextLayer.origin(box, bounds: bounds, inset: inset, align: align)
        let items = box.emojiRects()
        let tint = box.hostInlineMediaTint ?? color
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if emoji.isEmpty { renderer?.emojiLayers.add(self) }
        while emoji.count > items.count { removeSlot(emoji.removeLast()) }
        var addedMedia = false
        for (i, item) in items.enumerated() {
            let frame = item.rect.offsetBy(dx: o.x, dy: o.y)
            if i == emoji.count {
                let l = CALayer()
                l.contentsGravity = .resize
                addSublayer(l)
                emoji.append(EmojiSlot(layer: l, key: ""))
            }
            let l = emoji[i].layer
            if l.frame != frame { l.frame = frame }
            if l.contentsScale != contentsScale { l.contentsScale = contentsScale }
            let name = "emoji:" + item.id
            let key = "\(name)@\(frame.width)x\(frame.height)@\(contentsScale)"
            let mediaKey = emoji[i].media == nil ? key : key + TextLayer.tintKey(tint)
            guard emoji[i].key != mediaKey else { continue }
            emoji[i].request?.cancel()
            emoji[i].request = nil
            if let old = emoji[i].media {
                if emoji[i].playable { old.setPlayable(false) }
                old.hosted(in: nil)
                emoji[i].playable = false
            }
            if let media = renderer?.images?.inlineMedia(item.id, size: frame.size, tint: tint) {
                let m = media.layer
                m.frame = frame
                replaceSublayer(l, with: m)
                media.hosted(in: renderer?.hostView)
                emoji[i] = EmojiSlot(layer: m, key: key + TextLayer.tintKey(tint), media: media)
                addedMedia = true
                continue
            }
            var target = l
            if emoji[i].media != nil {
                target = CALayer()
                target.contentsGravity = .resize
                target.frame = frame
                target.contentsScale = contentsScale
                replaceSublayer(l, with: target)
                emoji[i].media = nil
                emoji[i].layer = target
            }
            target.contents = nil
            var request: LoomImageRequest?
            if let source = renderer?.images, source.handles(name) {
                var loading = true
                request = source.loadImage(name, size: frame.size, scale: contentsScale) { [weak self, weak target] image, _ in
                    guard let target else { return }
                    guard !loading, LoomFrameCommit.queuesHostWork else {
                        TextLayer.setEmojiImage(image, on: target)
                        return
                    }
                    LoomFrameCommit.perform { [weak self, weak target] in
                        guard let self, let target, self.emoji.contains(where: { $0.layer === target && $0.key == key }) else { return }
                        TextLayer.setEmojiImage(image, on: target)
                    }
                }
                loading = false
            }
            emoji[i].key = key
            emoji[i].request = request
        }
        if box.hostEmojiRects != nil { hideHostEmojiUnderSpoilers(box) }
        CATransaction.commit()
        if addedMedia {
            renderer?.inlineMediaLayers.add(self)
            renderer?.inlineMediaAdded()
        }
    }

    private static func setEmojiImage(_ image: CGImage?, on target: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        target.contents = image
        CATransaction.commit()
    }

    private func hideHostEmojiUnderSpoilers(_ box: TextBox) {
        let o = TextLayer.origin(box, bounds: bounds, inset: inset, align: align)
        let hidden = revealed ? [] : box.spoilerRects().map { $0.offsetBy(dx: o.x, dy: o.y) }
        for slot in emoji {
            let frame = slot.layer.frame
            let center = CGRect(x: frame.midX, y: frame.midY, width: 1, height: 1)
            let opacity: Float = hidden.contains(where: { $0.intersects(center) }) ? 0 : 1
            if slot.layer.opacity != opacity { slot.layer.opacity = opacity }
        }
    }

    var hasInlineMedia: Bool { emoji.contains { $0.media != nil } }

    private static func tintKey(_ color: CGColor) -> String {
        "|" + (color.components ?? []).map { "\($0)" }.joined(separator: ",") + "|" + (color.colorSpace?.name as String? ?? "")
    }

    func updateInlinePlayback(visible: CGRect?, in root: CALayer) {
        for i in emoji.indices {
            guard let media = emoji[i].media else { continue }
            var playable = false
            if let visible {
                let rect = convert(emoji[i].layer.frame, to: root)
                playable = rect.intersects(visible)
            }
            guard playable != emoji[i].playable else { continue }
            emoji[i].playable = playable
            media.setPlayable(playable)
        }
    }

    func dropEmoji() { removeEmoji() }

    private func removeSlot(_ slot: EmojiSlot) {
        slot.request?.cancel()
        if let media = slot.media {
            if slot.playable { media.setPlayable(false) }
            media.hosted(in: nil)
        }
        slot.layer.removeFromSuperlayer()
    }

    private func removeEmoji() {
        for e in emoji { removeSlot(e) }
        emoji = []
    }

    private func removeDust() {
        for d in dust { d.removeFromSuperlayer() }
        dust = []
    }

    func revealForTextProjection() {
        guard let box, !box.spoilers.isEmpty else { return }
        revealed = true
        refresh()
    }

    func reveal() {
        guard let box = box, !box.spoilers.isEmpty, !revealed else { return }
        revealed = true
        (renderer?.hostView as? LoomView)?.textVisibilityGeneration &+= 1
        (renderer?.hostView as? LoomView)?.invalidateRenderedText()
        let fading = dust
        dust = []
        let overlay = CALayer()
        overlay.anchorPoint = .zero
        overlay.contentsGravity = .center
        overlay.contentsScale = contentsScale
        overlay.frame = bounds
        overlay.contents = TextRasterizer.draw(box, color: color, size: bounds.size, scale: contentsScale, inset: inset, align: align, space: rasterSpace, spoiler: .only)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak overlay] in
            for d in fading { d.removeFromSuperlayer() }
            guard let self = self, let overlay = overlay, self.revealing === overlay else { return }
            overlay.removeFromSuperlayer()
            self.revealing = nil
            self.refresh()
        }
        for d in fading {
            let from = d.presentation()?.opacity ?? d.opacity
            d.opacity = 0
            SpoilerDust.fade(d, from: from, to: 0, duration: SpoilerDust.hideDuration, curve: .easeOut)
        }
        addSublayer(overlay)
        revealing = overlay
        SpoilerDust.fade(overlay, from: 0, to: 1, duration: SpoilerDust.revealDuration, curve: .easeInEaseOut)
        CATransaction.commit()
        box.hostSpoilerReveal?()
    }
}

final class LiveTextLayer: CALayer {
    struct Key: Equatable {
        let box: UInt64
        let ink: Int
        let color: CGColor
        let size: CGSize
        let scale: CGFloat
        let offset: CGPoint
        let space: CGColorSpace

        static func == (l: Key, r: Key) -> Bool {
            l.box == r.box && l.ink == r.ink && l.size == r.size && l.scale == r.scale && l.offset == r.offset
                && (l.color === r.color || l.color == r.color) && (l.space === r.space || l.space == r.space)
        }
    }

    var key: Key?
    var boundsSize: CGSize = .zero
    var inset = Insets()
    var align: Align = .start
    var version = 0
    weak var box: TextBox?
    var color: CGColor = LoomTheme.rgb(0)
    var offset: CGPoint = .zero

    override init() {
        super.init()
        anchorPoint = .zero
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func action(forKey event: String) -> CAAction? { NSNull() }

    func clear() {
        key = nil
        box = nil
        version &+= 1
        contents = nil
        if isHidden { isHidden = false }
    }

    override func draw(in ctx: CGContext) {
        guard let box = box else { return }
        if !contentsAreFlipped() {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.translateBy(x: offset.x, y: offset.y)
        TextLayer.drawText(box, in: ctx, bounds: CGRect(origin: .zero, size: box.size), color: color, inset: Insets(), align: .start, backingScale: contentsScale)
    }
}

final class ImageLayer: LoomLayer {
    static let placeholderName = "loom.imagePlaceholder"

    weak var imageRenderer: Renderer?

    func updateViewportPriority(_ visible: Bool) -> Bool {
        request?.setViewportPriority(visible) == true
    }

    static let cache = LoomImageCache<String>(byteLimit: 16 << 20, countLimit: 512)

    static func colorKey(_ c: CGColor) -> UInt64 {
        var v: UInt64 = 0
        for comp in c.components ?? [] { v = v &* 1_000_003 &+ UInt64(max(0, min(1, comp)) * 65535) }
        return v
    }
    struct SourceKey: Equatable {
        let name: String
        let width: CGFloat
        let height: CGFloat
        let scale: CGFloat
        let options: LoomImageOptions?
        var space: CGColorSpace? = nil

        var string: String {
            let base = "@\(name)|\(ImageLayer.number(width))x\(ImageLayer.number(height))|\(ImageLayer.number(scale))"
            let keyed = options.map { base + "|" + $0.key } ?? base
            return space.map { keyed + ImageLayer.rasterTag($0) } ?? keyed
        }
    }
    private var plainKey = ""
    private var sourceKey: SourceKey?
    var key: String {
        get { sourceKey?.string ?? plainKey }
        set {
            plainKey = newValue
            sourceKey = nil
        }
    }
    struct Fixed {
        let name: String
        let mode: String
        let color: UInt64
        let scale: CGFloat
        let imageScale: CGFloat
        let space: CGColorSpace?
    }
    private var fixed: Fixed?
    static var themedNames: [String: Bool] = [:]

    static func noteThemed(_ name: String, _ themed: Bool) {
        if themedNames.count >= 1024 { themedNames.removeAll(keepingCapacity: true) }
        themedNames[name] = themed
    }
    static var handoff: [String: Any] = [:]
    weak var source: LoomImageSource?
    private var request: LoomImageRequest?
    private var generation = 0
    private var deliveredNow = false
    private var sourceResizes: Bool?

    var isSourceBacked: Bool { sourceKey != nil }

    static func identityHandoffKey(_ name: String, source: LoomImageSource) -> String? {
        let identity = source.contentIdentity(name)
        return identity == name ? nil : "=" + identity
    }

    var identityHandoffKey: String? {
        guard let sourceKey, let source else { return nil }
        return ImageLayer.identityHandoffKey(sourceKey.name, source: source)
    }
    var stateImage: String?
    var stateTint: CGColor?
    private var shownTint: UInt64?
    override var hasState: Bool { stateImage != nil || stateTint != nil }

    override func commonInit() {
        super.commonInit()
        edgeAntialiasingMask = []
    }

    func reset(keepContents: Bool = false) {
        endRequest()
        fixed = nil
        key = ""
        if !keepContents, contents != nil { contents = nil }
        bakesTransforms = false
        stateImage = nil
        stateTint = nil
        shownTint = nil
    }

    func reloadThemed(_ e: Element, theme: LoomTheme) {
        if let source, source.handles(stateImage ?? e.style.image) { return }
        fixed = nil
        key = ""
        configure(e, theme: theme)
    }

    func endRequest() {
        generation += 1
        if request?.tracksViewportPriority == true { imageRenderer?.untrackImagePriority(self) }
        request?.cancel()
        request = nil
    }

    static func endRequests(under layer: CALayer) {
        if let image = layer as? ImageLayer { image.endRequest() }
        layer.sublayers?.forEach { endRequests(under: $0) }
    }

    var bakesTransforms = false

    static func gravity(_ mode: String) -> CALayerContentsGravity {
        if mode.hasPrefix("slice") || mode.hasPrefix("nine") || mode.hasPrefix("viewport") { return .resize }
        switch mode {
        case "center": return .center
        case "fill", "aspectFill": return .resizeAspectFill
        case "stretch", "resize": return .resize
        default: return .resizeAspect
        }
    }

    static func clips(_ mode: String) -> Bool { mode == "center" || mode == "fill" || mode == "aspectFill" }

    static func options(_ e: Element) -> LoomImageOptions {
        let s = e.style
        let r = LoomCornerRadii(s.corners, fallback: s.cornerRadius) ?? LoomCornerRadii(.record([:]), fallback: s.cornerRadius)!
        return LoomImageOptions(contentMode: s.contentMode.isEmpty ? "fill" : s.contentMode, topLeft: r.topLeading, topRight: r.topTrailing, bottomLeft: r.bottomLeading, bottomRight: r.bottomTrailing, blur: s.blur)
    }

    static func renderKey(_ name: String, size: CGSize, color: UInt64, scale: CGFloat) -> String {
        "\(name)|\(number(size.width))x\(number(size.height))|\(color)|\(number(scale))"
    }

    static func number(_ v: CGFloat) -> String {
        guard v.isFinite, abs(v) < 1_000_000_000, v == v.rounded() else { return "\(v)" }
        return String(Int(v))
    }

    private func load(_ e: Element, from source: LoomImageSource) {
        let name = e.style.image
        let size = bounds.size
        let scale = contentsScale
        let transforms = source.appliesTransforms(name)
        let options = transforms ? ImageLayer.options(e) : LoomImageOptions()
        bakesTransforms = transforms
        if transforms {
            if cornerRadius != 0 { cornerRadius = 0 }
            if filters != nil { filters = nil }
            hasFilters = false
        }
        let space = sourceRasterSpace(e, source)
        let k = SourceKey(name: name, width: size.width, height: size.height, scale: scale, options: transforms ? options : nil, space: space)
        guard k != sourceKey else { return }
        let sameContent = contents != nil && sourceKey.map { source.contentIdentity($0.name) == source.contentIdentity(name) } == true
        reset(keepContents: true)
        sourceKey = k
        if sourceResizes != transforms {
            sourceResizes = transforms
            let gravity: CALayerContentsGravity = transforms ? .resize : .resizeAspect
            if appliedGravity != gravity { contentsGravity = gravity }
        }
        guard size.width > 0, size.height > 0 else {
            contents = nil
            return
        }
        let handedOff = ImageLayer.handoff.isEmpty ? nil
            : ImageLayer.handoff[k.string] ?? ImageLayer.identityHandoffKey(name, source: source).flatMap { ImageLayer.handoff[$0] }
        if let previous = handedOff { contents = previous }
        let g = generation
        deliveredNow = false
        let deliver: (CGImage?, Bool) -> Void = { [weak self] image, animated in
            guard let self = self, self.generation == g else { return }
            let loading = LoomImageLoad.loading === self
            if loading {
                self.deliveredNow = true
                if let image, image === LoomImageLoad.offered { return }
            }
            let image = space.flatMap { space in image.map { LoomRasterSpace.drawn($0, space: space) } } ?? image
            guard !loading, LoomFrameCommit.queuesHostWork else {
                self.applyLoaded(image, animated: animated)
                return
            }
            LoomFrameCommit.perform { [weak self] in
                guard let self = self, self.generation == g else { return }
                self.applyLoaded(image, animated: animated)
            }
        }
        let outer = (LoomImageLoad.loading, LoomImageLoad.offered)
        LoomImageLoad.loading = self
        LoomImageLoad.offered = nil
        request = transforms ? source.loadImage(name, size: size, scale: scale, options: options, update: deliver) : source.loadImage(name, size: size, scale: scale, update: deliver)
        (LoomImageLoad.loading, LoomImageLoad.offered) = outer
        if request?.tracksViewportPriority == true { imageRenderer?.trackImagePriority(self) }
        if !deliveredNow, handedOff == nil, !sameContent, generation == g, contents != nil { contents = nil }
    }

    private func applyLoaded(_ image: CGImage?, animated: Bool) {
        if animated, image != nil {
            let fade = CABasicAnimation(keyPath: "contents")
            fade.duration = 0.2
            add(fade, forKey: "contents")
        }
        if animating {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            contents = image
            CATransaction.commit()
        } else {
            contents = image
        }
        if LoomShaders.live > 0 { LoomShaders.contentsChanged() }
    }

    static func image(for e: Element, size: CGSize, theme: LoomTheme, scale: CGFloat) -> CGImage? {
        let color = theme.color(e.effectiveForeground, default: "accent")
        let k = "\(e.style.image)|\(size.width)x\(size.height)|\(colorKey(color))|\(scale)|i\(theme.resolvedImageScale(fallback: scale))" + (theme.symbolsOnly ? "|symbol" : "")
        if let c = cache.get(k) { return c }
        let img = theme.images?(e.style.image) ?? (!theme.symbolsOnly && LoomImageNames.isWatched(e.style.image) ? nil : render(e.style.image, size: size, color: color, scale: scale, weight: e.effectiveFont.weight, symbolsOnly: theme.symbolsOnly))
        cache.set(k, img)
        return img
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        if let source = source, source.handles(e.style.image) {
            load(e, from: source)
            return
        }
        bakesTransforms = false
        if request != nil { reset() }
        let mode = e.style.contentMode
        let gravity = ImageLayer.gravity(mode)
        sourceResizes = nil
        if appliedGravity != gravity { contentsGravity = gravity }
        if ImageLayer.clips(mode), !masksToBounds { masksToBounds = true }
        let name = stateImage ?? e.style.image
        if !theme.symbolsOnly, !LoomImageNames.watched.isEmpty, LoomImageNames.watched[name] != nil { LoomImageNames.note(self, name: name, theme: theme) }
        guard !name.isEmpty else {
            if !key.isEmpty, contents != nil, e.style.crossfade > 0 { crossfade(e.style.crossfade) }
            key = "-"
            fixed = nil
            contents = nil
            return
        }
        let color = theme.color(e.effectiveForeground, default: "accent")
        let scale = contentsScale
        let space: CGColorSpace? = rasterSpace !== LoomRasterSpace.sRGB && LoomRasterSpace.inRowGroup(e) ? rasterSpace : nil
        let colorKey = ImageLayer.colorKey(color)
        let tintKey = stateTint.map { ImageLayer.colorKey($0) }
        let imageScale = theme.resolvedImageScale(fallback: scale)
        if tintKey == nil, let f = fixed, contents != nil, f.name == name, f.mode == mode, f.color == colorKey, f.scale == scale, f.imageScale == imageScale, f.space === space { return }
        fixed = nil
        let size = bounds.size == .zero ? CGSize(width: 20, height: 20) : bounds.size
        let base = ImageLayer.renderKey(name, size: size, color: colorKey, scale: scale) + "|i\(imageScale)" + (theme.symbolsOnly ? "|symbol" : "") + (space.map { "|\(UInt(bitPattern: ObjectIdentifier($0).hashValue))" } ?? "") + (mode.hasPrefix("slice") || mode.hasPrefix("nine") ? "|" + mode : "")
        let k = tintKey.map { base + "|tint\($0)" } ?? base
        guard k != key else { return }
        let changed = !key.isEmpty && (!key.hasPrefix(name + "|") || shownTint != tintKey)
        shownTint = tintKey
        let hadImage = contents != nil
        key = k
        let image: CGImage?
        if let cached = ImageLayer.cache.get(k) {
            image = cached
        } else {
            let plain: CGImage?
            if tintKey != nil, let c = ImageLayer.cache.get(base) {
                plain = c
            } else {
                let themed = theme.images?(name)
                ImageLayer.noteThemed(name, themed != nil)
                plain = (themed ?? (!theme.symbolsOnly && LoomImageNames.isWatched(name) ? nil : ImageLayer.render(name, size: size, color: color, scale: scale, weight: e.effectiveFont.weight, symbolsOnly: theme.symbolsOnly))).map { image in space.map { LoomRasterSpace.drawn(image, space: $0) } ?? image }.map { image in LoomImageTransform.nine(mode).flatMap { ImageLayer.nine(image, insets: $0, size: size, scale: scale) } ?? image }
                ImageLayer.cache.set(base, plain)
            }
            image = stateTint.flatMap { tint in plain.flatMap { ImageLayer.tinted($0, tint) } } ?? plain
            if stateTint != nil { ImageLayer.cache.set(k, image) }
        }
        if changed, e.style.crossfade > 0, image != nil {
            if hadImage { crossfade(e.style.crossfade) } else { fadeIn(e.style.crossfade) }
        }
        contents = image
        if image != nil, tintKey == nil, LoomImageTransform.nine(mode) == nil, ImageLayer.themedNames[name] == true {
            fixed = Fixed(name: name, mode: mode, color: colorKey, scale: scale, imageScale: imageScale, space: space)
        }
        let center = LoomImageTransform.slice(mode).flatMap { insets in image.map { LoomImageTransform.contentsCenter(insets, imageSize: CGSize(width: CGFloat($0.width) / imageScale, height: CGFloat($0.height) / imageScale)) } } ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        if contentsCenter != center { contentsCenter = center }
    }

    static func tinted(_ image: CGImage, _ color: CGColor) -> CGImage? {
        guard let ctx = LoomRasterSpace.context(width: image.width, height: image.height, space: image.colorSpace ?? LoomRasterSpace.sRGB) else { return nil }
        let r = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.clip(to: r, mask: image)
        ctx.setFillColor(color)
        ctx.fill(r)
        return ctx.makeImage()
    }

    private func crossfade(_ duration: Double) {
        let a = CABasicAnimation(keyPath: "contents")
        a.duration = duration
        add(a, forKey: "contents")
    }

    private func fadeIn(_ duration: Double) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = NSNumber(value: Float(0))
        a.toValue = NSNumber(value: opacity)
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        add(a, forKey: "opacity")
    }

    static func nine(_ image: CGImage, insets: NSEdgeInsets, size: CGSize, scale: CGFloat) -> CGImage? {
        guard let (pw, ph) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale, rounding: .towardZero), let bitmap = LoomBitmap(width: pw, height: ph, space: LoomRasterSpace.sRGB) else { return nil }
        let ctx = bitmap.context
        ctx.scaleBy(x: scale, y: scale)
        ctx.interpolationQuality = .high
        LoomImageTransform.drawSlice(image, in: ctx, bounds: CGRect(origin: .zero, size: size), insets: insets, scale: scale)
        return bitmap.makeImage()
    }

    static func isSymbolName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 46 }
    }

    static func render(_ name: String, size: CGSize, color: CGColor, scale: CGFloat, weight: String?, symbolsOnly: Bool = false) -> CGImage? {
        guard let (pw, ph) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale, rounding: .towardZero),
              !symbolsOnly || pw * ph <= 512 * 512 else { return nil }
        var image: NSImage? = nil
        let scheme = name.utf8.contains(58)
        if #available(macOS 11.0, *), !scheme, isSymbolName(name) {
            let config = NSImage.SymbolConfiguration(pointSize: min(size.width, size.height) * 0.8, weight: LoomTheme.weight(weight ?? "regular"))
            image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        }
        if symbolsOnly && image == nil { return nil }
        if image == nil, !scheme, LoomRuntimeLimits.isPlainImageName(name) { image = NSImage(named: name) }
        guard let bitmap = LoomBitmap(width: pw, height: ph, space: LoomRasterSpace.sRGB) else { return nil }
        let ctx = bitmap.context
        ctx.scaleBy(x: scale, y: scale)
        if let img = image {
            let s = img.size
            let f = min(size.width / max(s.width, 1), size.height / max(s.height, 1))
            let r = CGRect(x: (size.width - s.width * f) / 2, y: (size.height - s.height * f) / 2, width: s.width * f, height: s.height * f)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            img.draw(in: r)
            NSGraphicsContext.restoreGraphicsState()
            ctx.setBlendMode(.sourceIn)
            ctx.setFillColor(color)
            ctx.fill(CGRect(origin: .zero, size: size))
        } else {
            ctx.setFillColor(color)
            ctx.fillEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.2, dy: size.height * 0.2))
        }
        return bitmap.makeImage()
    }
}

enum LoomSwitchMotion {
    static let response = 0.47
    static let dampingFraction = 0.7
    static let settlingDuration = 0.9879858824571184
    static let interactionDuration = 0.2

    static func spring(_ keyPath: String, from: Any, to: Any) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: keyPath)
        let frequency = 2 * Double.pi / response
        a.mass = 1
        a.stiffness = frequency * frequency
        a.damping = 2 * dampingFraction * frequency
        a.duration = settlingDuration
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        a.fromValue = from
        a.toValue = to
        return a
    }

    static func interaction(_ keyPath: String, from: Any, to: Any) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.duration = interactionDuration
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.fromValue = from
        a.toValue = to
        return a
    }

    static func sample(_ a: CASpringAnimation, elapsed: TimeInterval) -> (position: CGPoint, velocity: CGPoint)? {
        guard let from = (a.fromValue as? NSValue)?.pointValue, let to = (a.toValue as? NSValue)?.pointValue else { return nil }
        let rate = a.damping / (2 * a.mass)
        let frequency = sqrt(a.stiffness / a.mass - rate * rate)
        let time = max(0, elapsed)
        let decay = exp(-rate * time)
        func component(_ from: CGFloat, _ to: CGFloat) -> (CGFloat, CGFloat) {
            let displacement = Double(from - to)
            let initialVelocity = Double(to - from) * a.initialVelocity
            let coefficient = (initialVelocity + rate * displacement) / frequency
            let value = displacement * cos(frequency * time) + coefficient * sin(frequency * time)
            let velocity = frequency * (-displacement * sin(frequency * time) + coefficient * cos(frequency * time)) - rate * value
            return (to + decay * value, decay * velocity)
        }
        let x = component(from.x, to.x), y = component(from.y, to.y)
        return (CGPoint(x: x.0, y: y.0), CGPoint(x: x.1, y: y.1))
    }

    static func onColor(_ color: CGColor) -> CGColor {
        guard let c = color.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil), let p = c.components, p.count >= 3 else { return color }
        let lightness = 0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]
        let maxC = max(p[0], p[1], p[2]), minC = min(p[0], p[1], p[2])
        let saturation = maxC == 0 ? 0 : (maxC - minC) / maxC
        guard lightness > 0.8, saturation < 0.1 else { return color }
        return LoomTheme.rgb(0x8a8a8a, c.alpha)
    }

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

final class ToggleLayer: LoomLayer {
    let track = CALayer()
    let slider = CALayer()
    let knob = CALayer()
    private(set) var isOn = false
    private(set) var lifted = false
    private(set) var dragOffset: CGFloat = 0
    private var configured = false
    private var onColor: CGColor?
    private var offColor: CGColor?
    private var onSource: CGColor?
    private var onDerived: CGColor?
    private var knobDisabled: Bool?

    override func commonInit() {
        super.commonInit()
        knob.backgroundColor = LoomTheme.rgb(0xffffff)
        knob.shadowColor = LoomTheme.rgb(0)
        knob.shadowOpacity = 0.12
        knob.shadowRadius = 0.5
        knob.shadowOffset = CGSize(width: 0, height: -0.5)
        knob.zPosition = 1
        addSublayer(track)
        addSublayer(slider)
        slider.addSublayer(knob)
    }

    var unit: CGFloat { max(0, min(bounds.width / 44, bounds.height / 24)) }
    var travel: CGFloat { 14 * unit }

    private var trackFrame: CGRect {
        let s = unit
        return CGRect(x: bounds.midX - 22 * s, y: bounds.midY - 10 * s, width: 44 * s, height: 20 * s)
    }

    func thumbFrame(lifted: Bool) -> CGRect {
        let s = unit, t = trackFrame
        let size = CGSize(width: (lifted ? 40 : 26) * s, height: (lifted ? 24 : 16) * s)
        let center = CGPoint(x: t.minX + 15 * s, y: t.midY)
        return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    private var sliderPosition: CGPoint {
        CGPoint(x: bounds.midX + 14 * unit * (isOn ? 1 : 0), y: bounds.midY)
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let on = e.style.value != 0
        let disabled = e.style.disabled
        if disabled {
            let c = theme.color(e.style.disabledTint, default: "disabledTrack")
            onColor = c
            offColor = c
        } else {
            let accent = theme.color(e.style.tint, default: "accent")
            if accent !== onSource {
                onSource = accent
                onDerived = LoomSwitchMotion.onColor(accent)
            }
            onColor = onDerived
            offColor = theme.color(e.style.offTint, default: "track")
        }
        let animated = configured && on != isOn
        configured = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if knobDisabled != disabled {
            knobDisabled = disabled
            knob.backgroundColor = LoomTheme.rgb(0xffffff, disabled ? 0.6 : 1)
        }
        if disabled, lifted { setLifted(false, animated: false) }
        apply(on, animated: animated)
        CATransaction.commit()
    }

    func move(to on: Bool, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        apply(on, animated: animated)
        CATransaction.commit()
    }

    private func apply(_ on: Bool, animated: Bool) {
        guard let color = on ? onColor : offColor else { return }
        if on != isOn {
            let previousPosition = slider.presentation()?.position ?? slider.position
            let previousSpring = slider.animation(forKey: "switchPosition") as? CASpringAnimation
            let previousColor = track.presentation()?.backgroundColor ?? track.backgroundColor
            isOn = on
            slider.position = sliderPosition
            track.backgroundColor = color
            if animated && !LoomSwitchMotion.reduceMotion {
                var position = previousPosition
                var velocity = CGPoint.zero
                if let previousSpring, let s = LoomSwitchMotion.sample(previousSpring, elapsed: (slider.convertTime(CACurrentMediaTime(), from: nil) - previousSpring.beginTime) * Double(previousSpring.speed)) {
                    position = s.position
                    velocity = s.velocity
                }
                let move = LoomSwitchMotion.spring("position", from: NSValue(point: position), to: NSValue(point: slider.position))
                let distance = slider.position.x - position.x
                if abs(distance) > 0.0001 { move.initialVelocity = velocity.x / distance }
                move.beginTime = slider.convertTime(CACurrentMediaTime(), from: nil)
                slider.add(move, forKey: "switchPosition")
                if let previousColor {
                    let tint = LoomSwitchMotion.spring("backgroundColor", from: previousColor, to: color)
                    tint.beginTime = track.convertTime(CACurrentMediaTime(), from: nil)
                    track.add(tint, forKey: "switchTrack")
                }
            } else {
                slider.removeAnimation(forKey: "switchPosition")
                track.removeAnimation(forKey: "switchTrack")
            }
        } else if track.backgroundColor != color {
            track.removeAnimation(forKey: "switchTrack")
            track.backgroundColor = color
        }
    }

    func setDragOffset(_ offset: CGFloat, animated: Bool = false) {
        guard offset != dragOffset else { return }
        let previous = knob.presentation()?.transform.m41 ?? dragOffset
        dragOffset = offset
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        knob.transform = CATransform3DMakeTranslation(offset, 0, 0)
        if animated && !LoomSwitchMotion.reduceMotion {
            knob.add(LoomSwitchMotion.interaction("transform.translation.x", from: NSNumber(value: Double(previous)), to: NSNumber(value: Double(offset))), forKey: "switchOffset")
        } else {
            knob.removeAnimation(forKey: "switchOffset")
        }
        CATransaction.commit()
    }

    func setLifted(_ on: Bool, animated: Bool = true) {
        let target = on && !LoomSwitchMotion.reduceMotion
        guard target != lifted else { return }
        lifted = target
        let previousFrame = knob.presentation()?.frame ?? knob.frame
        let previousRadius = knob.presentation()?.cornerRadius ?? knob.cornerRadius
        let frame = thumbFrame(lifted: lifted)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        knob.frame = frame
        knob.cornerRadius = frame.height / 2
        if animated && !LoomSwitchMotion.reduceMotion {
            let group = CAAnimationGroup()
            group.duration = LoomSwitchMotion.interactionDuration
            group.animations = [
                LoomSwitchMotion.interaction("position", from: NSValue(point: CGPoint(x: previousFrame.midX, y: previousFrame.midY)), to: NSValue(point: CGPoint(x: frame.midX, y: frame.midY))),
                LoomSwitchMotion.interaction("bounds", from: NSValue(rect: CGRect(origin: .zero, size: previousFrame.size)), to: NSValue(rect: CGRect(origin: .zero, size: frame.size))),
                LoomSwitchMotion.interaction("cornerRadius", from: NSNumber(value: Double(previousRadius)), to: NSNumber(value: Double(knob.cornerRadius)))
            ]
            knob.add(group, forKey: "switchThumb")
        } else {
            knob.removeAnimation(forKey: "switchThumb")
        }
        CATransaction.commit()
    }

    func reset() {
        configured = false
        isOn = false
        lifted = false
        dragOffset = 0
        knob.transform = CATransform3DIdentity
        onColor = nil
        offColor = nil
        onSource = nil
        onDerived = nil
        knobDisabled = nil
        for l in [track, slider, knob] { l.removeAllAnimations() }
    }

    override func layoutContent() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let t = trackFrame
        track.frame = t
        track.cornerRadius = t.height / 2
        slider.bounds = CGRect(origin: .zero, size: bounds.size)
        slider.position = sliderPosition
        let frame = thumbFrame(lifted: lifted)
        knob.frame = frame
        knob.cornerRadius = frame.height / 2
        CATransaction.commit()
    }
}

final class BarLayer: LoomLayer {
    let track = CALayer()
    let fill = CALayer()
    let knob = CALayer()
    var fraction: CGFloat = 0
    var hasKnob = false
    var lineWidth: CGFloat?
    var knobColors: (ring: CGColor, disc: CGColor)?
    private(set) var linear: LoomLinearBar?
    var verticalPadding: Insets?
    private var verticalShape: CGSize?
    var knobSize: CGFloat?
    private var originFraction: CGFloat?
    private var knobShape: CGSize?
    private var tick: CALayer?

    override var motionActionless: Bool { linear != nil }
    private var knobDrawn: (d: CGFloat, scale: CGFloat, ring: CGColor, disc: CGColor)?
    private var linearShape: CGFloat?
    private var plainShape: (size: CGSize, knob: Bool, fill: CGFloat)?
    private var fillPainted: CGColor?
    private var trackPainted: CGColor?
    static let knobs = LoomImageCache<String>(byteLimit: 1 << 20, countLimit: 32)

    override func commonInit() {
        super.commonInit()
        fill.anchorPoint = .zero
        addSublayer(track)
        addSublayer(fill)
        knob.backgroundColor = LoomTheme.rgb(0xffffff)
        knob.shadowOpacity = 0.25
        knob.shadowRadius = 2
        knob.shadowOffset = CGSize(width: 0, height: 1)
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        configure(e, style: e.style, theme: theme)
    }

    func configureMotion(_ e: Element, style s: ElementStyle, theme: () -> LoomTheme) {
        guard let bar = linear, e.kind == .slider, let lw = s.lineWidth, bar.acceptsMotion(linear: s.linear) else {
            configure(e, style: s, theme: theme())
            return
        }
        let span = s.maxValue - s.minValue
        fraction = CGFloat(span > 0 ? max(0, min(1, (s.value - s.minValue) / span)) : 0)
        let width = max(0, lw)
        lineWidth = width
        bar.motion(playback: s.playback, fraction: fraction, lineWidth: width, bounds: bounds, scale: contentsScale, curve: curve)
    }

    func configure(_ e: Element, style s: ElementStyle, theme: LoomTheme) {
        let stepped = e.kind == .stepSlider
        let span = stepped ? Double(max(0, s.stepCount - 1)) : s.maxValue - s.minValue
        let low = stepped ? 0 : s.minValue
        fraction = CGFloat(span > 0 ? max(0, min(1, (s.value - low) / span)) : 0)
        hasKnob = e.kind == .slider || e.kind == .stepSlider
        lineWidth = e.kind == .slider ? s.lineWidth.map { max(0, $0) } : nil
        verticalPadding = e.kind == .slider && s.vertical ? s.padding : nil
        knobSize = e.kind == .slider && lineWidth == nil && verticalPadding == nil ? s.knob : nil
        originFraction = knobSize == nil ? nil : s.origin.map { CGFloat(span > 0 ? max(0, min(1, ($0 - low) / span)) : 0) }
        if let lw = lineWidth, s.linear != .null {
            let bar = linear ?? LoomLinearBar()
            if linear == nil {
                linear = bar
                for l in [track, fill, knob] { l.removeFromSuperlayer() }
                bar.attach(to: self)
            }
            bar.configure(s.snapshot, theme: theme, fraction: fraction, lineWidth: lw, bounds: bounds, scale: contentsScale, curve: curve, images: theme.images)
            return
        }
        let fillColor: CGColor
        if verticalPadding != nil {
            fillColor = theme.color(s.tint, default: "accent")
            knobColors = (theme.color(fraction == 0 ? s.offTint ?? s.borderColor : s.borderColor, default: "accent"), theme.color(s.foreground, default: "card"))
        } else if lineWidth != nil {
            fillColor = theme.color(s.tint, default: "accent")
            knobColors = (theme.color(s.borderColor, default: "separator"), theme.color(s.foreground, default: "card"))
        } else {
            fillColor = theme.color(s.tint ?? s.foreground, default: "accent")
            knobColors = nil
        }
        if fillPainted != fillColor {
            fill.backgroundColor = fillColor
            tick?.backgroundColor = fillColor
            fillPainted = fillColor
        }
        let trackColor = theme.color(s.background, default: "track")
        if trackPainted != trackColor {
            track.backgroundColor = trackColor
            trackPainted = trackColor
        }
        if linear != nil { resetLinear() }
        if hasKnob && knob.superlayer == nil { addSublayer(knob) }
        layoutContent()
    }

    func resetLinear() {
        guard let bar = linear else { return }
        bar.detach()
        linear = nil
        if track.superlayer == nil { insertSublayer(track, at: 0) }
        if fill.superlayer == nil { insertSublayer(fill, above: track) }
        linearShape = nil
        plainShape = nil
    }

    override func layoutContent() {
        if let bar = linear {
            bar.layout(bounds: bounds, scale: contentsScale)
            return
        }
        if verticalPadding != nil {
            layoutVertical()
            return
        }
        if verticalShape != nil { resetVertical() }
        if let d = knobSize {
            layoutKnob(d)
            return
        }
        if knobShape != nil { resetKnob() }
        if let lineWidth = lineWidth {
            layoutLinear(lineWidth)
            return
        }
        linearShape = nil
        let trackH: CGFloat = hasKnob ? 4 : bounds.height
        let y = (bounds.height - trackH) / 2
        let w = bounds.width * fraction
        if let p = plainShape, p.size == bounds.size, p.knob == hasKnob, fill.superlayer === self {
            if p.fill == w { return }
        } else {
            if hasKnob {
                knob.contents = nil
                knobDrawn = nil
                knob.backgroundColor = LoomTheme.rgb(0xffffff)
                knob.shadowOpacity = 0.25
            }
            if fill.superlayer !== self { insertSublayer(fill, above: track) }
            track.masksToBounds = false
            if #available(macOS 10.15, *) {
                fill.cornerCurve = .circular
                track.cornerCurve = .circular
            }
            fill.cornerRadius = trackH / 2
            fill.position = CGPoint(x: 0, y: y)
            track.frame = CGRect(x: 0, y: y, width: bounds.width, height: trackH)
            track.cornerRadius = trackH / 2
            if hasKnob { knob.cornerRadius = bounds.height / 2 }
        }
        plainShape = (bounds.size, hasKnob, w)
        fill.bounds = CGRect(x: 0, y: 0, width: w, height: trackH)
        if hasKnob {
            let d = bounds.height
            knob.frame = CGRect(x: max(0, min(bounds.width - d, w - d / 2)), y: 0, width: d, height: d)
        }
    }

    func verticalGeometry() -> (knob: CGFloat, top: CGFloat, length: CGFloat, content: CGRect)? {
        guard let p = verticalPadding else { return nil }
        let content = CGRect(x: p.leading, y: p.top, width: max(0, bounds.width - p.horizontal), height: max(0, bounds.height - p.vertical))
        let d = content.width
        return (d, content.minY + d / 2, max(0, content.height - d), content)
    }

    private func pixelRound(_ v: CGFloat) -> CGFloat {
        let s = max(1, contentsScale)
        return (v * s).rounded() / s
    }

    func knobFraction(atX x: CGFloat) -> CGFloat {
        guard let d = knobSize else { return max(0, min(1, x / max(1, bounds.width))) }
        return max(0, min(1, (x - d / 2) / max(1, bounds.width - d)))
    }

    private func resetKnob() {
        knobShape = nil
        plainShape = nil
        tick?.removeFromSuperlayer()
        tick = nil
        knob.contents = nil
        knob.shadowRadius = 2
        knob.shadowOffset = CGSize(width: 0, height: 1)
        knob.shadowColor = LoomTheme.rgb(0x000000)
    }

    private func layoutKnob(_ d: CGFloat) {
        plainShape = nil
        linearShape = nil
        let trackH: CGFloat = 2
        let shape = CGSize(width: d, height: bounds.height)
        if knobShape != shape {
            knobShape = shape
            if fill.superlayer !== self { insertSublayer(fill, above: track) }
            if knob.superlayer !== self { addSublayer(knob) }
            track.masksToBounds = false
            track.cornerRadius = 0
            fill.cornerRadius = 0
            knob.contents = nil
            knobDrawn = nil
            knob.borderWidth = 0
            knob.backgroundColor = nil
            knob.cornerRadius = 0
            knob.shadowOpacity = 0
        }
        let trackFrame = CGRect(x: d / 2, y: ((bounds.height - trackH) / 2).rounded(.down), width: max(1, bounds.width - d), height: trackH)
        if track.frame != trackFrame { track.frame = trackFrame }
        let current = trackFrame.minX + trackFrame.width * fraction
        let start = originFraction.map { trackFrame.minX + trackFrame.width * $0 } ?? trackFrame.minX
        let fillFrame = CGRect(x: min(start, current), y: trackFrame.minY, width: abs(current - start), height: trackH)
        if fill.frame != fillFrame { fill.frame = fillFrame }
        if originFraction != nil {
            let t = tick ?? CALayer()
            if tick == nil {
                tick = t
                t.backgroundColor = fillPainted
                insertSublayer(t, below: knob)
            }
            let tickFrame = CGRect(x: start - 2, y: ((bounds.height - 12) / 2).rounded(.down), width: 4, height: 12)
            if t.frame != tickFrame { t.frame = tickFrame }
        } else if let t = tick {
            t.removeFromSuperlayer()
            tick = nil
        }
        let scale = max(1, contentsScale)
        let x = current - d / 2
        let snapped = (x * scale).rounded(.down) / scale
        let shift = ((x - snapped) * scale * 16).rounded() / 16
        let pad = BarLayer.knobPad
        let knobFrame = CGRect(x: snapped - pad, y: ((bounds.height - d) / 2).rounded(.down) - pad, width: d + pad * 2 + 1 / scale, height: d + pad * 2)
        if knob.frame != knobFrame { knob.frame = knobFrame }
        if knob.contentsScale != contentsScale { knob.contentsScale = contentsScale }
        let clipLeft = max(0, -knobFrame.minX), clipRight = max(0, knobFrame.maxX - bounds.width)
        knob.contents = BarLayer.shadowedKnobImage(d, shift: shift, scale: scale, clipLeft: clipLeft, clipRight: clipRight)
    }

    static let knobPad: CGFloat = 3

    static func shadowedKnobImage(_ d: CGFloat, shift: CGFloat, scale: CGFloat, clipLeft: CGFloat = 0, clipRight: CGFloat = 0) -> CGImage? {
        let key = "s|\(d)|\(shift)|\(scale)|\(clipLeft)|\(clipRight)"
        if let hit = knobs.get(key), let image = hit { return image }
        let side = d + knobPad * 2
        let w = Int(((side + 1 / scale) * scale).rounded(.up)), h = Int((side * scale).rounded(.up))
        guard w > 0, w < 1024, h < 1024, let bitmap = LoomBitmap(width: w, height: h, space: LoomRasterSpace.sRGB) else { return nil }
        let ctx = bitmap.context
        ctx.scaleBy(x: scale, y: scale)
        if clipLeft > 0 || clipRight > 0 {
            ctx.clip(to: CGRect(x: clipLeft, y: 0, width: max(0, side + 1 / scale - clipLeft - clipRight), height: side))
        }
        ctx.setShadow(offset: CGSize(width: 0, height: -0.5 * scale), blur: 1.5 * scale, color: LoomTheme.rgb(0x000000, 0.5))
        ctx.setFillColor(LoomTheme.rgb(0xffffff))
        ctx.fillEllipse(in: CGRect(x: knobPad + shift / scale, y: knobPad, width: d, height: d))
        let image = bitmap.makeImage()
        knobs.set(key, image)
        return image
    }

    private func resetVertical() {
        verticalShape = nil
        plainShape = nil
        linearShape = nil
        knob.borderWidth = 0
        knob.shadowRadius = 2
        knob.shadowOffset = CGSize(width: 0, height: 1)
        knob.shadowColor = LoomTheme.rgb(0x000000)
    }

    private func layoutVertical() {
        guard let g = verticalGeometry(), let colors = knobColors else { return }
        plainShape = nil
        linearShape = nil
        let trackW = lineWidth ?? 4
        let shape = CGSize(width: g.knob, height: trackW)
        if verticalShape != shape {
            verticalShape = shape
            if fill.superlayer !== self { insertSublayer(fill, above: track) }
            track.masksToBounds = false
            fill.masksToBounds = false
            if #available(macOS 10.15, *) {
                fill.cornerCurve = .continuous
                track.cornerCurve = .continuous
            }
            track.cornerRadius = trackW / 2
            fill.cornerRadius = trackW / 2
            knob.contents = nil
            knobDrawn = nil
            knob.cornerRadius = g.knob / 2
            knob.borderWidth = 2
            knob.shadowColor = LoomTheme.rgb(0x000000, 0.3)
            knob.shadowOpacity = 1
            knob.shadowRadius = 5
            knob.shadowOffset = CGSize(width: 0, height: 2)
        }
        if knob.backgroundColor != colors.disc { knob.backgroundColor = colors.disc }
        if knob.borderColor != colors.ring { knob.borderColor = colors.ring }
        if knob.contentsScale != contentsScale { knob.contentsScale = contentsScale }
        let x = pixelFloor(g.content.midX - trackW / 2)
        let trackFrame = CGRect(x: x, y: g.top, width: trackW, height: g.length)
        if track.frame != trackFrame { track.frame = trackFrame }
        let knobY = pixelRound(g.top - g.knob / 2 + (1 - fraction) * g.length)
        let knobFrame = CGRect(x: pixelFloor(g.content.midX - g.knob / 2), y: knobY, width: g.knob, height: g.knob)
        if knob.frame != knobFrame { knob.frame = knobFrame }
        let fillTop = knobY + g.knob / 2
        let fillFrame = CGRect(x: x, y: fillTop, width: trackW, height: max(0, g.top + g.length - fillTop))
        if fill.frame != fillFrame { fill.frame = fillFrame }
    }

    private func pixelFloor(_ v: CGFloat) -> CGFloat {
        let s = max(1, contentsScale)
        return floor(v * s) / s
    }

    private func layoutLinear(_ lineWidth: CGFloat) {
        plainShape = nil
        if linearShape != lineWidth {
            linearShape = lineWidth
            track.cornerRadius = lineWidth / 2
            track.masksToBounds = true
            if fill.superlayer !== track { track.addSublayer(fill) }
            fill.cornerRadius = lineWidth / 2
            fill.masksToBounds = true
            if #available(macOS 10.15, *) {
                fill.cornerCurve = .continuous
                track.cornerCurve = .continuous
            }
            knob.cornerRadius = 0
            knob.backgroundColor = nil
            knob.shadowOpacity = 0
        }
        let y = pixelFloor((bounds.height - lineWidth) / 2)
        let w = pixelFloor(bounds.width * fraction)
        let trackFrame = CGRect(x: 0, y: y, width: bounds.width, height: lineWidth)
        if track.frame != trackFrame { track.frame = trackFrame }
        let fillFrame = CGRect(x: 0, y: 0, width: w, height: lineWidth)
        if fill.frame != fillFrame { fill.frame = fillFrame }
        let d = bounds.height
        let knobFrame = CGRect(x: max(0, min(w - d / 2, bounds.width - d)), y: 0, width: d, height: d)
        if knob.frame != knobFrame { knob.frame = knobFrame }
        if knob.contentsScale != contentsScale { knob.contentsScale = contentsScale }
        guard let colors = knobColors else { return }
        if let drawn = knobDrawn, knob.contents != nil, drawn.d == d, drawn.scale == contentsScale, drawn.ring == colors.ring, drawn.disc == colors.disc { return }
        knob.contents = BarLayer.knobImage(d, scale: contentsScale, ring: colors.ring, disc: colors.disc)
        knobDrawn = (d, contentsScale, colors.ring, colors.disc)
    }

    static func knobImage(_ d: CGFloat, scale: CGFloat, ring: CGColor, disc: CGColor) -> CGImage? {
        let key = "\(d)|\(scale)|\(ImageLayer.colorKey(ring))|\(ImageLayer.colorKey(disc))"
        if let hit = knobs.get(key), let image = hit { return image }
        let px = Int((d * scale).rounded(.up))
        guard px > 0, px < 1024, let bitmap = LoomBitmap(width: px, height: px, space: LoomRasterSpace.sRGB) else { return nil }
        let ctx = bitmap.context
        ctx.scaleBy(x: scale, y: scale)
        let rect = CGRect(x: 0, y: 0, width: d, height: d)
        ctx.setFillColor(ring)
        ctx.fillEllipse(in: rect)
        ctx.setFillColor(disc)
        ctx.fillEllipse(in: rect.insetBy(dx: 1, dy: 1))
        let image = bitmap.makeImage()
        knobs.set(key, image)
        return image
    }

    func trackFrame() -> CGRect {
        CGRect(x: 0, y: (bounds.height - (hasKnob ? 4 : bounds.height)) / 2, width: bounds.width, height: hasKnob ? 4 : bounds.height)
    }
}

final class SpinnerLayer: LoomLayer {
    static let fins = 12
    static let step: CFTimeInterval = 0.04
    private static var frameCache: [SpinnerKey: [CGImage]] = [:]
    private static var phases: [ObjectIdentifier: CFTimeInterval] = [:]
    private var color: CGColor?
    private var phaseStart: CFTimeInterval = 0
    private var key: SpinnerKey?

    struct SpinnerKey: Hashable {
        let color: UInt64
        let width: CGFloat
        let height: CGFloat
        let scale: CGFloat
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        color = theme.color(e.style.foreground ?? e.style.tint, default: "text")
        let id = ObjectIdentifier(e)
        if let start = SpinnerLayer.phases[id] {
            phaseStart = start
        } else {
            if SpinnerLayer.phases.count > 64 { SpinnerLayer.phases.removeAll() }
            phaseStart = convertTime(CACurrentMediaTime(), from: nil)
            SpinnerLayer.phases[id] = phaseStart
        }
        updateFins()
    }

    override func layoutContent() { updateFins() }

    func reset() {
        removeAnimation(forKey: "spin")
        contents = nil
        color = nil
        key = nil
    }

    private func updateFins() {
        guard let color = color else { return }
        let k = SpinnerKey(color: ImageLayer.colorKey(color), width: bounds.width, height: bounds.height, scale: contentsScale)
        if k == key, let a = animation(forKey: "spin"), a.beginTime == phaseStart { return }
        key = k
        guard let frames = SpinnerLayer.frames(k, color: color) else {
            removeAnimation(forKey: "spin")
            contents = nil
            return
        }
        contents = frames[0]
        let a = CAKeyframeAnimation(keyPath: "contents")
        a.values = frames
        a.calculationMode = .discrete
        a.keyTimes = (0...frames.count).map { NSNumber(value: Double($0) / Double(frames.count)) }
        a.duration = SpinnerLayer.step * Double(frames.count)
        a.repeatCount = .infinity
        a.beginTime = phaseStart
        a.isRemovedOnCompletion = false
        if #available(macOS 12.0, *) {
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 25, maximum: 25, preferred: 25)
        }
        add(a, forKey: "spin")
    }

    static func purgeFrames() {
        frameCache.removeAll()
    }

    static func frames(_ k: SpinnerKey, color: CGColor) -> [CGImage]? {
        if let cached = frameCache[k] { return cached }
        var result: [CGImage] = []
        for phase in 0..<fins {
            guard let image = drawFins(width: k.width, height: k.height, scale: k.scale, color: color, phase: phase) else { return nil }
            result.append(image)
        }
        if frameCache.count >= 16 { frameCache.removeAll() }
        frameCache[k] = result
        return result
    }

    static func drawFins(width: CGFloat, height: CGFloat, scale: CGFloat, color: CGColor, phase: Int) -> CGImage? {
        guard let (pw, ph) = LoomRuntimeLimits.bitmap(width: width, height: height, scale: scale), let bitmap = LoomBitmap(width: pw, height: ph, space: LoomRasterSpace.sRGB) else { return nil }
        let ctx = bitmap.context
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: height)
        ctx.scaleBy(x: 1, y: -1)
        let length = min(width, height)
        ctx.translateBy(x: width / 2, y: height / 2)
        let path = CGMutablePath()
        let lineWidth = 0.0859375 * length
        let lineStart = 0.234375 * length
        let lineEnd = 0.421875 * length
        path.move(to: CGPoint(x: 0, y: lineStart))
        path.addLine(to: CGPoint(x: 0, y: lineEnd))
        for i in 0..<fins {
            let alpha = max(pow(0.85, CGFloat((fins - i + phase) % fins)), 0.15)
            ctx.setLineWidth(lineWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setStrokeColor(color.copy(alpha: alpha) ?? color)
            ctx.addPath(path)
            ctx.closePath()
            ctx.strokePath()
            ctx.rotate(by: 2 * .pi / CGFloat(fins))
        }
        return bitmap.makeImage()
    }
}

final class ScrollLayer: LoomLayer {
    let content = CALayer()
    var lastOffset = CGPoint(x: -1, y: -1)
    var lastContentSize = CGSize.zero
    let indicator = CALayer()
    var horizontal = false
    var showsIndicator = true {
        didSet {
            guard !showsIndicator, oldValue else { return }
            hideIndicator()
        }
    }
    private var bend: LoomScrollBend?
    var bendsBottom = false {
        didSet {
            guard bendsBottom != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            if bendsBottom, let bend = LoomScrollBend() {
                self.bend = bend
                insertSublayer(bend.clip, below: indicator)
                insertSublayer(bend.edge, below: indicator)
                bend.viewport.addSublayer(content)
            } else if let bend {
                insertSublayer(content, below: indicator)
                bend.remove()
                self.bend = nil
            }
        }
    }

    static func holding(_ content: CALayer) -> ScrollLayer? {
        let parent = content.superlayer
        let scroll = parent as? ScrollLayer ?? parent?.superlayer?.superlayer as? ScrollLayer
        return scroll?.content === content ? scroll : nil
    }

    var revealFrom: CGPoint?
    var revealTarget: CGFloat = 0
    var glideTrack: LoomGlideTrack?
    var glideChanged: (() -> Void)?
    var trackingBlend: LoomTrackingBlend?
    var glidePins: [CALayer] = []
    var glideLead: CGFloat = 0
    var glideBehind: CGFloat = 0
    var glideReach: CGFloat = 0
    private static let glideOriginKey = "loomGlideOrigin"

    func shiftGlideOrigin(by delta: CGFloat) {
        let origin = (content.value(forKey: Self.glideOriginKey) as? CGFloat) ?? 0
        content.setValue(origin + delta, forKey: Self.glideOriginKey)
    }

    var presentedGlideOffset: CGFloat? {
        guard let presented = content.presentation() else { return nil }
        let current = (content.value(forKey: Self.glideOriginKey) as? CGFloat) ?? 0
        let previous = (presented.value(forKey: Self.glideOriginKey) as? CGFloat) ?? 0
        return -presented.position.y + current - previous
    }
    private var appliedOffset = CGPoint.zero
    private var appliedContentSize = CGSize.zero
    var contentStamp = LoomFollowStamp(serial: 0, at: 0)
    var minimalRevealActive = false
    weak var pendingRevealFlash: CALayer?

    override func commonInit() {
        super.commonInit()
        masksToBounds = true
        content.anchorPoint = .zero
        content.actions = ["position": NSNull(), "bounds": NSNull(), "sublayers": NSNull(), Self.glideOriginKey: NSNull()]
        indicator.actions = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull()]
        indicator.cornerRadius = 1.5
        indicator.opacity = 0
        addSublayer(content)
        addSublayer(indicator)
    }

    override var contentHost: CALayer { content }

    override func configure(_ e: Element, theme: LoomTheme) {
        indicator.backgroundColor = theme.color(nil, default: "secondary").copy(alpha: 0.6)
    }

    func apply(offset: CGPoint, contentSize: CGSize) {
        appliedOffset = offset
        appliedContentSize = contentSize
        bend?.layout(bounds.size)
        let s = max(1, contentsScale)
        let position = CGPoint(x: (-offset.x * s).rounded() / s, y: (-(offset.y - glideLead) * s).rounded() / s)
        if content.position != position { content.position = position }
        let size = CGRect(x: 0, y: 0, width: (contentSize.width * s).rounded() / s, height: (contentSize.height * s).rounded() / s)
        if content.bounds != size { content.bounds = size }
        mirrorDocument?.follow(content)
        let h = bounds.height
        guard !horizontal, showsIndicator, contentSize.height > h + 1 else {
            dropIndicatorFlash()
            if !showsIndicator { hideIndicator() }
            return
        }
        let knob = knobRect(offset: offset.y, contentSize: contentSize)
        if indicator.frame != knob { indicator.frame = knob }
    }

    static let scrollerHitWidth: CGFloat = 12
    static let knobWidth: CGFloat = 3
    static let expandedKnobWidth: CGFloat = 7
    static let knobInset: CGFloat = 2
    static let minimumKnob: CGFloat = 24
    static let squeezedKnob: CGFloat = 8

    private(set) var indicatorExpanded = false

    func setIndicatorExpanded(_ expanded: Bool) {
        guard indicatorExpanded != expanded else { return }
        indicatorExpanded = expanded
        let target = knobRect(offset: lastOffset.y, contentSize: lastContentSize)
        let from = indicator.presentation()?.frame ?? indicator.frame
        indicator.frame = target
        indicator.cornerRadius = target.width / 2
        if target != .zero, from != .zero, from != target {
            let bounds = CABasicAnimation(keyPath: "bounds")
            bounds.fromValue = NSValue(rect: CGRect(origin: .zero, size: from.size))
            let position = CABasicAnimation(keyPath: "position")
            position.fromValue = NSValue(point: CGPoint(x: from.midX, y: from.midY))
            let radius = CABasicAnimation(keyPath: "cornerRadius")
            radius.fromValue = from.width / 2
            for a in [bounds, position, radius] {
                a.duration = 0.15
                a.timingFunction = CAMediaTimingFunction(name: .easeOut)
                indicator.add(a, forKey: "expand." + (a.keyPath ?? ""))
            }
        }
        if expanded { showIndicator() } else { flashIndicator() }
    }

    var scrollerInsets = NSEdgeInsets()

    func knobRect(offset: CGFloat, contentSize: CGSize) -> CGRect {
        let s = max(1, contentsScale)
        let h = bounds.height
        guard contentSize.height > h else { return .zero }
        let maxY = contentSize.height - h
        let track = max(ScrollLayer.minimumKnob, h - scrollerInsets.top - scrollerInsets.bottom)
        let over = offset < 0 ? -offset : max(0, offset - maxY)
        let full = max(ScrollLayer.minimumKnob, track * h / contentSize.height)
        let ih = (max(ScrollLayer.squeezedKnob, full - over) * s).rounded() / s
        let y = ((scrollerInsets.top + (track - ih) * min(1, max(0, offset / maxY))) * s).rounded() / s
        let w = indicatorExpanded ? ScrollLayer.expandedKnobWidth : ScrollLayer.knobWidth
        return CGRect(x: bounds.width - ScrollLayer.knobInset - w, y: y, width: w, height: ih)
    }

    func showIndicator() {
        guard indicatorScrollable else { return }
        indicatorHideAt = .infinity
        stopIndicatorFade()
        if indicator.opacity != 1 { indicator.opacity = 1 }
    }

    var trail: ClosedRange<CGFloat>?
    var trailEnd: CFTimeInterval = 0
    static let residualPrefix = "loom.scroll."
    private var residualSerial = 0

    var localTime: CFTimeInterval { content.convertTime(CACurrentMediaTime(), from: nil) }

    var activeTrail: ClosedRange<CGFloat>? {
        guard let t = trail else { return nil }
        if localTime > trailEnd {
            trail = nil
            return nil
        }
        return t
    }

    func extendTrail(_ a: CGFloat, _ b: CGFloat, until end: CFTimeInterval) {
        let lo = min(a, b), hi = max(a, b)
        if let t = activeTrail {
            trail = min(t.lowerBound, lo)...max(t.upperBound, hi)
        } else {
            trail = lo...hi
        }
        trailEnd = max(trailEnd, end)
    }

    func shiftTrail(_ dy: CGFloat) {
        guard dy != 0, let t = activeTrail else { return }
        trail = (t.lowerBound + dy)...(t.upperBound + dy)
    }

    func addResidual(y: CGFloat, curve: LoomCurve, offset: CGFloat, counter: Bool = true) {
        guard y != 0 else { return }
        let a = curve.animation(keyPath: "position", from: NSValue(point: CGPoint(x: 0, y: y)), to: NSValue(point: .zero), additive: true)
        addResidual(a, from: offset - y, to: offset, counter: counter)
    }

    static let pinPrefix = "loom.pin."

    func addResidual(_ a: CAAnimation, from: CGFloat, to: CGFloat, counter: Bool = true) {
        residualSerial &+= 1
        addContentAnimation(a, forKey: ScrollLayer.residualPrefix + String(residualSerial), counter: counter)
        let speed = a.speed == 0 ? 1 : Double(a.speed)
        extendTrail(from, to, until: localTime + a.duration / speed + 0.05)
    }

    var counterKeys: Set<String> = []

    struct Navigation {
        var bottom: Bool
        var target: CGFloat
        var end: CFTimeInterval
        var timing: CAMediaTimingFunction
    }

    var navigation: Navigation?

    func navigate(bottom: Bool, target: CGFloat, duration: Double, timing: CAMediaTimingFunction) {
        navigation = Navigation(bottom: bottom, target: target, end: localTime + duration, timing: timing)
    }

    var activeNavigation: Navigation? {
        guard let n = navigation else { return nil }
        if localTime >= n.end {
            navigation = nil
            return nil
        }
        return n
    }

    private struct Record {
        let key: String
        let from: CGFloat
        let begin: CFTimeInterval
        let animation: CAAnimation
    }

    private var records: [Record] = []

    private func residual(_ r: Record, at time: CFTimeInterval) -> CGFloat {
        r.from * CGFloat(1 - LoomResidualCurve.progress(r.animation, elapsed: time - r.begin))
    }

    private func pruneRecords() {
        guard !records.isEmpty else { return }
        var list: [Record] = []
        swap(&list, &records)
        list.removeAll { content.animation(forKey: $0.key) == nil }
        swap(&list, &records)
    }

    func residualPositionY() -> CGFloat {
        pruneRecords()
        let glide = glideTrack.map { $0.residualPositionY(at: localTime, lead: glideLead) } ?? 0
        guard !records.isEmpty else { return glide }
        let now = localTime
        return records.reduce(glide) { $0 + residual($1, at: now) }
    }

    func foldResiduals(committed: CGFloat) -> CGFloat {
        pruneRecords()
        let own = records.filter { $0.key.hasPrefix(ScrollLayer.residualPrefix) && !counterKeys.contains($0.key) }
        guard own.count >= Renderer.residualFoldLimit, own.count == records.count else { return 0 }
        let now = localTime
        let remaining = own.reduce(CGFloat(0)) { $0 + residual($1, at: now) }
        for r in own {
            content.removeAnimation(forKey: r.key)
            mirror?.removeAnimation(forKey: r.key)
        }
        records.removeAll()
        return remaining
    }

    weak var mirrorDocument: LoomMediaScrollContainer.Document?
    var mirror: CALayer? { mirrorDocument?.layer }

    func addContentAnimation(_ a: CAAnimation, forKey key: String, counter: Bool = true) {
        content.add(a, forKey: key)
        mirror?.add(a, forKey: key)
        if mirror == nil { noteContentMotion() }
        if let b = a as? CABasicAnimation, let from = (b.fromValue as? NSValue)?.pointValue {
            let record = Record(key: key, from: from.y, begin: localTime, animation: b)
            var list: [Record] = []
            swap(&list, &records)
            list.append(record)
            swap(&list, &records)
        }
        guard counter else { return }
        if counterKeys.count > 32 { counterKeys = counterKeys.filter { content.animation(forKey: $0) != nil } }
        counterKeys.insert(key)
        for sub in content.sublayers ?? [] where sub.zPosition == 1 { ScrollLayer.counter(a, key: key, on: sub) }
    }

    static func counter(_ a: CAAnimation, key: String, on layer: CALayer) {
        func negated(_ value: Any?) -> NSValue? {
            guard let p = (value as? NSValue)?.pointValue else { return nil }
            return NSValue(point: CGPoint(x: -p.x, y: -p.y))
        }
        if let k = a as? CAKeyframeAnimation, k.isAdditive, let values = k.values, let c = k.copy() as? CAKeyframeAnimation {
            c.values = values.map { negated($0) ?? NSValue(point: .zero) }
            c.delegate = nil
            layer.add(c, forKey: ScrollLayer.pinPrefix + key)
            return
        }
        guard let b = a as? CABasicAnimation, let from = negated(b.fromValue), let c = b.copy() as? CABasicAnimation else { return }
        c.fromValue = from
        if let to = negated(b.toValue), (b.toValue as? NSValue)?.pointValue != .zero { c.toValue = to }
        c.delegate = nil
        layer.add(c, forKey: ScrollLayer.pinPrefix + key)
    }

    func syncPinned(_ layers: [CALayer], unpinned: [CALayer]) {
        if glideTrack != nil {
            glidePins.removeAll { pin in unpinned.contains { $0 === pin } }
            for l in layers where !glidePins.contains(where: { $0 === l }) { glidePins.append(l) }
        }
        for l in unpinned {
            for key in l.animationKeys() ?? [] where key.hasPrefix(ScrollLayer.pinPrefix) { l.removeAnimation(forKey: key) }
        }
        guard !counterKeys.isEmpty || !unpinned.isEmpty || layers.contains(where: { ($0.animationKeys() ?? []).contains { $0.hasPrefix(ScrollLayer.pinPrefix) } }) else { return }
        let keys = counterKeys.filter { content.animation(forKey: $0) != nil }
        counterKeys = keys
        for l in layers {
            let have = Set(l.animationKeys() ?? [])
            for key in have where key.hasPrefix(ScrollLayer.pinPrefix) && !keys.contains(String(key.dropFirst(ScrollLayer.pinPrefix.count))) { l.removeAnimation(forKey: key) }
            for key in keys where !have.contains(ScrollLayer.pinPrefix + key) {
                if let a = content.animation(forKey: key) { ScrollLayer.counter(a, key: key, on: l) }
            }
        }
    }

    func glideAhead(at y: CGFloat) -> ClosedRange<CGFloat>? {
        guard glideReach != 0 || glideBehind != 0 else { return nil }
        return (y + min(0, glideReach, glideBehind))...(y + max(0, glideReach, glideBehind))
    }

    func clearGlideLead() {
        guard glideLead != 0 else { return }
        glideLead = 0
        apply(offset: appliedOffset, contentSize: appliedContentSize)
    }

    var hasResiduals: Bool {
        guard !records.isEmpty else { return false }
        pruneRecords()
        return !records.isEmpty
    }

    func residualOffsetY() -> CGFloat {
        -residualPositionY()
    }

    func dropResiduals() {
        navigation = nil
        records.removeAll()
        let glided = glideTrack != nil || trackingBlend != nil
        dropTrackingBlend()
        glideTrack = nil
        glidePins = []
        glideReach = 0
        glideBehind = 0
        clearGlideLead()
        for key in content.animationKeys() ?? [] where key.hasPrefix(ScrollLayer.residualPrefix) || key.hasPrefix(LoomView.revealKey) {
            content.removeAnimation(forKey: key)
            mirror?.removeAnimation(forKey: key)
            followHub?.note(self)
        }
        for sub in content.sublayers ?? [] where sub.zPosition == 1 {
            for key in sub.animationKeys() ?? [] where key.hasPrefix(ScrollLayer.pinPrefix) { sub.removeAnimation(forKey: key) }
        }
        trail = nil
        if glided { glideChanged?() }
    }

    var indicatorScrollable: Bool { !horizontal && showsIndicator && lastContentSize.height > bounds.height + 1 }

    static var indicatorClock: () -> CFTimeInterval = CACurrentMediaTime
    static var scheduleIndicatorWork: (CFTimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private var indicatorHideAt: CFTimeInterval = 0
    private var indicatorFadeScheduled = false
    private var indicatorFading = false

    func flashIndicator() {
        guard indicatorScrollable else { return }
        indicatorHideAt = ScrollLayer.indicatorClock() + ScrollLayer.indicatorHold
        stopIndicatorFade()
        if indicator.opacity != 1 { indicator.opacity = 1 }
        if !indicatorFadeScheduled { scheduleIndicatorFade(after: ScrollLayer.indicatorHold) }
    }

    private func hideIndicator() {
        indicatorHideAt = 0
        stopIndicatorFade()
        if indicator.opacity != 0 { indicator.opacity = 0 }
    }

    private func dropIndicatorFlash() {
        guard indicatorHideAt.isFinite else { return }
        indicatorHideAt = 0
        stopIndicatorFade()
        if indicator.opacity != 0 { indicator.opacity = 0 }
    }

    private func stopIndicatorFade() {
        guard indicatorFading else { return }
        indicatorFading = false
        indicator.removeAnimation(forKey: "flash")
    }

    private func scheduleIndicatorFade(after delay: CFTimeInterval) {
        indicatorFadeScheduled = true
        ScrollLayer.scheduleIndicatorWork(delay) { [weak self] in
            guard let self else { return }
            self.indicatorFadeScheduled = false
            self.fadeIndicatorIfDue()
        }
    }

    private func fadeIndicatorIfDue() {
        guard indicatorHideAt.isFinite, indicatorHideAt > 0 else { return }
        let left = indicatorHideAt - ScrollLayer.indicatorClock()
        if left > 0.002 {
            scheduleIndicatorFade(after: left)
            return
        }
        indicatorHideAt = 0
        guard indicator.opacity != 0 else { return }
        indicator.opacity = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = ScrollLayer.indicatorFade
        fade.isRemovedOnCompletion = true
        indicator.add(fade, forKey: "flash")
        indicatorFading = true
    }

    static let indicatorHold: CFTimeInterval = 1.0
    static let indicatorFade: CFTimeInterval = 0.3
}

