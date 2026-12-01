import Foundation

protocol FastTreeContext {
    var environment: LoomEnvironment? { get }
}

struct PureTreeContext: FastTreeContext {
    var environment: LoomEnvironment? { nil }
}

struct HostTreeContext: FastTreeContext {
    let environment: LoomEnvironment?
}

final class FastTree {
    enum Node {
        case operand(Operand)
        case field(Int32, LoomFieldSite)
        case unary(UnaryOp, Int32)
        case binary(BinaryOp, Int32, Int32)
        case ternary(Int32, Int32, Int32)
        case concat(Int32, Int32)
        case call(Builtin, Int32, Int32)
        case host(Int32, Int32, Int32)
    }

    enum Scalar {
        case null
        case bool(Bool)
        case int(Int)
        case double(Double)
        case other

        @inline(__always)
        init(_ v: Value) {
            switch v {
            case .null: self = .null
            case let .bool(b): self = .bool(b)
            case let .int(i): self = .int(i)
            case let .double(d): self = .double(d)
            default: self = .other
            }
        }

        @inline(__always)
        var value: Value {
            switch self {
            case .null, .other: return .null
            case let .bool(b): return .bool(b)
            case let .int(i): return .int(i)
            case let .double(d): return .double(d)
            }
        }

        @inline(__always)
        var isTruthy: Bool {
            switch self {
            case .null, .other: return false
            case let .bool(b): return b
            case let .int(i): return i != 0
            case let .double(d): return d != 0
            }
        }
    }

    struct ScalarNode {
        static let constant: UInt8 = 0, slot: UInt8 = 1, local: UInt8 = 2, field: UInt8 = 3, unary: UInt8 = 4, binary: UInt8 = 5, ternary: UInt8 = 6, slotField: UInt8 = 7
        var kind: UInt8 = 0
        var tag: UInt8 = 0
        var unary: UnaryOp = .not
        var binary: BinaryOp = .add
        var a: Int32 = 0
        var b: Int32 = 0
        var c: Int32 = 0
        var bits: UInt64 = 0

        var scalar: Scalar {
            switch tag {
            case 0: return .null
            case 1: return .bool(bits != 0)
            case 2: return .int(Int(bitPattern: UInt(bits)))
            case 3: return .double(Double(bitPattern: bits))
            default: return .other
            }
        }

        init() {}

        init(_ v: Scalar) {
            switch v {
            case .null: tag = 0
            case let .bool(x): tag = 1; bits = x ? 1 : 0
            case let .int(x): tag = 2; bits = UInt64(UInt(bitPattern: x))
            case let .double(x): tag = 3; bits = x.bitPattern
            case .other: tag = 4
            }
        }
    }

    enum ScalarCode: UInt8 {
        case constant, slot, local, field, slotField, unary, binary, branch, take, takeQuiet, jump
    }

    struct ScalarOp {
        var op: ScalarCode = .constant
        var unary: UnaryOp = .not
        var binary: BinaryOp = .add
        var dst: UInt8 = 0
        var a: UInt8 = 0
        var b: UInt8 = 0
        var tag: UInt8 = 0
        var target: UInt16 = 0
        var index: Int32 = 0
        var bits: UInt64 = 0

        @inline(__always)
        var constant: Scalar {
            switch tag {
            case 0: return .null
            case 1: return .bool(bits != 0)
            case 2: return .int(Int(bitPattern: UInt(bits)))
            case 3: return .double(Double(bitPattern: bits))
            default: return .other
            }
        }
    }

    static let maxNodes = 64

    private let nodes: [Node]
    private let kids: [Int32]
    private let registers: Int
    private let program: [ScalarOp]
    private let programSteps: Int
    private let fields: [LoomFieldSite]
    private let root: Int32
    let usesEnvironment: Bool

    private init(nodes: [Node], kids: [Int32], scalars: [ScalarNode], fields: [LoomFieldSite], root: Int32, usesEnvironment: Bool) {
        self.nodes = nodes
        self.kids = kids
        registers = scalars.count
        (program, programSteps) = !scalars.isEmpty && scalars.count <= 255 ? FastTree.program(scalars, root) : ([], 0)
        self.fields = fields
        self.root = root
        self.usesEnvironment = usesEnvironment
    }

