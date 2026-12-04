import Foundation
import LoomAtomic

public final class LoomShape {
    public let id: UInt32
    public let keys: [String]
    let keysHash: Int
    private let lookup: [String: Int]?

    fileprivate init(id: UInt32, keys: [String]) {
        self.id = id
        self.keys = keys
        var h = Hasher()
        h.combine(keys)
        self.keysHash = h.finalize()
        if keys.count > LoomShape.linearLimit {
            var d: [String: Int] = [:]
            d.reserveCapacity(keys.count)
            for (i, k) in keys.enumerated() { d[k] = i }
            lookup = d
        } else {
            lookup = nil
        }
    }

    static let linearLimit = 12

    public var count: Int { keys.count }

    @inline(__always)
    public func index(of key: String) -> Int? {
        if let lookup { return lookup[key] }
        for i in 0..<keys.count where keys[i] == key { return i }
        return nil
    }

    public static let empty = LoomShape(id: 1, keys: [])

    static func detached(sorted keys: [String]) -> LoomShape {
        keys.isEmpty ? empty : LoomShape(id: UInt32.max, keys: keys)
    }

    static let lock = NSLock()
    private static var table: [[String]: LoomShape] = [[]: empty]
    private static var nextId: UInt32 = 2
    static let internLimit = 1 << 14
    private static var recentShapes = [LoomShape?](repeating: nil, count: 16)

    public static func of(sorted keys: [String]) -> LoomShape {
        if keys.isEmpty { return empty }
        lock.lock()
        defer { lock.unlock() }
        let recent = recentShapes[keys.count & 15]
        if let s = recent, s.keys == keys { return s }
        if let s = table[keys] {
            remember(s, at: keys.count & 15)
            return s
        }
        let s = LoomShape(id: nextId, keys: keys)
        nextId &+= 1
        if nextId == 0 { nextId = 2 }
        if table.count < internLimit { table[keys] = s }
        remember(s, at: keys.count & 15)
        return s
    }

    private static func remember(_ s: LoomShape, at i: Int) {
        var list: [LoomShape?] = []
        swap(&list, &recentShapes)
        list[i] = s
        swap(&list, &recentShapes)
    }

    static func recent(count: Int) -> LoomShape? {
        lock.lock()
        defer { lock.unlock() }
        let recent = recentShapes[count & 15]
        return recent
    }

    public static func of(_ keys: [String]) -> LoomShape {
        var sorted = keys
        sorted.sort()
        var unique: [String] = []
        unique.reserveCapacity(sorted.count)
        for k in sorted where unique.last != k { unique.append(k) }
        return of(sorted: unique)
    }

    public static func builder(_ keys: [String]) -> LoomShapeBuilder { LoomShapeBuilder(keys) }

    func inserting(_ key: String) -> (shape: LoomShape, at: Int) {
        var at = 0
        while at < keys.count, keys[at] < key { at += 1 }
        var k = keys
        k.insert(key, at: at)
        return (LoomShape.of(sorted: k), at)
    }

    func removing(at i: Int) -> LoomShape {
        var k = keys
        k.remove(at: i)
        return LoomShape.of(sorted: k)
    }
}

public struct LoomShapeBuilder {
    public let shape: LoomShape
    let source: [Int]
    let identity: Bool

    public init(_ keys: [String]) {
        let literal = LoomRecordLiteral(keys)
        shape = literal.shape
        source = literal.source
        identity = literal.isPlain
    }

    public func make(_ values: [Value]) -> Value {
        .record(record(values))
    }

    public func make(_ values: Value...) -> Value { .record(record(values)) }

    public func record(_ values: [Value]) -> LoomRecord {
        if identity, values.count == shape.count { return LoomRecord(shape: shape, values: values) }
        return LoomRecord(shape: shape, values: LoomRecordLiteral.permuted(values, 0, source))
    }
}

public final class LoomRecordLiteral: Hashable {
    public let keys: [String]
    public let shape: LoomShape
    let source: [Int]
    let isPlain: Bool

    public init(_ keys: [String]) {
        self.keys = keys
        let shape = LoomShape.of(keys)
        self.shape = shape
        var source = [Int](repeating: -1, count: shape.count)
        for (i, k) in keys.enumerated() {
            if let index = shape.index(of: k) { source[index] = i }
        }
        self.source = source
        var plain = keys.count == shape.count
        if plain { for i in 0..<source.count where source[i] != i { plain = false; break } }
        self.isPlain = plain
    }

