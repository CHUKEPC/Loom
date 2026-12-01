import AppKit
import LoomCore

extension LoomView {
    public var focusesCodeField: Bool {
        guard let field = window?.firstResponder as? LoomCodeFieldView else { return false }
        return field.isDescendant(of: self)
    }

    var codeFieldDigitName: String {
        let key = "VoiceOver.Common.DigitOf"
        let s = runtime.environment?.localized(key) ?? key
        return s == key ? "Digit %d of %d" : s
    }
}

final class LoomCodeFieldControl: LoomSecretInput {
    let field: LoomCodeFieldView
    private let changed: (Value) -> Void
    var onSubmit: ((String) -> Void)?

    var view: NSView { field }
    var responder: NSResponder? { field }

    init(_ element: Element, theme: LoomTheme, digitName: String, changed: @escaping (Value) -> Void) {
        self.changed = changed
        field = LoomCodeFieldView(style: LoomCodeFieldControl.style(theme), digitName: digitName)
        field.onEdit = { [weak self] code, kind in
            self?.changed(.record(["code": .string(code), "kind": .string(kind)]))
        }
        field.onSubmit = { [weak self] code in
            self?.onSubmit?(code)
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let style = LoomCodeFieldControl.style(theme)
        if style != field.style { field.style = style }
        field.label = element.style.accessibilityLabel
        let code = element.style.secretField.isEmpty ? element.style.text : field.code
        field.configure(count: max(1, element.style.columns), locked: element.style.disabled, code: code, animated: animated)
    }

    var secretText: String { field.code }

    func setSecretText(_ text: String) {
        field.configure(count: field.digits.count, locked: field.locked, code: text, animated: true)
    }

    func submitSecretText() {
        field.invoke()
    }

    func shake() {
        field.shakeWhole()
        NSSound.beep()
    }

    func shake(silent: Bool) {
        if silent { field.focusAndShakeEmpty() } else { shake() }
    }

    static func style(_ theme: LoomTheme) -> LoomCodeFieldView.Style {
        LoomCodeFieldView.Style(text: theme.color(nil, default: "text"), locked: theme.color(nil, default: "secondary"), fill: theme.color(nil, default: "surface"), accent: theme.color(nil, default: "accent"))
    }
}

public final class LoomCodeFieldView: NSView {
    public struct Style: Equatable {
        public var text: CGColor
        public var locked: CGColor
        public var fill: CGColor
        public var accent: CGColor
    }

    static let cell: CGFloat = 40
    static let gap: CGFloat = 8
    static let inset: CGFloat = 10
    static let font: NSFont = {
        if #available(macOS 10.15, *) { return .monospacedSystemFont(ofSize: 24, weight: .medium) }
        return NSFont(name: "Menlo-Regular", size: 24) ?? .systemFont(ofSize: 24)
    }()

    var style: Style { didSet { restyle() } }
    let digitName: String
    var label = ""
    var onEdit: ((String, String) -> Void)?
    var onSubmit: ((String) -> Void)?

    private(set) var digits: [Int?] = []
    private(set) var focusedCell: Int?
    private(set) var locked = false
    private var cells: [CALayer] = []
    private var texts: [LoomTimeTextLayer?] = []
    private var axCells: [LoomCodeCellElement] = []

