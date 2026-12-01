import XCTest
@testable import LoomCore

final class VMSafetyTests: XCTestCase {
    private func run(_ code: [Instr], locals: [Value] = [.int(1)], program: [Expr] = []) -> Value {
        VM.eval(Expr(code: code), slots: [.int(5)], locals: locals, env: nil, program: program)
    }

    func testUnbalancedStackUnderflowYieldsNull() {
        XCTAssertEqual(run([.binary(.add)]), .null)
        XCTAssertEqual(run([.index, .index, .index]), .null)
        XCTAssertEqual(run([.call(.count, 200)]), .int(0))
        XCTAssertEqual(run([.makeList(60_000)]), .list([]))
        XCTAssertEqual(run([.concat(60_000)]), .string(""))
        if case .record = run([.makeRecord(["a", "b", "c"])]) {} else { XCTFail("record expected") }
        XCTAssertEqual(run([.host(0, 250)]), .null)
        XCTAssertEqual(run([.field("x"), .jumpIfFalse(0)]), .null)
    }

    func testOutOfRangeOperandsYieldNull() {
        XCTAssertEqual(run([.local(-1)]), .null)
        XCTAssertEqual(run([.local(Int32.min)]), .null)
        XCTAssertEqual(run([.local(Int32.max)]), .null)
        XCTAssertEqual(run([.slot(-1)]), .null)
        XCTAssertEqual(run([.slot(Int32.max)]), .null)
        XCTAssertEqual(run([.localField(-1, LoomFieldSite.make("x"))]), .null)
        XCTAssertEqual(run([.localIndex(-7, 3)]), .null)
        XCTAssertEqual(run([.push(.int(1)), .jump(-5)]), .int(1))
        XCTAssertEqual(run([.push(.int(1)), .jump(Int32.max)]), .int(1))
        XCTAssertEqual(run([.apply(-1, 3)]), .null)
        XCTAssertEqual(run([.apply(Int32.max, 0)]), .null)
        XCTAssertEqual(run([.push(.list([.int(1)])), .each(.map, -1, 0)]), .null)
    }

    func testFrameStoresStayInsideTheFrame() {
        XCTAssertEqual(run([.frame(1), .push(.int(9)), .store(200), .local(0)]), .int(1))
        XCTAssertEqual(run([.frame(2), .push(.int(9)), .store(1), .local(1)]), .int(9))
        let callee = Expr(code: [.frame(1), .push(.int(3)), .store(255), .push(.int(4)), .store(0), .local(0), .local(100), .binary(.add)])
        _ = run([.apply(0, 0)], program: [callee])
        let deep = Expr(code: [.apply(0, 255)])
        XCTAssertEqual(run([.apply(0, 0)], program: [deep]), .null)
    }

    func testStackLimitAndRecursionStayBounded() {
        let pushes = [Instr](repeating: .push(.int(1)), count: VM.stackLimit + 10)
        XCTAssertEqual(run(pushes), .null)
        let loop = Expr(code: [.apply(0, 0), .apply(0, 0)])
        _ = run([.apply(0, 0)], program: [loop])
        XCTAssertEqual(run([.jump(0)]), .null)
    }