    static func build(_ code: [Instr]) -> FastTree? {
        guard code.count >= 2, code.count <= maxNodes * 2 else { return nil }
        var nodes: [Node] = []
        var kids: [Int32] = []
        func add(_ n: Node) -> Int32 {
            nodes.append(n)
            return Int32(nodes.count - 1)
        }
        func take(_ n: Int, _ stack: inout [Int32]) -> Int32? {
            guard n <= stack.count else { return nil }
            let first = Int32(kids.count)
            kids.append(contentsOf: stack.suffix(n))
            stack.removeLast(n)
            return first
        }
        func parse(_ start: Int, _ end: Int, _ depth: Int) -> Int32? {
            guard depth < 16 else { return nil }
            var stack: [Int32] = []
            var pc = start
            while pc < end {
                switch code[pc] {
                case let .push(v):
                    stack.append(add(.operand(.constant(v))))
                case let .slot(s):
                    if pc + 1 < end, case let .field(f) = code[pc + 1] {
                        stack.append(add(.operand(.slotField(Int(s), f))))
                        pc += 1
                    } else {
                        stack.append(add(.operand(.slot(Int(s)))))
                    }
                case let .local(l):
                    if pc + 1 < end, case let .field(f) = code[pc + 1] {
                        stack.append(add(.operand(.localField(Int(l), f))))
                        pc += 1
                    } else {
                        stack.append(add(.operand(.local(Int(l)))))
                    }
                case let .field(f):
                    guard let base = stack.popLast() else { return nil }
                    stack.append(add(.field(base, f)))
                case let .unary(op):
                    guard let a = stack.popLast() else { return nil }
                    stack.append(add(.unary(op, a)))
                case let .binary(op):
                    guard stack.count >= 2 else { return nil }
                    let b = stack.removeLast(), a = stack.removeLast()
                    stack.append(add(.binary(op, a, b)))
                case let .jumpIfFalse(target):
                    let t = Int(target)
                    guard let c = stack.popLast(), t > pc + 1, t <= end, case let .jump(to) = code[t - 1] else { return nil }
                    let e = Int(to)
                    guard e >= t, e <= end, let a = parse(pc + 1, t - 1, depth + 1), let b = parse(t, e, depth + 1) else { return nil }
                    stack.append(add(.ternary(c, a, b)))
                    pc = e
                    continue
                case let .concat(n):
                    guard let first = take(Int(n), &stack) else { return nil }
                    stack.append(add(.concat(first, Int32(n))))
                case let .call(fn, n):
                    guard let first = take(Int(n), &stack) else { return nil }
                    stack.append(add(.call(fn, first, Int32(n))))
                case let .host(index, n):
                    guard let first = take(Int(n), &stack) else { return nil }
                    stack.append(add(.host(index, first, Int32(n))))
                default:
                    return nil
                }
                guard nodes.count <= maxNodes else { return nil }
                pc += 1
            }
            return stack.count == 1 ? stack[0] : nil
        }
        guard let parsed = parse(0, code.count, 0) else { return nil }
        var fields: [LoomFieldSite] = []
        let scalars = scalarCode(nodes, parsed, &fields)
        let usesEnvironment = nodes.contains { if case .call = $0 { return true } else if case .host = $0 { return true } else { return false } }
        return FastTree(nodes: nodes, kids: kids, scalars: scalars, fields: scalars.isEmpty ? [] : fields, root: parsed, usesEnvironment: usesEnvironment)
    }

    private static func scalarCode(_ nodes: [Node], _ root: Int32, _ fields: inout [LoomFieldSite]) -> [ScalarNode] {
        var scalar = [Bool](repeating: false, count: nodes.count)
        var code = [ScalarNode](repeating: ScalarNode(), count: nodes.count)
        for i in 0..<nodes.count {
            var c = ScalarNode()
            switch nodes[i] {
            case let .operand(o):
                switch o {
                case let .constant(v):
                    c = ScalarNode(Scalar(v))
                    c.kind = ScalarNode.constant
                    if case .other = Scalar(v) { continue }
                case let .slot(x):
                    c.kind = ScalarNode.slot
                    c.a = Int32(truncatingIfNeeded: x)
                case let .local(x):
                    c.kind = ScalarNode.local
                    c.a = Int32(truncatingIfNeeded: x)
                case let .localField(x, f):
                    c.kind = ScalarNode.field
                    c.a = Int32(truncatingIfNeeded: x)
                    c.b = Int32(fields.count)
                    fields.append(f)
                case let .slotField(x, f):
                    c.kind = ScalarNode.slotField
                    c.a = Int32(truncatingIfNeeded: x)
                    c.b = Int32(fields.count)
                    fields.append(f)
                }
                scalar[i] = true
            case let .unary(op, a):
                scalar[i] = scalar[Int(a)]
                c.kind = ScalarNode.unary
                c.unary = op
                c.a = a
            case let .binary(op, a, b):
                scalar[i] = scalar[Int(a)] && scalar[Int(b)]
                c.kind = ScalarNode.binary
                c.binary = op
                c.a = a
                c.b = b
            case let .ternary(x, a, b):
                scalar[i] = scalar[Int(x)] && scalar[Int(a)] && scalar[Int(b)]
                c.kind = ScalarNode.ternary
                c.c = x
                c.a = a
                c.b = b
            default: break
            }
            code[i] = c
        }
        switch nodes[Int(root)] {
        case .unary, .binary, .ternary: return scalar[Int(root)] ? code : []
        default: return []
        }
    }

