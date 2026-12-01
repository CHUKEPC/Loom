import AppKit
import LoomCore

final class SegmentsBox {
    struct Key: Equatable {
        let titles: [String]
        let icons: [String]
        let compact: Bool
    }

    let key: Key
    let boxes: [TextBox]
    let sizes: [CGSize]

    var overlappingFrames: [CGRect] {
        let height = key.compact ? LoomSegmentsGeometry.compactHeight : LoomSegmentsGeometry.height
        return LoomSegmentsGeometry.overlappingFrames(labelWidths: sizes.map { $0.width }, height: height)
    }

    var hasIcons: Bool { key.icons.contains { !$0.isEmpty } }

    init(key: Key, boxes: [TextBox]) {
        self.key = key
        self.boxes = boxes
        self.sizes = boxes.enumerated().map { index, box in
            LoomSegmentsGeometry.itemSize(text: box.size, hasIcon: key.icons.indices.contains(index) && !key.icons[index].isEmpty)
        }
    }
}

extension TextSystem {
    func segmentsBox(_ e: Element) -> SegmentsBox {
        let options = LoomSegmentOption.read(e.style.steps)
        let key = SegmentsBox.Key(titles: options.map(\.title), icons: options.map(\.icon), compact: e.style.compact)
        if let b = e.textLayout as? SegmentsBox, b.key == key { return b }
        var font = e.effectiveFont
        font.style = nil
        font.monospaced = nil
        font.digits = nil
        font.lineHeightBits = 0
        font.size = key.compact ? 13 : 14
        font.weight = "medium"
        let boxes = key.titles.map { box(for: TextKey(text: $0, font: font, lineLimit: 1, align: .start, strike: false, underline: false)) }
        let b = SegmentsBox(key: key, boxes: boxes)
        e.textLayout = b
        return b
    }
}

enum LoomSegmentsGeometry {
    static let height: CGFloat = 40
    static let compactHeight: CGFloat = 30
    static let lensInset: CGFloat = 3
    static let itemInset: CGFloat = 16
    static let overlappingItemInset: CGFloat = 12
    static let itemOverlap: CGFloat = 8
    static let iconSize: CGFloat = 18
    static let iconTitleSpacing: CGFloat = 2
    static let iconExtent: CGFloat = iconTitleSpacing + iconSize

    static func itemSize(text: CGSize, hasIcon: Bool) -> CGSize {
        guard hasIcon else { return text }
        return CGSize(width: text.width + iconExtent, height: max(text.height, iconSize))
    }

    static func overlappingFrames(labelWidths: [CGFloat], height: CGFloat) -> [CGRect] {
        var x: CGFloat = 0
        return labelWidths.map { labelWidth in
            let frame = CGRect(x: x, y: 0, width: labelWidth + overlappingItemInset * 2, height: height)
            x = frame.maxX - itemOverlap
            return frame
        }
    }

    static func nearestSlot(to x: CGFloat, frames: [CGRect]) -> Int? {
        frames.indices.min { abs(frames[$0].midX - x) < abs(frames[$1].midX - x) }
    }

    static func slotWidths(itemWidths: [CGFloat], availableWidth: CGFloat, paddingAllowance: CGFloat) -> [CGFloat]? {
        if itemWidths.isEmpty { return [] }
        let totalWidth = itemWidths.reduce(0, +)
        if totalWidth > availableWidth + paddingAllowance { return nil }
        let exactWidths: [CGFloat]
        if totalWidth > availableWidth {
            let paddingReduction = (totalWidth - availableWidth) / CGFloat(itemWidths.count)
            exactWidths = itemWidths.map { $0 - paddingReduction }
        } else {
            var remainingWidth = availableWidth
            var remainingCount = itemWidths.count
            var commonWidth = availableWidth
            for itemWidth in itemWidths.sorted(by: >) {
                commonWidth = remainingWidth / CGFloat(remainingCount)
                if itemWidth <= commonWidth { break }
                remainingWidth -= itemWidth
                remainingCount -= 1
            }
            exactWidths = itemWidths.map { max($0, commonWidth) }
        }
        var slotWidths: [CGFloat] = []
        var exactEdge: CGFloat = 0
        var edge: CGFloat = 0
        for (index, exactWidth) in exactWidths.enumerated() {
            exactEdge += exactWidth
            let nextEdge = index == exactWidths.count - 1 ? availableWidth : exactEdge.rounded()
            slotWidths.append(nextEdge - edge)
            edge = nextEdge
        }
        return slotWidths
    }

