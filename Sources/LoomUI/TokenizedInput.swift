import AppKit

public struct LoomInputToken: Equatable {
    public var id: Int64
    public var title: String

    public init(id: Int64, title: String) {
        self.id = id
        self.title = title
    }
}

public final class LoomTokenizedView: NSView, NSTextViewDelegate, NSViewToolTipOwner {
    public struct Style {
        public var background: NSColor
        public var grayBackground: NSColor
        public var textColor: NSColor
        public var grayTextColor: NSColor
        public var underSelectColor: NSColor
        public var accentColor: NSColor
        public var accentSelectColor: NSColor
        public var redColor: NSColor
        public var clearImage: CGImage
        public var placeholder: String
        public var font: NSFont
        public var inputFont: NSFont
        public var imageScale: CGFloat

        public init(background: NSColor, grayBackground: NSColor, textColor: NSColor, grayTextColor: NSColor, underSelectColor: NSColor, accentColor: NSColor, accentSelectColor: NSColor, redColor: NSColor, clearImage: CGImage, placeholder: String, font: NSFont = .systemFont(ofSize: 14), inputFont: NSFont = .systemFont(ofSize: 13), imageScale: CGFloat = 2) {
            self.background = background
            self.grayBackground = grayBackground
            self.textColor = textColor
            self.grayTextColor = grayTextColor
            self.underSelectColor = underSelectColor
            self.accentColor = accentColor
            self.accentSelectColor = accentSelectColor
            self.redColor = redColor
            self.clearImage = clearImage
            self.placeholder = placeholder
            self.font = font
            self.inputFont = inputFont
            self.imageScale = imageScale
        }
    }

    final class TokenLayer: CALayer {
        let token: LoomInputToken
        let title = CALayer()
        let clear = CALayer()
        var fresh = true
        var removing = false
        var isSelected = false
        var isFailed = false
        var toolTip: String?

        init(_ token: LoomInputToken) {
            self.token = token
            super.init()
            actions = LoomTokenizedView.noActions
            anchorPoint = .zero
            cornerRadius = LoomTokenizedView.tokenHeight / 2
            masksToBounds = true
            edgeAntialiasingMask = []
            for l in [title, clear] {
                l.actions = LoomTokenizedView.noActions
                l.anchorPoint = .zero
                l.edgeAntialiasingMask = []
                l.masksToBounds = true
                addSublayer(l)
            }
        }

        override init(layer: Any) {
            let other = layer as? TokenLayer
            token = other?.token ?? LoomInputToken(id: 0, title: "")
            super.init(layer: layer)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    public var style: Style {
        didSet { applyStyle() }
    }

    public private(set) var tokens: [LoomInputToken] = []
    public private(set) var isFocused = false
    public var onTokens: (([LoomInputToken]) -> Void)?
    public var onText: ((String) -> Void)?
    public var onHeight: ((CGFloat, Bool) -> Void)?
    public var onFocus: ((Bool) -> Void)?

    public var query: String { input.string }
    public var responder: NSResponder? { input }

    static let between = NSPoint(x: 5, y: 4)
    static let tokenHeight: CGFloat = 22
    static let tokenChrome: CGFloat = 34
    static let titleInset: CGFloat = 9
    static let clearInset: CGFloat = 8
    static let poppedScale: CGFloat = 0.6
    static let minInputWidth: CGFloat = 80
    static let maxHeight: CGFloat = 108
    static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "contents": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull(), "sublayers": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]

    let container = CALayer()
    let placeholder = CALayer()
    let placeholderText = CALayer()
    private var knob: CALayer?
    let input: LoomSearchInput
    private var tokenLayers: [TokenLayer] = []
    private var failed: Set<Int64> = []
    private var contentHeight: CGFloat = 30
    private var clearSize = NSSize.zero
    struct TitleRaster {
        let image: CGImage?
        let size: NSSize
        let fittingWidth: CGFloat?
        let scale: CGFloat
    }

    private var titleCache: [String: TitleRaster] = [:]
    private var selectedIndex: Int? {
        didSet { if selectedIndex != oldValue { paintTokens() } }
    }