    private static func program(_ sc: [ScalarNode], _ root: Int32) -> ([ScalarOp], Int) {
        var code: [ScalarOp] = []
        var total = 0
        func emit(_ i: Int32) {
            let n = sc[Int(i)]
            var o = ScalarOp()
            o.dst = UInt8(i)
            switch n.kind {
            case ScalarNode.constant:
                o.op = .constant
                o.tag = n.tag
                o.bits = n.bits
                total += 1
            case ScalarNode.slot, ScalarNode.local:
                o.op = n.kind == ScalarNode.slot ? .slot : .local
                o.index = n.a
                total += 1
            case ScalarNode.field, ScalarNode.slotField:
                o.op = n.kind == ScalarNode.field ? .field : .slotField
                o.index = n.a
                o.target = UInt16(n.b)
                total += 2
            case ScalarNode.unary:
                emit(n.a)
                o.op = .unary
                o.unary = n.unary
                o.a = UInt8(n.a)
                total += 1
            case ScalarNode.binary:
                emit(n.a)
                emit(n.b)
                o.op = .binary
                o.binary = n.binary
                o.a = UInt8(n.a)
                o.b = UInt8(n.b)
                total += 1
            default:
                emit(n.c)
                var branch = ScalarOp()
                branch.op = .branch
                branch.a = UInt8(n.c)
                let at = code.count
                code.append(branch)
                total += 1
                emit(n.a)
                var take = ScalarOp()
                take.op = .take
                take.dst = UInt8(i)
                take.a = UInt8(n.a)
                code.append(take)
                total += 1
                var jump = ScalarOp()
                jump.op = .jump
                let end = code.count
                code.append(jump)
                code[at].target = UInt16(code.count)
                emit(n.b)
                o.op = .takeQuiet
                o.a = UInt8(n.b)
                code.append(o)
                code[end].target = UInt16(code.count)
                return
            }
            code.append(o)
        }
        emit(root)
        return (code, total)
    }

    @inline(never)
    private static func run(_ program: [ScalarOp], _ fields: [LoomFieldSite], _ registers: Int, _ result: Int, _ slots: [Value], _ locals: ValueBuffer, _ steps: inout Int) -> Scalar {
        do {
            var r = [Scalar](repeating: .null, count: Swift.max(registers, 1))
            var s = steps
            var pc = 0
            let end = program.count
            while pc >= 0 && pc < end {
                let o = program[pc]
                pc += 1
                switch o.op {
                case .constant:
                    s += 1
                    r[Int(o.dst)] = o.constant
                case .slot:
                    s += 1
                    let i = Int(o.index)
                    let v = i >= 0 && i < slots.count ? read(slots[i]) : .null
                    if case .other = v { return .other }
                    r[Int(o.dst)] = v
                case .local:
                    s += 1
                    let i = Int(o.index)
                    let v = locals.at(i).map(read) ?? .null
                    if case .other = v { return .other }
                    r[Int(o.dst)] = v
                case .field:
                    var t = 0
                    guard let v = field(fields[Int(o.target)], Int(o.index), locals, &t) else { return .other }
                    s += 2
                    if case .other = v { return .other }
                    r[Int(o.dst)] = v
                case .slotField:
                    var t = 0
                    guard let v = field(fields[Int(o.target)], Int(o.index), ValueBuffer(slots), &t) else { return .other }
                    s += 2
                    if case .other = v { return .other }
                    r[Int(o.dst)] = v
                case .unary:
                    s += 1
                    let v = r[Int(o.a)]
                    switch o.unary {
                    case .not: r[Int(o.dst)] = .bool(!v.isTruthy)
                    case .neg:
                        if case let .int(x) = v { r[Int(o.dst)] = .int(0 &- x) } else { r[Int(o.dst)] = .double(-(v.value.asDouble ?? 0)) }
                    }
                case .binary:
                    s += 1
                    let a = r[Int(o.a)], b = r[Int(o.b)]
                    let v: Scalar
                    if case let .int(x) = a, case let .int(y) = b, let q = integers(o.binary, x, y) { v = q } else { v = Scalar(VM.mixed(o.binary, a.value, b.value)) }
                    if case .other = v { return .other }
                    r[Int(o.dst)] = v
                case .branch:
                    s += 1
                    if !r[Int(o.a)].isTruthy { pc = Int(o.target) }
                case .take:
                    s += 1
                    r[Int(o.dst)] = r[Int(o.a)]
                case .takeQuiet:
                    r[Int(o.dst)] = r[Int(o.a)]
                case .jump:
                    pc = Int(o.target)
                }
            }
            steps = s
            return r[result]
        }
    }