    static func glass(_ v: Value) -> Value {
        var fields: [String: Value] = [:]
        if case let .record(r) = v { fields = r.dictionary }
        fields["material"] = .string("glass")
        if fields["radius"] == nil && fields["cornerRadius"] == nil { fields["radius"] = .int(999) }
        return .record(fields)
    }

    static func selectionFrame(at position: CGFloat, slots: [CGRect]) -> CGRect {
        let clamped = min(max(position, 0), CGFloat(slots.count - 1))
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, slots.count - 1)
        let progress = clamped - CGFloat(lower)
        let minX = slots[lower].minX + (slots[upper].minX - slots[lower].minX) * progress
        let width = slots[lower].width + (slots[upper].width - slots[lower].width) * progress
        return CGRect(x: minX, y: slots[lower].minY, width: width, height: slots[lower].height)
    }

    static func position(forCenterX x: CGFloat, slots: [CGRect]) -> CGFloat {
        let centers = slots.map { $0.midX }
        for index in 0 ..< max(centers.count - 1, 0) where x < centers[index + 1] {
            return CGFloat(index) + max(0, x - centers[index]) / (centers[index + 1] - centers[index])
        }
        return CGFloat(max(centers.count - 1, 0))
    }
}

enum LoomSegmentsTransition: Equatable {
    case immediate
    case spring(TimeInterval)

    var lens: LoomLensAnimation {
        switch self {
        case .immediate: return .immediate
        case let .spring(d): return .spring(duration: d)
        }
    }
}

public enum LoomSegmentsLens {
    public static var enabled: () -> Bool = { !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
}

final class LoomSelectionLens {
    static let growDuration: TimeInterval = 0.3
    static let travelDelay: TimeInterval = 0.1
    static let travelDuration: TimeInterval = 0.4
    static let minimumLift: TimeInterval = 0.35
    static let dropDuration: TimeInterval = 0.45
    static let restingBlurRadius: CGFloat = 16

    static var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private struct Request {
        let selection: CGRect?
        let sources: [CALayer]
    }

    private(set) var layers: LoomLensLayers?
    var now: () -> CFTimeInterval = { CACurrentMediaTime() }
    var schedule: (TimeInterval, DispatchWorkItem) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }
    private unowned let host: CALayer
    private unowned let selection: CALayer
    private var requestedMode: Bool?
    private var request: Request?
    private var liftStartedAt: CFTimeInterval?
    private var restingSelection: CGRect?
    private var travel: DispatchWorkItem?
    private var drop: DispatchWorkItem?
    var scale: CGFloat = 2

    init(host: CALayer, selection: CALayer) {
        self.host = host
        self.selection = selection
    }

    deinit {
        travel?.cancel()
        drop?.cancel()
    }

    var contentLayer: CALayer? { layers?.content }
    var liftsOnPress: Bool { layers != nil && !Self.reduceMotion() }
    var isLifted: Bool { liftStartedAt != nil }
    var hasPending: Bool { travel != nil || drop != nil }

    @discardableResult
    func updateMode(content: [CALayer]) -> Bool {
        let enabled = LoomLensRuntime.shared != nil && LoomSegmentsLens.enabled()
        guard requestedMode != enabled else { return false }
        requestedMode = enabled
        settle()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let layers {
            layers.reset()
            for l in content { host.insertSublayer(l, below: layers.root) }
            layers.root.removeFromSuperlayer()
            self.layers = nil
        }
        if enabled, let runtime = LoomLensRuntime.shared {
            let lens = LoomLensLayers(runtime: runtime)
            layers = lens
            host.addSublayer(lens.root)
            lens.layoutHost(host.bounds)
            for l in content { lens.content.addSublayer(l) }
        }
        selection.removeAnimation(forKey: "opacity")
        selection.opacity = layers == nil ? 1 : 0
        CATransaction.commit()
        return true
    }

