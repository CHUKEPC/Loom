import Foundation

public struct DecodeError: Error, CustomStringConvertible {
    public let message: String
    public let offset: Int
    public init(message: String, offset: Int) {
        self.message = message
        self.offset = offset
    }
    public var description: String { "loom decode error at \(offset): \(message)" }
}

public struct DecodeLimits {
    public var maxBytes = 16 << 20
    public var maxNodes = 200_000
    public var maxExprs = 200_000
    public var maxInstrs = 64
    public var maxStrings = 200_000
    public var maxCollection = 100_000
    public var maxDepth = 64
    public var maxShapes = 16_384
    public var vectors = VectorLimits.app
    public init() {}

    public static let bundled: DecodeLimits = {
        var limits = DecodeLimits()
        limits.maxDepth = 128
        return limits
    }()
}

struct Writer {
    var bytes: [UInt8] = []
    var strings: [String: Int] = [:]
    var stringList: [String] = []
    var shapes: [ObjectIdentifier: Int] = [:]
    var shapeKeyIndices: [[Int]] = []
    var shaped = true
    var requiresVersion7 = false
    var requiresVersion8 = false

    mutating func u8(_ v: UInt8) { bytes.append(v) }

    mutating func intern(_ s: String) -> Int {
        if let i = strings[s] { return i }
        let i = stringList.count
        strings[s] = i
        stringList.append(s)
        return i
    }

    mutating func shape(_ s: LoomShape) {
        if let i = shapes[ObjectIdentifier(s)] {
            uint(i)
            return
        }
        var indices: [Int] = []
        indices.reserveCapacity(s.keys.count)
        for k in s.keys { indices.append(intern(k)) }
        let i = shapeKeyIndices.count
        shapes[ObjectIdentifier(s)] = i
        shapeKeyIndices.append(indices)
        uint(i)
    }

    mutating func varint(_ v: UInt64) {
        var v = v
        while v >= 0x80 {
            bytes.append(UInt8(v & 0x7f) | 0x80)
            v >>= 7
        }
        bytes.append(UInt8(v))
    }

    mutating func uint(_ v: Int) { varint(UInt64(max(0, v))) }
    mutating func sint(_ v: Int) { varint(UInt64(bitPattern: Int64((v << 1) ^ (v >> 63)))) }

    mutating func string(_ s: String) {
        uint(intern(s))
    }

    mutating func double(_ d: Double) {
        let bits = d.bitPattern
        for i in 0..<8 { bytes.append(UInt8(truncatingIfNeeded: bits >> (UInt64(i) * 8))) }
    }

    mutating func value(_ v: Value) {
        switch v {
        case .null: u8(0)
        case let .bool(b): u8(b ? 2 : 1)
        case let .int(i): u8(3); sint(i)
        case let .double(d): u8(4); double(d)
        case let .string(s): u8(5); string(s)
        case let .list(l):
            u8(6); uint(l.count)
            for e in l { value(e) }
        case let .record(r):
            if r.isEmpty || !shaped {
                u8(7); uint(r.count)
                for (k, v) in r { string(k); value(v) }
            } else {
                u8(8); shape(r.shape)
                for v in r.values { value(v) }
            }
        case let .spans(s):
            value(s.asValueList())
        }
    }
}

struct Reader {
    let bytes: [UInt8]
    var pos = 0
    var version: UInt16 = 1
    var strings: [String] = []
    var shapes: [LoomShape] = []
    let limits: DecodeLimits
    var depth = 0
    var remainingValues = LoomRuntimeLimits.valueNodes
    var remainingInstructions = LoomRuntimeLimits.valueNodes
    var internsShapes = true

    init(_ bytes: [UInt8], limits: DecodeLimits) {
        self.bytes = bytes
        self.limits = limits
    }

    func fail(_ m: String) -> DecodeError { DecodeError(message: m, offset: pos) }

    static func isASCII(_ bytes: [UInt8], _ start: Int, _ end: Int) -> Bool {
        var bits: UInt8 = 0
        for i in start..<end { bits |= bytes[i] }
        return bits < 0x80
    }

    mutating func chargeInstructions(_ count: Int) throws {
        guard count <= remainingInstructions else { throw fail("too many instructions") }
        remainingInstructions -= count
    }

    mutating func u8() throws -> UInt8 {
        guard pos < bytes.count else { throw fail("unexpected end") }
        defer { pos += 1 }
        return bytes[pos]
    }

    mutating func varint() throws -> UInt64 {
        if pos < bytes.count {
            let b = bytes[pos]
            if b < 0x80 {
                pos += 1
                return UInt64(b)
            }
        }
        return try readVarintSlow()
    }

