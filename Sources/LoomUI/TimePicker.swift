import AppKit
import LoomCore

public struct LoomTimeValue: Equatable {
    public var hours: Int
    public var minutes: Int
    public var seconds: Int?

    public init(hours: Int, minutes: Int, seconds: Int? = nil) {
        self.hours = hours
        self.minutes = minutes
        self.seconds = seconds
    }

    init(_ value: Value) {
        guard case let .record(r) = value else {
            self.init(hours: 0, minutes: 0)
            return
        }
        let seconds = r["seconds"] ?? .null
        self.init(hours: r["hours"]?.asInt ?? 0, minutes: r["minutes"]?.asInt ?? 0, seconds: seconds == .null ? nil : seconds.asInt)
    }

    var value: Value {
        .record(["hours": .int(hours), "minutes": .int(minutes), "seconds": seconds.map { .int($0) } ?? .null])
    }

    var fields: [Int] { [hours, minutes] + (seconds.map { [$0] } ?? []) }

    func setting(_ field: Int, _ v: Int) -> LoomTimeValue {
        var t = self
        switch field {
        case 0: t.hours = v
        case 1: t.minutes = v
        default: t.seconds = v
        }
        return t
    }
}

extension LoomView {
    public var focusesKeyField: Bool {
        guard let field = window?.firstResponder as? NSView, field is LoomTimePickerView || field is LoomCodeFieldView else { return false }
        return field.isDescendant(of: self)
    }

    public static let keyFieldKeyCodes: [UInt16] = [48, 123, 124]

    public func keyFieldTakes(_ keyCode: UInt16) -> Bool {
        LoomView.keyFieldKeyCodes.contains(keyCode) && focusesKeyField
    }

    var timePickerNames: LoomTimePickerView.Names {
        func text(_ key: String, _ fallback: String) -> String {
            let s = runtime.environment?.localized(key) ?? key
            return s == key ? fallback : s
        }
        return LoomTimePickerView.Names(time: text("VoiceOver.Common.Time", "Time"), units: [text("VoiceOver.Common.Hours", "Hours"), text("VoiceOver.Common.Minutes", "Minutes"), text("VoiceOver.Common.Seconds", "Seconds")])
    }
}

final class LoomTimePickerControl: LoomNativeTextInput {
    let picker: LoomTimePickerView
    private let changed: (Value) -> Void
    var onSubmit: ((String) -> Void)?

    var view: NSView { picker }
    var responder: NSResponder? { picker }

    init(_ element: Element, theme: LoomTheme, names: LoomTimePickerView.Names, changed: @escaping (Value) -> Void) {
        self.changed = changed
        picker = LoomTimePickerView(style: LoomTimePickerControl.style(theme), names: names)
        picker.onChange = { [weak self] time in self?.changed(time.value) }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let style = LoomTimePickerControl.style(theme)
        if style != picker.style { picker.style = style }
        picker.label = element.style.accessibilityLabel
        let time = LoomTimeValue(element.style.markers)
        if time != picker.time { picker.time = time }
    }

    func shake() { shake(silent: false) }

    func shake(silent: Bool) {
        picker.wantsLayer = true
        if let layer = picker.layer { LoomView.addShake(to: layer) }
        if !silent { NSSound.beep() }
    }

    static func style(_ theme: LoomTheme) -> LoomTimePickerView.Style {
        LoomTimePickerView.Style(text: theme.color(nil, default: "text"), separator: theme.color(nil, default: "secondary"), accent: theme.color(nil, default: "accent"), selected: theme.color(nil, default: "accentText"))
    }
}

public final class LoomTimePickerView: NSView {
    public struct Style: Equatable {
        public var text: CGColor
        public var separator: CGColor
        public var accent: CGColor
        public var selected: CGColor
    }

    public struct Names {
        public var time: String
        public var units: [String]

        public init(time: String, units: [String]) {
            self.time = time
            self.units = units
        }
    }

    var style: Style { didSet { redraw() } }
    let names: Names
    var label = ""
    var onChange: ((LoomTimeValue) -> Void)?

    private(set) var focusedField: Int?
    private var first = false
    private var fieldLayers: [LoomTimeTextLayer] = []
    private let separators = [LoomTimeTextLayer(), LoomTimeTextLayer()]
    private let pad = LoomTimePickerPad()
    private var axFields: [LoomTimeFieldElement] = []

    var time = LoomTimeValue(hours: 0, minutes: 0) {
        didSet {
            guard time != oldValue else { return }
            if time.fields.count != oldValue.fields.count { rebuildFields() }
            if let f = focusedField, f >= time.fields.count { focusedField = time.fields.count - 1 }
            redraw()
        }
    }

    static let font = NSFont.systemFont(ofSize: 13)

