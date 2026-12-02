import AppKit
import LoomCompiler

final class CodeMinimapView: NSView {
    static let defaultWidth: CGFloat = 68
    private static let maximumLines = 2400

    weak var textView: LoomCodeTextView?
    weak var scrollView: NSScrollView?
    var diagnostics: [CodeDiagnosticMark] = [] { didSet { needsDisplay = true } }
    private var renderedImage: CGImage?
    private var renderedLines = 0
    private var renderedDark: Bool?
    private var pendingRender: DispatchWorkItem?
    private var dragging = false

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityRole(.scrollBar)
        setAccessibilityLabel("Code minimap")
        setAccessibilityIdentifier("editor.minimap")
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        pendingRender?.cancel()
    }

    private var isDark: Bool { effectiveAppearance.loomIsDark }

    func scheduleRender(immediate: Bool = false) {
        pendingRender?.cancel()
        guard !isHidden else { return }
        if immediate {
            rebuildBitmap()
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.rebuildBitmap() }
        pendingRender = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    func syncViewport() {
        guard !isHidden else { return }
        needsDisplay = true
    }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if renderedDark != isDark { scheduleRender(immediate: true) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = abs(newSize.width - frame.width) > 1
        super.setFrameSize(newSize)
        if changed && !isHidden { scheduleRender() }
    }

    private func rebuildBitmap() {
        pendingRender = nil
        guard !isHidden, let tv = textView else { return }
        let width = max(48, Int(bounds.width > 0 ? bounds.width : Self.defaultWidth))
        let text = tv.string
        let dark = isDark
        renderedDark = dark
        let lines = text.split(separator: "\n", maxSplits: Self.maximumLines, omittingEmptySubsequences: false)
        let maxLines = min(lines.count, Self.maximumLines)
        renderedLines = max(1, maxLines)
        let rowStep = 3
        let height = max(1, maxLines * rowStep + 12)
        let scale = 2
        let pw = width * scale
        let ph = min(height * scale, 4800)
        guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4,
                                  space: EditorDesign.sRGBColorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        ctx.translateBy(x: 0, y: CGFloat(ph / scale))
        ctx.scaleBy(x: 1, y: -1)
        let palette = EditorPalette.current(dark: dark)
        let normalColor = palette.text.withAlphaComponent(0.32).cgColor
        let keywordColor = palette.keyword.withAlphaComponent(0.55).cgColor
        let viewColor = palette.view.withAlphaComponent(0.58).cgColor
        let stringColor = palette.string.withAlphaComponent(0.52).cgColor
        let commentColor = palette.comment.withAlphaComponent(0.35).cgColor
        let maxCols = CGFloat(width - 14)

        for i in 0..<maxLines {
            let line = lines[i]
            let y = CGFloat(6 + i * rowStep)
            if y + 2 > CGFloat(ph / scale) { break }
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            guard !trimmed.isEmpty else { continue }
            let indent = min(maxCols - 4, CGFloat(line.count - trimmed.count) * 0.65)
            let span = min(maxCols - indent, max(3, CGFloat(trimmed.count) * 0.65))
            if trimmed.hasPrefix("//") {
                ctx.setFillColor(commentColor)
            } else if trimmed.first?.isUppercase == true {
                ctx.setFillColor(viewColor)
            } else if trimmed.hasPrefix("state ") || trimmed.hasPrefix("component ") || trimmed.hasPrefix("func ") || trimmed.hasPrefix("import ") || trimmed.hasPrefix("on ") || trimmed.hasPrefix("if ") || trimmed.hasPrefix("for ") {
                ctx.setFillColor(keywordColor)
            } else if trimmed.contains("\"") {
                ctx.setFillColor(stringColor)
            } else {
                ctx.setFillColor(normalColor)
            }
            ctx.fill(CGRect(x: 7 + indent, y: y, width: span, height: 1.5))
        }
        renderedImage = ctx.makeImage()
        needsDisplay = true
    }

    private func contentMetrics() -> (scaleY: CGFloat, contentHeight: CGFloat) {
        let total = max(1, CGFloat(renderedLines * 3 + 12))
        let available = max(1, bounds.height)
        if total <= available { return (1, total) }
        return (available / total, available)
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = isDark
        EditorDesign.editorBackground(dark: dark).setFill()
        dirtyRect.fill()

        EditorDesign.separator(dark: dark).setFill()
        NSRect(x: 0, y: 0, width: 1, height: bounds.height).fill()

        let (scaleY, contentHeight) = contentMetrics()
        if let image = renderedImage, let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.interpolationQuality = .low
            let target = CGRect(x: 0, y: 0, width: bounds.width, height: contentHeight)
            ctx.translateBy(x: 0, y: target.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: target.width, height: target.height))
            ctx.restoreGState()
        }

        for mark in diagnostics where mark.line > 0 {
            let y = min(bounds.height - 3, CGFloat(6 + (mark.line - 1) * 3) * scaleY)
            (mark.isError ? EditorDesign.error(dark: dark) : EditorDesign.warning(dark: dark)).withAlphaComponent(0.85).setFill()
            NSRect(x: 2, y: y, width: bounds.width - 4, height: 2).fill()
        }

        guard let scroll = scrollView, let doc = scroll.documentView else { return }
        let docHeight = max(1, doc.bounds.height)
        let visible = scroll.documentVisibleRect
        let topFraction = min(1, max(0, visible.minY / docHeight))
        let heightFraction = min(1, max(0.04, visible.height / docHeight))
        let sliderY = topFraction * contentHeight
        let sliderH = max(18, min(contentHeight - sliderY, heightFraction * contentHeight))
        let sliderRect = NSRect(x: 2, y: sliderY, width: bounds.width - 4, height: sliderH)
        EditorDesign.accent(dark: dark).withAlphaComponent(dark ? 0.18 : 0.12).setFill()
        NSBezierPath(roundedRect: sliderRect, xRadius: 3, yRadius: 3).fill()
        EditorDesign.accent(dark: dark).withAlphaComponent(dark ? 0.36 : 0.28).setStroke()
        let border = NSBezierPath(roundedRect: sliderRect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
        border.lineWidth = 1
        border.stroke()
    }

    private func scrollTo(point: NSPoint) {
        guard let scroll = scrollView, let doc = scroll.documentView else { return }
        let (_, contentHeight) = contentMetrics()
        let fraction = min(1, max(0, point.y / max(1, contentHeight)))
        let maxOffset = max(0, doc.bounds.height - scroll.documentVisibleRect.height)
        let targetY = max(0, min(maxOffset, fraction * doc.bounds.height - scroll.documentVisibleRect.height * 0.5))
        doc.scroll(NSPoint(x: 0, y: targetY))
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        dragging = true
        scrollTo(point: convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        scrollTo(point: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        dragging = false
    }
}