    @inline(never)
    private mutating func readVarintSlow() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while true {
            let b = try u8()
            if shift == 63 && b > 1 { throw fail("varint overflow") }
            result |= UInt64(b & 0x7f) << shift
            if b & 0x80 == 0 { return result }
            shift += 7
            if shift > 63 { throw fail("varint too long") }
        }
    }

    mutating func uint(max: Int = Int(Int32.max)) throws -> Int {
        let v = try varint()
        guard max >= 0, v <= UInt64(max) else { throw fail("value \(v) over limit \(max)") }
        return Int(v)
    }

    mutating func sint() throws -> Int {
        let v = try varint()
        return Int(Int64(bitPattern: (v >> 1) ^ (0 &- (v & 1))))
    }

    mutating func index32(below count: Int) throws -> Int32 {
        let v = try uint()
        guard v < count else { throw fail("index \(v) out of range \(count)") }
        return Int32(v)
    }

    mutating func string() throws -> String {
        let i = try uint()
        guard i < strings.count else { throw fail("string index \(i)") }
        return strings[i]
    }

    var literals: [[String]: LoomRecordLiteral] = [:]

    mutating func literal(_ keys: [String]) -> LoomRecordLiteral {
        if let l = literals[keys] { return l }
        let l = LoomRecordLiteral(keys)
        literals[keys] = l
        return l
    }

    mutating func shape() throws -> LoomShape {
        let i = try uint()
        guard i < shapes.count else { throw fail("shape index \(i)") }
        return shapes[i]
    }

    mutating func shapeTable() throws {
        let count = try uint(max: limits.maxShapes)
        var keysLeft = limits.maxStrings
        shapes.reserveCapacity(min(count, bytes.count - pos))
        for _ in 0..<count {
            let n = try uint(max: limits.maxCollection)
            keysLeft -= n
            guard n > 0, keysLeft >= 0 else { throw fail("bad shape") }
            var keys: [String] = []
            keys.reserveCapacity(n)
            for _ in 0..<n {
                let k = try string()
                if let last = keys.last, !(last < k) { throw fail("shape keys not sorted") }
                keys.append(k)
            }
            shapes.append(internsShapes ? LoomShape.of(sorted: keys) : LoomShape.detached(sorted: keys))
        }
    }

    mutating func double() throws -> Double {
        guard pos + 8 <= bytes.count else { throw fail("unexpected end") }
        var bits: UInt64 = 0
        for i in 0..<8 { bits |= UInt64(bytes[pos + i]) << (UInt64(i) * 8) }
        pos += 8
        return Double(bitPattern: bits)
    }

    mutating func value() throws -> Value {
        guard remainingValues > 0 else { throw fail("too many constant values") }
        remainingValues -= 1
        depth += 1
        defer { depth -= 1 }
        guard depth <= limits.maxDepth else { throw fail("value too deep") }
        switch try u8() {
        case 0: return .null
        case 1: return .bool(false)
        case 2: return .bool(true)
        case 3: return .int(try sint())
        case 4: return .double(try double())
        case 5: return .string(try string())
        case 6:
            let n = try uint(max: limits.maxCollection)
            var l: [Value] = []
            l.reserveCapacity(min(n, bytes.count - pos))
            for _ in 0..<n { l.append(try value()) }
            return .list(l)
        case 7:
            let n = try uint(max: limits.maxCollection)
            var r: [String: Value] = [:]
            for _ in 0..<n { r[try string()] = try value() }
            return .record(r)
        case 8:
            let shape = try self.shape()
            var l: [Value] = []
            l.reserveCapacity(min(shape.count, bytes.count - pos))
            for _ in 0..<shape.count { l.append(try value()) }
            return .record(LoomRecord(shape: shape, values: l))
        default: throw fail("bad value tag")
        }
    }
}

private struct RecentPropLists {
    private struct Entry {
        let start: Int
        let length: Int
        let constantValues: Int
        let props: [Prop]
    }

    static let minimumNodes = 256
    static let minimumMatches = 8
    private static let bucketCount = 64
    private static let maximumLength = 128
    private var buckets: [Entry?] = []

    func bucket(in reader: Reader, start: Int) -> Int? {
        let bytes = reader.bytes
        guard bytes.count - start >= 4 else { return nil }
        let prefix = UInt32(bytes[start]) | (UInt32(bytes[start + 1]) << 8)
            | (UInt32(bytes[start + 2]) << 16) | (UInt32(bytes[start + 3]) << 24)
        return Int((prefix &* 0x9e3779b9) >> 26)
    }

    func read(_ reader: inout Reader, start: Int, bucket: Int) -> [Prop]? {
        guard !buckets.isEmpty, let entry = buckets[bucket], entry.constantValues <= reader.remainingValues,
              entry.length <= reader.bytes.count - start else { return nil }
        let current = reader.bytes[start..<start + entry.length]
        let previous = reader.bytes[entry.start..<entry.start + entry.length]
        guard current.elementsEqual(previous) else { return nil }
        reader.remainingValues -= entry.constantValues
        reader.pos = start + entry.length
        return entry.props
    }

    mutating func remember(_ props: [Prop], start: Int, length: Int, constantValues: Int, bucket: Int) {
        guard length <= Self.maximumLength else { return }
        if buckets.isEmpty { buckets = [Entry?](repeating: nil, count: Self.bucketCount) }
        buckets[bucket] = Entry(start: start, length: length, constantValues: constantValues, props: props)
    }
}

struct PropListPool {
    private struct Entry {
        let start: Int
        let end: Int
        let hash: UInt64
        let props: [Prop]
    }

