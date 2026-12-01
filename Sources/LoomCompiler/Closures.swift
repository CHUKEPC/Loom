import LoomCore

extension Codegen {
    func closure(_ expression: ExprAST, in scope: Scope) -> (expression: ExprAST, scope: Scope)? {
        if case .lambda = expression { return (expression, scope) }
        if case let .ident(name, _) = expression, let (body, caller) = scope.lookupParam(name), case .lambda = body {
            return (body, caller)
        }
        return nil
    }

    mutating func emitHigherOrder(_ name: String, _ args: [ExprAST], _ scope: Scope, _ code: inout [Instr], loc: Location) throws {
        let symbol = modules?.symbol(name, module: scope.module) ?? name
        guard let function = file.functions.first(where: { $0.name == symbol }), let types = file.functionTypes[symbol],
              function.params.count == args.count else { throw error("wrong number of arguments for \(name)", loc) }
        let generics = try genericBindings(types, parameters: function.params, arguments: args, scope: scope, loc: loc)
        var boundClosures: [String: (ExprAST, Scope)] = [:]
        var values: [ExprAST] = []
        var names: [String] = []
        for (parameter, argument) in zip(function.params, args) {
            if let annotation = types.parameters[parameter] {
                if annotation == .named("fn") {
                    guard let closure = closure(argument, in: scope) else { throw error("\(parameter) expects a closure", loc) }
                    boundClosures[parameter] = (closure.expression, closure.scope)
                    continue
                }
                try requireType(argument, substitute(annotation, generics: types.generics, bindings: generics), scope: scope, loc: loc)
            }
            values.append(argument)
            names.append(parameter)
        }
        let declaration = Scope(parent: nil, module: modules?.origins[symbol] ?? 0)
        try emitScopedCall(values, parameters: names, body: function.body, caller: scope, closureScope: declaration, bindings: boundClosures, code: &code, loc: loc)
    }

    mutating func emitScopedCall(_ args: [ExprAST], parameters: [String], body: ExprAST, caller: Scope, closureScope: Scope, bindings: [String: (ExprAST, Scope)], code: inout [Instr], loc: Location) throws {
        guard expansionDepth < 32, caller.localCount + Int32(EachOp.map.frame) <= Self.maxLocals else { throw error("closure expands too deeply", loc) }
        expansionDepth += 1
        defer { expansionDepth -= 1 }
        let frame = Scope(parent: closureScope)
        frame.localCount = caller.localCount
        frame.bindLocal("$arguments")
        frame.localCount = caller.localCount + Int32(EachOp.map.frame)
        let bodyScope = Scope(parent: frame)
        bodyScope.params = bindings
        for (index, name) in parameters.enumerated() {
            bodyScope.params[name] = (.index(.ident("$arguments", loc), .literal(.int(index))), frame)
            bodyScope.localTypes[name] = typeOf(args[index], caller)
        }
        for arg in args { try emit(arg, caller, &code) }
        code.append(.makeList(UInt16(args.count)))
        code.append(.makeList(1))
        let ref = try exprRef(body, bodyScope)
        code.append(.each(.map, ref, UInt8(caller.localCount)))
        code.append(.push(.int(0)))
        code.append(.index)
    }
}
