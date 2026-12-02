import Foundation

public enum Value: Hashable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case list([Value])
    case record(LoomRecord)
    case spans(LoomParsedSpans)

    @inline(__always)
    public static func record(_ fields: [String: Value]) -> Value { .record(LoomRecord(fields)) }

    @inlinable
    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public var isTruthy: Bool {
        switch self {
        case .null: return false
        case let .bool(b): return b
        case let .int(i): return i != 0
        case let .double(d): return d != 0
        case let .string(s): return !s.isEmpty
        case let .list(l): return !l.isEmpty
        case let .record(r): return !r.isEmpty
        case let .spans(s): return !s.isEmpty
        }
    }

    public var asDouble: Double? {
        switch self {
        case let .int(i): return Double(i)
        case let .double(d): return d
        case let .bool(b): return b ? 1 : 0
        case let .string(s): return Double(s)
        default: return nil
        }
    }

    @inlinable
    public var asFiniteDouble: Double? {
        guard let value = asDouble, value.isFinite else { return nil }
        return value
    }

    @inlinable
    public var asFiniteFloat: Float? {
        asFiniteDouble.map(Float.init)
    }

    @inlinable
    public func clampedFloat(in range: ClosedRange<Double>) -> Float? {
        asFiniteDouble.map { Float(min(max($0, range.lowerBound), range.upperBound)) }
    }

    @inlinable
    public func clampedFloat(limit: Double) -> Float? {
        clampedFloat(in: -limit...limit)
    }

    public var asInt: Int? {
        switch self {
        case let .int(i): return i
        case let .double(d): return d.isFinite && Swift.abs(d) < 9.2e18 ? Int(d) : nil
        case let .bool(b): return b ? 1 : 0
        case let .string(s): return Int(s)
        default: return nil
        }
    }

    public var asString: String? {
        if case let .string(s) = self { return s }
        return nil
    }

    public var asList: [Value]? {
        if case let .list(l) = self { return l }
        return nil
    }

    public var text: String {
        switch self {
        case .null: return ""
        case let .bool(b): return b ? "true" : "false"
        case let .int(i): return String(i)
        case let .double(d):
            if d.rounded() == d, abs(d) < 1e15 { return String(Int(d)) }
            return String(d)
        case let .string(s): return s
        case let .spans(s): return s.string
        case .list, .record:
            var out = ""
            var budget = LoomRuntimeLimits.stringBytes
            Value.append(self, to: &out, budget: &budget)
            return out
        }
    }

    private static func append(_ value: Value, to out: inout String, budget: inout Int) {
        func emit(_ s: String) {
            guard budget > 0 else { return }
            let n = s.utf8.count
            if n <= budget {
                out += s
                budget -= n
            } else {
                out += String(decoding: s.utf8.prefix(budget), as: UTF8.self)
                budget = 0
            }
        }
        switch value {
        case let .list(l):
            emit("[")
            for (i, item) in l.enumerated() {
                guard budget > 0 else { return }
                if i > 0 { emit(", ") }
                append(item, to: &out, budget: &budget)
            }
            emit("]")
        case let .record(r):
            emit("{")
            for (i, (key, item)) in r.enumerated() {
                guard budget > 0 else { return }
                if i > 0 { emit(", ") }
                emit(key + ": ")
                append(item, to: &out, budget: &budget)
            }
            emit("}")
        default:
            emit(value.text)
        }
    }
}

extension Value: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral, ExpressibleByFloatLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(arrayLiteral elements: Value...) { self = .list(elements) }
    public init(dictionaryLiteral elements: (String, Value)...) {
        self = .record(LoomRecord(pairs: elements))
    }
}

extension Array where Element == Value {
    @inlinable
    public func finiteDouble(at index: Int) -> Double? {
        indices.contains(index) ? self[index].asFiniteDouble : nil
    }

    @inlinable
    public func finiteFloat(at index: Int) -> Float? {
        indices.contains(index) ? self[index].asFiniteFloat : nil
    }

    @inlinable
    public func clampedFloat(at index: Int, in range: ClosedRange<Double>) -> Float? {
        indices.contains(index) ? self[index].clampedFloat(in: range) : nil
    }

    @inlinable
    public func clampedFloat(at index: Int, limit: Double) -> Float? {
        clampedFloat(at: index, in: -limit...limit)
    }
}

public struct SlotSet: Hashable {
    public private(set) var bits: UInt64
    public private(set) var overflow: [UInt64]
    private var firstOverflowWord = Int.max

    public init() { bits = 0; overflow = [] }
    public init(_ slot: Int) { self.init(); insert(slot) }

    public static let empty = SlotSet()

    public var isEmpty: Bool { bits == 0 && overflow.isEmpty }

    public mutating func insert(_ slot: Int) {
        guard slot >= 0 else { return }
        if slot < 64 {
            bits |= 1 << UInt64(slot)
            return
        }
        let word = slot / 64 - 1
        while overflow.count <= word { overflow.append(0) }
        overflow[word] |= 1 << UInt64(slot % 64)
        firstOverflowWord = min(firstOverflowWord, word)
    }

    public func contains(_ slot: Int) -> Bool {
        guard slot >= 0 else { return false }
        if slot < 64 { return bits & (1 << UInt64(slot)) != 0 }
        let word = slot / 64 - 1
        return word < overflow.count && overflow[word] & (1 << UInt64(slot % 64)) != 0
    }

    public mutating func formUnion(_ other: SlotSet) {
        bits |= other.bits
        if !other.overflow.isEmpty {
            while overflow.count < other.overflow.count { overflow.append(0) }
            firstOverflowWord = min(firstOverflowWord, other.firstOverflowWord)
            for i in other.firstOverflowWord..<other.overflow.count { overflow[i] |= other.overflow[i] }
        }
    }

    @inline(__always)
    public func intersects(_ other: SlotSet) -> Bool {
        if bits & other.bits != 0 { return true }
        let start = max(firstOverflowWord, other.firstOverflowWord)
        let end = min(overflow.count, other.overflow.count)
        guard start < end else { return false }
        for i in start..<end where overflow[i] & other.overflow[i] != 0 { return true }
        return false
    }

    public func isOnly(_ slot: Int) -> Bool {
        guard slot >= 0 else { return false }
        let word = slot < 64 ? -1 : slot / 64 - 1
        let bit: UInt64 = 1 << UInt64(slot % 64)
        guard bits == (word < 0 ? bit : 0) else { return false }
        if word < 0 { return overflow.isEmpty }
        return firstOverflowWord == word && overflow.count == word + 1 && overflow[word] == bit
    }

    public var slots: [Int] {
        var r: [Int] = []
        for i in 0..<64 where bits & (1 << UInt64(i)) != 0 { r.append(i) }
        for (w, word) in overflow.enumerated() {
            for i in 0..<64 where word & (1 << UInt64(i)) != 0 { r.append((w + 1) * 64 + i) }
        }
        return r
    }
}
