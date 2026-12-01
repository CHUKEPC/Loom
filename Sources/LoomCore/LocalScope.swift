public final class LocalScope: RandomAccessCollection {
    static let empty = make(capacity: 0)

    private var values: ContiguousArray<Value>
    private var used: Int

    private init(capacity: Int) {
        values = ContiguousArray<Value>(repeating: .null, count: Swift.max(0, capacity))
        used = values.count
    }

    static func make(capacity: Int) -> LocalScope {
        LocalScope(capacity: capacity)
    }

    static func make<C: Collection>(_ values: C) -> LocalScope where C.Element == Value {
        let s = make(capacity: values.count)
        s.assign(values)
        return s
    }

    @inline(__always)
    public var startIndex: Int { 0 }

    @inline(__always)
    public var endIndex: Int { used }

    @inline(__always)
    public subscript(i: Int) -> Value {
        values[i]
    }

    @inline(__always)
    func set(_ i: Int, _ v: Value) {
        guard i >= 0 && i < values.count else { return }
        var buffer = ContiguousArray<Value>()
        swap(&buffer, &values)
        buffer[i] = v
        swap(&buffer, &values)
    }

    @inline(__always)
    func setCount(_ n: Int) {
        used = Swift.max(0, Swift.min(n, values.count))
    }

    @inline(__always)
    func withValues<R>(_ body: (ValueBuffer) -> R) -> R {
        body(ValueBuffer(values, count: used))
    }

    func assign<C: Collection>(_ source: C, from start: Int = 0) where C.Element == Value {
        var i = Swift.max(0, start)
        var buffer = ContiguousArray<Value>()
        swap(&buffer, &values)
        let n = buffer.count
        for v in source {
            guard i < n else { break }
            buffer[i] = v
            i += 1
        }
        swap(&buffer, &values)
    }

    func adopt(_ source: [Value]) -> Bool {
        let n = source.count
        var same = used == n
        if same {
            var i = 0
            while i < n {
                if case let .list(la) = values[i], case let .list(lb) = source[i] {
                    if !LazyEdit.sameListStorage(la, lb) && la != lb { same = false; break }
                } else if values[i] != source[i] {
                    same = false
                    break
                }
                i += 1
            }
        }
        if same { return false }
        assign(source)
        setCount(n)
        return true
    }

    func copyPrefix(from outer: LocalScope, count: Int) {
        guard outer !== self else { return }
        let source = outer.values
        let m = Swift.min(count, outer.count, source.count)
        var buffer = ContiguousArray<Value>()
        swap(&buffer, &values)
        let n = Swift.max(0, Swift.min(count, buffer.count))
        var i = 0
        while i < Swift.min(n, m) {
            buffer[i] = source[i]
            i += 1
        }
        while i < n {
            buffer[i] = .null
            i += 1
        }
        swap(&buffer, &values)
    }
}
