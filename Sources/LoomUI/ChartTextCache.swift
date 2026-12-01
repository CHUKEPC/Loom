import AppKit
import CoreText
import LoomCore

struct ChartPalette {
    let isDark: Bool
    let text: CGColor
    let secondary: CGColor
    let accent: CGColor
    let card: CGColor
    let background: CGColor
    let separator: CGColor
    let surface: CGColor
    let gridLine: CGColor
    let baseLine: CGColor
    let barGridLine: CGColor
    let hoverLine: CGColor
    let tooltipBackground: CGColor
    let tooltipBorder: CGColor
    let previewTint: CGColor
    let previewFrame: CGColor
    let previewHandle: CGColor
    let zoomOutBackground: CGColor
    let zoomOutBorder: CGColor
    let skeletonBase: CGColor
    let skeletonShine: CGColor

    static let defaultSeriesColors: [UInt32] = [
        0x3497ED, 0xF34C44, 0x4BD964, 0xFAC737, 0xAF52DE, 0xFF9500, 0x30B0C7, 0xFF2D55
    ]

    init(theme: LoomTheme) {
        self.isDark = theme.isDark
        self.text = theme.color(nil, default: "text")
        self.secondary = theme.color(nil, default: "secondary")
        self.accent = theme.color(nil, default: "accent")
        self.card = theme.color(nil, default: "card")
        self.background = theme.color(nil, default: "background")
        self.separator = theme.color(nil, default: "separator")
        self.surface = theme.color(nil, default: "surface")
        self.gridLine = isDark ? LoomTheme.rgb(0x8596AB, 0.20) : LoomTheme.rgb(0x182D3B, 0.10)
        self.baseLine = isDark ? LoomTheme.rgb(0xBACCE1, 0.45) : LoomTheme.rgb(0x182D3B, 0.35)
        self.barGridLine = isDark ? LoomTheme.rgb(0xBACCE1, 0.45) : LoomTheme.rgb(0x252529, 0.20)
        self.hoverLine = baseLine
        self.tooltipBackground = card.copy(alpha: isDark ? 0.94 : 0.96) ?? card
        self.tooltipBorder = (isDark ? LoomTheme.rgb(0xFFFFFF, 0.14) : LoomTheme.rgb(0x000000, 0.08))
        let track = theme.color(nil, default: "track")
        self.previewTint = track.copy(alpha: 0.4) ?? track
        self.previewFrame = LoomTheme.rgb(isDark ? 0x354659 : 0xCAD4DE)
        self.previewHandle = isDark ? LoomTheme.rgb(0x000000, 0.34) : LoomTheme.rgb(0xFFFFFF, 0.94)
        self.zoomOutBackground = isDark ? LoomTheme.rgb(0xFFFFFF, 0.12) : LoomTheme.rgb(0x000000, 0.06)
        self.zoomOutBorder = isDark ? LoomTheme.rgb(0xFFFFFF, 0.16) : LoomTheme.rgb(0x000000, 0.08)
        self.skeletonBase = isDark ? LoomTheme.rgb(0xFFFFFF, 0.07) : LoomTheme.rgb(0x000000, 0.06)
        self.skeletonShine = isDark ? LoomTheme.rgb(0xFFFFFF, 0.16) : LoomTheme.rgb(0x000000, 0.12)
    }

    func seriesColor(_ s: ChartSeries, index: Int, theme: LoomTheme) -> CGColor {
        if isDark, let dark = s.darkColor, let c = theme.colorOrNil(dark) { return c }
        if let light = s.color, let c = theme.colorOrNil(light) { return c }
        let hex = ChartPalette.defaultSeriesColors[index % ChartPalette.defaultSeriesColors.count]
        return LoomTheme.rgb(hex)
    }
}

enum ChartTextCache {
    struct Key: Hashable {
        let text: String
        let sizeTenths: Int
        let weightRaw: Int
        let color: CGColor
        let scaleTenths: Int
        let currencyIcon: String
        let space: CGColorSpace
    }

    struct WidthKey: Hashable {
        let text: String
        let sizeTenths: Int
        let weightRaw: Int
    }

    private static var images: [Key: (image: CGImage, size: CGSize)] = [:]
    private static var widths: [WidthKey: CGFloat] = [:]