    init(style: Style, digitName: String) {
        self.style = style
        self.digitName = digitName
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public var code: String { digits.compactMap { $0 }.map(String.init).joined() }
    var isComplete: Bool { !digits.isEmpty && digits.allSatisfy { $0 != nil } }
    private var isFocused: Bool { window?.firstResponder === self }
    private var firstEmpty: Int? { digits.firstIndex { $0 == nil } }
    private var scale: CGFloat { window?.backingScaleFactor ?? layer?.contentsScale ?? 2 }

    func configure(count: Int, locked: Bool, code: String, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if count != digits.count {
            rebuild(count)
            layoutCells()
        }
        if locked != self.locked {
            self.locked = locked
            restyle()
        }
        if code != self.code { apply(code: code, animated: animated) }
        CATransaction.commit()
    }

    private func rebuild(_ count: Int) {
        while cells.count > count {
            cells.removeLast().removeFromSuperlayer()
            texts.removeLast()
        }
        while cells.count < count {
            let cell = CALayer()
            cell.anchorPoint = .zero
            cell.cornerRadius = 10
            if #available(macOS 10.15, *) { cell.cornerCurve = .continuous }
            cell.masksToBounds = true
            cell.borderWidth = 1
            cell.delegate = LoomActionlessDelegate.shared
            layer?.addSublayer(cell)
            cells.append(cell)
            texts.append(nil)
        }
        digits = Array(digits.prefix(count)) + Array(repeating: nil, count: max(0, count - digits.count))
        if let f = focusedCell, f >= count { focusedCell = count - 1 }
        axCells = (0..<count).map { LoomCodeCellElement(field: self, index: $0) }
        restyle()
        needsLayout = true
    }

    private func apply(code: String, animated: Bool) {
        let incoming = code.compactMap { $0.wholeNumberValue }
        for i in digits.indices {
            set(i, i < incoming.count ? incoming[i] : nil, animated: animated)
        }
        if focusedCell != nil { focusedCell = firstEmpty ?? digits.count - 1 }
        restyle()
    }

    private func restyle() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let focused = isFocused && !locked ? focusedCell : nil
        for (i, cell) in cells.enumerated() {
            cell.backgroundColor = style.fill
            cell.borderColor = focused == i ? style.accent : CGColor.clear
            if let t = texts[i], let d = digits[i] {
                t.configure(string: "\(d)", color: locked ? style.locked : style.text, fill: nil, scale: scale)
            }
        }
        CATransaction.commit()
    }

    private var origin: CGPoint {
        let n = CGFloat(cells.count)
        let width = n * LoomCodeFieldView.cell + max(0, n - 1) * LoomCodeFieldView.gap + LoomCodeFieldView.inset * 2
        return CGPoint(x: ((bounds.width - width) / 2).rounded() + LoomCodeFieldView.inset, y: ((bounds.height - LoomCodeFieldView.cell) / 2).rounded())
    }

    func cellFrame(_ i: Int) -> CGRect {
        let o = origin
        return CGRect(x: o.x + CGFloat(i) * (LoomCodeFieldView.cell + LoomCodeFieldView.gap), y: o.y, width: LoomCodeFieldView.cell, height: LoomCodeFieldView.cell)
    }

    private func textFrame(_ t: LoomTimeTextLayer) -> CGRect {
        let size = t.measure()
        return CGRect(x: ((LoomCodeFieldView.cell - size.width) / 2).rounded(), y: 7, width: size.width, height: size.height)
    }

    public override func layout() {
        super.layout()
        layoutCells()
    }