    static let probeLimit = 16

    private var table: [Int32]
    private var entries: [Entry] = []
    private let mask: Int

    init(nodes: Int) {
        var size = 16
        while size < nodes * 2 { size <<= 1 }
        table = [Int32](repeating: 0, count: size)
        mask = size - 1
    }

    mutating func share(_ bytes: [UInt8], from start: Int, to end: Int, _ props: inout [Prop]) -> Bool {
        var hash: UInt64 = 0xcbf29ce484222325
        for i in start..<end { hash = (hash ^ UInt64(bytes[i])) &* 0x100000001b3 }
        let length = end - start
        var slot = Int(truncatingIfNeeded: hash ^ (hash >> 29)) & mask
        var probes = 0
        while true {
            let index = Int(table[slot])
            if index == 0 { break }
            let entry = entries[index - 1]
            if entry.hash == hash, entry.end - entry.start == length, PropListPool.same(bytes, entry.start, start, length) {
                props = entry.props
                return true
            }
            probes += 1
            guard probes < PropListPool.probeLimit else { return false }
            slot = (slot + 1) & mask
        }
        guard entries.count < table.count / 2 else { return false }
        entries.append(Entry(start: start, end: end, hash: hash, props: props))
        table[slot] = Int32(entries.count)
        return false
    }

    private static func same(_ bytes: [UInt8], _ a: Int, _ b: Int, _ length: Int) -> Bool {
        for i in 0..<length where bytes[a + i] != bytes[b + i] { return false }
        return true
    }
}

extension Document {
    public func encoded() -> Data { encoded(formatVersion: Document.formatVersion) }

    func encoded(formatVersion requested: UInt16) -> Data {
        var body = Writer()
        let version = requested
        body.shaped = version >= 6
        body.string(title)
        body.uint(state.count)
        for s in state { body.string(s.name); body.value(s.initial) }
        if version >= 2 {
            body.uint(functions.count)
            for f in functions { body.string(f) }
        }
        body.uint(exprs.count)
        for e in exprs {
            body.uint(e.code.count)
            for i in e.code { Self.encode(i, &body) }
        }
        body.uint(actions.count)
        for a in actions { Self.encode(a.ops, &body) }
        body.uint(nodes.count)
        for n in nodes {
            body.u8(n.kind.rawValue)
            body.u8(n.locals)
            body.uint(n.props.count)
            for p in n.props {
                body.u8(p.key.rawValue)
                switch p.value {
                case let .constant(v): body.u8(0); body.value(v)
                case let .expr(e): body.u8(1); body.uint(Int(e))
                case let .binding(s): body.u8(2); body.uint(Int(s))
                case let .action(a): body.u8(3); body.uint(Int(a))
                }
            }
            body.uint(n.children.count)
            for c in n.children { body.uint(Int(c)) }
        }
        body.uint(Int(root))
        if version >= 3 {
            body.uint(handlers.count)
            for h in handlers { body.string(h.name); body.uint(h.parameters); body.uint(Int(h.action)) }
        }
        if version >= 4 {
            body.uint(sources.count)
            for s in sources {
                body.uint(Int(s.slot)); body.uint(Int(s.function)); body.uint(s.args.count)
                for a in s.args { body.uint(Int(a)) }
            }
            body.value(.record(meta))
        }
        var written = version == 8 && !body.requiresVersion8 ? 7 : version
        if written == 7, !body.requiresVersion7, !hasAsyncActions { written = 6 }
        if written == 6, body.shapeKeyIndices.isEmpty { written = vectors.isEmpty ? 4 : 5 }
        if written >= 5 {
            body.uint(vectors.count)
            for v in vectors { LoomVector.encode(v.content, &body) }
        }
        if written >= 7 {
            var exclusiveIndices: [Int] = []
            for (i, a) in actions.enumerated() where a.exclusive { exclusiveIndices.append(i) }
            if !exclusiveIndices.isEmpty {
                body.uint(exclusiveIndices.count)
                for i in exclusiveIndices { body.uint(i) }
            }
        }
        var out = Writer()
        out.bytes = Document.magic
        out.u8(UInt8(written & 0xff))
        out.u8(UInt8(written >> 8))
        out.uint(body.stringList.count)
        for s in body.stringList {
            let utf8 = s.utf8
            out.uint(utf8.count)
            out.bytes.append(contentsOf: utf8)
        }
        if written >= 6 {
            out.uint(body.shapeKeyIndices.count)
            for indices in body.shapeKeyIndices {
                out.uint(indices.count)
                for index in indices { out.uint(index) }
            }
        }
        out.bytes += body.bytes
        return Data(out.bytes)
    }

