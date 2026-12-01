import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

final class PreviewCanvas: NSView {
    var performanceLabel: NSTextField? {
        didSet {
            if let performanceLabel {
                performanceLabel.wantsLayer = true
                performanceLabel.layer?.cornerRadius = 6
                performanceLabel.layer?.masksToBounds = true
                addSubview(performanceLabel)
            }
        }
    }

    private let stageContainer = FlippedStageView()
    private let chromeHeader = PreviewDeviceChromeView()
    private let zoomLayerHost = FlippedStageView()
    private let hudLabel = NSTextField(labelWithString: "")

    var preview: LoomView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let p = preview {
                zoomLayerHost.addSubview(p, positioned: .below, relativeTo: overlay)
            }
            needsLayout = true
        }
    }

    var overlay: InspectOverlay? {
        didSet {
            oldValue?.removeFromSuperview()
            if let o = overlay {
                zoomLayerHost.addSubview(o)
            }
            needsLayout = true
        }
    }

    var previewWidth: CGFloat? {
        didSet {
            if let w = previewWidth {
                if abs(w - 320) < 1 { preset = .compact320 }
                else if abs(w - 380) < 1 { preset = .sheet380 }
                else if abs(w - 480) < 1 { preset = .panel480 }
                else if abs(w - 640) < 1 { preset = .wide640 }
                else { preset = .sheet380 }
            } else if preset.frameStyle == .sheet {
                preset = .fit
            }
            needsLayout = true
        }
    }

    var preset: LoomPreviewDevicePreset = .fit {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    var zoom: CGFloat = 1.0 {
        didSet {
            zoom = min(2.0, max(0.5, zoom))
            needsLayout = true
        }
    }

    var deviceTitle: String = "Preview" {
        didSet {
            chromeHeader.titleText = deviceTitle
        }
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        stageContainer.wantsLayer = true
        zoomLayerHost.wantsLayer = true
        addSubview(stageContainer)
        stageContainer.addSubview(chromeHeader)
        stageContainer.addSubview(zoomLayerHost)

        hudLabel.font = NSFont.loomMonospaced(ofSize: 10.5, weight: .semibold)
        hudLabel.textColor = .white
        hudLabel.drawsBackground = true
        hudLabel.backgroundColor = NSColor(srgbRed: 0.11, green: 0.13, blue: 0.17, alpha: 0.92)
        hudLabel.wantsLayer = true
        hudLabel.layer?.cornerRadius = 5
        hudLabel.layer?.masksToBounds = true
        hudLabel.isHidden = true
        addSubview(hudLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var isDark: Bool { effectiveAppearance.loomIsDark }

    func showInspectorHUD(_ text: String?, targetRectInPreview: CGRect?) {
        guard let text, !text.isEmpty, let targetRectInPreview, let preview else {
            hudLabel.isHidden = true
            return
        }
        hudLabel.stringValue = "  \(text)  "
        hudLabel.sizeToFit()
        let converted = preview.convert(targetRectInPreview, to: self)
        let w = min(bounds.width - 16, hudLabel.frame.width)
        let h: CGFloat = 20
        let x = max(8, min(bounds.width - w - 8, converted.minX))
        let y = converted.minY - h - 6 >= 8 ? converted.minY - h - 6 : min(bounds.height - h - 8, converted.maxY + 6)
        hudLabel.frame = NSRect(x: x.rounded(), y: y.rounded(), width: w.rounded(), height: h)
        hudLabel.isHidden = false
    }

    override func layout() {
        super.layout()
        let dark = isDark
        let style = preset.frameStyle
        let headerHeight: CGFloat = (style == .floatingPanel || style == .sidePanel) ? 28 : 0
        let padX: CGFloat = style == .none ? 0 : 18
        let padY: CGFloat = style == .none ? 0 : 18
        let availableW = max(120, bounds.width - padX * 2)
        let availableH = max(120, bounds.height - padY * 2)

        let baseWidth: CGFloat
        let baseHeight: CGFloat
        if let explicitW = previewWidth, style == .sheet {
            baseWidth = min(explicitW, availableW / zoom)
            baseHeight = max(120, availableH / zoom)
        } else if let size = preset.size {
            baseWidth = size.width
            baseHeight = size.height > 0 ? size.height : max(120, availableH / zoom)
        } else {
            baseWidth = max(120, bounds.width / zoom)
            baseHeight = max(120, bounds.height / zoom)
        }

        let scaledW = (baseWidth * zoom).rounded()
        let scaledH = ((baseHeight + headerHeight) * zoom).rounded()
        let originX = max(padX, ((bounds.width - scaledW) / 2).rounded(.down))
        let originY = style == .none ? 0 : max(padY, ((bounds.height - scaledH) / 2).rounded(.down))

        stageContainer.frame = NSRect(x: originX, y: originY, width: scaledW, height: scaledH)
        chromeHeader.isHidden = headerHeight == 0
        chromeHeader.style = style
        chromeHeader.isDarkAppearance = dark
        chromeHeader.frame = NSRect(x: 0, y: 0, width: scaledW, height: (headerHeight * zoom).rounded())

        zoomLayerHost.frame = NSRect(x: 0, y: (headerHeight * zoom).rounded(), width: scaledW, height: (baseHeight * zoom).rounded())
        preview?.frame = NSRect(x: 0, y: 0, width: baseWidth, height: baseHeight)
        overlay?.frame = NSRect(x: 0, y: 0, width: baseWidth, height: baseHeight)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let scaleTransform = CATransform3DMakeScale(zoom, zoom, 1)
        preview?.layer?.anchorPoint = CGPoint(x: 0, y: 0)
        preview?.layer?.position = .zero
        preview?.layer?.transform = scaleTransform
        overlay?.layer?.anchorPoint = CGPoint(x: 0, y: 0)
        overlay?.layer?.position = .zero
        overlay?.layer?.transform = scaleTransform

        let corner: CGFloat
        switch style {
        case .none: corner = 0
        case .sheet: corner = 10
        case .floatingPanel: corner = 14
        case .sidePanel: corner = 10
        case .widget: corner = 18
        }
        stageContainer.layer?.cornerRadius = corner
        stageContainer.layer?.masksToBounds = false
        stageContainer.layer?.borderWidth = style == .none ? 0 : 1
        stageContainer.layer?.borderColor = EditorDesign.separator(dark: dark).withAlphaComponent(dark ? 0.9 : 0.95).cgColor
        stageContainer.layer?.shadowColor = NSColor.black.cgColor
        stageContainer.layer?.shadowOpacity = style == .none ? 0 : (dark ? 0.45 : 0.16)
        stageContainer.layer?.shadowRadius = style == .floatingPanel || style == .widget ? 18 : 10
        stageContainer.layer?.shadowOffset = CGSize(width: 0, height: -4)

        zoomLayerHost.layer?.cornerRadius = headerHeight == 0 ? corner : 0
        zoomLayerHost.layer?.masksToBounds = style != .none
        CATransaction.commit()

        if let label = performanceLabel, !label.isHidden {
            let width = min(bounds.width - 16, label.intrinsicContentSize.width + 16)
            label.frame = CGRect(x: max(8, bounds.width - width - 10), y: 8, width: width, height: 22)
        }
    }

    func previewPoint(fromWindowPoint windowPoint: CGPoint) -> CGPoint? {
        guard let preview else { return nil }
        let hostPoint = zoomLayerHost.convert(windowPoint, from: nil)
        let unscaled = CGPoint(x: hostPoint.x / zoom, y: hostPoint.y / zoom)
        return preview.bounds.contains(unscaled) ? unscaled : nil
    }

    func windowRect(fromPreviewRect rect: CGRect) -> NSRect {
        let scaled = NSRect(x: rect.minX * zoom, y: rect.minY * zoom, width: rect.width * zoom, height: rect.height * zoom)
        return zoomLayerHost.convert(scaled, to: nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = isDark
        EditorDesign.canvasBackground(dark: dark).setFill()
        dirtyRect.fill()
        guard preset.frameStyle != .none else { return }
        let dotColor = EditorDesign.muted(dark: dark).withAlphaComponent(dark ? 0.16 : 0.22)
        dotColor.setFill()
        let step: CGFloat = 18
        let startX = floor(dirtyRect.minX / step) * step
        let startY = floor(dirtyRect.minY / step) * step
        var y = startY
        while y <= dirtyRect.maxY {
            var x = startX
            while x <= dirtyRect.maxX {
                NSRect(x: x, y: y, width: 1, height: 1).fill()
                x += step
            }
            y += step
        }
    }
}

private final class FlippedStageView: NSView {
    override var isFlipped: Bool { true }
}

private final class PreviewDeviceChromeView: NSView {
    var style: LoomPreviewFrameStyle = .floatingPanel { didSet { needsDisplay = true } }
    var titleText: String = "Preview" { didSet { needsDisplay = true } }
    var isDarkAppearance: Bool = false { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let dark = isDarkAppearance
        let radius: CGFloat = style == .floatingPanel ? 14 : 10
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 0, y: bounds.height))
        path.line(to: NSPoint(x: 0, y: radius))
        path.appendArc(withCenter: NSPoint(x: radius, y: radius), radius: radius, startAngle: 180, endAngle: 270, clockwise: false)
        path.line(to: NSPoint(x: bounds.width - radius, y: 0))
        path.appendArc(withCenter: NSPoint(x: bounds.width - radius, y: radius), radius: radius, startAngle: 270, endAngle: 0, clockwise: false)
        path.line(to: NSPoint(x: bounds.width, y: bounds.height))
        path.close()
        EditorDesign.chromeBackground(dark: dark).setFill()
        path.fill()

        EditorDesign.separator(dark: dark).setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()

        if style == .floatingPanel {
            let colors: [NSColor] = [EditorDesign.color(0xFF5F57), EditorDesign.color(0xFEBC2E), EditorDesign.color(0x28C840)]
            for (i, c) in colors.enumerated() {
                c.setFill()
                NSBezierPath(ovalIn: NSRect(x: 11 + CGFloat(i) * 14, y: bounds.midY - 4.5, width: 9, height: 9)).fill()
            }
        }
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byTruncatingMiddle
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: EditorDesign.secondary(dark: dark),
            .paragraphStyle: para,
        ]
        let insetX: CGFloat = style == .floatingPanel ? 58 : 12
        (titleText as NSString).draw(in: NSRect(x: insetX, y: bounds.midY - 7, width: max(20, bounds.width - insetX * 2), height: 15), withAttributes: attrs)
    }
}

final class InspectOverlay: NSView {
    var inspecting = false {
        didSet { window?.invalidateCursorRects(for: self) }
    }
    var onHover: ((CGPoint?) -> Void)?
    var onPick: ((CGPoint) -> Void)?
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard inspecting || NSEvent.modifierFlags.contains(.option) else { return nil }
        return super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseMoved(with event: NSEvent) {
        guard inspecting || event.modifierFlags.contains(.option) else { return onHover?(nil) ?? () }
        onHover?(event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) { onHover?(nil) }

    override func mouseDown(with event: NSEvent) { onPick?(event.locationInWindow) }

    override func resetCursorRects() {
        if inspecting { addCursorRect(bounds, cursor: .crosshair) }
    }
}
