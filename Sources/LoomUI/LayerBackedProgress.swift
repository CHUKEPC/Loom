import AppKit
import LoomCore

public final class LoomLayerBackedProgressView: NSView, LoomNativeControl {
    private let bar = LoomLinearBar()
    private var theme: LoomTheme?
    private let style: Style
    private let backdrop: ColorRef
    private let progressCurve: LoomCurve?
    private var progress: CGFloat = 0

    public var view: NSView { self }

    public init(tint: ColorRef, backdrop: ColorRef, curve: LoomCurve? = nil) {
        var style = Style()
        style.linear = .record(["round": .bool(true)])
        style.tint = tint
        self.style = style
        self.backdrop = backdrop
        self.progressCurve = curve
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        if let layer {
            layer.masksToBounds = true
            layer.isOpaque = true
            if #available(macOS 10.15, *) {
                layer.cornerCurve = .continuous
            }
            bar.attach(to: layer)
        }
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let input = element.style.value
        let value = input.isFinite ? min(1, max(0, input)) : 0
        let paletteChanged = self.theme?.identity != theme.identity
        let curve = animated && value != progress && !paletteChanged ? progressCurve : nil
        if paletteChanged {
            bar.reset()
            layer?.backgroundColor = theme.colorOrNil(backdrop)
        }
        self.theme = theme
        progress = value
        redraw(curve: curve)
    }

    public override func layout() {
        super.layout()
        redraw()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        redraw()
    }

    private func redraw(curve: LoomCurve? = nil) {
        guard let theme else { return }
        let scale = max(1, window?.backingScaleFactor ?? layer?.contentsScale ?? 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = bounds.height / 2
        bar.configure(style, theme: theme, fraction: progress, lineWidth: bounds.height, bounds: bounds, scale: scale, curve: curve, images: nil)
        CATransaction.commit()
    }
}
