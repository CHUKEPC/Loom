import Foundation

public enum LoomTiming: Hashable {
    case named(String)
    case bezier(Double, Double, Double, Double)

    public static func parse(_ v: Value?) -> LoomTiming? {
        switch v {
        case let .string(name)?:
            if LoomCurve.timings.contains(name) { return .named(name) }
            return parseCubicBezier(name)
        case let .list(l)?:
            guard l.count == 4,
                  let a = l[0].asDouble,
                  let b = l[1].asDouble,
                  let c = l[2].asDouble,
                  let d = l[3].asDouble else { return nil }
            return clampedBezier(a, b, c, d)
        default:
            return nil
        }
    }

    static func parseCubicBezier(_ name: String) -> LoomTiming? {
        let utf8 = name.utf8
        guard utf8.count >= 13, utf8.last == 0x29 else { return nil }
        var index = utf8.startIndex
        let cubic: (UInt8, UInt8, UInt8, UInt8, UInt8) = (0x63, 0x75, 0x62, 0x69, 0x63)
        guard matchASCII(utf8, &index, cubic.0),
              matchASCII(utf8, &index, cubic.1),
              matchASCII(utf8, &index, cubic.2),
              matchASCII(utf8, &index, cubic.3),
              matchASCII(utf8, &index, cubic.4) else { return nil }
        if index < utf8.endIndex && utf8[index] == 0x2d {
            utf8.formIndex(after: &index)
        }
        guard matchASCII(utf8, &index, 0x62),
              matchASCII(utf8, &index, 0x65),
              matchASCII(utf8, &index, 0x7a),
              matchASCII(utf8, &index, 0x69),
              matchASCII(utf8, &index, 0x65),
              matchASCII(utf8, &index, 0x72),
              index < utf8.endIndex,
              utf8[index] == 0x28 else { return nil }
        utf8.formIndex(after: &index)
        let end = utf8.index(before: utf8.endIndex)
        var a = 0.0, b = 0.0, c = 0.0, d = 0.0
        var count = 0
        var segmentStart = index
        while segmentStart < end {
            var segmentEnd = segmentStart
            while segmentEnd < end && utf8[segmentEnd] != 0x2c {
                utf8.formIndex(after: &segmentEnd)
            }
            if segmentStart < segmentEnd {
                guard count < 4, let value = parseTrimmedDouble(name, utf8, from: segmentStart, to: segmentEnd) else { return nil }
                switch count {
                case 0: a = value
                case 1: b = value
                case 2: c = value
                default: d = value
                }
                count += 1
            }
            if segmentEnd < end {
                segmentStart = utf8.index(after: segmentEnd)
            } else {
                break
            }
        }
        guard count == 4 else { return nil }
        return clampedBezier(a, b, c, d)
    }

    @inline(__always)
    private static func matchASCII(_ utf8: String.UTF8View, _ index: inout String.UTF8View.Index, _ lower: UInt8) -> Bool {
        guard index < utf8.endIndex, (utf8[index] | 0x20) == lower else { return false }
        utf8.formIndex(after: &index)
        return true
    }

    private static func parseTrimmedDouble(_ source: String, _ utf8: String.UTF8View, from start: String.UTF8View.Index, to end: String.UTF8View.Index) -> Double? {
        var lo = start
        var hi = end
        while lo < hi && (utf8[lo] == 0x20 || utf8[lo] == 0x09) {
            utf8.formIndex(after: &lo)
        }
        while lo < hi {
            let prev = utf8.index(before: hi)
            if utf8[prev] == 0x20 || utf8[prev] == 0x09 {
                hi = prev
            } else {
                break
            }
        }
        var cursor = lo
        while cursor < hi {
            if utf8[cursor] >= 0x80 {
                return Double(source[lo..<hi].trimmingCharacters(in: .whitespaces))
            }
            utf8.formIndex(after: &cursor)
        }
        return Double(source[lo..<hi])
    }

    static func clampedBezier(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> LoomTiming? {
        guard a.isFinite, b.isFinite, c.isFinite, d.isFinite else { return nil }
        return .bezier(min(1, max(0, a)), min(10, max(-10, b)), min(1, max(0, c)), min(10, max(-10, d)))
    }
}

public struct LoomCurve: Hashable {
    public enum Kind: Hashable {
        case timing(String)
        case spring(mass: Double, stiffness: Double, damping: Double, springDuration: Double = 0)
        case bezier(Double, Double, Double, Double)
    }

    public var kind: Kind
    public var duration: Double
    public var delay: Double

    public init(kind: Kind, duration: Double, delay: Double) {
        self.kind = kind
        self.duration = duration
        self.delay = delay
    }

