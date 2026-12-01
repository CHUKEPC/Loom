import CoreGraphics
import Foundation

public enum ChartLegendLayout {
    public static let sidePadding: CGFloat = 16
    public static let itemHeight: CGFloat = 30
    public static let itemSpacing: CGFloat = 8
    public static let itemTextPadding: CGFloat = 40
    public static let chartPlotHeight: CGFloat = 250
    public static let previewHeight: CGFloat = 48
    public static let baseCardContentHeight: CGFloat = 308

    public static func approxTextWidth(_ text: String) -> CGFloat {
        CGFloat(text.count) * 8.2
    }

    public static func titles(from series: Value) -> [String] {
        guard case let .list(items) = series else { return [] }
        var out: [String] = []
        let plotted = items.prefix(ChartData.seriesLimit)
        out.reserveCapacity(plotted.count)
        for (i, item) in plotted.enumerated() {
            guard case let .record(r) = item else { continue }
            out.append(r["name"]?.asString ?? r["title"]?.asString ?? r["id"]?.asString ?? "y\(i)")
        }
        return out
    }

    public static func frames(
        width: CGFloat,
        titles: [String],
        measureTextWidth: (String) -> CGFloat = ChartLegendLayout.approxTextWidth
    ) -> (frames: [CGRect], height: CGFloat) {
        guard titles.count > 1 else { return ([], 0) }
        var frames: [CGRect] = []
        frames.reserveCapacity(titles.count)
        var x = sidePadding
        var y: CGFloat = 0
        let maxX = width - 2 * sidePadding
        for title in titles {
            let itemW = ceil(measureTextWidth(title) + itemTextPadding)
            if x > sidePadding && x + itemW >= maxX {
                x = sidePadding
                y += itemHeight + itemSpacing
            }
            frames.append(CGRect(x: x, y: y, width: itemW, height: itemHeight))
            x += itemW + itemSpacing
        }
        return (frames, y + itemHeight)
    }

    public static func skeletonHeight(
        width: CGFloat,
        seriesCount: Int,
        measureTextWidth: (String) -> CGFloat = ChartLegendLayout.approxTextWidth
    ) -> CGFloat {
        guard seriesCount > 1 else { return baseCardContentHeight }
        let placeholder = [String](repeating: "Series", count: min(ChartData.seriesLimit, seriesCount))
        let legendH = frames(width: width, titles: placeholder, measureTextWidth: measureTextWidth).height
        return baseCardContentHeight + legendH
    }
}