    static func encode(_ i: Instr, _ w: inout Writer) {
        switch i {
        case let .push(v): w.u8(0); w.value(v)
        case let .slot(s): w.u8(1); w.uint(Int(s))
        case let .local(l): w.u8(2); w.uint(Int(l))
        case let .field(f): w.u8(3); w.string(f.name)
        case .index: w.u8(4)
        case let .unary(op): w.u8(5); w.u8(op.rawValue)
        case let .binary(op): w.u8(6); w.u8(op.rawValue)
        case let .jump(t): w.u8(7); w.uint(Int(t))
        case let .jumpIfFalse(t): w.u8(8); w.uint(Int(t))
        case let .call(fn, argc):
            if fn.requiresVersion7 { w.requiresVersion7 = true }
            if fn.requiresVersion8 { w.requiresVersion8 = true }
            w.u8(9); w.u8(fn.rawValue); w.u8(argc)
        case let .host(index, argc): w.u8(13); w.uint(Int(index)); w.u8(argc)
        case let .apply(f, argc): w.u8(14); w.uint(Int(f)); w.u8(argc)
        case let .each(op, f, base):
            if op == .groupBy { w.requiresVersion7 = true }
            w.u8(15); w.u8(op.rawValue); w.uint(Int(f)); w.u8(base)
        case let .frame(n): w.requiresVersion8 = true; w.u8(16); w.u8(n)
        case let .store(l): w.requiresVersion8 = true; w.u8(17); w.u8(l)
        case .localField, .localIndex: break
        case let .concat(n): w.u8(10); w.uint(Int(n))
        case let .makeList(n): w.u8(11); w.uint(Int(n))
        case let .makeRecord(literal):
            w.u8(12); w.uint(literal.keys.count)
            for k in literal.keys { w.string(k) }
        }
    }

    static func encode(_ ops: [ActionOp], _ w: inout Writer) {
        w.uint(ops.count)
        for op in ops {
            switch op {
            case let .set(s, e): w.u8(0); w.uint(Int(s)); w.uint(Int(e))
            case let .append(s, e): w.u8(1); w.uint(Int(s)); w.uint(Int(e))
            case let .remove(s, e): w.u8(2); w.uint(Int(s)); w.uint(Int(e))
            case let .toggle(s): w.u8(3); w.uint(Int(s))
            case let .emit(name, args):
                w.u8(4); w.string(name); w.uint(args.count)
                for a in args { w.uint(Int(a)) }
            case let .setField(s, i, f, e): w.u8(5); w.uint(Int(s)); w.uint(Int(i)); w.string(f); w.uint(Int(e))
            case let .animate(d, inner): w.u8(6); w.uint(Int(d)); encode(inner, &w)
            case let .ifElse(c, t, o): w.u8(7); w.uint(Int(c)); encode(t, &w); encode(o, &w)
            case let .host(f, args):
                w.u8(8); w.uint(Int(f)); w.uint(args.count)
                for a in args { w.uint(Int(a)) }
            case let .bind(e): w.u8(9); w.uint(Int(e))
            case let .setLocal(i, e): w.u8(10); w.uint(Int(i)); w.uint(Int(e))
            case let .setIndex(s, i, e): w.u8(11); w.uint(Int(s)); w.uint(Int(i)); w.uint(Int(e))
            case let .timer(kind, key, delay, target, inner):
                w.requiresVersion7 = true
                w.u8(12); w.u8(kind.rawValue); w.uint(Int(delay))
                if let key { w.uint(Int(key) + 1) } else { w.uint(0) }
                switch target {
                case .discard: w.u8(0)
                case .bind: w.u8(1)
                case let .local(index): w.u8(2); w.uint(Int(index))
                case let .state(index): w.u8(3); w.uint(Int(index))
                }
                encode(inner, &w)
            case let .cancelTimer(expr):
                w.requiresVersion7 = true
                w.u8(13); w.uint(Int(expr))
            case let .awaitHost(f, args, timeout, resultLocal, resume, catchLocal, onError):
                w.u8(14)
                w.uint(Int(f))
                w.uint(args.count)
                for a in args { w.uint(Int(a)) }
                w.uint(timeout < 0 ? 0 : Int(timeout) + 1)
                w.uint(resultLocal < 0 ? 0 : Int(resultLocal) + 1)
                w.uint(resume < 0 ? 0 : Int(resume) + 1)
                w.uint(catchLocal < 0 ? 0 : Int(catchLocal) + 1)
                w.uint(onError < 0 ? 0 : Int(onError) + 1)
            case let .jump(target):
                w.u8(15)
                w.uint(Int(target))
            case let .awaitGroup(race, branches, timeout, resultLocal, resume, catchLocal, onError):
                w.requiresVersion8 = true
                w.u8(16); w.u8(race ? 1 : 0); w.uint(branches.count)
                for branch in branches {
                    w.uint(Int(branch.function)); w.uint(branch.args.count)
                    for arg in branch.args { w.uint(Int(arg)) }
                }
                for index in [timeout, resultLocal, resume, catchLocal, onError] { w.uint(index < 0 ? 0 : Int(index) + 1) }
            }
        }
    }

    public struct BinaryPrefix {
        fileprivate let reader: Reader
        public var encodedByteCount: Int { reader.bytes.count }
    }

    public init(data: Data, limits: DecodeLimits = DecodeLimits()) throws {
        try self.init(binaryPrefix: Self.prepareBinaryPrefix(data, limits: limits))
    }

    public struct Summary: Equatable {
        public let title: String
        public let state: [String]
        public let functions: [String]
    }

