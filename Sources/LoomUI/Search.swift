import AppKit

public final class LoomSearchView: NSView, NSTextViewDelegate {
    public enum State: Equatable {
        case none
        case focus
    }

    public struct Style {
        public var background: CGColor
        public var searchImage: CGImage
        public var clearImage: CGImage
        public var placeholder: String
        public var textColor: NSColor
        public var placeholderColor: NSColor
        public var font: NSFont
        public var cornerRadius: CGFloat
        public var imageScale: CGFloat

        public init(background: CGColor, searchImage: CGImage, clearImage: CGImage, placeholder: String, textColor: NSColor, placeholderColor: NSColor, font: NSFont = .systemFont(ofSize: 13), cornerRadius: CGFloat = 15, imageScale: CGFloat = 2) {
            self.background = background
            self.searchImage = searchImage
            self.clearImage = clearImage
            self.placeholder = placeholder
            self.textColor = textColor
            self.placeholderColor = placeholderColor
            self.font = font
            self.cornerRadius = cornerRadius
            self.imageScale = imageScale
        }
    }

    public struct Snapshot: Equatable {
        public var state: State
        public var query: String
        public var responder: Bool

        public init(state: State, query: String, responder: Bool) {
            self.state = state
            self.query = query
            self.responder = responder
        }
    }

    public private(set) var state: State = .none
    public var onState: ((State, String?, Bool) -> Void)?
    public var onText: ((String) -> Void)?
    public var onResponder: ((Bool) -> Void)?
    public var onSnapshot: ((Snapshot) -> Void)?
    public var onScroll: ((NSEvent) -> Void)?
    public var onCommand: ((Selector) -> Bool)?
    public private(set) var snapshot = Snapshot(state: .none, query: "", responder: false)

    public var isLoading = false {
        didSet { if isLoading != oldValue { updateLoading() } }
    }

    public private(set) var isResponder = false
    public var isLeftOriented = false {
        didSet { if isLeftOriented != oldValue { layoutParts(animated: false) } }
    }

    public var style: Style {
        didSet { applyStyle() }
    }

    public var query: String { input?.string ?? "" }
    public var textInput: NSTextView { makeInput() }
    public var isEmpty: Bool { query.isEmpty }

    let inset: CGFloat = 10
    let leftInset: CGFloat = 10
    let iconSize = NSSize(width: 20, height: 20)

    let holder = CALayer()
    let icon = CALayer()
    let placeholder = CALayer()
    let clear = CALayer()
    let spinner = CALayer()
    let spinnerSize = NSSize(width: 18, height: 18)
    private(set) var scroll: NSClipView?
    private(set) var input: LoomSearchInput?
    private var placeholderSize = NSSize.zero
    private var clearSize = NSSize.zero
    private var lock = false
    private var becoming = false
    private var pressedClear = false

