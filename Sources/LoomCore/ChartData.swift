import Foundation

public struct ChartSeries: Equatable {
    public static let blockSize = 64

    public let id: String
    public let name: String
    public let color: ColorRef?
    public let darkColor: ColorRef?
    public let values: [Double]
    public let blockMins: [Double]
    public let blockMaxs: [Double]

    public init(id: String, name: String, color: ColorRef?, darkColor: ColorRef?, values: [Double]) {
        self.id = id
        self.name = name
        self.color = color
        self.darkColor = darkColor
        self.values = values
        if values.count > 256 {
            let bs = ChartSeries.blockSize
            let count = (values.count + bs - 1) / bs
            var mins = [Double](repeating: .infinity, count: count)
            var maxs = [Double](repeating: -.infinity, count: count)
            values.withUnsafeBufferPointer { buf in
                for b in 0..<count {
                    let lo = b * bs
                    let hi = Swift.min(values.count, lo + bs)
                    var mn = Double.infinity
                    var mx = -Double.infinity
                    var i = lo
                    while i < hi {
                        let v = buf[i]
                        if v < mn { mn = v }
                        if v > mx { mx = v }
                        i += 1
                    }
                    mins[b] = mn
                    maxs[b] = mx
                }
            }
            self.blockMins = mins
            self.blockMaxs = maxs
        } else {
            self.blockMins = []
            self.blockMaxs = []
        }
    }

    public func minMax(in window: Range<Int>) -> (min: Double, max: Double)? {
        let lo = Swift.max(0, window.lowerBound)
        let hi = Swift.min(values.count, window.upperBound)
        guard lo < hi else { return nil }
        var mn = Double.infinity
        var mx = -Double.infinity
        let bs = ChartSeries.blockSize
        if !blockMins.isEmpty && (hi - lo) >= bs * 2 {
            let firstBlock = (lo + bs - 1) / bs
            let lastBlock = hi / bs
            let headEnd = Swift.min(hi, firstBlock * bs)
            values.withUnsafeBufferPointer { buf in
                var i = lo
                while i < headEnd {
                    let v = buf[i]
                    if v < mn { mn = v }
                    if v > mx { mx = v }
                    i += 1
                }
            }
            if firstBlock < lastBlock {
                blockMins.withUnsafeBufferPointer { bMin in
                    blockMaxs.withUnsafeBufferPointer { bMax in
                        var b = firstBlock
                        while b < lastBlock {
                            let loB = bMin[b]
                            let hiB = bMax[b]
                            if loB < mn { mn = loB }
                            if hiB > mx { mx = hiB }
                            b += 1
                        }
                    }
                }
            }
            let tailStart = Swift.max(headEnd, lastBlock * bs)
            values.withUnsafeBufferPointer { buf in
                var i = tailStart
                while i < hi {
                    let v = buf[i]
                    if v < mn { mn = v }
                    if v > mx { mx = v }
                    i += 1
                }
            }
        } else {
            values.withUnsafeBufferPointer { buf in
                var i = lo
                while i < hi {
                    let v = buf[i]
                    if v < mn { mn = v }
                    if v > mx { mx = v }
                    i += 1
                }
            }
        }
        guard mn.isFinite && mx.isFinite else { return nil }
        return (mn, mx)
    }
}

public struct ChartData: Equatable {
    static let seriesLimit = 256
    public let x: [Double]
    public let series: [ChartSeries]
    public let xMin: Double
    public let xMax: Double
    public let stepInterval: Double
    public let isSyntheticX: Bool

    public var count: Int { x.count }
    public var isEmpty: Bool { x.isEmpty || series.isEmpty }

    public init(x: [Double], series: [ChartSeries], isSyntheticX: Bool = false) {
        self.x = x
        self.series = series
        self.isSyntheticX = isSyntheticX
        self.xMin = x.first ?? 0
        self.xMax = x.last ?? 0
        if x.count >= 2, let first = x.first, let last = x.last {
            let d = x[1] - x[0]
            if d > 0 && d.isFinite {
                self.stepInterval = d
            } else {
                let span = (last - first) / Double(x.count - 1)
                self.stepInterval = span > 0 && span.isFinite ? span : 1
            }
        } else {
            self.stepInterval = 1
        }
    }

    public static let empty = ChartData(x: [], series: [], isSyntheticX: true)