    static func font(size: CGFloat, weight: NSFont.Weight, rounded: Bool = false) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        if rounded, let f = base.loomRounded(size: size) {
            return f
        }
        return base
    }

    private static func weightCode(_ weight: NSFont.Weight) -> Int {
        switch weight {
        case .medium: return 1
        case .semibold: return 2
        case .bold: return 3
        default: return 0
        }
    }

    static func measureWidth(_ text: String, size: CGFloat, weight: NSFont.Weight) -> CGFloat {
        let wk = WidthKey(text: text, sizeTenths: Int((size * 10).rounded()), weightRaw: weightCode(weight))
        if let hit = widths[wk] { return hit }
        let f = font(size: size, weight: weight)
        let attr = NSAttributedString(string: text, attributes: [.font: f])
        let line = CTLineCreateWithAttributedString(attr)
        let w = ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line)))
        if widths.count > 1024 { widths.removeAll(keepingCapacity: true) }
        widths[wk] = w
        return w
    }

    static func label(
        _ text: String,
        size: CGFloat,
        weight: NSFont.Weight,
        color: CGColor,
        scale: CGFloat,
        space: CGColorSpace,
        currencyIcon: String = "",
        rounded: Bool = false
    ) -> (image: CGImage, size: CGSize)? {
        guard !text.isEmpty else { return nil }
        let s = max(1, scale)
        let key = Key(
            text: text,
            sizeTenths: Int((size * 10).rounded()) + (rounded ? 10000 : 0),
            weightRaw: weightCode(weight),
            color: color,
            scaleTenths: Int((s * 10).rounded()),
            currencyIcon: currencyIcon,
            space: space
        )
        if let hit = images[key] { return hit }

        let f = font(size: size, weight: weight, rounded: rounded)
        let attr = NSAttributedString(string: text, attributes: [
            .font: f,
            .foregroundColor: NSColor(cgColor: color) ?? NSColor.labelColor,
        ])
        let line = CTLineCreateWithAttributedString(attr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let rawW = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let iconLead: CGFloat = currencyIcon.isEmpty ? 0 : 11
        let ptW = ceil(rawW + iconLead + 2)
        let ptH = ceil(ascent + descent + 2)
        let pw = Int(ceil(ptW * s))
        let ph = Int(ceil(ptH * s))
        guard pw > 0, ph > 0, let bitmap = LoomBitmap(width: pw, height: ph, space: space) else { return nil }
        let ctx = bitmap.context
        ctx.translateBy(x: 0, y: CGFloat(ph))
        ctx.scaleBy(x: s, y: -s)
        ctx.setShouldAntialias(true)
        ctx.setShouldSmoothFonts(true)

        if !currencyIcon.isEmpty {
            drawCurrencyIcon(currencyIcon, in: ctx, origin: CGPoint(x: 0.5, y: (ptH - 8) * 0.5), color: color)
        }
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: iconLead + 0.5, y: ceil(ascent) + 0.5)
        CTLineDraw(line, ctx)
        ctx.restoreGState()

        guard let img = bitmap.makeImage() else { return nil }
        let out = (img, CGSize(width: ptW, height: ptH))
        if images.count > 1024 { images.removeAll(keepingCapacity: true) }
        images[key] = out
        return out
    }

    static func drawCurrencyIcon(_ currency: String, in ctx: CGContext, origin: CGPoint, color: CGColor) {
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        if currency == "TON" {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 1.0, y: 0.8))
            p.addLine(to: CGPoint(x: 7.0, y: 0.8))
            p.addQuadCurve(to: CGPoint(x: 7.6, y: 1.8), control: CGPoint(x: 7.8, y: 0.8))
            p.addLine(to: CGPoint(x: 4.3, y: 7.4))
            p.addQuadCurve(to: CGPoint(x: 3.7, y: 7.4), control: CGPoint(x: 4.0, y: 7.9))
            p.addLine(to: CGPoint(x: 0.4, y: 1.8))
            p.addQuadCurve(to: CGPoint(x: 1.0, y: 0.8), control: CGPoint(x: 0.2, y: 0.8))
            p.closeSubpath()
            ctx.setStrokeColor(color)
            ctx.setLineWidth(1.1)
            ctx.setLineJoin(.round)
            ctx.addPath(p)
            ctx.strokePath()
            ctx.move(to: CGPoint(x: 4.0, y: 1.0))
            ctx.addLine(to: CGPoint(x: 4.0, y: 7.3))
            ctx.strokePath()
        } else if currency == "XTR" {
            let cx: CGFloat = 4.2
            let cy: CGFloat = 4.2
            let outer: CGFloat = 4.0
            let inner: CGFloat = 1.75
            let p = CGMutablePath()
            for i in 0..<10 {
                let r = i % 2 == 0 ? outer : inner
                let angle = -CGFloat.pi * 0.5 + CGFloat(i) * CGFloat.pi / 5.0
                let pt = CGPoint(x: cx + cos(angle) * r, y: cy + sin(angle) * r)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            p.closeSubpath()
            ctx.setFillColor(LoomTheme.rgb(0xFFAA00))
            ctx.addPath(p)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    static func clear() {
        images.removeAll()
        widths.removeAll()
    }
}

struct ChartRangeSelection {
    private var external = 0.0...1.0
    private var interaction: ClosedRange<Double>?
    private var savedOverview: ClosedRange<Double>?
    private var wasZoomed = false

    var range: ClosedRange<Double> { interaction ?? external }

    mutating func configure(_ range: ClosedRange<Double>, zoomed: Bool, changedData: Bool) {
        if zoomed != wasZoomed {
            if zoomed {
                savedOverview = interaction
                interaction = nil
            } else {
                interaction = savedOverview
                savedOverview = nil
            }
        } else if changedData || range != external {
            interaction = nil
        }
        wasZoomed = zoomed
        external = range
    }

    mutating func select(_ range: ClosedRange<Double>) {
        interaction = range
    }
}

enum ChartSiblings {
    static func find(from element: Element) -> (chart: ChartLayer?, preview: ChartPreviewLayer?, legend: ChartLegendLayer?) {
        var container = element.parent
        while let p = container, p.kind.isTransparent { container = p.parent }
        guard let parent = container else { return (nil, nil, nil) }
        var chart: ChartLayer?
        var preview: ChartPreviewLayer?
        var legend: ChartLegendLayer?
        func visit(_ node: Element) {
            if node.kind.isTransparent {
                for c in node.children { visit(c) }
                return
            }
            switch node.kind {
            case .chart: if chart == nil { chart = node.renderObject as? ChartLayer }
            case .chartPreview: if preview == nil { preview = node.renderObject as? ChartPreviewLayer }
            case .chartLegend: if legend == nil { legend = node.renderObject as? ChartLegendLayer }
            default: break
            }
        }
        for c in parent.children { visit(c) }
        return (chart, preview, legend)
    }
}