    public static func summary(of data: Data, limits: DecodeLimits = DecodeLimits()) throws -> Summary {
        var r = try prepareBinaryPrefix(data, limits: limits).reader
        r.internsShapes = false
        if r.version >= 6 { try r.shapeTable() }
        let title = try r.string()
        let stateCount = try r.uint(max: 4096)
        var state: [String] = []
        state.reserveCapacity(min(stateCount, r.bytes.count - r.pos))
        for _ in 0..<stateCount {
            state.append(try r.string())
            _ = try r.value()
        }
        var functions: [String] = []
        if r.version >= 2 {
            let functionCount = try r.uint(max: 1024)
            for _ in 0..<functionCount {
                let name = try r.string()
                guard validName(name, limit: 128, dot: true) else { throw r.fail("bad function name") }
                functions.append(name)
            }
        }
        return Summary(title: title, state: state, functions: functions)
    }

    public static func prepareBinaryPrefix(_ data: Data, limits: DecodeLimits = DecodeLimits()) throws -> BinaryPrefix {
        guard data.count <= limits.maxBytes else { throw DecodeError(message: "too large", offset: 0) }
        var r = Reader([UInt8](data), limits: limits)
        guard r.bytes.count >= 6, Array(r.bytes[0..<4]) == Document.magic else { throw r.fail("bad magic") }
        r.pos = 4
        let version = UInt16(try r.u8()) | UInt16(try r.u8()) << 8
        guard version >= 1 && version <= Document.formatVersion else { throw r.fail("unsupported version \(version)") }
        r.version = version
        let stringCount = try r.uint(max: limits.maxStrings)
        r.strings.reserveCapacity(min(stringCount, r.bytes.count))
        for _ in 0..<stringCount {
            let len = try r.uint(max: min(r.bytes.count, LoomRuntimeLimits.stringBytes))
            guard len <= r.bytes.count - r.pos else { throw r.fail("string past end") }
            let slice = r.bytes[r.pos..<r.pos + len]
            let s: String
            if Reader.isASCII(r.bytes, r.pos, r.pos + len) {
                s = String(decoding: slice, as: UTF8.self)
            } else if slice.starts(with: [0xEF, 0xBB, 0xBF]) {
                guard let f = String(bytes: slice, encoding: .utf8) else { throw r.fail("bad utf8") }
                s = f
            } else {
                s = String(decoding: slice, as: UTF8.self)
                guard s.utf8.elementsEqual(slice) else { throw r.fail("bad utf8") }
            }
            r.pos += len
            r.strings.append(s)
        }
        return BinaryPrefix(reader: r)
    }

