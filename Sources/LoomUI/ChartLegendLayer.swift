import AppKit
import LoomCore

final class ChartLegendLayer: LoomLayer {
    private final class ChipLayer: CALayer {
        let sheen = CAGradientLayer()
        let label = CALayer()

        override init() {
            super.init()
            delegate = LoomActionlessDelegate.shared
            for l in [sheen, label] as [CALayer] { l.delegate = LoomActionlessDelegate.shared }
            masksToBounds = true
            sheen.startPoint = CGPoint(x: 0.5, y: 0)
            sheen.endPoint = CGPoint(x: 0.5, y: 1)
            sheen.colors = [LoomTheme.rgb(0xFFFFFF, 0.24), LoomTheme.rgb(0xFFFFFF, 0.0)]
            sheen.locations = [0, 0.6]
            addSublayer(sheen)
            addSublayer(label)
        }

        override init(layer: Any) {
            super.init(layer: layer)
        }

        required init?(coder: NSCoder) { nil }
    }

    private let dataCache = ChartDataCache(includeValues: false)
    private(set) var series: [ChartSeries] = []
    private(set) var visibleMask: [Bool] = []
    private var options = ChartOptions()
    private var theme: LoomTheme = .light
    private var palette = ChartPalette(theme: .light)
    private var interactiveVisibleOverride: [String]?
    private var chips: [ChipLayer] = []
    private(set) var chipFrames: [CGRect] = []

    override func commonInit() {
        super.commonInit()
        delegate = LoomActionlessDelegate.shared
    }

    func reset() {
        dataCache.clear()
        series = []
        visibleMask = []
        options = ChartOptions()
        interactiveVisibleOverride = nil
        chipFrames = []
        for c in chips { c.removeFromSuperlayer() }
        chips.removeAll()
    }

    static func measure(_ element: Element, maxWidth: CGFloat) -> CGSize {
        let w = maxWidth.isFinite ? maxWidth : 320
        let titles = ChartLegendLayout.titles(from: element.style.series)
        let h = ChartLegendLayout.frames(width: w, titles: titles) { title in
            ChartTextCache.measureWidth(title, size: 14, weight: .medium)
        }.height
        return CGSize(width: w, height: h)
    }

    static func measureChart(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        guard element.style.chartOptions != .null else { return nil }
        let opts = ChartOptions.parse(element.style.chartOptions)
        let w = maxWidth.isFinite ? maxWidth : 320
        if !opts.error.isEmpty { return CGSize(width: w, height: 338) }
        if opts.loading {
            let h = ChartLegendLayout.skeletonHeight(width: w, seriesCount: opts.skeletonSeries) { title in
                ChartTextCache.measureWidth(title, size: 14, weight: .medium)
            }
            return CGSize(width: w, height: h)
        }
        return nil
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        self.theme = theme
        self.palette = ChartPalette(theme: theme)
        let parsed = dataCache.resolve(x: .null, series: s.series)
        if parsed.series.map(\.id) != series.map(\.id) {
            interactiveVisibleOverride = nil
        }
        self.series = parsed.series
        self.options = ChartOptions.parse(s.chartOptions)
        if let overrideIds = interactiveVisibleOverride, s.chartVisible == .null {
            self.visibleMask = ChartVisibility.parse(.list(overrideIds.map { .string($0) }), series: series)
        } else {
            self.visibleMask = ChartVisibility.parse(s.chartVisible, series: series)
        }
        autoreleasepool { renderNow() }
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        if bounds.width > 0 {
            renderNow()
        }
    }

    private func renderNow() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        guard series.count > 1, bounds.width > 1 else {
            chipFrames = []
            for c in chips { c.isHidden = true }
            return
        }

        let titles = series.map(\.name)
        let layout = ChartLegendLayout.frames(width: bounds.width, titles: titles) { title in
            ChartTextCache.measureWidth(title, size: 14, weight: .medium)
        }
        chipFrames = layout.frames
        while chips.count < series.count {
            let c = ChipLayer()
            addSublayer(c)
            chips.append(c)
        }
        for i in series.count..<chips.count { chips[i].isHidden = true }

        let scale = max(1, contentsScale)
        let isGlass = options.style.isGlass
        for (i, s) in series.enumerated() {
            let chip = chips[i]
            let frame = layout.frames[i]
            let active = i < visibleMask.count ? visibleMask[i] : true
            let color = palette.seriesColor(s, index: i, theme: theme)
            chip.isHidden = false
            chip.frame = frame
            chip.cornerRadius = isGlass ? frame.height * 0.5 : 6
            chip.borderWidth = isGlass || !active ? 1 : 0
            chip.borderColor = isGlass
                ? (active ? LoomTheme.rgb(0xFFFFFF, palette.isDark ? 0.22 : 0.38) : color.copy(alpha: 0.55))
                : color
            chip.backgroundColor = active ? color : nil
            chip.sheen.isHidden = !(active && isGlass)
            chip.sheen.frame = chip.bounds.insetBy(dx: 1, dy: 1)
            chip.sheen.cornerRadius = (frame.height - 2) / 2
            chip.sheen.masksToBounds = true

            let textColor = active ? LoomTheme.rgb(0xFFFFFF) : color
            let title = active ? "✓ " + s.name : s.name
            if let img = ChartTextCache.label(title, size: 14, weight: .medium, color: textColor, scale: scale, space: rasterSpace) {
                chip.label.contents = img.image
                chip.label.contentsScale = scale
                let lx = floor((frame.width - img.size.width) * 0.5)
                let ly = floor((frame.height - img.size.height) * 0.5)
                chip.label.frame = CGRect(x: lx, y: ly, width: img.size.width, height: img.size.height)
            }
        }
    }

    func hitChip(at point: CGPoint) -> Int? {
        for (i, f) in chipFrames.enumerated() where f.contains(point) {
            return i
        }
        return nil
    }

    func toggle(index: Int) -> [String]? {
        guard index >= 0 && index < series.count && index < visibleMask.count else { return nil }
        let visibleCount = visibleMask.reduce(0) { $0 + ($1 ? 1 : 0) }
        if visibleMask[index] && visibleCount <= 1 {
            shakeChip(at: index)
            return nil
        }
        visibleMask[index].toggle()
        let ids = ChartVisibility.visibleIds(series: series, mask: visibleMask)
        interactiveVisibleOverride = ids
        renderNow()
        return ids
    }

    func solo(index: Int) -> [String]? {
        guard index >= 0 && index < series.count && index < visibleMask.count else { return nil }
        let visibleCount = visibleMask.reduce(0) { $0 + ($1 ? 1 : 0) }
        if visibleMask[index] && visibleCount == 1 {
            visibleMask = [Bool](repeating: true, count: series.count)
        } else {
            visibleMask = series.indices.map { $0 == index }
        }
        let ids = ChartVisibility.visibleIds(series: series, mask: visibleMask)
        interactiveVisibleOverride = ids
        renderNow()
        return ids
    }

    private func shakeChip(at index: Int) {
        guard index >= 0 && index < chips.count else { return }
        let anim = CAKeyframeAnimation(keyPath: "transform.translation.x")
        anim.values = [0, -5, 5, -3.5, 3.5, -1.5, 0]
        anim.duration = 0.28
        chips[index].add(anim, forKey: "chartLegendShake")
    }
}