    func eval(_ slots: [Value], _ locals: [Value], _ env: LoomEnvironment?, _ steps: inout Int) -> Value {
        eval(slots, ValueBuffer(locals), env, &steps)
    }

    func eval(_ slots: [Value], _ locals: ValueBuffer, _ env: LoomEnvironment?, _ steps: inout Int) -> Value {
        if !program.isEmpty && steps + programSteps <= VM.stepLimit {
            let v = FastTree.run(program, fields, registers, Int(root), slots, locals, &steps)
            if case .other = v {} else { return v.value }
        }
        return usesEnvironment ? FastTree.eval(nodes, kids, root, slots, locals, HostTreeContext(environment: env), &steps) ?? .null : FastTree.eval(nodes, kids, root, slots, locals, PureTreeContext(), &steps) ?? .null
    }

    @inline(__always)
    private static func step(_ steps: inout Int, _ by: Int = 1) -> Bool {
        steps += by
        return steps <= VM.stepLimit
    }

    private static func eval<C: FastTreeContext>(_ n: [Node], _ k: [Int32], _ i: Int32, _ slots: [Value], _ locals: ValueBuffer, _ env: C, _ steps: inout Int) -> Value? {
        switch n[Int(i)] {
        case let .operand(o):
            switch o {
            case let .constant(v):
                guard step(&steps) else { return nil }
                return v
            case let .slot(s):
                guard step(&steps) else { return nil }
                return s >= 0 && s < slots.count ? slots[s] : .null
            case let .local(l):
                guard step(&steps) else { return nil }
                return locals.at(l) ?? .null
            case let .localField(l, f):
                guard step(&steps, 2) else { return nil }
                guard let base = locals.at(l) else { return .null }
                if let v = f.read(value: base) { return v }
                switch base {
                case let .string(s):
                    steps += s.utf8.count >> 5
                    return VM.field(base, f.name)
                default: return VM.field(base, f.name)
                }
            case let .slotField(x, f):
                guard step(&steps, 2) else { return nil }
                guard x >= 0 && x < slots.count else { return .null }
                if let v = f.read(value: slots[x]) { return v }
                switch slots[x] {
                case let .string(s):
                    steps += s.utf8.count >> 5
                    return VM.field(slots[x], f.name)
                default: return VM.field(slots[x], f.name)
                }
            }
        case let .field(b, f):
            guard let base = eval(n, k, b, slots, locals, env, &steps), step(&steps) else { return nil }
            if case let .record(r) = base { return f.read(r) }
            if case let .string(s) = base { steps += s.utf8.count >> 5 }
            return VM.field(base, f.name)
        case let .unary(op, a):
            guard let v = eval(n, k, a, slots, locals, env, &steps), step(&steps) else { return nil }
            switch op {
            case .not: return .bool(!v.isTruthy)
            case .neg:
                if case let .int(x) = v { return .int(0 &- x) }
                return .double(-(v.asDouble ?? 0))
            }
        case let .binary(op, x, y):
            guard let a = eval(n, k, x, slots, locals, env, &steps), let b = eval(n, k, y, slots, locals, env, &steps), step(&steps) else { return nil }
            steps += VM.binaryCost(op, a, b)
            return VM.binary(op, a, b)
        case let .ternary(c, x, y):
            guard let cond = eval(n, k, c, slots, locals, env, &steps), step(&steps) else { return nil }
            if cond.isTruthy {
                guard let v = eval(n, k, x, slots, locals, env, &steps), step(&steps) else { return nil }
                return v
            }
            return eval(n, k, y, slots, locals, env, &steps)
        case let .concat(first, count):
            var s = ""
            var fits = true
            var j = Int(first)
            let end = j + Int(count)
            while j < end {
                guard let v = eval(n, k, k[j], slots, locals, env, &steps) else { return nil }
                j += 1
                guard fits else { continue }
                let t = v.text
                fits = s.utf8.count + t.utf8.count <= VM.stringLimit
                if fits { s += t }
            }
            guard step(&steps) else { return nil }
            steps += s.utf8.count >> 5
            return fits ? .string(s) : .null
        case let .call(fn, first, count):
            return call(n, k, fn, first, count, slots, locals, env, &steps)
        case let .host(index, first, count):
            return host(n, k, index, first, count, slots, locals, env, &steps)
        }
    }