    public init(frame: NSRect, style: Style) {
        self.style = style
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.loomContinuousCorners = true
        for l in [holder, icon, placeholder, clear, spinner] {
            l.actions = LoomSearchView.noActions
            l.anchorPoint = .zero
            l.edgeAntialiasingMask = []
            l.masksToBounds = true
        }
        holder.addSublayer(placeholder)
        holder.addSublayer(icon)
        layer?.addSublayer(holder)
        layer?.addSublayer(clear)
        layer?.addSublayer(spinner)
        spinner.isHidden = true
        clear.isHidden = true
        clear.opacity = 0
        applyStyle()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "contents": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull()]

    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyStyle()
    }

    var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    private func applyStyle() {
        layer?.backgroundColor = style.background
        layer?.cornerRadius = style.cornerRadius
        let image = LoomSearchView.placeholderImage(style.placeholder, font: style.font, color: style.placeholderColor, scale: scale)
        placeholderSize = image.size
        placeholder.contents = image.image
        placeholder.contentsScale = scale
        icon.contents = style.searchImage
        icon.contentsScale = scale
        clear.contents = style.clearImage
        clear.contentsScale = scale
        let imageScale = max(1, style.imageScale)
        clearSize = NSSize(width: CGFloat(style.clearImage.width) / imageScale, height: CGFloat(style.clearImage.height) / imageScale)
        input?.textColor = style.textColor
        input?.insertionPointColor = style.textColor
        spinnerKey = nil
        updateLoading()
        layoutParts(animated: false)
    }

    private var spinnerKey: SpinnerLayer.SpinnerKey?

    var spinnerFrame: NSRect {
        NSRect(x: bounds.width - inset - spinnerSize.width + 2, y: ((bounds.height - spinnerSize.height) / 2).rounded(), width: spinnerSize.width, height: spinnerSize.height)
    }

    var showsSpinner: Bool { isLoading && state == .focus }

    private func updateLoading() {
        let loading = showsSpinner
        spinner.isHidden = !loading
        clear.isHidden = state == .none || loading
        guard loading else {
            spinner.removeAnimation(forKey: "spin")
            spinner.contents = nil
            spinnerKey = nil
            return
        }
        let color = style.textColor.usingColorSpace(.sRGB)?.cgColor ?? style.textColor.cgColor
        let key = SpinnerLayer.SpinnerKey(color: ImageLayer.colorKey(color), width: spinnerSize.width, height: spinnerSize.height, scale: scale)
        if key == spinnerKey, spinner.animation(forKey: "spin") != nil { return }
        spinnerKey = key
        spinner.contentsScale = scale
        guard let frames = SpinnerLayer.frames(key, color: color) else { return }
        spinner.contents = frames[0]
        let a = CAKeyframeAnimation(keyPath: "contents")
        a.values = frames
        a.calculationMode = .discrete
        a.keyTimes = (0...frames.count).map { NSNumber(value: Double($0) / Double(frames.count)) }
        a.duration = SpinnerLayer.step * Double(frames.count)
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        if #available(macOS 12.0, *) {
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 25, maximum: 25, preferred: 25)
        }
        spinner.add(a, forKey: "spin")
    }

    private func report() {
        let query = state == .none ? "" : self.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = Snapshot(state: state, query: query, responder: isResponder)
        guard next != snapshot else { return }
        snapshot = next
        onSnapshot?(next)
    }

    static func placeholderImage(_ string: String, font: NSFont, color: NSColor, scale: CGFloat) -> (image: CGImage?, size: NSSize) {
        let attr = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
        let line = CTLineCreateWithAttributedString(attr)
        let ctFont = font as CTFont
        let lineHeight = floor(CTFontGetAscent(ctFont) + CTFontGetDescent(ctFont))
        let spacing = floor(lineHeight * 0.12)
        let originY = floor(lineHeight - spacing * 2)
        let width = ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)))
        let text = NSSize(width: width, height: ceil(lineHeight))
        let size = NSSize(width: text.width + 4, height: text.height)
        let pw = Int((size.width * scale).rounded()), ph = Int((size.height * scale).rounded())
        guard pw > 0, ph > 0, let ctx = LoomRasterSpace.context(width: pw, height: ph) else { return (nil, size) }
        ctx.translateBy(x: 0, y: CGFloat(ph))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(scale == 1)
        ctx.setShouldSmoothFonts(scale == 1)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let x = ((size.width - text.width) / 2).rounded()
        let y = ((size.height - text.height) / 2).rounded()
        ctx.textPosition = CGPoint(x: x, y: y + originY)
        CTLineDraw(line, ctx)
        return (ctx.makeImage(), size)
    }

    var holderSize: NSSize {
        NSSize(width: placeholderSize.width + textInset, height: max(21, iconSize.height))
    }

    var textInset: CGFloat { iconSize.width + inset / 2 }

    func holderFrame(_ state: State) -> NSRect {
        let size = holderSize
        let y = ((bounds.height - size.height) / 2).rounded()
        if isLeftOriented || state == .focus {
            return NSRect(origin: NSPoint(x: leftInset, y: y), size: size)
        }
        return NSRect(origin: NSPoint(x: ((bounds.width - size.width) / 2).rounded(), y: y), size: size)
    }

    var clearFrame: NSRect {
        NSRect(x: bounds.width - inset - clearSize.width, y: ((bounds.height - clearSize.height) / 2).rounded(), width: clearSize.width, height: clearSize.height)
    }

    var inputFrame: NSRect {
        let h = holderFrame(state)
        return NSRect(x: textInset + 8, y: h.minY + 2, width: bounds.width - inset * 3 - clearSize.width * 2 - 5, height: h.height)
    }

    public override func layout() {
        super.layout()
        layoutParts(animated: false)
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutParts(animated: false)
    }

    private func layoutParts(animated: Bool) {
        let h = holderFrame(state)
        let iconFrame = NSRect(x: 0, y: ((h.height - iconSize.height) / 2).rounded() - 1, width: iconSize.width, height: iconSize.height)
        let imageScale = max(1, style.imageScale)
        let imageSize = NSSize(width: CGFloat(style.searchImage.width) / imageScale, height: CGFloat(style.searchImage.height) / imageScale)
        icon.frame = NSRect(x: iconFrame.minX + ((iconFrame.width - imageSize.width) / 2).rounded(), y: iconFrame.minY + ((iconFrame.height - imageSize.height) / 2).rounded(), width: imageSize.width, height: imageSize.height)
        placeholder.frame = NSRect(x: textInset, y: ((h.height - placeholderSize.height) / 2).rounded() - 1, width: placeholderSize.width, height: placeholderSize.height)
        if animated, holder.frame.origin != h.origin {
            let from = holder.presentation()?.position ?? holder.position
            holder.frame = h
            let a = CABasicAnimation(keyPath: "position")
            a.fromValue = NSValue(point: from)
            a.toValue = NSValue(point: h.origin)
            a.duration = 0.2
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            holder.add(a, forKey: "position")
        } else {
            holder.frame = h
        }
        clear.frame = clearFrame
        spinner.frame = spinnerFrame
        layoutInput()
    }

    private func layoutInput() {
        if let scroll, let input {
            let frame = inputFrame
            if scroll.frame != frame { scroll.frame = frame }
            let used = usedSize(input)
            let target = NSRect(x: 0, y: 0, width: max(used.width + 10, frame.width), height: used.height)
            if input.frame != target { input.frame = target }
        }
    }

    private var measured: (string: String, size: NSSize)?

    private func usedSize(_ input: NSTextView) -> NSSize {
        let string = input.string
        if let measured, measured.string == string { return measured.size }
        let size = input.textStorage?.size() ?? .zero
        measured = (string, size)
        return size
    }

    func makeInput() -> NSTextView {
        if let input { return input }
        let made = LoomSearchView.makeField(frame: inputFrame, font: style.font)
        made.input.textColor = style.textColor
        made.input.insertionPointColor = style.textColor
        made.input.delegate = self
        made.input.onBecome = { [weak self] in
            guard let self, !self.isResponder else { return }
            self.isResponder = true
            self.onResponder?(true)
            if self.state != .focus {
                self.becoming = true
                self.change(state: .focus, animated: true)
                self.becoming = false
            }
            self.report()
        }
        made.input.onResign = { [weak self] in
            guard let self, self.isResponder else { return }
            self.isResponder = false
            self.onResponder?(false)
            if self.isEmpty, self.state == .focus, !self.lock {
                self.change(state: .none, animated: true)
            }
            self.report()
        }
        made.input.setAccessibilityLabel(style.placeholder)
        made.input.setAccessibilityPlaceholderValue(style.placeholder)
        made.scroll.isHidden = state != .focus
        addSubview(made.scroll)
        scroll = made.scroll
        input = made.input
        layoutInput()
        return made.input
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, input == nil { _ = makeInput() }
    }

    private static func makeField(frame: NSRect, font: NSFont) -> (scroll: NSClipView, input: LoomSearchInput) {
        let scroll = NSClipView(frame: frame)
        scroll.drawsBackground = false
        let input: LoomSearchInput
        if #available(macOS 12.0, *) {
            input = LoomSearchInput(usingTextLayoutManager: false)
            input.frame = NSRect(origin: .zero, size: scroll.frame.size)
        } else {
            input = LoomSearchInput(frame: NSRect(origin: .zero, size: scroll.frame.size))
        }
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
        input.font = font
        scroll.documentView = input
        return (scroll, input)
    }

    public func change(state: State, animated: Bool) {
        guard state != self.state, !lock else { return }
        self.state = state
        lock = true
        if state == .focus {
            let input = makeInput()
            if scroll?.isHidden == true { scroll?.isHidden = false }
            if !becoming { window?.makeFirstResponder(input) }
            lock = false
            clear.isHidden = false
            clear.opacity = 1
            if animated { fadeClear(from: 0, to: 1) }
        } else {
            if let input, window?.firstResponder === input { window?.makeFirstResponder(nil) }
            scroll?.isHidden = true
            if let input, !input.string.isEmpty { input.string = "" }
            placeholder.isHidden = false
            clear.isHidden = true
            lock = false
            if animated { fadeClear(from: 1, to: 0) }
            clear.opacity = 0
        }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        updateLoading()
        onState?(state, state == .none ? nil : text, animated)
        report()
        layoutParts(animated: animated)
    }

    private func fadeClear(from: Float, to: Float) {
        let a = CASpringAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.mass = 3
        a.stiffness = 1000
        a.damping = 500
        a.duration = 0.5
        a.speed = Float(0.5 / 0.3)
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        a.isRemovedOnCompletion = true
        clear.add(a, forKey: "opacity")
    }

    public func setString(_ string: String) {
        if string.isEmpty, input == nil { return }
        makeInput().string = string
        textDidChange(Notification(name: NSText.didChangeNotification))
    }

    public func cancel(_ animated: Bool) {
        change(state: .none, animated: animated)
    }

    public func cancelSearch() {
        if query.isEmpty {
            change(state: .none, animated: true)
        } else {
            setString("")
        }
    }

    public func focus(animated: Bool = true) {
        if state == .focus { cancelSearch() } else { change(state: .focus, animated: animated) }
    }

    public func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if let r = replacementString, r.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, affectedCharRange.location == 0, affectedCharRange.length == 0, textView.string.isEmpty {
            return false
        }
        return replacementString != "\n"
    }

    public func textDidChange(_ notification: Notification) {
        guard let input else { return }
        let trimmed = input.string.trimmingCharacters(in: CharacterSet(charactersIn: "\n\r"))
        if trimmed != input.string {
            setString(trimmed)
            return
        }
        onText?(trimmed.trimmingCharacters(in: .whitespacesAndNewlines))
        report()
        let hidden = !input.string.isEmpty
        if placeholder.isHidden != hidden { placeholder.isHidden = hidden }
        layoutInput()
    }

    public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if let onCommand, onCommand(commandSelector) {
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            setString("")
            focus()
            return true
        }
        return false
    }

    public func textDidBeginEditing(_ notification: Notification) {
        change(state: .focus, animated: true)
    }

    public func textDidEndEditing(_ notification: Notification) {
        if isEmpty { change(state: .none, animated: true) }
    }

    public override func scrollWheel(with event: NSEvent) {
        if let onScroll { onScroll(event) } else { super.scrollWheel(with: event) }
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil, isEmpty { change(state: .none, animated: false) }
    }

    public override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        pressedClear = state == .focus && !showsSpinner && clear.frame.insetBy(dx: -4, dy: -4).contains(p)
    }

    public override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard bounds.contains(p) else { return }
        if showsSpinner, spinner.frame.contains(p) {
            cancelSearch()
        } else if pressedClear, clear.frame.insetBy(dx: -4, dy: -4).contains(p) {
            cancelSearch()
        } else {
            change(state: .focus, animated: true)
        }
        pressedClear = false
    }

    public override func isAccessibilityElement() -> Bool { true }
    public override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    public override func accessibilitySubrole() -> NSAccessibility.Subrole? { .searchField }
    public override func accessibilityLabel() -> String? { style.placeholder }
}

final class LoomSearchInput: NSTextView {
    var onBecome: (() -> Void)?
    var onResign: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onBecome?() }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onResign?() }
        return resigned
    }
}