    func update(selection frame: CGRect?, lifted: Bool, sources: [CALayer], transition: LoomSegmentsTransition) {
        request = Request(selection: frame, sources: sources)
        let opacity: Float = layers == nil ? 1 : 0
        if selection.opacity != opacity {
            selection.removeAnimation(forKey: "opacity")
            selection.opacity = opacity
        }
        guard layers != nil else { return }
        if lifted && liftsOnPress {
            drop?.cancel()
            drop = nil
            if liftStartedAt == nil {
                liftStartedAt = now()
                if let resting = restingSelection, let target = frame, abs(resting.midX - target.midX) > 1 {
                    render(selection: resting, lifted: true, animation: .spring(duration: Self.growDuration))
                    let travel = DispatchWorkItem { [weak self] in
                        guard let self else { return }
                        self.travel = nil
                        if self.liftStartedAt != nil {
                            self.render(selection: self.request?.selection, lifted: true, animation: .spring(duration: Self.travelDuration))
                        }
                    }
                    self.travel = travel
                    schedule(Self.travelDelay, travel)
                    return
                }
            }
            if travel != nil { return }
            render(selection: frame, lifted: true, animation: transition.lens)
            return
        }
        if let started = liftStartedAt {
            let remaining = Self.minimumLift - (now() - started)
            if remaining > 0 {
                if drop != nil { return }
                if travel == nil {
                    render(selection: frame, lifted: true, animation: .spring(duration: Self.travelDuration))
                }
                let drop = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.drop = nil
                    self.liftStartedAt = nil
                    self.render(selection: self.request?.selection, lifted: false, animation: .spring(duration: Self.dropDuration))
                }
                self.drop = drop
                schedule(remaining, drop)
                return
            }
            travel?.cancel()
            travel = nil
            liftStartedAt = nil
            render(selection: frame, lifted: false, animation: transition == .immediate ? .spring(duration: Self.dropDuration) : transition.lens)
            return
        }
        render(selection: frame, lifted: false, animation: transition.lens)
    }

    func render(selection frame: CGRect?, lifted: Bool, animation: LoomLensAnimation) {
        guard let layers, let request else { return }
        layers.layoutHost(host.bounds)
        guard var frame, frame.width > 0, frame.height > 0 else {
            layers.reset()
            return
        }
        if lifted {
            frame = frame.insetBy(dx: -10, dy: -8)
        } else {
            restingSelection = frame
        }
        let sources = request.sources.map { l -> LoomLensSource in
            LoomLensSource(layer: l, frame: l.frame, bounds: l.bounds, magnificationCenter: CGPoint(x: l.frame.midX, y: l.frame.midY))
        }
        layers.update(lensFrame: frame, progress: lifted ? 1 : 0, backingScale: scale, animation: animation, restingBlurRadius: Self.restingBlurRadius, restingTint: selection.backgroundColor, sources: sources)
    }

    private func settle() {
        travel?.cancel()
        travel = nil
        drop?.cancel()
        drop = nil
        liftStartedAt = nil
        restingSelection = nil
    }

    func reset() {
        settle()
        layers?.reset()
    }
}

final class SegmentsLayer: LoomLayer {
    final class Accessory {
        let text = LoomLensLayers.plain()
        let icon = LoomLensLayers.plain()
        var name = ""
        var scale: CGFloat = 0
        var generation = 0
        var request: LoomImageRequest?
        var animatesIn = false

        init() {
            text.contentsGravity = .center
            icon.contentsGravity = .resizeAspect
            icon.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        }