    static func permuted(_ values: [Value], _ base: Int, _ source: [Int]) -> [Value] {
        var out: [Value] = []
        out.reserveCapacity(source.count)
        let end = values.count
        for j in source {
            let i = base + j
            out.append(i < end ? values[i] : .null)
        }
        return out
    }

    @inline(__always)
    func make(_ values: ValueBuffer, from base: Int) -> LoomRecord {
        let end = Swift.min(values.count, base + shape.count)
        if isPlain { return LoomRecord(shape: shape, values: base < end ? Array(values[base..<end]) : []) }
        var out: [Value] = []
        out.reserveCapacity(source.count)
        for j in source {
            out.append(values.at(base + j) ?? .null)
        }
        return LoomRecord(shape: shape, values: out)
    }

    @inline(__always)
    func make(_ values: [Value], from base: Int) -> LoomRecord {
        if isPlain, base == 0, values.count == shape.count { return LoomRecord(shape: shape, values: values) }
        if isPlain { return LoomRecord(shape: shape, values: Array(values[base..<Swift.min(values.count, base + shape.count)])) }
        return LoomRecord(shape: shape, values: LoomRecordLiteral.permuted(values, base, source))
    }

    public static func == (a: LoomRecordLiteral, b: LoomRecordLiteral) -> Bool { a.keys == b.keys }
    public func hash(into h: inout Hasher) { h.combine(keys) }
}

public final class LoomFieldSite: ManagedBuffer<String, UInt64>, Hashable {
    public static func make(_ name: String) -> LoomFieldSite {
        let site = unsafeDowncast(LoomFieldSite.create(minimumCapacity: 1) { _ in name }, to: LoomFieldSite.self)
        site.withUnsafeMutablePointerToElements { $0.initialize(to: 0) }
        return site
    }

    public var name: String { header }

    @inline(__always)
    public func read(_ r: LoomRecord) -> Value {
        let c = withUnsafeMutablePointerToElements { loom_atomic_load_relaxed($0) }
        if UInt32(truncatingIfNeeded: c >> 32) == r.shape.id {
            let i = Int(UInt32(truncatingIfNeeded: c))
            return i < r.values.count ? r.values[i] : .null
        }
        return miss(r)
    }

    @inline(__always)
    func read(value: Value) -> Value? {
        let c = withUnsafeMutablePointerToElements { loom_atomic_load_relaxed($0) }
        guard let id = value.recordShapeID else { return nil }
        if UInt32(truncatingIfNeeded: c >> 32) == id { return value.recordField(Int(UInt32(truncatingIfNeeded: c))) }
        guard case let .record(r) = value else { return nil }
        return miss(r)
    }

    private func miss(_ r: LoomRecord) -> Value {
        let shape = r.shape
        guard let i = shape.index(of: header) else {
            withUnsafeMutablePointerToElements { loom_atomic_store_relaxed($0, UInt64(shape.id) << 32 | UInt64(UInt32.max)) }
            return .null
        }
        withUnsafeMutablePointerToElements { loom_atomic_store_relaxed($0, UInt64(shape.id) << 32 | UInt64(i)) }
        return r.values[i]
    }

    public static func == (a: LoomFieldSite, b: LoomFieldSite) -> Bool { a.header == b.header }
    public func hash(into h: inout Hasher) { h.combine(header) }
}

public struct LoomRecord: Hashable, Sequence {
    public private(set) var shape: LoomShape
    public private(set) var values: [Value]

    public init(shape: LoomShape, values: [Value]) {
        precondition(values.count == shape.count)
        self.shape = shape
        self.values = values
    }

    public init() {
        shape = .empty
        values = []
    }

    public init(_ dictionary: [String: Value]) {
        guard !dictionary.isEmpty else {
            shape = .empty
            values = []
            return
        }
        if let s = LoomShape.recent(count: dictionary.count), s.count == dictionary.count {
            var vals: [Value] = []
            vals.reserveCapacity(s.count)
            for k in s.keys {
                guard let v = dictionary[k] else { break }
                vals.append(v)
            }
            if vals.count == s.count {
                shape = s
                values = vals
                return
            }
        }
        let pairs = dictionary.sorted { $0.key < $1.key }
        shape = LoomShape.of(sorted: pairs.map { $0.key })
        values = pairs.map { $0.value }
    }