    func testRandomBytecodeNeverEscapesTheStack() {
        var rng = SystemRandomNumberGenerator()
        let sites = [LoomFieldSite.make("a"), LoomFieldSite.make("b")]
        func instr() -> Instr {
            let n = Int32.random(in: -4...8, using: &rng)
            switch Int.random(in: 0..<20, using: &rng) {
            case 0: return .push(.int(Int(n)))
            case 1: return .slot(n)
            case 2: return .local(n)
            case 3: return .field(sites[Int.random(in: 0..<2, using: &rng)])
            case 4: return .index
            case 5: return .unary(.neg)
            case 6: return .binary(.add)
            case 7: return .jump(n)
            case 8: return .jumpIfFalse(n)
            case 9: return .call(.count, UInt8.random(in: 0...255, using: &rng))
            case 10: return .concat(UInt16.random(in: 0...300, using: &rng))
            case 11: return .makeList(UInt16.random(in: 0...300, using: &rng))
            case 12: return .makeRecord(["a", "b"])
            case 13: return .host(n, UInt8.random(in: 0...255, using: &rng))
            case 14: return .apply(n, UInt8.random(in: 0...255, using: &rng))
            case 15: return .each(.map, n, UInt8.random(in: 0...255, using: &rng))
            case 16: return .frame(UInt8.random(in: 0...255, using: &rng))
            case 17: return .store(UInt8.random(in: 0...255, using: &rng))
            case 18: return .localField(n, sites[0])
            default: return .localIndex(n, n)
            }
        }
        for _ in 0..<400 {
            let program = (0..<3).map { _ in Expr(code: (0..<Int.random(in: 0...12, using: &rng)).map { _ in instr() }) }
            let code = (0..<Int.random(in: 1...16, using: &rng)).map { _ in instr() }
            _ = run(code, locals: [.int(1), .record(["a": .int(2)]), .list([.int(3)])], program: program)
            _ = VM.eval(Expr(code: code).fusing(), slots: [], locals: [], env: nil, program: program)
        }
    }

    private static let fuzzSites = [LoomFieldSite.make("a"), LoomFieldSite.make("b"), LoomFieldSite.make("x")]
    private static let fuzzLiteral = LoomRecordLiteral(["a", "b"])
    private static let fuzzValues: [Value] = [.null, .bool(true), .int(3), .int(-2), .int(Int.max), .double(2.5), .double(.nan), .string("s"),
                                              .list([.int(1), .double(2), .record(["a": .int(1), "b": .double(2)])]),
                                              .record(["a": .int(2), "b": .list([.int(1)])]), .list([])]

    private func randomInstr(_ rng: inout SystemRandomNumberGenerator) -> Instr {
        let n = Int32.random(in: -3...6, using: &rng)
        let sites = VMSafetyTests.fuzzSites
        let ops: [BinaryOp] = [.add, .sub, .mul, .div, .mod, .lt, .le, .gt, .ge, .eq, .ne, .and, .or, .coalesce]
        let builtins: [Builtin] = [.range, .count, .min, .max, .abs, .sqrt, .floor, .str, .sin, .pow, .atan2]
        let each: [EachOp] = [.map, .filter, .any, .all, .count, .sum, .reduce, .find, .findIndex, .minBy, .maxBy]
        switch Int.random(in: 0..<22, using: &rng) {
        case 0: return .push(VMSafetyTests.fuzzValues.randomElement(using: &rng) ?? .null)
        case 1: return .slot(n)
        case 2, 3: return .local(n)
        case 4: return .field(sites.randomElement(using: &rng) ?? sites[0])
        case 5: return .index
        case 6: return .unary(Bool.random(using: &rng) ? .neg : .not)
        case 7, 8: return .binary(ops.randomElement(using: &rng) ?? .add)
        case 9: return .jump(n)
        case 10: return .jumpIfFalse(n)
        case 11: return .call(builtins.randomElement(using: &rng) ?? .count, UInt8.random(in: 0...3, using: &rng))
        case 12: return .concat(UInt16.random(in: 0...4, using: &rng))
        case 13: return .makeList(UInt16.random(in: 0...4, using: &rng))
        case 14: return .makeRecord(VMSafetyTests.fuzzLiteral)
        case 15: return .host(n, UInt8.random(in: 0...3, using: &rng))
        case 16: return .apply(n, UInt8.random(in: 0...4, using: &rng))
        case 17: return .each(each.randomElement(using: &rng) ?? .map, n, UInt8.random(in: 0...4, using: &rng))
        case 18: return .frame(UInt8.random(in: 0...6, using: &rng))
        case 19: return .store(UInt8.random(in: 0...6, using: &rng))
        case 20: return .localField(n, sites.randomElement(using: &rng) ?? sites[0])
        default: return .localIndex(n, Int32.random(in: 0...3, using: &rng))
        }
    }