        static func pop(_ layer: CALayer, from: Float, to: Float, duration: CFTimeInterval) {
            let alpha = CABasicAnimation(keyPath: "opacity")
            alpha.fromValue = from
            alpha.toValue = to
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = from == 0 ? 0.01 : 1
            scale.toValue = to == 0 ? 0.01 : 1
            let group = CAAnimationGroup()
            group.animations = [alpha, scale]
            group.duration = duration
            group.isRemovedOnCompletion = true
            layer.add(group, forKey: "pop")
        }

        func cancel() {
            generation += 1
            request?.cancel()
            request = nil
        }

        func remove(animated: Bool = false) {
            cancel()
            name = ""
            text.contents = nil
            text.removeFromSuperlayer()
            let icon = self.icon
            guard animated, icon.superlayer != nil, icon.contents != nil else {
                icon.contents = nil
                icon.removeFromSuperlayer()
                return
            }
            CATransaction.begin()
            CATransaction.setCompletionBlock {
                icon.contents = nil
                icon.removeFromSuperlayer()
            }
            Accessory.pop(icon, from: 1, to: 0, duration: 0.25)
            icon.opacity = 0
            CATransaction.commit()
        }

        deinit {
            request?.cancel()
        }
    }

    weak var images: LoomImageSource?
    private(set) var accessories: [Accessory?] = []
    private var iconNames: [String] = []
    private var textSizes: [CGSize] = []
    private let viewport = LoomLensLayers.plain()
    private let selection = LoomLensLayers.plain()
    private var labels: [CALayer] = []
    private var labelSizes: [CGSize] = []
    private var titles: [String] = []
    private var rendered: [(UInt64, CGColor, CGFloat)?] = []
    private var compact = false
    private var overlapping = false
    private var overlappingOptions: Value = .null
    private var dark = false
    private var textColor: CGColor?
    private(set) var selectedIndex: Int?
    private var requestedAccessibilityID: String?
    var accessibilityTabs: [String: LoomSegmentAccessibilityItem] = [:]
    private var selectionPosition: CGFloat?
    private var appliedPosition: Double?
    private(set) var scrollOffset: CGFloat = 0
    private var lifted = false
    private var viewportWidth: CGFloat = -1
    private(set) lazy var lens = LoomSelectionLens(host: viewport, selection: selection)

    private struct Tracking {
        let start: CGPoint
        let pressedIndex: Int
        let startOffset: CGFloat
        let canScroll: Bool
        let slots: [CGRect]
        var position: CGFloat
        var moved = false
    }
    private var tracking: Tracking?

    override func commonInit() {
        super.commonInit()
        masksToBounds = false
        selection.isHidden = true
        selection.masksToBounds = true
        selection.loomContinuousCorners = true
        selection.edgeAntialiasingMask = []
        viewport.addSublayer(selection)
        addSublayer(viewport)
    }

    var controlHeight: CGFloat {
        let natural = compact ? LoomSegmentsGeometry.compactHeight : LoomSegmentsGeometry.height
        return bounds.height > 0 ? min(natural, bounds.height) : natural
    }
    var labelLayers: [CALayer] { labels }
    var selectionLayer: CALayer { selection }
    var isTracking: Bool { tracking != nil }