    public init(pairs: [(String, Value)]) {
        self.init(Dictionary(pairs, uniquingKeysWith: { $1 }))
    }

    public var count: Int { values.count }
    public var isEmpty: Bool { values.isEmpty }
    public var keys: [String] { shape.keys }

    public subscript(key: String) -> Value? {
        get { shape.index(of: key).map { values[$0] } }
        set {
            if let i = shape.index(of: key) {
                if let newValue {
                    values[i] = newValue
                } else {
                    shape = shape.removing(at: i)
                    values.remove(at: i)
                }
            } else if let newValue {
                let (s, at) = shape.inserting(key)
                shape = s
                values.insert(newValue, at: at)
            }
        }
    }

    mutating func takeList(at index: Int) -> [Value]? {
        guard index >= 0, index < values.count else { return nil }
        var value = Value.null
        swap(&value, &values[index])
        if case let .list(list) = value { return list }
        values[index] = value
        return nil
    }

    mutating func putValue(_ value: Value, at index: Int) {
        values[index] = value
    }

    public var dictionary: [String: Value] {
        var d: [String: Value] = [:]
        d.reserveCapacity(values.count)
        for (k, v) in zip(shape.keys, values) { d[k] = v }
        return d
    }

    public func merging(_ other: LoomRecord) -> LoomRecord {
        var r = self
        for (k, v) in other { r[k] = v }
        return r
    }

    public func merging(_ other: [String: Value]) -> LoomRecord {
        var r = self
        for (k, v) in other { r[k] = v }
        return r
    }

    public func merging(_ other: [String: Value], uniquingKeysWith combine: (Value, Value) -> Value) -> LoomRecord {
        var r = self
        for (k, v) in other { r[k] = r[k].map { combine($0, v) } ?? v }
        return r
    }

    public struct Iterator: IteratorProtocol {
        let record: LoomRecord
        var i = 0
        public mutating func next() -> (key: String, value: Value)? {
            guard i < record.values.count else { return nil }
            defer { i += 1 }
            return (record.shape.keys[i], record.values[i])
        }
    }

    public func makeIterator() -> Iterator { Iterator(record: self) }

    @inline(__always)
    public func sameStorage(as other: LoomRecord) -> Bool {
        guard shape === other.shape else { return false }
        if MemoryLayout<[Value]>.size == MemoryLayout<UInt>.size {
            if unsafeBitCast(values, to: UInt.self) == unsafeBitCast(other.values, to: UInt.self) { return true }
            return values.isEmpty && other.values.isEmpty
        }
        guard values.count == other.values.count else { return false }
        if values.isEmpty { return true }
        return values.withUnsafeBufferPointer { a in
            other.values.withUnsafeBufferPointer { b in a.baseAddress == b.baseAddress }
        }
    }

    public static func == (a: LoomRecord, b: LoomRecord) -> Bool {
        if a.shape === b.shape {
            if MemoryLayout<[Value]>.size == MemoryLayout<UInt>.size,
               unsafeBitCast(a.values, to: UInt.self) == unsafeBitCast(b.values, to: UInt.self) {
                return true
            }
            return a.values == b.values
        }
        guard a.shape.id == b.shape.id || a.shape.keys == b.shape.keys else { return false }
        return a.values == b.values
    }

    public func hash(into h: inout Hasher) {
        h.combine(shape.keysHash)
        h.combine(values)
    }
}

extension LoomRecord: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, Value)...) {
        self.init(pairs: elements)
    }
}

extension Value {
    @inline(__always)
    var recordShapeID: UInt32? {
        if case let .record(r) = self { return r.shape.id }
        return nil
    }

    @inline(__always)
    func listElement(_ i: Int) -> Value? {
        if case let .list(l) = self { return i < l.count ? l[i] : .null }
        return nil
    }

    @inline(__always)
    func recordField(_ i: Int) -> Value {
        if case let .record(r) = self { return i < r.values.count ? r.values[i] : .null }
        return .null
    }
}