    func testRandomProgramsThroughTheKernelTierNeverCrash() {
        var rng = SystemRandomNumberGenerator()
        let values = VMSafetyTests.fuzzValues
        var built = 0
        for _ in 0..<10_000 {
            let program = (0..<4).map { _ in Expr(code: (0..<Int.random(in: 1...14, using: &rng)).map { _ in randomInstr(&rng) }) }
            for index in program.indices {
                for speculate in [true, false] {
                    guard let k = Kernel.build(index, program, speculate: speculate) else { continue }
                    built += 1
                    for _ in 0..<3 {
                        let locals = (0..<Int.random(in: 0...6, using: &rng)).map { _ in values.randomElement(using: &rng) ?? .null }
                        let slots = (0..<Int.random(in: 0...4, using: &rng)).map { _ in values.randomElement(using: &rng) ?? .null }
                        var steps = Int.random(in: -1_000_000...VM.stepLimit, using: &rng)
                        _ = k.run(slots, ValueBuffer(locals), nil, program, &steps)
                    }
                }
            }
        }
        XCTAssertGreaterThan(built, 0)
    }

    private func randomKI(_ rng: inout SystemRandomNumberGenerator, count: Int, registers: Int) -> KI {
        let all: [KOp] = [.smov, .sadd, .ssub, .smul, .sdiv, .smod, .slt, .sle, .sgt, .sge, .seq, .sne, .sand, .sor, .scoal, .sneg, .snot,
                          .ssqrt, .ssin, .scos, .stan, .sabs, .sfloor, .sceil, .sround, .satan2, .spow, .smin, .smax,
                          .unbox, .box, .vmov, .vclear, .notv, .negv, .localV, .localS, .slotV, .slotS,
                          .fieldV, .fieldS, .localFieldV, .localFieldS, .slotFieldV, .slotFieldS, .elemV, .elemFieldV, .elemFieldS,
                          .indexV, .indexKV, .indexKS, .localIndexKS, .localIndexKV, .vconst, .binV, .binVS, .callV, .hostV, .applyV,
                          .concat, .mkList, .mkRecord, .jmp, .jmpF, .jmpFV, .jmpT, .jmpTV, .listLoad, .listCount, .rangeInit,
                          .loopTest, .loopNext, .rangeItem, .listReserve, .listAppend, .listAppendItem, .listFinish, .sinc, .minmax, .sumV,
                          .slotIndexV, .slotElemFieldV, .slotElemFieldS, .stIndex, .stField, .astep, .lhead, .listIndexV, .listIndexS,
                          .elemColS, .cltF, .cleF, .cgtF, .cgeF, .mulAddL, .mulAddR, .mulSubL, .mulSubR, .subMulL, .subMulR,
                          .addMulL, .addMulR, .mulMulL, .mulMulR, .smov2, .smovJ, .takeList, .putList, .recInto, .elemSet, .stRec, .deopt, .ret]
        func r() -> Int32 {
            switch Int.random(in: 0..<10, using: &rng) {
            case 0: return Int32.random(in: Int32.min...Int32.max, using: &rng)
            case 1: return Int32.random(in: -Int32(registers)...(-1), using: &rng)
            default: return Int32.random(in: 0...Int32(Swift.max(registers, count)), using: &rng)
            }
        }
        return KI(op: all.randomElement(using: &rng) ?? .ret, d: r(), a: r(), b: r(), c: r(), e: r())
    }