    func reset() {
        tracking = nil
        lifted = false
        lens.reset()
        selection.removeAllAnimations()
        selection.isHidden = true
        selectedIndex = nil
        requestedAccessibilityID = nil
        overlappingOptions = .null
        accessibilityTabs = [:]
        selectionPosition = nil
        appliedPosition = nil
        scrollOffset = 0
        viewportWidth = -1
        for (i, accessory) in accessories.enumerated() {
            guard let accessory else { continue }
            accessory.remove()
            if i < rendered.count { rendered[i] = nil }
        }
        accessories = Array(repeating: nil, count: labels.count)
        iconNames = []
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        let box = e.textLayout as? SegmentsBox
        let options = box == nil ? LoomSegmentOption.read(s.steps) : []
        let nextTitles = box?.key.titles ?? options.map(\.title)
        let nextIcons = (box?.key.icons ?? options.map(\.icon)).contains { !$0.isEmpty } ? (box?.key.icons ?? options.map(\.icon)) : []
        let index: Int?
        if s.overlapping {
            index = Int(exactly: s.value.rounded(.towardZero)).flatMap {
                nextTitles.indices.contains($0) ? $0 : nil
            }
        } else if !s.value.isNaN, !nextTitles.isEmpty {
            let last = nextTitles.count - 1
            index = s.value >= Double(last) ? last : Int(max(0, s.value))
        } else {
            index = nil
        }
        dark = LoomSurfaceValues.field(s.backdrop, "appearance")?.text == "dark"
        let color = dark ? LoomTheme.rgb(0xFFFFFF) : theme.color(.token("text"), default: "text")
        let tint = color.copy(alpha: dark || theme.isDark ? 0.1 : 0.075) ?? color
        let compactChanged = compact != s.compact
        let titlesChanged = titles != nextTitles
        let iconsChanged = iconNames != nextIcons
        let layoutChanged = overlapping != s.overlapping
        let nextOptions: Value = s.overlapping ? s.steps : .null
        let optionsChanged = nextOptions != overlappingOptions
        let selectionChangedDuringTracking = s.overlapping && index != selectedIndex && tracking != nil
        if optionsChanged || selectionChangedDuringTracking {
            overlappingOptions = nextOptions
            cancelTracking()
            lens.reset()
            requestedAccessibilityID = nil
        }
        compact = s.compact
        overlapping = s.overlapping
        lens.scale = contentsScale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        selection.cornerRadius = (controlHeight - LoomSegmentsGeometry.lensInset * 2) / 2
        if selection.backgroundColor != tint { selection.backgroundColor = tint }
        if titlesChanged || iconsChanged || compactChanged || textColor != color || labels.count != (box?.boxes.count ?? labels.count) {
            titles = nextTitles
            textColor = color
            let parent = lens.contentLayer ?? viewport
            while labels.count > titles.count { labels.removeLast().removeFromSuperlayer() }
            while labels.count < titles.count {
                let l = LoomLensLayers.plain()
                l.contentsGravity = .center
                parent.addSublayer(l)
                labels.append(l)
            }
            rendered = Array(repeating: nil, count: labels.count)
            labelSizes = box?.sizes ?? Array(repeating: .zero, count: labels.count)
            textSizes = box?.boxes.map { $0.size } ?? Array(repeating: .zero, count: labels.count)
            iconNames = nextIcons
            syncAccessories(nextIcons, hasBox: box != nil)
        }
        if let box {
            for (i, l) in labels.enumerated() where i < box.boxes.count {
                let b = box.boxes[i]
                let target = (i < accessories.count ? accessories[i]?.text : nil) ?? l
                l.contentsScale = contentsScale
                target.contentsScale = contentsScale
                if let r = rendered[i], r.0 == b.serial, r.1 == color, r.2 == contentsScale { continue }
                rendered[i] = (b.serial, color, contentsScale)
                target.bounds = CGRect(origin: .zero, size: b.size)
                target.contents = TextRasterizer.draw(b, color: color, size: b.size, scale: contentsScale, inset: Insets(), align: .start, space: rasterSpace)
            }
        }
        CATransaction.commit()
        if !iconNames.isEmpty {
            for (i, accessory) in accessories.enumerated() {
                if let accessory, accessory.scale != contentsScale, i < iconNames.count { loadIcon(iconNames[i], into: accessory) }
            }
        }
        let disabledOpacity = s.disabled ? Float(0.45 * s.opacity) : Float(s.opacity)
        if opacity != disabledOpacity { opacity = disabledOpacity }
        let resetOverlappingSelection = overlapping && (optionsChanged || layoutChanged)
        if tracking == nil, index != selectedIndex || resetOverlappingSelection, overlapping || index != nil {
            let animated = selectedIndex != nil
            selectedIndex = index
            requestedAccessibilityID = nil
            appliedPosition = s.position
            if let index {
                revealSegment(at: index)
                setSelection(position: CGFloat(index), animated: animated)
            } else {
                selectionPosition = nil
                updateLayout(.immediate)
            }
        } else if tracking == nil, let index, let position = s.position, position != appliedPosition {
            appliedPosition = position
            let target = min(max(CGFloat(position), 0), CGFloat(titles.count - 1))
            if target != selectionPosition { setSelection(position: target, animated: target == CGFloat(index)) } else { updateLayout(.immediate) }
        } else {
            updateLayout(.immediate)
        }
    }