    public static func parse(x xValue: Value, series seriesValue: Value, includeValues: Bool = true) -> ChartData {
        var parsedSeries: [ChartSeries] = []
        var maxValuesCount = 0
        if case let .list(items) = seriesValue {
            let items = items.prefix(seriesLimit)
            parsedSeries.reserveCapacity(items.count)
            for (idx, item) in items.enumerated() {
                guard case let .record(rec) = item else { continue }
                let id = rec["id"]?.asString ?? "y\(idx)"
                let name = rec["name"]?.asString ?? rec["title"]?.asString ?? id
                let color = rec["color"].flatMap(ColorRef.init)
                let darkColor = rec["darkColor"].flatMap(ColorRef.init)
                var vals: [Double] = []
                if includeValues, case let .list(rawVals) = rec["values"] {
                    vals = rawVals.map(sampleValue)
                }
                if vals.count > maxValuesCount { maxValuesCount = vals.count }
                parsedSeries.append(ChartSeries(id: id, name: name, color: color, darkColor: darkColor, values: vals))
            }
        }

        guard includeValues else { return ChartData(x: [], series: parsedSeries, isSyntheticX: true) }

        var xs: [Double] = []
        var synthetic = false
        if case let .list(rawX) = xValue, !rawX.isEmpty {
            xs = rawX.map(sampleValue)
        } else if maxValuesCount > 0 {
            synthetic = true
            xs.reserveCapacity(maxValuesCount)
            for i in 0..<maxValuesCount { xs.append(Double(i)) }
        }

        if !xs.isEmpty && !parsedSeries.isEmpty {
            let n = xs.count
            var needsAlign = false
            for s in parsedSeries where s.values.count != n {
                needsAlign = true
                break
            }
            if needsAlign {
                parsedSeries = parsedSeries.map { s in
                    if s.values.count == n { return s }
                    var aligned = s.values
                    if aligned.count > n {
                        aligned.removeLast(aligned.count - n)
                    } else {
                        aligned.append(contentsOf: repeatElement(0.0, count: n - aligned.count))
                    }
                    return ChartSeries(id: s.id, name: s.name, color: s.color, darkColor: s.darkColor, values: aligned)
                }
            }
        }
        if zip(xs, xs.dropFirst()).contains(where: { $0 > $1 }) {
            let sorted = xs.indices.sorted { xs[$0] < xs[$1] }
            xs = sorted.map { xs[$0] }
            parsedSeries = parsedSeries.map { series in
                ChartSeries(id: series.id, name: series.name, color: series.color, darkColor: series.darkColor, values: sorted.map { series.values[$0] })
            }
        }
        return ChartData(x: xs, series: parsedSeries, isSyntheticX: synthetic)
    }

    private static func sampleValue(_ value: Value) -> Double {
        guard let number = value.asDouble, number.isFinite else { return 0 }
        return max(-1e100, min(1e100, number))
    }
}

public final class ChartDataCache {
    private var sourceX: Value = .null
    private var sourceSeries: Value = .null
    private var cached: ChartData?

    private let includeValues: Bool

    public init(includeValues: Bool = true) {
        self.includeValues = includeValues
    }

    public func resolve(x: Value, series: Value) -> ChartData {
        resolve(x: x, series: series, sharing: nil)
    }

    package func resolve(x: Value, series: Value, sharing source: ChartDataCache?) -> ChartData {
        if let cached, matches(x: x, series: series) {
            return cached
        }
        let data: ChartData
        if let source, let shared = source.cached, source.includeValues == includeValues, source.matches(x: x, series: series) {
            data = shared
        } else {
            data = ChartData.parse(x: x, series: series, includeValues: includeValues)
        }
        cached = data
        sourceX = x
        sourceSeries = series
        return data
    }

    private func matches(x: Value, series: Value) -> Bool {
        Self.sameInput(sourceX, x) && Self.sameInput(sourceSeries, series)
    }

    private static func sameInput(_ previous: Value, _ current: Value) -> Bool {
        switch (previous, current) {
        case let (.list(old), .list(new)): return LazyEdit.sameListStorage(old, new)
        case (.list, _), (_, .list): return false
        default: return true
        }
    }

    public func clear() {
        sourceX = .null
        sourceSeries = .null
        cached = nil
    }
}