    @inline(__always)
    private static func read(_ v: Value) -> Scalar {
        switch v {
        case .null: return .null
        case let .bool(b): return .bool(b)
        case let .int(i): return .int(i)
        case let .double(d): return .double(d)
        default: return .other
        }
    }

    @inline(never)
    private static func field(_ site: LoomFieldSite, _ l: Int, _ locals: ValueBuffer, _ steps: inout Int) -> Scalar? {
        guard step(&steps, 2) else { return nil }
        guard let base = locals.at(l) else { return .null }
        guard let v = site.read(value: base) else { return .other }
        return Scalar(v)
    }

    @inline(__always)
    private static func integers(_ op: BinaryOp, _ x: Int, _ y: Int) -> Scalar? {
        switch op {
        case .add:
            let (r, o) = x.addingReportingOverflow(y)
            return o ? nil : .int(r)
        case .sub:
            let (r, o) = x.subtractingReportingOverflow(y)
            return o ? nil : .int(r)
        case .mul:
            let (r, o) = x.multipliedReportingOverflow(by: y)
            return o ? nil : .int(r)
        case .mod:
            return y == 0 || (x == .min && y == -1) ? .null : .int(x % y)
        case .eq: return .bool(x == y)
        case .ne: return .bool(x != y)
        case .lt: return .bool(Double(x) < Double(y))
        case .le: return .bool(Double(x) <= Double(y))
        case .gt: return .bool(Double(x) > Double(y))
        case .ge: return .bool(Double(x) >= Double(y))
        case .and: return .int(x != 0 ? y : x)
        case .or: return .int(x != 0 ? x : y)
        case .coalesce: return .int(x)
        case .div: return nil
        }
    }

    @inline(never)
    private static func call<C: FastTreeContext>(_ n: [Node], _ k: [Int32], _ fn: Builtin, _ first: Int32, _ count: Int32, _ slots: [Value], _ locals: ValueBuffer, _ env: C, _ steps: inout Int) -> Value? {
        let c = Int(count)
        var values: [Value] = []
        values.reserveCapacity(c)
        var j = 0
        while j < c {
            guard let v = eval(n, k, k[Int(first) + j], slots, locals, env, &steps) else { return nil }
            values.append(v)
            j += 1
        }
        guard step(&steps) else { return nil }
        let args = ValueBuffer(values)
        steps += VM.cost(fn, args)
        return steps > VM.stepLimit ? nil : VM.call(fn, args, env.environment)
    }

    @inline(never)
    private static func host<C: FastTreeContext>(_ n: [Node], _ k: [Int32], _ index: Int32, _ first: Int32, _ count: Int32, _ slots: [Value], _ locals: ValueBuffer, _ env: C, _ steps: inout Int) -> Value? {
        var args: [Value] = []
        args.reserveCapacity(Int(count))
        var j = Int(first)
        let end = j + Int(count)
        while j < end {
            guard let v = eval(n, k, k[j], slots, locals, env, &steps) else { return nil }
            args.append(v)
            j += 1
        }
        guard step(&steps) else { return nil }
        return env.environment?.host(index, args) ?? .null
    }
}