    private func syncAccessories(_ names: [String], hasBox: Bool) {
        while accessories.count > labels.count { accessories.removeLast()?.remove() }
        while accessories.count < labels.count { accessories.append(nil) }
        for (i, label) in labels.enumerated() {
            let name = hasBox && i < names.count ? names[i] : ""
            guard !name.isEmpty else {
                if let accessory = accessories[i] {
                    accessory.remove(animated: selectedIndex != nil)
                    accessories[i] = nil
                }
                continue
            }
            let accessory: Accessory
            if let existing = accessories[i] {
                accessory = existing
            } else {
                accessory = Accessory()
                accessory.animatesIn = selectedIndex != nil
                accessories[i] = accessory
                label.contents = nil
                label.addSublayer(accessory.text)
                label.addSublayer(accessory.icon)
            }
            loadIcon(name, into: accessory)
        }
    }

    private func loadIcon(_ name: String, into accessory: Accessory) {
        guard accessory.name != name || accessory.scale != contentsScale else { return }
        accessory.cancel()
        accessory.name = name
        accessory.scale = contentsScale
        accessory.icon.contentsScale = contentsScale
        accessory.icon.contents = nil
        guard let images, images.handles(name) else { return }
        let generation = accessory.generation
        let size = CGSize(width: LoomSegmentsGeometry.iconSize, height: LoomSegmentsGeometry.iconSize)
        accessory.request = images.loadImage(name, size: size, scale: contentsScale) { [weak accessory] image, _ in
            guard let accessory, accessory.generation == generation else { return }
            LoomFrameCommit.perform { [weak accessory] in
                guard let accessory, accessory.generation == generation else { return }
                let appears = accessory.icon.contents == nil && image != nil && accessory.animatesIn
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                accessory.icon.contents = image
                CATransaction.commit()
                if appears { Accessory.pop(accessory.icon, from: 0, to: 1, duration: 0.2) }
            }
        }
    }

    override func layoutContent() {
        updateLayout(.immediate)
    }

    private var availableWidth: CGFloat { max(0, bounds.width - LoomSegmentsGeometry.lensInset * 2) }

    private var slotWidths: [CGFloat] {
        let itemWidths = labelSizes.map { $0.width + LoomSegmentsGeometry.itemInset * 2 }
        return LoomSegmentsGeometry.slotWidths(itemWidths: itemWidths, availableWidth: availableWidth, paddingAllowance: LoomSegmentsGeometry.lensInset * 2) ?? itemWidths
    }

    var maximumScrollOffset: CGFloat { overlapping ? 0 : max(0, slotWidths.reduce(0, +) - availableWidth) }

    var slotFrames: [CGRect] {
        if overlapping {
            return LoomSegmentsGeometry.overlappingFrames(labelWidths: labelSizes.map(\.width), height: controlHeight)
        }
        var x = LoomSegmentsGeometry.lensInset - scrollOffset
        return slotWidths.map { width in
            let slot = CGRect(x: x, y: LoomSegmentsGeometry.lensInset, width: width, height: controlHeight - LoomSegmentsGeometry.lensInset * 2)
            x = slot.maxX
            return slot
        }
    }

    private func revealSegment(at index: Int) {
        guard !overlapping else { return }
        let slots = slotFrames
        guard slots.indices.contains(index) else { return }
        let slot = slots[index]
        let leadingEdge = LoomSegmentsGeometry.lensInset
        let trailingEdge = bounds.width - LoomSegmentsGeometry.lensInset
        if slot.minX < leadingEdge || slot.width > availableWidth {
            scrollOffset += slot.minX - leadingEdge
        } else if slot.maxX > trailingEdge {
            scrollOffset += slot.maxX - trailingEdge
        }
    }