    init(style: Style, names: Names) {
        self.style = style
        self.names = names
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        addSubview(pad)
        for s in separators {
            layer?.addSublayer(s)
        }
        rebuildFields()
        redraw()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard super.hitTest(point) != nil else { return nil }
        return field(at: convert(point, from: superview)) != nil ? self : pad
    }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func rebuildFields() {
        let count = time.fields.count
        while fieldLayers.count > count { fieldLayers.removeLast().removeFromSuperlayer() }
        while fieldLayers.count < count {
            let l = LoomTimeTextLayer()
            l.radius = 4
            l.inset = CGSize(width: 6, height: 4)
            l.centered = true
            layer?.addSublayer(l)
            fieldLayers.append(l)
        }
        axFields = (0..<count).map { LoomTimeFieldElement(picker: self, index: $0) }
        separators[1].isHidden = count < 3
    }

    private var isFocused: Bool { window?.firstResponder === self }

    private func redraw() {
        let scale = window?.backingScaleFactor ?? layer?.contentsScale ?? 2
        let focused = isFocused ? focusedField : nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, l) in fieldLayers.enumerated() {
            let v = time.fields[i]
            l.configure(string: v < 10 ? "0\(v)" : "\(v)", color: focused == i ? style.selected : style.text, fill: focused == i ? style.accent : nil, scale: scale)
        }
        for s in separators {
            s.configure(string: ":", color: style.separator, fill: nil, scale: scale)
        }
        layoutFields()
        CATransaction.commit()
    }

    private func layoutFields() {
        pad.frame = bounds
        guard fieldLayers.count >= 2 else { return }
        let size = bounds.size
        let sep = separators[0].measure()
        let hours = fieldLayers[0].measure(), minutes = fieldLayers[1].measure()
        let minutesX = fieldLayers.count < 3 ? size.width - minutes.width - 30 : ((size.width - minutes.width) / 2).rounded()
        fieldLayers[1].frame = CGRect(x: minutesX, y: ((size.height - minutes.height) / 2).rounded(), width: minutes.width, height: minutes.height)
        separators[0].frame = CGRect(x: minutesX - sep.width - 2, y: ((size.height - sep.height) / 2).rounded(), width: sep.width, height: sep.height)
        fieldLayers[0].frame = CGRect(x: minutesX - hours.width - sep.width - 5, y: ((size.height - hours.height) / 2).rounded(), width: hours.width, height: hours.height)
        separators[1].frame = CGRect(x: minutesX + minutes.width + 3, y: ((size.height - sep.height) / 2).rounded(), width: sep.width, height: sep.height)
        if fieldLayers.count > 2 {
            let seconds = fieldLayers[2].measure()
            fieldLayers[2].frame = CGRect(x: minutesX + minutes.width + sep.width + 5, y: ((size.height - seconds.height) / 2).rounded(), width: seconds.width, height: seconds.height)
        }
    }

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutFields()
        CATransaction.commit()
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        redraw()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { redraw() }
    }

    func field(at point: CGPoint) -> Int? {
        fieldLayers.firstIndex { $0.frame.contains(point) }
    }

    public override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let i = field(at: p) else { return }
        focus(i)

    }

    func focus(_ index: Int) {
        guard index < fieldLayers.count else { return }
        if isFocused {
            if focusedField != index {
                focusedField = index
                first = true
                redraw()
                NSAccessibility.post(element: axFields[index], notification: .focusedUIElementChanged)
            }
        } else {
            focusedField = index
            if window?.makeFirstResponder(self) != true { focusedField = nil }
        }
    }

    public override func becomeFirstResponder() -> Bool {
        if focusedField == nil { focusedField = 0 }
        first = true
        defer { redraw() }
        return super.becomeFirstResponder()
    }

    public override func resignFirstResponder() -> Bool {
        focusedField = nil
        first = false
        defer { redraw() }
        return super.resignFirstResponder()
    }

    private static let digits: [UInt16: Int] = [29: 0, 18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9, 82: 0, 83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9]

    public override func keyDown(with event: NSEvent) {
        let wasFirst = first
        first = false
        if let d = LoomTimePickerView.digits[event.keyCode] {
            type(d, first: wasFirst)
            return
        }
        switch event.keyCode {
        case 48, 124: move(right: true)
        case 123: move(right: false)
        case 53: window?.makeFirstResponder(nil)
        default: break
        }
    }

    func type(_ digit: Int, first: Bool) {
        guard let f = focusedField, f < time.fields.count else { return }
        let current = time.fields[f]
        var value = digit
        if !first, current > 0, current < 10 {
            value = min(current * 10 + digit, f == 0 ? 23 : 59)
            move(right: true)
        }
        apply(time.setting(f, value))
    }

    func move(right: Bool) {
        let count = fieldLayers.count
        guard count > 0 else { return }
        let current = focusedField ?? 0
        let next: Int
        if right {
            next = current + 1 < count ? current + 1 : 0
        } else {
            next = current > 0 ? current - 1 : count - 1
        }
        focus(next)
    }

    func apply(_ value: LoomTimeValue) {
        time = value
        onChange?(value)
    }

    func adjust(_ index: Int, up: Bool) {
        guard index < time.fields.count else { return }
        let v = time.fields[index], max = index == 0 ? 23 : 59
        apply(time.setting(index, up ? (v >= max ? 0 : v + 1) : (v <= 0 ? max : v - 1)))
    }

    var accessibilityTimeValue: String {
        time.fields.map { $0 < 10 ? "0\($0)" : "\($0)" }.joined(separator: ":")
    }

    func isFieldFocused(_ index: Int) -> Bool { isFocused && focusedField == index }

    func fieldFrame(_ index: Int) -> CGRect {
        guard index < fieldLayers.count, let window else { return .zero }
        return window.convertToScreen(convert(fieldLayers[index].frame, to: nil))
    }

    public override func isAccessibilityElement() -> Bool { true }
    public override func accessibilityRole() -> NSAccessibility.Role? { .group }
    public override func accessibilityLabel() -> String? { label.isEmpty ? names.time : label }
    public override func accessibilityValue() -> Any? { accessibilityTimeValue }
    public override func accessibilityChildren() -> [Any]? { axFields }
}