    public init(binaryPrefix: BinaryPrefix) throws {
        var r = binaryPrefix.reader
        let version = r.version
        let limits = r.limits
        if version >= 6 { try r.shapeTable() }
        let title = try r.string()
        let stateCount = try r.uint(max: 4096)
        var state: [StateSlot] = []
        state.reserveCapacity(min(stateCount, r.bytes.count - r.pos))
        for _ in 0..<stateCount { state.append(StateSlot(name: try r.string(), initial: try r.value())) }
        var functions: [String] = []
        if version >= 2 {
            let functionCount = try r.uint(max: 1024)
            for _ in 0..<functionCount {
                let name = try r.string()
                guard Self.validName(name, limit: 128, dot: true) else { throw r.fail("bad function name") }
                functions.append(name)
            }
        }

        let exprCount = try r.uint(max: limits.maxExprs)
        var rawExprs: [[Instr]] = []
        rawExprs.reserveCapacity(min(exprCount, r.bytes.count))
        for _ in 0..<exprCount {
            let n = try r.uint(max: 4096)
            try r.chargeInstructions(n)
            var code: [Instr] = []
            code.reserveCapacity(min(n, r.bytes.count - r.pos))
            for _ in 0..<n { code.append(try Self.decodeInstr(&r, stateCount: stateCount, functionCount: functions.count, exprCount: exprCount)) }
            for (pc, instruction) in code.enumerated() {
                switch instruction {
                case let .jump(target), let .jumpIfFalse(target):
                    guard Int(target) > pc, Int(target) <= code.count else { throw r.fail("bad jump target") }
                default: break
                }
            }
            rawExprs.append(code)
        }
        let exprs = rawExprs.map { Expr(code: $0) }

        let actionCount = try r.uint(max: limits.maxExprs)
        var actions: [Action] = []
        actions.reserveCapacity(min(actionCount, r.bytes.count - r.pos))
        for _ in 0..<actionCount {
            var sawV7 = false
            let ops = try Self.decodeOps(&r, stateCount: stateCount, exprCount: exprCount, functionCount: functions.count, actionCount: actionCount, version: version, depth: 0, sawV7: &sawV7)
            actions.append(Action(ops: ops, exclusive: false, usesV7: sawV7))
        }

        let nodeCount = try r.uint(max: limits.maxNodes)
        var nodes: [Node] = []
        var propertyLists = PropListPool(nodes: min(nodeCount, r.bytes.count - r.pos))
        var recentLists = RecentPropLists()
        var matchesUntilCaching = nodeCount >= RecentPropLists.minimumNodes ? RecentPropLists.minimumMatches : -1
        nodes.reserveCapacity(min(nodeCount, r.bytes.count))
        for _ in 0..<nodeCount {
            guard let kind = NodeKind(rawValue: try r.u8()) else { throw r.fail("bad node kind") }
            let locals = try r.u8()
            let propsStart = r.pos
            let pc = try r.uint(max: 64)
            let bucket = pc > 0 && matchesUntilCaching == 0 ? recentLists.bucket(in: r, start: propsStart) : nil
            let props: [Prop]
            if let bucket, let cached = recentLists.read(&r, start: propsStart, bucket: bucket) {
                props = cached
            } else {
                let remainingValues = r.remainingValues
                var decoded: [Prop] = []
                decoded.reserveCapacity(pc)
                for _ in 0..<pc {
                    guard let key = PropKey(rawValue: try r.u8()) else { throw r.fail("bad prop key") }
                    let value: PropValue
                    switch try r.u8() {
                    case 0: value = .constant(try r.value())
                    case 1: value = .expr(try r.index32(below: exprCount))
                    case 2: value = .binding(try r.index32(below: stateCount))
                    case 3: value = .action(try r.index32(below: actionCount))
                    default: throw r.fail("bad prop tag")
                    }
                    decoded.append(Prop(key, value))
                }
                if pc != 0, propertyLists.share(r.bytes, from: propsStart, to: r.pos, &decoded), matchesUntilCaching > 0 {
                    matchesUntilCaching -= 1
                }
                if let bucket {
                    recentLists.remember(decoded, start: propsStart, length: r.pos - propsStart,
                                         constantValues: remainingValues - r.remainingValues, bucket: bucket)
                }
                props = decoded
            }
            let cc = try r.uint(max: nodeCount)
            var children = NodeChildren()
            if cc > 0 {
                let first = try r.index32(below: nodeCount)
                var n = 1
                var next = first
                while n < cc {
                    let c = try r.index32(below: nodeCount)
                    next &+= 1
                    if c != next || n >= Int(UInt16.max) {
                        var list: [Int32] = []
                        list.reserveCapacity(min(cc, r.bytes.count - r.pos + n + 1))
                        for k in 0..<Int32(n) { list.append(first + k) }
                        list.append(c)
                        n += 1
                        while n < cc {
                            list.append(try r.index32(below: nodeCount))
                            n += 1
                        }
                        children = NodeChildren(list)
                        break
                    }
                    n += 1
                }
                if children.isEmpty { children = NodeChildren(run: first, count: n) }
            }
            nodes.append(Node(kind: kind, props: props, children: children, locals: locals))
        }
        let root = try r.index32(below: max(nodeCount, 1))
        var handlers: [Handler] = []
        if version >= 3 {
            let handlerCount = try r.uint(max: 256)
            for _ in 0..<handlerCount {
                let name = try r.string()
                guard Self.validName(name, limit: 64, dot: false) else { throw r.fail("bad handler name") }
                let parameters = try r.uint(max: 16)
                handlers.append(Handler(name: name, parameters: parameters, action: try r.index32(below: actionCount)))
            }
        }
        var sources: [Source] = []
        var meta = LoomRecord()
        if version >= 4 {
            let sourceCount = try r.uint(max: 64)
            for _ in 0..<sourceCount {
                let slot = try r.index32(below: stateCount)
                let function = try r.index32(below: functions.count)
                let n = try r.uint(max: 16)
                var args: [Int32] = []
                for _ in 0..<n { args.append(try r.index32(below: exprCount)) }
                sources.append(Source(slot: slot, function: function, args: args))
            }
            guard case let .record(m) = try r.value() else { throw r.fail("bad meta") }
            guard m.count <= 64 else { throw r.fail("too much meta") }
            meta = m
        }
        var vectors: [LoomVector] = []
        if version >= 5 {
            let vectorCount = try r.uint(max: 4096)
            var nodesLeft = limits.vectors.maxNodes
            var pointsLeft = limits.vectors.maxPoints
            for _ in 0..<vectorCount {
                let v = try LoomVector.decode(&r)
                nodesLeft -= v.content.nodes.count + v.content.clipNodes.count
                pointsLeft -= v.content.pointCount
                guard nodesLeft >= 0, pointsLeft >= 0 else { throw r.fail("vectors over limit") }
                vectors.append(v)
            }
        }
        if version >= 7, r.pos < r.bytes.count {
            let exclusiveCount = try r.uint(max: actionCount)
            for _ in 0..<exclusiveCount {
                let idx = Int(try r.index32(below: actionCount))
                actions[idx] = Action(ops: actions[idx].ops, exclusive: true, usesV7: true)
            }
        }
        guard nodeCount > 0 else { throw r.fail("no nodes") }
        guard r.pos == r.bytes.count else { throw r.fail("trailing bytes") }
        try Self.validateTree(nodes, root: root, maxDepth: limits.maxDepth)
        self.init(title: title, state: state, exprs: exprs, actions: actions, nodes: nodes, root: root, functions: functions, handlers: handlers, sources: sources, meta: meta, vectors: vectors)
    }