    func scrollSegments(to offset: CGFloat) {
        let offset = min(max(0, offset), maximumScrollOffset)
        guard scrollOffset != offset else { return }
        scrollOffset = offset
        updateLayout(.immediate)
    }

    private func setSelection(position: CGFloat, animated: Bool) {
        let shouldAnimate = animated && (!overlapping || !LoomSelectionLens.reduceMotion())
        if !shouldAnimate { selection.removeAllAnimations() }
        selectionPosition = position
        updateLayout(shouldAnimate ? .spring(0.4) : .immediate)
    }

    func updateLayout(_ transition: LoomSegmentsTransition) {
        let size = bounds.size
        if lens.updateMode(content: labels) { lifted = false }
        let maximumOffset = maximumScrollOffset
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if viewportWidth != size.width, let selectedIndex { revealSegment(at: selectedIndex) }
        viewportWidth = size.width
        scrollOffset = min(max(0, scrollOffset), maximumOffset)
        viewport.frame = CGRect(origin: .zero, size: size)
        viewport.masksToBounds = maximumOffset > 0
        viewport.cornerRadius = maximumOffset > 0 ? size.height / 2 : 0
        let slots = slotFrames
        for (i, (l, slot)) in zip(labels, slots).enumerated() {
            let ls = i < labelSizes.count ? labelSizes[i] : l.bounds.size
            l.frame = CGRect(x: slot.minX + loomFloorPixels((slot.width - ls.width) / 2, scale: contentsScale), y: loomFloorPixels((size.height - ls.height) / 2, scale: contentsScale), width: ls.width, height: ls.height)
            if i < accessories.count, let accessory = accessories[i], i < textSizes.count {
                let ts = textSizes[i]
                accessory.text.frame = CGRect(x: 0, y: loomFloorPixels((ls.height - ts.height) / 2, scale: contentsScale), width: ts.width, height: ts.height)
                accessory.icon.frame = CGRect(x: ts.width + LoomSegmentsGeometry.iconTitleSpacing, y: loomFloorPixels((ls.height - LoomSegmentsGeometry.iconSize) / 2, scale: contentsScale), width: LoomSegmentsGeometry.iconSize, height: LoomSegmentsGeometry.iconSize)
            }
        }
        var frame: CGRect?
        if let selectionPosition, !slots.isEmpty {
            let hitFrame = LoomSegmentsGeometry.selectionFrame(at: selectionPosition, slots: slots)
            let inset = LoomSegmentsGeometry.lensInset
            let f = overlapping ? hitFrame.insetBy(dx: inset, dy: inset) : hitFrame
            let t: LoomSegmentsTransition = selection.isHidden ? .immediate : transition
            selection.isHidden = false
            move(selection, to: f, transition: t)
            frame = f
        } else {
            selection.isHidden = true
        }
        CATransaction.commit()
        lens.update(selection: frame, lifted: lifted, sources: labels, transition: transition)
    }

    private func move(_ l: CALayer, to frame: CGRect, transition: LoomSegmentsTransition) {
        let from = l.presentation() ?? l
        let fromOrigin = l.animation(forKey: "position") != nil ? from.position : l.position
        let fromBounds = l.animation(forKey: "bounds") != nil || l.animation(forKey: "bounds.size.height") != nil ? from.bounds : l.bounds
        let toBounds = CGRect(origin: .zero, size: frame.size)
        l.position = frame.origin
        l.bounds = toBounds
        guard case let .spring(duration) = transition else {
            l.removeAnimation(forKey: "position")
            l.removeAnimation(forKey: "bounds")
            l.removeAnimation(forKey: "bounds.size.height")
            return
        }
        if fromOrigin != frame.origin {
            l.add(SegmentsLayer.spring("position", from: NSValue(point: fromOrigin), to: NSValue(point: frame.origin), duration: duration), forKey: "position")
        }
        if fromBounds.size != frame.size {
            if fromBounds.width == frame.width {
                l.removeAnimation(forKey: "bounds")
                l.add(SegmentsLayer.spring("bounds.size.height", from: NSNumber(value: Double(fromBounds.height)), to: NSNumber(value: Double(frame.height)), duration: duration), forKey: "bounds.size.height")
            } else {
                l.removeAnimation(forKey: "bounds.size.height")
                l.add(SegmentsLayer.spring("bounds", from: NSValue(rect: CGRect(origin: .zero, size: fromBounds.size)), to: NSValue(rect: toBounds), duration: duration), forKey: "bounds")
            }
        }
    }