final class LoomTimePickerPad: NSView {
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func isAccessibilityElement() -> Bool { false }
}

final class LoomTimeFieldElement: NSAccessibilityElement {
    weak var picker: LoomTimePickerView?
    let index: Int

    init(picker: LoomTimePickerView, index: Int) {
        self.picker = picker
        self.index = index
        super.init()
        setAccessibilityParent(picker)
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .incrementor }
    override func accessibilityLabel() -> String? {
        guard let names = picker?.names.units, index < names.count else { return nil }
        return names[index]
    }
    override func accessibilityValue() -> Any? {
        guard let p = picker, index < p.time.fields.count else { return nil }
        return "\(p.time.fields[index])"
    }
    override func accessibilityFrame() -> NSRect { picker?.fieldFrame(index) ?? .zero }
    override func isAccessibilityFocused() -> Bool { picker?.isFieldFocused(index) ?? false }
    override func setAccessibilityFocused(_ focused: Bool) {
        if focused { picker?.focus(index) }
    }
    override func accessibilityPerformIncrement() -> Bool {
        picker?.adjust(index, up: true)
        return true
    }
    override func accessibilityPerformDecrement() -> Bool {
        picker?.adjust(index, up: false)
        return true
    }
}

final class LoomTimeTextLayer: CALayer {
    private(set) var string = ""
    private(set) var color: CGColor = .black
    private(set) var fill: CGColor?
    var radius: CGFloat = 0
    var inset: CGSize = .zero
    var centered = false
    var font: NSFont = LoomTimePickerView.font

    override init() {
        super.init()
        needsDisplayOnBoundsChange = true
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func action(forKey event: String) -> CAAction? { nil }

    func configure(string: String, color: CGColor, fill: CGColor?, scale: CGFloat) {
        guard string != self.string || color != self.color || fill != self.fill || scale != contentsScale else { return }
        self.string = string
        self.color = color
        self.fill = fill
        contentsScale = scale
        setNeedsDisplay()
    }

    private struct Metrics {
        let line: CTLine
        let width: CGFloat
        let size: CGSize
        let baseline: CGFloat
    }

    private var cached: (String, Metrics)?

    private func metrics() -> Metrics {
        if let (s, m) = cached, s == string { return m }
        let font = self.font
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
        let lineHeight = floor(font.ascender - font.descender)
        let spacing = floor(lineHeight * 0.12)
        let m = Metrics(line: line, width: width, size: CGSize(width: ceil(width), height: ceil(lineHeight + spacing)), baseline: floor(lineHeight - spacing * 2))
        cached = (string, m)
        return m
    }

    func measure() -> CGSize {
        let s = metrics().size
        return CGSize(width: s.width + inset.width, height: s.height + inset.height)
    }

    override func draw(in ctx: CGContext) {
        let m = metrics()
        if !contentsAreFlipped() {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        if let fill {
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.clip()
            ctx.setFillColor(fill)
            ctx.fill(bounds)
            ctx.restoreGState()
        }
        let x = ((bounds.width - m.size.width) / 2).rounded()
        let y = ((bounds.height - m.size.height) / 2).rounded()
        let pen = centered ? (m.size.width - m.width) / 2 : 0
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(contentsScale == 1)
        ctx.setShouldSmoothFonts(contentsScale == 1)
        ctx.setFillColor(color)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x + pen, y: y + m.baseline)
        CTLineDraw(m.line, ctx)
    }
}