    public static func spring(response: Double, bounce: Double, delay: Double = 0) -> LoomCurve {
        let r = max(0.05, response)
        let stiffness = pow(2 * Double.pi / r, 2)
        let ratio = 1 - min(0.95, max(-1, bounce))
        let damping = 2 * ratio * sqrt(stiffness)
        return LoomCurve(kind: .spring(mass: 1, stiffness: stiffness, damping: damping), duration: LoomCurve.settling(mass: 1, stiffness: stiffness, damping: damping), delay: max(0, delay))
    }

    public static func settling(mass: Double, stiffness: Double, damping: Double) -> Double {
        let omega = sqrt(stiffness / mass)
        let zeta = damping / (2 * sqrt(stiffness * mass))
        let decay = zeta < 1 ? zeta * omega : omega * (zeta - sqrt(max(0, zeta * zeta - 1)))
        guard decay > 0 else { return 2 }
        return min(4, max(0.1, log(1000) / decay))
    }

    static let timings: Set<String> = ["linear", "easeIn", "easeOut", "easeInOut", "default"]

    public static func timed(_ timing: LoomTiming, duration: Double, delay: Double) -> LoomCurve {
        switch timing {
        case let .named(n): return LoomCurve(kind: .timing(n), duration: duration, delay: delay)
        case let .bezier(a, b, c, d): return LoomCurve(kind: .bezier(a, b, c, d), duration: duration, delay: delay)
        }
    }

    public static func parse(_ v: Value) -> (Double, LoomCurve?) {
        switch v {
        case .list:
            guard let t = LoomTiming.parse(v) else { return (0, nil) }
            return (0.25, timed(t, duration: 0.25, delay: 0))
        case let .string(name):
            switch name {
            case "spring", "smooth": let c = spring(response: 0.5, bounce: 0); return (c.duration, c)
            case "bouncy": let c = spring(response: 0.5, bounce: 0.3); return (c.duration, c)
            case "snappy": let c = spring(response: 0.3, bounce: 0.15); return (c.duration, c)
            case "interactive": let c = spring(response: 0.15, bounce: 0); return (c.duration, c)
            default:
                if timings.contains(name) { return (0.25, LoomCurve(kind: .timing(name), duration: 0.25, delay: 0)) }
                if let t = LoomTiming.parseCubicBezier(name) { return (0.25, timed(t, duration: 0.25, delay: 0)) }
                return (Double(name) ?? 0, nil)
            }
        case let .record(r):
            let delay = max(0, r["delay"]?.asDouble ?? 0)
            if let response = r["spring"]?.asDouble ?? r["response"]?.asDouble {
                let c = spring(response: response, bounce: r["bounce"]?.asDouble ?? 0, delay: delay)
                return (c.duration, c)
            }
            if let stiffness = r["stiffness"]?.asDouble {
                let mass = max(0.01, r["mass"]?.asDouble ?? 1)
                let k = max(0.01, stiffness)
                let damping = max(0, r["damping"]?.asDouble ?? 2 * sqrt(k * mass))
                if let springDuration = r["springDuration"]?.asDouble, let duration = r["duration"]?.asDouble {
                    guard springDuration.isFinite, duration.isFinite, springDuration > 0, duration > 0 else { return (0, nil) }
                    let playback = min(10, max(0.001, duration))
                    let curve = LoomCurve(kind: .spring(mass: mass, stiffness: k, damping: damping,
                                                            springDuration: min(10, max(0.001, springDuration))),
                                          duration: playback, delay: delay)
                    return (playback, curve)
                }
                let d = settling(mass: mass, stiffness: k, damping: damping)
                return (d, LoomCurve(kind: .spring(mass: mass, stiffness: k, damping: damping), duration: d, delay: delay))
            }
            let duration = max(0, min(10, r["duration"]?.asDouble ?? 0.25))
            return (duration, timed(LoomTiming.parse(r["curve"]) ?? .named("default"), duration: duration, delay: delay))
        default:
            return (v.asDouble ?? (v.isTruthy ? 0.25 : 0), nil)
        }
    }
}

public struct LoomKeyframes: Hashable {
    public static let tracks = ["opacity", "scale", "rotation", "x", "y", "width", "height", "scaleX", "scaleY", "shadowOpacity", "blur", "strokeStart", "strokeEnd", "lineDashPhase", "reveal", "lineWidth", "startAngle"]
    public static let shapeTracks: Set<String> = ["strokeStart", "strokeEnd", "lineDashPhase", "lineWidth"]
    public static let colorTracks = ["background", "foreground"]
    public static let listTracks = ["path", "gradientColors", "gradientStops"]
    public static let maxFrames = 128