    static func validName(_ name: String, limit: Int, dot: Bool) -> Bool {
        var ascii = true, dotted = false, n = 0
        for b in name.utf8 {
            n += 1
            if b >= 0x80 { ascii = false; break }
            switch b {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"): continue
            case UInt8(ascii: ".") where dot: dotted = true
            default: return false
            }
        }
        if ascii { return n > 0 && n <= limit && (!dot || dotted) }
        guard !name.isEmpty, name.count <= limit, !dot || name.contains(".") else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || (dot && $0 == ".") }
    }

    static func validateTree(_ nodes: [Node], root: Int32, maxDepth: Int) throws {
        var seen = [Bool](repeating: false, count: nodes.count)
        var stack: [(node: Int32, depth: Int)] = [(root, 0)]
        seen[Int(root)] = true
        while let (n, depth) = stack.popLast() {
            for c in nodes[Int(n)].children {
                guard !seen[Int(c)] else { throw DecodeError(message: "node graph is not a tree", offset: Int(c)) }
                guard depth + 1 <= maxDepth else { throw DecodeError(message: "tree too deep", offset: Int(c)) }
                seen[Int(c)] = true
                stack.append((c, depth + 1))
            }
        }
    }

    static func decodeInstr(_ r: inout Reader, stateCount: Int, functionCount: Int, exprCount: Int) throws -> Instr {
        switch try r.u8() {
        case 0: return .push(try r.value())
        case 1: return .slot(try r.index32(below: stateCount))
        case 2: return .local(Int32(try r.uint(max: 255)))
        case 3: return .field(try r.string())
        case 4: return .index
        case 5:
            guard let op = UnaryOp(rawValue: try r.u8()) else { throw r.fail("bad unary") }
            return .unary(op)
        case 6:
            guard let op = BinaryOp(rawValue: try r.u8()) else { throw r.fail("bad binary") }
            return .binary(op)
        case 7: return .jump(Int32(try r.uint(max: 4096)))
        case 8: return .jumpIfFalse(Int32(try r.uint(max: 4096)))
        case 9:
            guard let fn = Builtin(rawValue: try r.u8()), r.version >= 7 || !fn.requiresVersion7,
                  r.version >= 8 || !fn.requiresVersion8 else { throw r.fail("bad builtin") }
            return .call(fn, try r.u8())
        case 10: return .concat(UInt16(try r.uint(max: 4096)))
        case 11: return .makeList(UInt16(try r.uint(max: 4096)))
        case 12:
            let n = try r.uint(max: 256)
            var keys: [String] = []
            for _ in 0..<n { keys.append(try r.string()) }
            return .makeRecord(r.literal(keys))
        case 13:
            let index = try r.index32(below: functionCount)
            let argc = try r.u8()
            guard argc <= 16 else { throw r.fail("too many arguments") }
            return .host(index, argc)
        case 14:
            let f = try r.index32(below: exprCount)
            let argc = try r.u8()
            guard argc <= 64 else { throw r.fail("too many arguments") }
            return .apply(f, argc)
        case 15:
            guard let op = EachOp(rawValue: try r.u8()), r.version >= 7 || op != .groupBy else { throw r.fail("bad each op") }
            return .each(op, try r.index32(below: exprCount), try r.u8())
        case 16 where r.version >= 8:
            let n = try r.u8()
            guard n <= 64 else { throw r.fail("frame too large") }
            return .frame(n)
        case 17 where r.version >= 8:
            let l = try r.u8()
            guard l < 64 else { throw r.fail("bad store") }
            return .store(l)
        default: throw r.fail("bad instr")
        }
    }

    static func decodeOps(_ r: inout Reader, stateCount: Int, exprCount: Int, functionCount: Int, actionCount: Int, version: UInt16, depth: Int, sawV7: inout Bool) throws -> [ActionOp] {
        guard depth < 16 else { throw r.fail("actions too deep") }
        let n = try r.uint(max: 1024)
        try r.chargeInstructions(n)
        var ops: [ActionOp] = []
        ops.reserveCapacity(min(n, r.bytes.count - r.pos))
        for _ in 0..<n {
            switch try r.u8() {
            case 0: ops.append(.set(slot: try r.index32(below: stateCount), expr: try r.index32(below: exprCount)))
            case 1: ops.append(.append(slot: try r.index32(below: stateCount), expr: try r.index32(below: exprCount)))
            case 2: ops.append(.remove(slot: try r.index32(below: stateCount), index: try r.index32(below: exprCount)))
            case 3: ops.append(.toggle(slot: try r.index32(below: stateCount)))
            case 4:
                let name = try r.string()
                let c = try r.uint(max: 64)
                var args: [Int32] = []
                for _ in 0..<c { args.append(try r.index32(below: exprCount)) }
                ops.append(.emit(name: name, args: args))
            case 5:
                ops.append(.setField(slot: try r.index32(below: stateCount), index: try r.index32(below: exprCount), field: try r.string(), expr: try r.index32(below: exprCount)))
            case 6:
                let d = Int32(try r.uint(max: 60_000))
                ops.append(.animate(duration: d, ops: try decodeOps(&r, stateCount: stateCount, exprCount: exprCount, functionCount: functionCount, actionCount: actionCount, version: version, depth: depth + 1, sawV7: &sawV7)))
            case 7:
                let c = try r.index32(below: exprCount)
                let t = try decodeOps(&r, stateCount: stateCount, exprCount: exprCount, functionCount: functionCount, actionCount: actionCount, version: version, depth: depth + 1, sawV7: &sawV7)
                let o = try decodeOps(&r, stateCount: stateCount, exprCount: exprCount, functionCount: functionCount, actionCount: actionCount, version: version, depth: depth + 1, sawV7: &sawV7)
                ops.append(.ifElse(cond: c, then: t, otherwise: o))
            case 8:
                let f = try r.index32(below: functionCount)
                let n = try r.uint(max: 16)
                var args: [Int32] = []
                for _ in 0..<n { args.append(try r.index32(below: exprCount)) }
                ops.append(.host(function: f, args: args))
            case 9: ops.append(.bind(expr: try r.index32(below: exprCount)))
            case 10: ops.append(.setLocal(index: Int32(try r.uint(max: 255)), expr: try r.index32(below: exprCount)))
            case 11: ops.append(.setIndex(slot: try r.index32(below: stateCount), index: try r.index32(below: exprCount), expr: try r.index32(below: exprCount)))
            case 12 where r.version >= 7:
                guard let kind = LoomTimerKind(rawValue: try r.u8()) else { throw r.fail("bad timer kind") }
                let delay = try r.index32(below: exprCount)
                let key = try r.uint(max: exprCount)
                guard (key > 0) == (kind == .debounce || kind == .throttle) else { throw r.fail("bad timer key") }
                let target: LoomTimerTarget
                switch try r.u8() {
                case 0: target = .discard
                case 1: target = .bind
                case 2: target = .local(Int32(try r.uint(max: 255)))
                case 3: target = .state(try r.index32(below: stateCount))
                default: throw r.fail("bad timer target")
                }
                let inner = try decodeOps(&r, stateCount: stateCount, exprCount: exprCount, functionCount: functionCount, actionCount: actionCount, version: version, depth: depth + 1, sawV7: &sawV7)
                ops.append(.timer(kind: kind, key: key == 0 ? nil : Int32(key - 1), delay: delay, target: target, ops: inner))
            case 13 where r.version >= 7:
                ops.append(.cancelTimer(expr: try r.index32(below: exprCount)))
            case 14:
                guard version >= 7 else { throw r.fail("bad action op") }
                sawV7 = true
                let f = try r.index32(below: functionCount)
                let argc = try r.uint(max: 16)
                var args: [Int32] = []
                args.reserveCapacity(argc)
                for _ in 0..<argc { args.append(try r.index32(below: exprCount)) }
                let rawTimeout = try r.uint(max: exprCount)
                let timeout: Int32 = rawTimeout == 0 ? -1 : Int32(rawTimeout - 1)
                let rawResult = try r.uint(max: LoomRuntimeLimits.actionLocals)
                let resultLocal: Int32 = rawResult == 0 ? -1 : Int32(rawResult - 1)
                let rawResume = try r.uint(max: actionCount)
                let resume: Int32 = rawResume == 0 ? -1 : Int32(rawResume - 1)
                let rawCatch = try r.uint(max: LoomRuntimeLimits.actionLocals)
                let catchLocal: Int32 = rawCatch == 0 ? -1 : Int32(rawCatch - 1)
                let rawError = try r.uint(max: actionCount)
                let onError: Int32 = rawError == 0 ? -1 : Int32(rawError - 1)
                ops.append(.awaitHost(function: f, args: args, timeout: timeout, resultLocal: resultLocal, resume: resume, catchLocal: catchLocal, onError: onError))
            case 15:
                guard version >= 7 else { throw r.fail("bad action op") }
                sawV7 = true
                ops.append(.jump(action: try r.index32(below: actionCount)))
            case 16 where version >= 8:
                let mode = try r.u8()
                let count = try r.uint(max: 8)
                guard mode <= 1, count >= 2 else { throw r.fail("bad await group") }
                sawV7 = true
                var branches: [LoomAwaitBranch] = []
                for _ in 0..<count {
                    let function = try r.index32(below: functionCount)
                    let argc = try r.uint(max: 16)
                    var args: [Int32] = []
                    for _ in 0..<argc { args.append(try r.index32(below: exprCount)) }
                    branches.append(LoomAwaitBranch(function: function, args: args))
                }
                let timeout = Int32(try r.uint(max: exprCount)) - 1
                let result = Int32(try r.uint(max: LoomRuntimeLimits.actionLocals)) - 1
                let resume = Int32(try r.uint(max: actionCount)) - 1
                let errorLocal = Int32(try r.uint(max: LoomRuntimeLimits.actionLocals)) - 1
                let onError = Int32(try r.uint(max: actionCount)) - 1
                ops.append(.awaitGroup(race: mode == 1, branches: branches, timeout: timeout, resultLocal: result, resume: resume, catchLocal: errorLocal, onError: onError))
            default: throw r.fail("bad action op")
            }
        }
        return ops
    }
}
