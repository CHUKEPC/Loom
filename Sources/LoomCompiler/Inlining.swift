import LoomCore

struct InlineBody {
    let params: [String]
    let body: ExprAST
    let module: Int
}

struct ParamUses {
    var whole = 0
    var indexes: [Int: Int] = [:]
    var fields: [String: Int] = [:]

    var total: Int { whole + indexes.values.reduce(0, +) + fields.values.reduce(0, +) }
}

extension Codegen {
    static let inlineNodeLimit = 48
    static let inlineDepthLimit = 6
    static let inlineGrowthLimit = 2

    func inlineCandidate(_ body: ExprAST, module: Int) -> Bool {
        var nodes = 0
        return inlineShape(body, module: module, &nodes) && nodes <= Self.inlineNodeLimit
    }

    private func inlineShape(_ e: ExprAST, module: Int, _ nodes: inout Int) -> Bool {
        nodes += 1
        guard nodes <= Self.inlineNodeLimit else { return false }
        switch e {
        case .literal, .ident, .enumCase:
            return true
        case let .list(items), let .interpolation(items):
            return items.allSatisfy { inlineShape($0, module: module, &nodes) }
        case let .record(fields):
            return fields.allSatisfy { inlineShape($0.1, module: module, &nodes) }
        case let .unary(_, x), let .field(x, _, _):
            return inlineShape(x, module: module, &nodes)
        case let .binary(_, a, b), let .index(a, b):
            return inlineShape(a, module: module, &nodes) && inlineShape(b, module: module, &nodes)
        case let .ternary(c, a, b):
            return inlineShape(c, module: module, &nodes) && inlineShape(a, module: module, &nodes) && inlineShape(b, module: module, &nodes)
        case let .call(name, args, _):
            let symbol = modules?.symbol(name, module: module) ?? name
            let user = userFunctions[symbol] != nil && file.functionTypes[symbol]?.isHigherOrder != true
            let builtin = !user && !name.contains(".") && Builtin.named(name) != nil && EachOp.named(name) == nil && name != "cubicBezier" && name != "match"
            guard user || builtin else { return false }
            return args.allSatisfy { inlineShape($0, module: module, &nodes) }
        case .lambda, .awaitCall, .binding:
            return false
        }
    }

    func paramUses(_ name: String, in e: ExprAST, _ uses: inout ParamUses) {
        switch e {
        case let .ident(n, _):
            if n == name { uses.whole += 1 }
        case .literal, .enumCase, .binding, .lambda, .awaitCall:
            break
        case let .index(.ident(n, _), .literal(.int(k))) where n == name:
            uses.indexes[k, default: 0] += 1
        case let .field(.ident(n, _), field, _) where n == name:
            uses.fields[field, default: 0] += 1
        case let .list(items), let .interpolation(items):
            for i in items { paramUses(name, in: i, &uses) }
        case let .record(fields):
            for f in fields { paramUses(name, in: f.1, &uses) }
        case let .unary(_, x), let .field(x, _, _):
            paramUses(name, in: x, &uses)
        case let .binary(_, a, b), let .index(a, b):
            paramUses(name, in: a, &uses)
            paramUses(name, in: b, &uses)
        case let .ternary(c, a, b):
            paramUses(name, in: c, &uses)
            paramUses(name, in: a, &uses)
            paramUses(name, in: b, &uses)
        case let .call(_, args, _):
            for a in args { paramUses(name, in: a, &uses) }
        }
    }

    func resolved(_ e: ExprAST, _ scope: Scope, depth: Int = 0) -> (ExprAST, Scope) {
        guard depth < 16 else { return (e, scope) }
        switch e {
        case let .ident(name, _):
            guard scope.lookupLocal(name) == nil, let (ast, s) = scope.lookupParam(name) else { return (e, scope) }
            return resolved(ast, s, depth: depth + 1)
        case let .call(name, args, l):
            guard closure(.ident(name, l), in: scope) == nil, enumConstructor(name, scope) == nil,
                  let (body, s) = inlined(modules?.symbol(name, module: scope.module) ?? name, args, scope, depth: depth + 1) else { return (e, scope) }
            return resolved(body, s, depth: depth + 1)
        default:
            return (e, scope)
        }
    }

    func trivial(_ e: ExprAST, _ scope: Scope, depth: Int = 0) -> Bool {
        guard depth < 16 else { return false }
        switch e {
        case .literal, .enumCase, .binding:
            return true
        case let .ident(name, _):
            guard scope.lookupLocal(name) == nil, let (ast, s) = scope.lookupParam(name) else { return true }
            return trivial(ast, s, depth: depth + 1)
        case let .field(b, _, _):
            return trivial(b, scope, depth: depth + 1)
        case let .index(b, .literal):
            return trivial(b, scope, depth: depth + 1)
        default:
            return false
        }
    }