    private func layoutCells() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, cell) in cells.enumerated() {
            let f = cellFrame(i)
            cell.bounds = CGRect(origin: .zero, size: f.size)
            cell.position = f.origin
            if let t = texts[i] {
                let tf = textFrame(t)
                t.bounds = CGRect(origin: .zero, size: tf.size)
                t.position = tf.origin
            }
        }
        CATransaction.commit()
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutCells()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        restyle()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { restyle() }
    }

    private func set(_ i: Int, _ digit: Int?, animated: Bool) {
        guard i < digits.count, digits[i] != digit else { return }
        digits[i] = digit
        if let old = texts[i] {
            texts[i] = nil
            remove(old, animated: animated)
        }
        guard let digit else { return }
        let t = LoomTimeTextLayer()
        t.font = LoomCodeFieldView.font
        t.anchorPoint = .zero
        t.configure(string: "\(digit)", color: locked ? style.locked : style.text, fill: nil, scale: scale)
        let f = textFrame(t)
        t.bounds = CGRect(origin: .zero, size: f.size)
        t.position = f.origin
        cells[i].addSublayer(t)
        texts[i] = t
        if animated { appear(t, frame: f) }
    }

    private func appear(_ t: LoomTimeTextLayer, frame f: CGRect) {
        let alpha = CABasicAnimation(keyPath: "opacity")
        alpha.fromValue = 0
        alpha.toValue = 1
        alpha.duration = 0.2
        alpha.timingFunction = CAMediaTimingFunction(name: .easeOut)
        t.add(alpha, forKey: "opacity")
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = NSValue(point: CGPoint(x: f.minX, y: f.minY + 5))
        move.toValue = NSValue(point: f.origin)
        move.duration = 0.2
        move.timingFunction = CAMediaTimingFunction(name: .easeOut)
        t.add(move, forKey: "position")
        let spring = CASpringAnimation(keyPath: "transform")
        spring.mass = 5
        spring.stiffness = 900
        spring.damping = 88
        spring.duration = spring.settlingDuration
        spring.timingFunction = CAMediaTimingFunction(name: .linear)
        spring.fromValue = NSValue(caTransform3D: LoomCodeFieldView.scaled(0.1, f.size, scale))
        spring.toValue = NSValue(caTransform3D: LoomCodeFieldView.scaled(1, f.size, scale))
        spring.isRemovedOnCompletion = true
        spring.fillMode = .forwards
        spring.speed = Float(spring.duration / 0.2)
        t.add(spring, forKey: "transform")
    }

    private func remove(_ t: LoomTimeTextLayer, animated: Bool) {
        guard animated else {
            t.removeFromSuperlayer()
            return
        }
        let from = t.presentation()?.opacity ?? t.opacity
        let alpha = CABasicAnimation(keyPath: "opacity")
        alpha.fromValue = from
        alpha.toValue = 0
        alpha.duration = 0.2
        alpha.timingFunction = CAMediaTimingFunction(name: .easeOut)
        alpha.isRemovedOnCompletion = false
        alpha.fillMode = .forwards
        alpha.delegate = LoomCodeFieldRemoval(t)
        t.add(alpha, forKey: "opacity")
        let shrink = CABasicAnimation(keyPath: "transform")
        shrink.fromValue = NSValue(caTransform3D: LoomCodeFieldView.scaled(1, t.bounds.size, scale))
        shrink.toValue = NSValue(caTransform3D: LoomCodeFieldView.scaled(0.01, t.bounds.size, scale))
        shrink.duration = 0.2
        shrink.timingFunction = CAMediaTimingFunction(name: .easeOut)
        shrink.isRemovedOnCompletion = false
        shrink.fillMode = .forwards
        t.add(shrink, forKey: "transform")
    }

    static func scaled(_ s: CGFloat, _ size: CGSize, _ scale: CGFloat) -> CATransform3D {
        let cx = floor(size.width / 2 * scale) / scale, cy = floor(size.height / 2 * scale) / scale
        var t = CATransform3DTranslate(CATransform3DIdentity, cx, cy, 0)
        t = CATransform3DScale(t, s, s, 1)
        return CATransform3DTranslate(t, -cx, -cy, 0)
    }

    func cell(at point: CGPoint) -> Int? {
        cells.indices.first { cellFrame($0).contains(point) }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard super.hitTest(point) != nil else { return nil }
        return cell(at: convert(point, from: superview)) != nil ? self : nil
    }

    public override func mouseDown(with event: NSEvent) {
        guard let i = cell(at: convert(event.locationInWindow, from: nil)) else { return }
        focus(i)
    }

    func focus(_ index: Int) {
        guard index < cells.count else { return }
        if isFocused {
            guard focusedCell != index else { return }
            focusedCell = index
            restyle()
            NSAccessibility.post(element: axCells[index], notification: .focusedUIElementChanged)
        } else {
            focusedCell = index
            if window?.makeFirstResponder(self) != true { focusedCell = nil }
        }
    }

    public override func becomeFirstResponder() -> Bool {
        if focusedCell == nil { focusedCell = firstEmpty ?? max(0, digits.count - 1) }
        defer { restyle() }
        return super.becomeFirstResponder()
    }

    public override func resignFirstResponder() -> Bool {
        focusedCell = nil
        defer { restyle() }
        return super.resignFirstResponder()
    }

    private static let digitKeys: [UInt16: Int] = [29: 0, 18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9, 82: 0, 83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9]

    public override func keyDown(with event: NSEvent) {
        guard !locked else { return }
        if !event.modifierFlags.intersection([.command, .control]).isEmpty {
            super.keyDown(with: event)
            return
        }
        if let d = LoomCodeFieldView.digitKeys[event.keyCode] {
            type(d)
            return
        }
        switch event.keyCode {
        case 51: delete()
        case 48, 124: move(right: true, wrap: true)
        case 123: move(right: false, wrap: true)
        case 36, 76: invoke()
        default:
            guard event.characters?.isEmpty == false else { return }
            if let i = focusedCell, i < cells.count { LoomView.addShake(to: cells[i]) }
            NSSound.beep()
        }
    }

    func type(_ digit: Int) {
        guard let i = focusedCell, i < digits.count else { return }
        set(i, digit, animated: true)
        onEdit?(code, "type")
        advance(from: i)
    }

    func delete() {
        guard let i = focusedCell, i < digits.count else { return }
        let had = digits[i] != nil
        set(i, nil, animated: true)
        if had { onEdit?(code, "delete") }
        if i > 0 { focus(i - 1) }
    }

    private func advance(from i: Int) {
        if i < digits.count - 1 {
            focus(i + 1)
        } else if let e = firstEmpty {
            focus(e)
        }
        if isComplete, i == digits.count - 1 { onSubmit?(code) }
    }

    func move(right: Bool, wrap: Bool) {
        let count = cells.count
        guard count > 0 else { return }
        let current = focusedCell ?? 0
        if right {
            focus(current + 1 < count ? current + 1 : 0)
            if isComplete, current == count - 1 { onSubmit?(code) }
        } else {
            focus(current > 0 ? current - 1 : count - 1)
        }
    }

    func invoke() {
        guard !locked else { return }
        if isComplete {
            onSubmit?(code)
        } else {
            focusAndShakeEmpty()
        }
    }

    func focusAndShakeEmpty() {
        guard let i = firstEmpty else { return }
        focus(i)
        LoomView.addShake(to: cells[i])
    }

    func shakeWhole() {
        if let layer { LoomView.addShake(to: layer) }
    }

    @objc public func paste(_ sender: Any?) {
        guard !locked, let items = NSPasteboard.general.pasteboardItems else { return }
        for item in items {
            let digits = (item.string(forType: .string) ?? "").compactMap { $0.wholeNumberValue }
            guard !digits.isEmpty else { continue }
            insert(digits)
            return
        }
    }

    func insert(_ values: [Int]) {
        guard values.count == digits.count, !locked else { return }
        for (i, v) in values.enumerated() { set(i, v, animated: true) }
        onEdit?(code, "paste")
        focus(digits.count - 1)
        onSubmit?(code)
    }

    func isCellFocused(_ index: Int) -> Bool { isFocused && focusedCell == index }

    func screenFrame(_ index: Int) -> CGRect {
        guard index < cells.count, let window else { return .zero }
        return window.convertToScreen(convert(cellFrame(index), to: nil))
    }

    func cellValue(_ index: Int) -> String {
        guard index < digits.count, let d = digits[index] else { return "" }
        return "\(d)"
    }

    public override func isAccessibilityElement() -> Bool { true }
    public override func accessibilityRole() -> NSAccessibility.Role? { .group }
    public override func accessibilityLabel() -> String? { label.isEmpty ? nil : label }
    public override func accessibilityValue() -> Any? { code }
    public override func accessibilityChildren() -> [Any]? { axCells }
}

final class LoomCodeFieldRemoval: NSObject, CAAnimationDelegate {
    private weak var layer: CALayer?

    init(_ layer: CALayer) {
        self.layer = layer
    }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        layer?.removeFromSuperlayer()
    }
}

final class LoomCodeCellElement: NSAccessibilityElement {
    weak var field: LoomCodeFieldView?
    let index: Int

    init(field: LoomCodeFieldView, index: Int) {
        self.field = field
        self.index = index
        super.init()
        setAccessibilityParent(field)
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    override func accessibilityLabel() -> String? {
        guard let field else { return nil }
        return String(format: field.digitName, index + 1, field.digits.count)
    }
    override func accessibilityValue() -> Any? { field?.cellValue(index) }
    override func accessibilityFrame() -> NSRect { field?.screenFrame(index) ?? .zero }
    override func isAccessibilityFocused() -> Bool { field?.isCellFocused(index) ?? false }
    override func setAccessibilityFocused(_ focused: Bool) {
        if focused { field?.focus(index) }
    }
}
