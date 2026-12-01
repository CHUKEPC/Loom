import Foundation

typealias ValueBuffer = SafeBuffer<Value>

extension SafeBuffer where Element == Value {
    static var empty: ValueBuffer { ValueBuffer(ContiguousArray<Value>()) }
}

@usableFromInline
struct SafeBuffer<Element>: RandomAccessCollection {
    @usableFromInline
    let base: ContiguousArray<Element>
    @usableFromInline
    let offset: Int
    @usableFromInline
    let length: Int

    @inlinable @inline(__always)
    init(_ values: ContiguousArray<Element>) {
        base = values
        offset = 0
        length = values.count
    }

    @inlinable @inline(__always)
    init(_ values: [Element]) {
        self.init(ContiguousArray(values))
    }

    @inlinable @inline(__always)
    init(_ values: ArraySlice<Element>) {
        self.init(ContiguousArray(values))
    }

    @inlinable @inline(__always)
    init(_ values: ContiguousArray<Element>, count: Int) {
        base = values
        offset = 0
        length = Swift.max(0, Swift.min(count, values.count))
    }

    @inlinable @inline(__always)
    init(_ values: ContiguousArray<Element>, from start: Int) {
        base = values
        offset = Swift.max(0, Swift.min(start, values.count))
        length = values.count - offset
    }

    @inlinable @inline(__always)
    var startIndex: Int { 0 }

    @inlinable @inline(__always)
    var endIndex: Int { length }

    @inlinable @inline(__always)
    subscript(_ i: Int) -> Element {
        precondition(i >= 0 && i < length)
        return base[offset &+ i]
    }

    @inlinable @inline(__always)
    func at(_ i: Int) -> Element? {
        i >= 0 && i < length ? base[offset &+ i] : nil
    }
}

final class VMStack {
    private static let key = NSString(string: "LoomCore.VMStack")

    static var current: VMStack {
        let dictionary = Thread.current.threadDictionary
        if let stack = dictionary[key] as? VMStack { return stack }
        let stack = VMStack()
        dictionary[key] = stack
        return stack
    }

    private var held = VMValues(capacity: 64)

    var count: Int { held.count }

    func take() -> VMValues {
        var out = VMValues()
        swap(&out, &held)
        return out
    }

    func give(_ values: inout VMValues) {
        swap(&values, &held)
    }
}

struct VMLocals {
    let outer: ValueBuffer
    let base: Int
    let size: Int

    @inline(__always)
    init(_ outer: ValueBuffer) {
        self.outer = outer
        base = -1
        size = 0
    }

    @inline(__always)
    init(frame base: Int, size: Int) {
        outer = .empty
        self.base = base
        self.size = size
    }

    @inline(__always)
    var isFrame: Bool { base >= 0 }

    @inline(__always)
    var count: Int { base >= 0 ? size : outer.count }

    @inline(__always)
    func at(_ l: Int, _ stack: VMValues) -> Value? {
        if base < 0 { return outer.at(l) }
        guard l >= 0 && l < size else { return nil }
        return stack.at(base &+ l)
    }
}

struct VMValues {
    static let retainedCapacity = 4096

    private var storage: ContiguousArray<Value>
    private var last: Value? = nil

    init() {
        storage = []
    }

    init(capacity: Int) {
        storage = []
        storage.reserveCapacity(capacity)
    }

    @inline(__always)
    var count: Int { last == nil ? storage.count : storage.count &+ 1 }

    @inline(__always)
    private mutating func flush() {
        if let v = last.take() { storage.append(v) }
    }

    @inline(__always)
    mutating func append(_ v: Value) {
        if let held = last.take() { storage.append(held) }
        last = v
    }

    @inline(__always)
    mutating func removeLast() -> Value {
        if let v = last.take() { return v }
        return storage.popLast() ?? .null
    }

    @inline(__always)
    mutating func removeLast(_ n: Int) {
        guard n > 0 else { return }
        var k = n
        if last.take() != nil { k -= 1 }
        k = Swift.min(k, storage.count)
        if k > 0 { storage.removeLast(k) }
    }

    @inline(__always)
    subscript(_ i: Int) -> Value { at(i) ?? .null }

    @inline(__always)
    func at(_ i: Int) -> Value? {
        if i >= 0 && i < storage.count { return storage[i] }
        return i == storage.count ? last : nil
    }

    @inline(__always)
    mutating func set(_ i: Int, _ v: Value) {
        if i >= 0 && i < storage.count {
            storage[i] = v
        } else if i == storage.count && last != nil {
            last = v
        }
    }

    mutating func appendNulls(_ n: Int) {
        guard n > 0 else { return }
        flush()
        var k = n
        while k > 1 {
            storage.append(.null)
            k -= 1
        }
        last = .null
    }

    mutating func suffix(_ n: Int) -> ArraySlice<Value> {
        flush()
        return storage.suffix(Swift.max(0, n))
    }

    mutating func popArray(_ n: Int) -> [Value] {
        guard n > 0 else { return [] }
        let held = last.take()
        let k = Swift.max(0, Swift.min(held == nil ? n : n - 1, storage.count))
        var out: [Value] = []
        out.reserveCapacity(k + 1)
        var i = storage.count - k
        while i < storage.count {
            out.append(storage[i])
            i += 1
        }
        if k > 0 { storage.removeLast(k) }
        if let held { out.append(held) }
        return out
    }

    mutating func top(_ n: Int) -> ValueBuffer {
        flush()
        return ValueBuffer(storage, from: storage.count - Swift.max(0, n))
    }

    mutating func trim(to bottom: Int) {
        removeLast(count - Swift.max(0, bottom))
        if storage.isEmpty && storage.capacity > Self.retainedCapacity {
            storage = []
            storage.reserveCapacity(64)
        }
    }
}