    public init(frame: NSRect, style: Style) {
        self.style = style
        if #available(macOS 13.0, *) {
            input = LoomSearchInput(usingTextLayoutManager: false)
        } else {
            input = LoomSearchInput(frame: .zero)
        }
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.masksToBounds = true
        layer?.cornerRadius = 10
        for l in [container, placeholder] {
            l.actions = LoomTokenizedView.noActions
            l.anchorPoint = .zero
        }
        container.cornerRadius = 10
        container.loomContinuousCorners = true
        container.masksToBounds = true
        container.edgeAntialiasingMask = []
        placeholder.edgeAntialiasingMask = []
        placeholderText.actions = LoomTokenizedView.noActions
        placeholderText.anchorPoint = .zero
        placeholderText.edgeAntialiasingMask = []
        placeholder.addSublayer(placeholderText)
        container.addSublayer(placeholder)
        layer?.addSublayer(container)
        configureInput()
        addSubview(input)
        applyStyle()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }

    var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        titleCache.removeAll()
        applyStyle()
    }

    private func configureInput() {
        input.focusRingType = .none
        input.backgroundColor = .clear
        input.drawsBackground = false
        input.isRichText = false
        input.allowsUndo = false
        input.isAutomaticTextCompletionEnabled = false
        input.isContinuousSpellCheckingEnabled = false
        input.isGrammarCheckingEnabled = false
        input.isAutomaticSpellingCorrectionEnabled = false
        input.isAutomaticTextReplacementEnabled = false
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        if #available(macOS 14.0, *) {
            input.inlinePredictionType = .no
        }
        if #available(macOS 15.0, *) {
            input.writingToolsBehavior = .none
        }
        input.textContainer?.maximumNumberOfLines = 1
        input.textContainer?.widthTracksTextView = true
        input.textContainer?.heightTracksTextView = false
        input.isHorizontallyResizable = false
        input.isVerticallyResizable = false
        input.delegate = self
        input.onResign = { [weak self] in self?.resigned() }
    }

    private func applyStyle() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        titleCache.removeAll()
        layer?.backgroundColor = style.background.cgColor
        container.backgroundColor = style.grayBackground.cgColor
        input.font = style.inputFont
        input.textColor = style.textColor
        input.insertionPointColor = style.textColor
        input.setAccessibilityLabel(style.placeholder)
        input.setAccessibilityPlaceholderValue(style.placeholder)
        let image = LoomTokenizedView.lineImage(style.placeholder, font: style.font, color: style.grayTextColor, maxWidth: .greatestFiniteMagnitude, scale: scale)
        placeholderText.contents = image.image
        placeholderText.contentsScale = scale
        placeholderText.frame = LoomTokenizedView.padded(NSRect(origin: .zero, size: image.size))
        placeholder.backgroundColor = style.grayBackground.cgColor
        placeholder.bounds = NSRect(origin: .zero, size: image.size)
        let imageScale = max(1, style.imageScale)
        clearSize = NSSize(width: CGFloat(style.clearImage.width) / imageScale, height: CGFloat(style.clearImage.height) / imageScale)
        for t in tokenLayers { renderToken(t) }
        paintTokens()
        CATransaction.commit()
        layoutContainer(animated: false)
    }

    static let pad = NSEdgeInsets(top: 3, left: 2, bottom: 3, right: 2)

    static func padded(_ frame: NSRect) -> NSRect {
        NSRect(x: frame.minX - pad.left, y: frame.minY - pad.top, width: frame.width + pad.left + pad.right, height: frame.height + pad.top + pad.bottom)
    }

    static func line(_ string: String, font: NSFont, color: NSColor?, maxWidth: CGFloat) -> (line: CTLine, width: CGFloat, fullWidth: CGFloat) {
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        if let color { attributes[.foregroundColor] = color }
        var line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        let fullWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
        var width = fullWidth
        if width > maxWidth {
            let token = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: attributes))
            if let cut = CTLineCreateTruncatedLine(line, Double(maxWidth), .end, token) {
                line = cut
                width = min(maxWidth, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)))
            }
        }
        return (line, ceil(width), fullWidth)
    }

    static func lineHeight(_ font: NSFont) -> (height: CGFloat, baseline: CGFloat) {
        let ctFont = font as CTFont
        let lineHeight = floor(CTFontGetAscent(ctFont) + CTFontGetDescent(ctFont))
        let spacing = floor(lineHeight * 0.12)
        return (lineHeight + spacing, floor(lineHeight - spacing * 2))
    }

    static func lineImage(_ string: String, font: NSFont, color: NSColor, maxWidth: CGFloat, scale: CGFloat) -> TitleRaster {
        let (line, width, fullWidth) = LoomTokenizedView.line(string, font: font, color: color, maxWidth: maxWidth)
        let metrics = lineHeight(font)
        let baseline = metrics.baseline
        let size = NSSize(width: width, height: metrics.height)
        let full = padded(NSRect(origin: .zero, size: size)).size
        let pw = Int((full.width * scale).rounded()), ph = Int((full.height * scale).rounded())
        guard pw > 0, ph > 0, let ctx = LoomRasterSpace.context(width: pw, height: ph) else {
            return TitleRaster(image: nil, size: size, fittingWidth: nil, scale: scale)
        }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsFontSmoothing(scale == 1)
        ctx.setShouldSmoothFonts(scale == 1)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: pad.left, y: pad.bottom + size.height - baseline)
        CTLineDraw(line, ctx)
        let image = ctx.makeImage()
        let fittingWidth = image != nil && fullWidth <= maxWidth ? fullWidth : nil
        return TitleRaster(image: image, size: size, fittingWidth: fittingWidth, scale: scale)
    }

    private var maxTokenWidth: CGFloat { bounds.width - 10 - LoomTokenizedView.tokenChrome }

    private func renderToken(_ t: TokenLayer) {
        let key = t.token.title
        let scale = self.scale
        let image: TitleRaster
        if let cached = titleCache[key], cached.scale == scale {
            image = cached
        } else {
            image = LoomTokenizedView.lineImage(key, font: style.font, color: style.underSelectColor, maxWidth: maxTokenWidth, scale: scale)
            titleCache[key] = image
        }
        let h = LoomTokenizedView.tokenHeight
        let w = image.size.width + LoomTokenizedView.tokenChrome
        t.bounds = NSRect(x: 0, y: 0, width: w, height: h)
        t.cornerRadius = h / 2
        t.title.contents = image.image
        t.title.contentsScale = scale
        t.title.frame = LoomTokenizedView.padded(NSRect(x: LoomTokenizedView.titleInset, y: ((h - image.size.height) / 2).rounded() - 1, width: image.size.width, height: image.size.height))
        t.clear.contents = style.clearImage
        t.clear.contentsScale = scale
        t.clear.frame = NSRect(x: w - LoomTokenizedView.clearInset - clearSize.width, y: ((h - clearSize.height) / 2).rounded(), width: clearSize.width, height: clearSize.height)
    }

    private func tokenColor(_ t: TokenLayer) -> CGColor {
        if t.isSelected {
            if t.isFailed {
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                (style.redColor.usingColorSpace(.sRGB) ?? style.redColor).getRed(&r, green: &g, blue: &b, alpha: &a)
                return NSColor(red: min(r + 0.1, 1), green: min(g + 0.1, 1), blue: min(b + 0.1, 1), alpha: a).cgColor
            }
            return style.accentSelectColor.cgColor
        }
        return t.isFailed ? style.redColor.cgColor : style.accentColor.cgColor
    }

    private func paintTokens() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let selected = selectedIndex.flatMap { $0 < tokens.count ? tokens[$0].id : nil }
        for t in tokenLayers {
            t.isSelected = selected == t.token.id && !t.removing
            t.isFailed = failed.contains(t.token.id)
            t.backgroundColor = tokenColor(t)
        }
        CATransaction.commit()
    }

    public func addTokens(_ added: [LoomInputToken], animated: Bool) {
        addTokens(added, animated: animated, scrollLimit: nil)
    }

    private func addTokens(_ added: [LoomInputToken], animated: Bool, scrollLimit: CGFloat?) {
        guard !added.isEmpty else { return }
        tokens.append(contentsOf: added)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for token in added {
            let t = TokenLayer(token)
            renderToken(t)
            t.isFailed = failed.contains(token.id)
            t.backgroundColor = tokenColor(t)
            container.addSublayer(t)
            tokenLayers.append(t)
        }
        CATransaction.commit()
        if !input.string.isEmpty { input.string = "" }
        textChanged()
        layoutContainer(animated: animated)
        scroll(to: scrollLimit ?? max(0, contentHeight - bounds.height), animated: animated)
        onTokens?(tokens)
    }

    public func removeTokens(_ ids: [Int64], animated: Bool) {
        let selected = selectedIndex.map { tokens[$0] }
        let set = Set(ids)
        guard tokens.contains(where: { set.contains($0.id) }) else { return }
        tokens.removeAll { set.contains($0.id) }
        for t in tokenLayers where set.contains(t.token.id) && !t.removing {
            t.removing = true
            fadeOut(t, animated: animated)
        }
        selectedIndex = selected.flatMap { tokens.firstIndex(of: $0) }
        layoutContainer(animated: animated)
        onTokens?(tokens)
    }

    public func setTokens(_ list: [LoomInputToken], animated: Bool) {
        let previousScrollLimit = max(0, contentHeight - bounds.height)
        let ids = Set(list.map(\.id))
        let removed = tokens.filter { !ids.contains($0.id) }.map(\.id)
        if !removed.isEmpty { removeTokens(removed, animated: animated) }
        let known = Set(tokens.map(\.id))
        let added = list.filter { !known.contains($0.id) }
        if !added.isEmpty { addTokens(added, animated: animated, scrollLimit: previousScrollLimit) }
    }

    private func fadeOut(_ t: TokenLayer, animated: Bool) {
        let finish: () -> Void = { [weak self, weak t] in
            guard let t else { return }
            t.removeFromSuperlayer()
            self?.tokenLayers.removeAll { $0 === t }
        }
        guard animated else {
            finish()
            return
        }
        let from = t.presentation()?.opacity ?? t.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock(finish)
        t.opacity = 0
        let a = LoomTokenizedView.basic("opacity", from: from, to: Float(0))
        t.add(a, forKey: "opacity")
        if !LoomTokenizedView.reducesMotion {
            let shrunk = LoomTokenizedView.scaled(LoomTokenizedView.poppedScale, size: t.bounds.size)
            let current = t.presentation()?.transform ?? t.transform
            t.transform = shrunk
            let shrink = LoomTokenizedView.basic("transform", from: NSValue(caTransform3D: current), to: NSValue(caTransform3D: shrunk))
            shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
            t.add(shrink, forKey: "transform")
        }
        CATransaction.commit()
    }

    static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func scaled(_ factor: CGFloat, size: NSSize) -> CATransform3D {
        let toCenter = CATransform3DMakeTranslation(-size.width / 2, -size.height / 2, 0)
        let back = CATransform3DMakeTranslation(size.width / 2, size.height / 2, 0)
        return CATransform3DConcat(CATransform3DConcat(toCenter, CATransform3DMakeScale(factor, factor, 1)), back)
    }

    static func spring(_ keyPath: String, from: Any, to: Any) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: keyPath)
        a.fromValue = from
        a.toValue = to
        a.mass = 1
        a.stiffness = 420
        a.damping = 30
        a.duration = a.settlingDuration
        a.isRemovedOnCompletion = true
        return a
    }

    static func basic(_ keyPath: String, from: Any, to: Any) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.fromValue = from
        a.toValue = to
        a.duration = 0.2
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        a.isRemovedOnCompletion = true
        return a
    }

    public func markAsFailed(_ ids: [Int64], animated: Bool) {
        failed = Set(ids)
        paintTokens()
        let shaking = tokenLayers.filter { failed.contains($0.token.id) && !$0.removing }
        shaking.forEach(shake)
        if !shaking.isEmpty { NSSound.beep() }
    }

    public func removeAllFailed(animated: Bool) {
        failed = []
        paintTokens()
    }

    private func shake(_ t: TokenLayer) {
        let a = CABasicAnimation(keyPath: "position")
        a.duration = 0.04
        a.repeatCount = 4
        a.autoreverses = true
        a.isRemovedOnCompletion = true
        a.fromValue = NSValue(point: NSPoint(x: t.position.x - 3, y: t.position.y))
        a.toValue = NSValue(point: NSPoint(x: t.position.x + 3, y: t.position.y))
        t.add(a, forKey: "position")
    }

    public func addTooltip(for id: Int64, text: String) {
        guard let t = tokenLayers.first(where: { $0.token.id == id && !$0.removing }) else { return }
        t.toolTip = text
        updateToolTips()
    }

    public func rect(forToken id: Int64) -> NSRect? {
        tokenLayers.first { $0.token.id == id && !$0.removing }?.frame
    }

    private func updateToolTips() {
        removeAllToolTips()
        for t in tokenLayers where !t.removing && t.toolTip != nil {
            addToolTip(t.frame, owner: self, userData: nil)
        }
    }

    public func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        tokenLayers.first { !$0.removing && $0.frame.contains(point) }?.toolTip ?? ""
    }

    public static func layout(widths: [CGFloat], width mainw: CGFloat) -> (origins: [NSPoint], end: NSPoint, contentHeight: CGFloat) {
        let between = LoomTokenizedView.between
        var point = between
        var origins: [NSPoint] = []
        origins.reserveCapacity(widths.count)
        for (index, w) in widths.enumerated() {
            origins.append(point)
            point.x += w + between.x
            let nextWidth = index == widths.count - 1 ? min(LoomTokenizedView.minInputWidth, mainw / 3) : widths[index + 1]
            if mainw - (point.x + nextWidth + between.x) < between.x {
                point.x = between.x
                point.y += LoomTokenizedView.tokenHeight + between.y
            }
        }
        return (origins, point, max(point.y + LoomTokenizedView.tokenHeight + between.y, 30))
    }

    public static func height(titles: [String], width: CGFloat, font: NSFont = .systemFont(ofSize: 14)) -> CGFloat {
        let widths = titles.map { line($0, font: font, color: nil, maxWidth: width - 40).width + tokenChrome }
        return min(layout(widths: widths, width: width).contentHeight, maxHeight)
    }

    private var appliedHeight: CGFloat?

    private func layoutContainer(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let mainw = bounds.width
        let visible = tokenLayers.filter { !$0.removing }
        let laid = LoomTokenizedView.layout(widths: visible.map(\.bounds.width), width: mainw)
        let springs = !LoomTokenizedView.reducesMotion
        for (t, origin) in zip(visible, laid.origins) {
            if springs, animated, !t.fresh, t.position != origin {
                let from = t.presentation()?.position ?? t.position
                t.position = origin
                t.add(LoomTokenizedView.spring("position", from: NSValue(point: from), to: NSValue(point: origin)), forKey: "position")
            } else {
                move(t, to: origin, animated: t.fresh ? false : animated)
            }
            if animated, t.fresh {
                let fadeIn = LoomTokenizedView.basic("opacity", from: Float(0), to: Float(1))
                t.add(fadeIn, forKey: "opacity")
                t.clear.add(fadeIn, forKey: "opacity")
                if springs {
                    let popped = LoomTokenizedView.scaled(LoomTokenizedView.poppedScale, size: t.bounds.size)
                    t.add(LoomTokenizedView.spring("transform", from: NSValue(caTransform3D: popped), to: NSValue(caTransform3D: CATransform3DIdentity)), forKey: "transform")
                }
            }
            t.fresh = false
        }
        let point = laid.end
        let inputFrame = NSRect(x: point.x, y: point.y + 3, width: mainw - point.x - LoomTokenizedView.between.x, height: 16)
        if input.frame != inputFrame { input.frame = inputFrame }
        move(placeholder, to: NSPoint(x: point.x + 6, y: point.y + 3), animated: animated)
        fade(placeholder, to: tokens.isEmpty ? 1 : 0, animated: animated)
        contentHeight = laid.contentHeight
        resize(container, to: NSSize(width: mainw, height: contentHeight), animated: animated)
        let height = min(contentHeight, LoomTokenizedView.maxHeight)
        CATransaction.commit()
        if height != appliedHeight {
            let first = appliedHeight == nil
            appliedHeight = height
            resizeSelf(height: height, animated: animated && !first)
            if !first || height != frame.height { onHeight?(height, animated) }
        }
        scroll(to: bounds.minY, animated: false)
        if !tokenLayers.allSatisfy({ $0.toolTip == nil }) { updateToolTips() }
    }

    private func move(_ l: CALayer, to p: NSPoint, animated: Bool) {
        guard l.position != p else { return }
        let from = l.presentation()?.position ?? l.position
        l.position = p
        if animated { l.add(LoomTokenizedView.basic("position", from: NSValue(point: from), to: NSValue(point: p)), forKey: "position") }
    }

    private func fade(_ l: CALayer, to opacity: Float, animated: Bool) {
        guard l.opacity != opacity else { return }
        let from = l.presentation()?.opacity ?? l.opacity
        l.opacity = opacity
        if animated { l.add(LoomTokenizedView.basic("opacity", from: from, to: opacity), forKey: "opacity") }
    }

    private func resize(_ l: CALayer, to size: NSSize, animated: Bool) {
        guard l.bounds.size != size else { return }
        let from = l.presentation()?.bounds ?? l.bounds
        l.bounds = NSRect(origin: .zero, size: size)
        if animated { l.add(LoomTokenizedView.basic("bounds", from: NSValue(rect: from), to: NSValue(rect: l.bounds)), forKey: "bounds") }
    }

    private var shownBounds: NSRect?

    private func resizeSelf(height: CGFloat, animated: Bool) {
        let from = layer?.presentation()?.bounds ?? shownBounds ?? bounds
        if frame.height != height { setFrameSize(NSSize(width: frame.width, height: height)) }
        if animated, let layer, from.height != layer.bounds.height {
            layer.add(LoomTokenizedView.basic("bounds", from: NSValue(rect: from), to: NSValue(rect: layer.bounds)), forKey: "bounds")
        }
        shownBounds = bounds
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        if widthChanged {
            let previous = titleCache
            titleCache.removeAll()
            let width = maxTokenWidth
            let scale = self.scale
            for layer in tokenLayers {
                let title = layer.token.title
                if titleCache[title] == nil, let index = previous.index(forKey: title), let minimum = previous[index].value.fittingWidth,
                   minimum <= width, previous[index].value.scale == scale, layer.title.contentsScale == scale,
                   previous[index].key.utf8.elementsEqual(title.utf8) {
                    titleCache[title] = previous[index].value
                } else {
                    renderToken(layer)
                }
            }
            layoutContainer(animated: false)
        }
    }

    private func scroll(to y: CGFloat, animated: Bool) {
        let target = min(max(0, y), max(0, contentHeight - bounds.height))
        guard bounds.minY != target else { return }
        setBoundsOrigin(NSPoint(x: 0, y: target))
        flashKnob()
    }

    private func flashKnob() {
        let h = bounds.height
        guard contentHeight > h else {
            knob?.removeFromSuperlayer()
            knob = nil
            return
        }
        let knob = self.knob ?? {
            let l = CALayer()
            l.actions = LoomTokenizedView.noActions
            l.anchorPoint = .zero
            l.cornerRadius = 3
            l.loomContinuousCorners = true
            l.backgroundColor = NSColor(white: 0, alpha: 0.5).cgColor
            l.edgeAntialiasingMask = []
            l.opacity = 0
            layer?.addSublayer(l)
            self.knob = l
            return l
        }()
        let track = h - 6
        let length = (track * h / contentHeight).rounded()
        let progress = bounds.minY / (contentHeight - h)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        knob.frame = NSRect(x: bounds.width - 9, y: bounds.minY + 3 + ((track - length) * progress).rounded(), width: 6, height: length)
        knob.opacity = 0
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [1, 1, 0]
        a.keyTimes = [0, 0.64, 1]
        a.duration = 0.7
        a.isRemovedOnCompletion = true
        knob.add(a, forKey: "opacity")
        CATransaction.commit()
    }

    public override func scrollWheel(with event: NSEvent) {
        guard contentHeight > bounds.height else {
            super.scrollWheel(with: event)
            return
        }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        scroll(to: bounds.minY - delta, animated: false)
    }

    private func textChanged() {
        let hidden = !input.string.isEmpty
        if placeholder.isHidden != hidden {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            placeholder.isHidden = hidden
            CATransaction.commit()
        }
        if window?.firstResponder === input { setFocused(true) }
        onText?(input.string)
        selectedIndex = nil
    }

    private func setFocused(_ focused: Bool) {
        guard focused != isFocused else { return }
        isFocused = focused
        onFocus?(focused)
    }

    private func resigned() {
        setFocused(false)
    }

    public func setString(_ string: String) {
        input.string = string
        textChanged()
    }

    public func textDidChange(_ notification: Notification) {
        textChanged()
    }

    public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        perform(command: commandSelector)
    }

    @discardableResult
    public func perform(command: Selector) -> Bool {
        if command == #selector(NSResponder.insertNewline(_:)) { return true }
        guard input.selectedRange().location == 0 else { return false }
        if command == #selector(NSResponder.moveLeft(_:)) {
            if let index = selectedIndex {
                selectedIndex = max(index - 1, 0)
            } else if !tokens.isEmpty {
                selectedIndex = tokens.count - 1
            }
            return true
        }
        if command == #selector(NSResponder.moveRight(_:)), let index = selectedIndex {
            if index + 1 == tokens.count {
                selectedIndex = nil
                input.setSelectedRange(NSRange(location: (input.string as NSString).length, length: 0))
            } else {
                selectedIndex = index + 1
            }
            return true
        }
        if command == #selector(NSResponder.deleteBackward(_:)) {
            if let index = selectedIndex {
                removeTokens([tokens[index].id], animated: true)
                if index != tokens.count {
                    selectedIndex = min(index, tokens.count - 1)
                } else {
                    selectedIndex = nil
                    input.setSelectedRange(NSRange(location: (input.string as NSString).length, length: 0))
                }
                return true
            }
            if !tokens.isEmpty {
                selectedIndex = tokens.count - 1
                return true
            }
        }
        return false
    }

    public func focus() {
        window?.makeFirstResponder(input)
    }

    public override func becomeFirstResponder() -> Bool {
        window?.makeFirstResponder(input)
        return true
    }

    private var pressed: (token: TokenLayer, onClear: Bool)?

    private func hit(_ event: NSEvent) -> (token: TokenLayer, onClear: Bool)? {
        let p = convert(event.locationInWindow, from: nil)
        for t in tokenLayers.reversed() where !t.removing && t.frame.contains(p) {
            let local = NSPoint(x: p.x - t.frame.minX, y: p.y - t.frame.minY)
            return (t, t.clear.frame.contains(local))
        }
        return nil
    }

    public override func mouseDown(with event: NSEvent) {
        pressed = hit(event)
        if pressed == nil, placeholder.opacity > 0, !placeholder.isHidden, placeholder.frame.contains(convert(event.locationInWindow, from: nil)) {
            focus()
        }
    }

    public override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        guard let pressed, let now = hit(event), now.token === pressed.token else { return }
        if pressed.onClear, now.onClear {
            removeTokens([pressed.token.token.id], animated: true)
        } else {
            selectedIndex = tokens.firstIndex(of: pressed.token.token)
        }
    }

    public override func isAccessibilityElement() -> Bool { false }

    public override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        for child in accessibilityChildren()?.reversed() ?? [] {
            if let view = child as? NSView, view.accessibilityFrame().contains(point) { return view }
            if let token = child as? NSAccessibilityElement, token.accessibilityFrame().contains(point) { return token }
        }
        return self
    }

    public override func accessibilityChildren() -> [Any]? {
        var children: [Any] = tokenLayers.filter { !$0.removing }.map { t in
            let e = NSAccessibilityElement()
            e.setAccessibilityRole(.button)
            e.setAccessibilityLabel(t.token.title)
            e.setAccessibilityParent(self)
            e.setAccessibilityFrameInParentSpace(t.frame)
            e.setAccessibilitySelected(t.isSelected)
            return e
        }
        children.append(input)
        return children
    }
}