    public var values: [String: [Double]]
    public var colors: [String: [Value]] = [:]
    public var lists: [String: [Value]] = [:]
    public var restart: Value = .null
    public var since: Double?
    public var times: [Double]?
    public var duration: Double
    public var repeatCount: Float
    public var autoreverse: Bool
    public var delay: Double
    public var timing: LoomTiming
    public var curves: [LoomTiming]?
    public var trackCurves: [String: LoomTiming] = [:]

    public var curve: String {
        if case let .named(n) = timing { return n }
        return "bezier"
    }

    public var trackCount: Int { values.count + colors.count + lists.count }

    private static let memoLock = NSLock()
    nonisolated(unsafe) private static var memo: (Value, LoomKeyframes?)?

    public static func parse(_ v: Value) -> LoomKeyframes? {
        guard case .record = v else { return nil }
        memoLock.lock()
        if let memo, memo.0 == v {
            memoLock.unlock()
            return memo.1
        }
        memoLock.unlock()
        let parsed = parseRecord(v)
        memoLock.lock()
        memo = (v, parsed)
        memoLock.unlock()
        return parsed
    }

    private static func parseRecord(_ v: Value) -> LoomKeyframes? {
        guard case let .record(r) = v else { return nil }
        var values: [String: [Double]] = [:]
        var count = 0
        for track in tracks {
            guard let list = (r[track] ?? (track == "lineDashPhase" ? r["dashPhase"] : nil))?.asList else { continue }
            let numbers = list.prefix(maxFrames).compactMap { $0.asDouble }
            if numbers.count >= 2 {
                values[track] = numbers
                if numbers.count > count { count = numbers.count }
            }
        }
        var colors: [String: [Value]] = [:]
        for track in colorTracks {
            guard let list = (r[track] ?? (track == "foreground" ? r["color"] : nil))?.asList else { continue }
            let items = list.prefix(maxFrames).filter { $0.asString != nil }
            if items.count >= 2 {
                colors[track] = items
                if items.count > count { count = items.count }
            }
        }
        var lists: [String: [Value]] = [:]
        for track in listTracks {
            guard let list = r[track]?.asList else { continue }
            let items = list.prefix(maxFrames).filter { track == "path" ? $0.asString != nil : $0.asList != nil }
            if items.count >= 2 {
                lists[track] = items
                if items.count > count { count = items.count }
            }
        }
        guard count > 0 else { return nil }
        var times: [Double]?
        if let t = r["times"]?.asList?.compactMap({ $0.asDouble }), t.count == count {
            times = t.map { min(1, max(0, $0)) }
        }
        var repeatCount: Float = 0
        switch r["repeat"] {
        case let .bool(b)?: repeatCount = b ? .infinity : 0
        case let x?: repeatCount = Float(max(0, min(1_000_000, x.asDouble ?? 0)))
        case nil: break
        }
        var curves: [LoomTiming]?
        if let list = r["curves"]?.asList, !list.isEmpty {
            curves = list.prefix(64).map { LoomTiming.parse($0) ?? .named("linear") }
        }
        var k = LoomKeyframes(values: values, times: times, duration: max(0.01, min(60, r["duration"]?.asDouble ?? 1)), repeatCount: repeatCount, autoreverse: r["autoreverse"]?.isTruthy ?? false, delay: max(0, r["delay"]?.asDouble ?? 0), timing: LoomTiming.parse(r["curve"]) ?? .named("linear"), curves: curves)
        k.colors = colors
        k.lists = lists
        func addTrackCurve(_ track: String) {
            let named = track == "lineDashPhase" && r["lineDashPhaseCurve"] == nil ? "dashPhaseCurve" : (track == "foreground" && r["foregroundCurve"] == nil ? "colorCurve" : track + "Curve")
            if let raw = r[named], let timing = LoomTiming.parse(raw) { k.trackCurves[track] = timing }
        }
        for track in values.keys { addTrackCurve(track) }
        for track in colors.keys { addTrackCurve(track) }
        for track in lists.keys { addTrackCurve(track) }
        k.restart = r["restart"] ?? .null
        if let since = r["since"]?.asDouble, since.isFinite, since > 0 { k.since = since }
        return k
    }

    public init(values: [String: [Double]], times: [Double]? = nil, duration: Double, repeatCount: Float = 0, autoreverse: Bool = false, delay: Double = 0, timing: LoomTiming = .named("linear"), curves: [LoomTiming]? = nil) {
        self.values = values
        self.times = times
        self.duration = duration
        self.repeatCount = repeatCount
        self.autoreverse = autoreverse
        self.delay = delay
        self.timing = timing
        self.curves = curves
    }
}