    func testRandomKernelBytecodeIsRejectedOrRunsSafely() {
        var rng = SystemRandomNumberGenerator()
        let values = VMSafetyTests.fuzzValues
        let shape = VMSafetyTests.fuzzLiteral.shape
        var accepted = 0
        for _ in 0..<200_000 {
            let registers = Int.random(in: 1...6, using: &rng)
            let count = Int.random(in: 1...10, using: &rng)
            var code = (0..<count).map { _ in randomKI(&rng, count: count, registers: registers) }
            code.append(KI(op: .ret))
            let operands = (0..<Int.random(in: 0...6, using: &rng)).map { _ in Int32.random(in: -Int32(registers)...Int32(registers), using: &rng) }
            guard let k = Kernel(code: code, consts: [.int(1), .string("x")], names: ["a", "b"], caches: registers, shapes: [shape], operands: operands, callees: [],
                                 sInit: (0..<registers).map { _ in KS(values.randomElement(using: &rng) ?? .null) ?? .null },
                                 values: registers, lists: registers, result: Int32.random(in: -Int32(registers)...Int32(registers - 1), using: &rng),
                                 baseCost: 1, usesEnvironment: false, columns: registers) else { continue }
            accepted += 1
            let locals = (0..<3).map { _ in values.randomElement(using: &rng) ?? .null }
            var slots = (0..<3).map { _ in values.randomElement(using: &rng) ?? .null }
            var steps = 0
            _ = k.run(slots, ValueBuffer(locals), nil, [], &steps)
            var items = [values.randomElement(using: &rng) ?? .null, .record(["a": .int(1), "b": .int(2)])]
            k.inPlaceList = Int32.random(in: 0..<Int32(registers), using: &rng)
            let r = KLoopRun(limit: 1000, start: 0)
            steps = 0
            _ = k.runInPlace(&items, slots, ValueBuffer(locals), nil, [], &steps, r)
            var frameLocals = locals
            let loop = KLoop(kernel: k, homes: [KHome(local: 0, reg: 0, shadow: 0, scalar: Bool.random(using: &rng), live: true),
                                                KHome(local: 7, reg: 0, shadow: 0, scalar: false, live: true)], localCount: 2)
            _ = loop.run(&slots, &frameLocals, nil, [], KLoopRun(limit: 1000, start: 0))
        }
        XCTAssertGreaterThan(accepted, 0)
    }

    func testRandomLoopActionsNeverCrash() {
        var rng = SystemRandomNumberGenerator()
        let values = VMSafetyTests.fuzzValues
        var built = 0
        for _ in 0..<20_000 {
            var program = (0..<6).map { _ in Expr(code: (0..<Int.random(in: 1...10, using: &rng)).map { _ in randomInstr(&rng) }) }
            program.append(Expr(code: [.local(0), .push(.int(4)), .binary(.lt)]))
            program.append(Expr(code: [.local(0), .push(.int(1)), .binary(.add)]))
            func e() -> Int32 { Int32.random(in: -1...7, using: &rng) }
            func op(_ depth: Int) -> ActionOp {
                switch Int.random(in: 0..<5, using: &rng) {
                case 0: return .setLocal(index: Int32.random(in: 0...3, using: &rng), expr: e())
                case 1: return .setIndex(slot: Int32.random(in: -1...3, using: &rng), index: e(), expr: e())
                case 2: return .setField(slot: Int32.random(in: -1...3, using: &rng), index: e(), field: Bool.random(using: &rng) ? "a" : "z", expr: e())
                case 3 where depth < 2: return .ifElse(cond: e(), then: (0..<2).map { _ in op(depth + 1) }, otherwise: [op(depth + 1)])
                default: return .setLocal(index: 1, expr: e())
                }
            }
            let body = (0..<Int.random(in: 1...4, using: &rng)).map { _ in op(0) }
            let actions = [Action(ops: [.ifElse(cond: 6, then: body + [.jump(action: 1)], otherwise: [])]),
                           Action(ops: [.setLocal(index: 0, expr: 7), .jump(action: 0)])]
            let list = Value.list((0..<5).map { _ in .record(["a": values.randomElement(using: &rng) ?? .null, "b": .int(1)]) })
            for speculate in [true, false] {
                var slots: [Value] = [list, .list([.int(1), .double(2)]), values.randomElement(using: &rng) ?? .null, list]
                var locals: [Value] = [.int(0)] + (0..<3).map { _ in values.randomElement(using: &rng) ?? .null }
                guard let loop = KLoop.build(0, actions, program, locals, slots, speculate: speculate) else { continue }
                built += 1
                _ = loop.run(&slots, &locals, nil, program, KLoopRun(limit: 10_000, start: 0))
                locals[0] = .int(0)
                _ = loop.run(&slots, &locals, nil, program, KLoopRun(limit: 10_000, start: 0))
            }
        }
        XCTAssertGreaterThan(built, 0)
    }
}