    static func spring(_ keyPath: String, from: Any, to: Any, duration: TimeInterval) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: keyPath)
        a.mass = 3
        a.stiffness = 1000
        a.damping = 500
        a.initialVelocity = 0
        a.duration = 0.5
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        a.fromValue = from
        a.toValue = to
        a.isRemovedOnCompletion = true
        a.fillMode = .forwards
        a.speed = Float(0.5 / duration)
        return a
    }

    func press(at p: CGPoint) {
        let slots = slotFrames
        guard !slots.isEmpty else { return }
        let pressedIndex: Int
        if overlapping, let nearest = LoomSegmentsGeometry.nearestSlot(to: p.x, frames: slots) {
            pressedIndex = nearest
        } else {
            pressedIndex = slots.firstIndex(where: { p.x < $0.maxX }) ?? slots.count - 1
        }
        let canScroll = maximumScrollOffset > 0
        tracking = Tracking(start: p, pressedIndex: pressedIndex, startOffset: scrollOffset, canScroll: canScroll, slots: slots, position: CGFloat(pressedIndex))
        lens.updateMode(content: labels)
        lifted = !canScroll && lens.liftsOnPress
        if !canScroll && (pressedIndex != selectedIndex || lifted) {
            setSelection(position: CGFloat(pressedIndex), animated: true)
        }
    }

    func drag(to p: CGPoint) {
        guard var t = tracking else { return }
        t.moved = t.moved || abs(p.x - t.start.x) > 2
        if t.moved && t.canScroll {
            tracking = t
            scrollSegments(to: t.startOffset + t.start.x - p.x)
        } else if t.moved {
            t.position = LoomSegmentsGeometry.position(forCenterX: t.slots[t.pressedIndex].midX + p.x - t.start.x, slots: t.slots)
            tracking = t
            setSelection(position: t.position, animated: false)
        } else {
            tracking = t
        }
    }

    func release(at p: CGPoint) -> (index: Int, changed: Bool)? {
        guard let t = tracking else { return nil }
        tracking = nil
        if t.canScroll && t.moved { return nil }
        lifted = false
        guard let index = Int(exactly: t.position.rounded()), t.slots.indices.contains(index) else { return nil }
        if overlapping || t.moved || bounds.contains(p) {
            let changed = index != selectedIndex
            if !overlapping { selectedIndex = index }
            revealSegment(at: index)
            setSelection(position: CGFloat(index), animated: true)
            return overlapping && t.moved && !changed ? nil : (index, changed)
        } else if let selectedIndex {
            setSelection(position: CGFloat(selectedIndex), animated: true)
        } else {
            updateLayout(.spring(0.4))
        }
        return nil
    }

    func markAccessibilitySelection(_ id: String) {
        requestedAccessibilityID = id
    }

    func isAccessibilitySelected(id: String, index: Int) -> Bool {
        if let requestedAccessibilityID { return id == requestedAccessibilityID }
        return index == selectedIndex
    }

    func cancelTracking() {
        guard tracking != nil else { return }
        tracking = nil
        lifted = false
        if let selectedIndex { setSelection(position: CGFloat(selectedIndex), animated: true) }
    }

    func scrollWheel(deltaX: CGFloat, deltaY: CGFloat, shift: Bool) -> Bool {
        let delta = shift && deltaX == 0 ? deltaY : deltaX
        guard maximumScrollOffset > 0, delta != 0, abs(delta) >= abs(deltaY) else { return false }
        scrollSegments(to: scrollOffset - delta)
        return true
    }
}
