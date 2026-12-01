import Foundation

struct LazyEdit: Equatable {
    let start: Int
    let oldEnd: Int
    let newEnd: Int

    static let discardMinimum = 512
    static let realignBudget = 64
    private static let discardQueue = DispatchQueue(label: "loom.discard", qos: .utility)

    private final class Discarded {
        var items: [Value]
        init(_ items: [Value]) { self.items = items }
    }

    static func discard(_ items: [Value]) {
        let box = Discarded(items)
        DispatchQueue.main.async { discardQueue.async { box.items = [] } }
    }

    @inline(__always)
    static func identical(_ a: Value, _ b: Value) -> Bool {
        withUnsafeBytes(of: a) { pa in withUnsafeBytes(of: b) { pb in memcmp(pa.baseAddress!, pb.baseAddress!, MemoryLayout<Value>.size) == 0 } }
    }

    @inline(__always)
    static func sameListStorage(_ a: [Value], _ b: [Value]) -> Bool {
        if MemoryLayout<[Value]>.size == MemoryLayout<UInt>.size {
            if unsafeBitCast(a, to: UInt.self) == unsafeBitCast(b, to: UInt.self) { return true }
            return a.isEmpty && b.isEmpty
        }
        guard a.count == b.count else { return false }
        if a.isEmpty { return true }
        return a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in pa.baseAddress == pb.baseAddress }
        }
    }

    @inline(__always)
    static func same(_ a: Value, _ b: Value) -> Bool {
        if identical(a, b) { return true }
        if case let .list(la) = a, case let .list(lb) = b { return sameListStorage(la, lb) || la == lb }
        return a == b
    }

    static func find(_ old: [Value], _ new: [Value]) -> LazyEdit {
        let m = old.count, n = new.count
        let limit = Swift.min(m, n)
        guard limit > 0 else { return LazyEdit(start: 0, oldEnd: m, newEnd: n) }
        return old.withBuffer { ob in
            new.withBuffer { nb in
                if m == n && sameListStorage(ob, nb) { return LazyEdit(start: m, oldEnd: m, newEnd: m) }
                func same(_ i: Int, _ j: Int) -> Bool {
                    identical(ob[i], nb[j]) || ob[i] == nb[j]
                }
                var front = 0, back = 0
                var frontMiss = false, backMiss = false
                while front + back < limit {
                    if !same(front, front) { frontMiss = true; break }
                    front += 1
                    if front + back >= limit { break }
                    if !same(m - 1 - back, n - 1 - back) { backMiss = true; break }
                    back += 1
                }
                let delta = n - m
                if frontMiss {
                    let p = front
                    var a = Swift.max(0, -delta)
                    var budget = realignBudget
                    while p + a < m - back && budget > 0 {
                        if same(p + a, p + a + delta) { return LazyEdit(start: p, oldEnd: p + a, newEnd: p + a + delta) }
                        a += 1
                        budget -= 1
                    }
                    if p + a < m - back {
                        while p + back < limit && same(m - 1 - back, n - 1 - back) { back += 1 }
                    }
                    return LazyEdit(start: p, oldEnd: m - back, newEnd: n - back)
                }
                if backMiss {
                    let oldEnd = m - back, newEnd = n - back
                    var p = Swift.min(oldEnd, newEnd)
                    while p > front && !same(p - 1, p - 1) { p -= 1 }
                    return LazyEdit(start: p, oldEnd: oldEnd, newEnd: newEnd)
                }
                return LazyEdit(start: front, oldEnd: m - back, newEnd: n - back)
            }
        }
    }
}