    func nodeCount(_ e: ExprAST, _ scope: Scope?, depth: Int = 0) -> Int {
        guard depth < 16 else { return 1 }
        switch e {
        case let .ident(name, _):
            if let scope, scope.lookupLocal(name) == nil, let (ast, s) = scope.lookupParam(name) { return nodeCount(ast, s, depth: depth + 1) }
            return 1
        case .literal, .enumCase, .binding, .lambda, .awaitCall:
            return 1
        case let .list(items), let .interpolation(items):
            return items.reduce(1) { $0 + nodeCount($1, scope, depth: depth) }
        case let .record(fields):
            return fields.reduce(1) { $0 + nodeCount($1.1, scope, depth: depth) }
        case let .unary(_, x), let .field(x, _, _):
            return 1 + nodeCount(x, scope, depth: depth)
        case let .binary(_, a, b), let .index(a, b):
            return 1 + nodeCount(a, scope, depth: depth) + nodeCount(b, scope, depth: depth)
        case let .ternary(c, a, b):
            return 1 + nodeCount(c, scope, depth: depth) + nodeCount(a, scope, depth: depth) + nodeCount(b, scope, depth: depth)
        case let .call(name, args, _):
            let symbol = scope.flatMap { modules?.symbol(name, module: $0.module) } ?? name
            let expanded = inlineBodies[symbol].map { nodeCount($0.body, nil, depth: depth + 1) } ?? 0
            return args.reduce(1 + expanded) { $0 + nodeCount($1, scope, depth: depth) }
        }
    }

    func inlined(_ symbol: String, _ args: [ExprAST], _ caller: Scope, depth: Int = 0) -> (ExprAST, Scope)? {
        inlinedBody(symbol, args, caller, depth: depth).map { ($0.0, $0.1) }
    }

    func inlinedBody(_ symbol: String, _ args: [ExprAST], _ caller: Scope, depth: Int = 0) -> (ExprAST, Scope, Bool)? {
        guard inlineEnabled, depth < 16, inlineDepth < Self.inlineDepthLimit, !inlining.contains(symbol),
              let f = inlineBodies[symbol], f.params.count == args.count else { return nil }
        let scope = Scope(parent: nil, module: f.module)
        scope.localCount = caller.localCount
        var folded = false
        for (p, a) in zip(f.params, args) {
            var uses = ParamUses()
            paramUses(p, in: f.body, &uses)
            if uses.total <= 1 || trivial(a, caller) {
                scope.params[p] = (a, caller)
                continue
            }
            guard uses.whole == 0 else { return nil }
            let (bound, s) = resolved(a, caller, depth: depth + 1)
            switch bound {
            case let .list(items):
                for (k, n) in uses.indexes {
                    guard k >= 0, k < items.count, n <= 1 || trivial(items[k], s) else { return nil }
                }
                guard uses.fields.isEmpty else { return nil }
            case let .record(fields):
                for (name, n) in uses.fields {
                    guard let v = fields.last(where: { $0.0 == name }), n <= 1 || trivial(v.1, s) else { return nil }
                }
                guard uses.indexes.isEmpty else { return nil }
            default:
                return nil
            }
            scope.params[p] = (bound, s)
            folded = true
        }
        return (f.body, scope, folded)
    }

    func listLiteral(_ e: ExprAST, _ scope: Scope) -> ([ExprAST], Scope)? {
        guard inlineEnabled else { return nil }
        let (r, s) = resolved(e, scope)
        if case let .list(items) = r { return (items, s) }
        return nil
    }

    func recordLiteral(_ e: ExprAST, _ scope: Scope) -> ([(String, ExprAST)], Scope)? {
        guard inlineEnabled else { return nil }
        let (r, s) = resolved(e, scope)
        if case let .record(fields) = r { return (fields, s) }
        return nil
    }

    mutating func emitInlined(_ symbol: String, _ args: [ExprAST], _ scope: Scope, _ code: inout [Instr]) throws -> Bool {
        guard let (body, s, folded) = inlinedBody(symbol, args, scope) else { return false }
        if !folded, nodeCount(body, s) > args.reduce(1, { $0 + nodeCount($1, scope) }) + Self.inlineGrowthLimit { return false }
        inlining.insert(symbol)
        inlineDepth += 1
        defer {
            inlining.remove(symbol)
            inlineDepth -= 1
        }
        try emit(body, s, &code)
        return true
    }
}
