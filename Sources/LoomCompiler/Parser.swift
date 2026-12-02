import LoomCore

struct Parser {
    var tokens: [Token]
    var p = 0
    var spans: [Int: Int] = [:]
    var imports: Set<String> = []
    var moduleAliases: Set<String> = []
    var enumNames: Set<String> = []
    var depth = 0
    static let maxDepth = 128
    static let gameAssetKeywords: Set<String> = ["pixels", "tilemap", "spritesheet"]

    mutating func enter() throws {
        depth += 1
        guard depth <= Parser.maxDepth else { throw error("nesting deeper than \(Parser.maxDepth) levels") }
    }

    init(_ tokens: [Token]) { self.tokens = tokens }

    var tok: Token { tokens[p] }
    var loc: Location { tok.loc }

    func error(_ m: String) -> CompileError { CompileError(message: m, line: loc.line, column: loc.column) }

    func isSymbol(_ s: String, at offset: Int = 0) -> Bool {
        guard p + offset < tokens.count else { return false }
        if case let .symbol(x) = tokens[p + offset].kind { return x == s }
        return false
    }

    func isIdent(_ s: String) -> Bool {
        if case let .ident(x) = tok.kind { return x == s }
        return false
    }

    mutating func next() { if p < tokens.count - 1 { p += 1 } }

    mutating func expect(_ s: String) throws {
        guard isSymbol(s) else { throw error("expected '\(s)'") }
        next()
    }

    mutating func ident() throws -> String {
        guard case let .ident(s) = tok.kind else { throw error("expected identifier") }
        next()
        return s
    }

    mutating func file() throws -> FileAST {
        var f = FileAST()
        var handlerNames: Set<String> = []
        var functionNames: Set<String> = []
        while tok.kind != .eof {
            if isIdent("export"), case let .ident(kw) = tokens[min(p + 1, tokens.count - 1)].kind,
               ["type", "enum", "func", "async", "component", "let"].contains(kw) {
                next()
                continue
            }
            if isIdent("exclusive"), case let .ident(kw) = tokens[min(p + 1, tokens.count - 1)].kind, kw == "on", case .ident = tokens[min(p + 2, tokens.count - 1)].kind, isSymbol("(", at: 3) || isSymbol("{", at: 3) {
                next()
                try parseHandler(&f, names: &handlerNames, exclusive: true)
            } else if isIdent("on"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("(", at: 2) || isSymbol("{", at: 2) {
                try parseHandler(&f, names: &handlerNames, exclusive: false)
            } else if isIdent("meta"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("=", at: 2) {
                next()
                let l = loc
                let key = try ident()
                try expect("=")
                guard !f.meta.contains(where: { $0.key == key }) else { throw error("duplicate meta \(key)") }
                f.meta.append((key, try expr(), l))
            } else if (isIdent("type") || isIdent("enum")), case .ident = tokens[min(p + 1, tokens.count - 1)].kind {
                let isEnum = isIdent("enum")
                next()
                let l = loc
                let name = try ident()
                guard f.types[name] == nil, !LoomType.builtins.contains(name) else { throw error("duplicate type \(name)") }
                f.types[name] = try typeDeclaration(isEnum: isEnum, loc: l)
                if isEnum { enumNames.insert(name) }
            } else if isIdent("async"), case let .ident(kw) = tokens[min(p + 1, tokens.count - 1)].kind, kw == "func", case .ident = tokens[min(p + 2, tokens.count - 1)].kind, isSymbol("(", at: 3) {
                next()
                try parseFunc(&f, names: &functionNames, forceAsync: true)
            } else if isIdent("func"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("(", at: 2) || isSymbol("<", at: 2) {
                try parseFunc(&f, names: &functionNames, forceAsync: false)
            } else if isIdent("voxels"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("(", at: 2) {
                next()
                let l = loc
                let name = try ident()
                try expect("(")
                var args: [(String?, ExprAST)] = []
                while !isSymbol(")") {
                    var label: String? = nil
                    if case let .ident(n) = tok.kind, isSymbol(":", at: 1) { label = n; next(); next() }
                    args.append((label, try expr()))
                    if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
                }
                next()
                guard !f.voxels.contains(where: { $0.name == name }) else { throw error("voxels \(name) is declared twice") }
                f.voxels.append((name, args, l))
            } else if case let .ident(keyword) = tok.kind, Parser.gameAssetKeywords.contains(keyword), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("(", at: 2) {
                next()
                let l = loc
                let name = try ident()
                try expect("(")
                var args: [(String?, ExprAST)] = []
                while !isSymbol(")") {
                    var label: String? = nil
                    if case let .ident(n) = tok.kind, isSymbol(":", at: 1) { label = n; next(); next() }
                    args.append((label, try expr()))
                    if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
                }
                next()
                guard !f.gameAssets.contains(where: { $0.keyword == keyword && $0.name == name }) else { throw error("\(keyword) \(name) is declared twice") }
                f.gameAssets.append((keyword, name, args, l))
            } else if isIdent("import") {
                next()
                let l = loc
                var alias: String?
                if case .ident = tok.kind {
                    let name = try ident()
                    guard name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { throw error("bad import name \(name)") }
                    if !isIdent("from") {
                        guard !moduleAliases.contains(name) else { throw error("duplicate import name \(name)") }
                        f.imports.insert(name)
                        imports.insert(name)
                        continue
                    }
                    next()
                    guard !imports.contains(name), moduleAliases.insert(name).inserted else { throw error("duplicate import name \(name)") }
                    alias = name
                }
                guard case let .string(path) = tok.kind else { throw error("expected library name or relative module path") }
                next()
                f.moduleImports.append(ModuleImport(path: path, alias: alias, loc: l))
            } else if isIdent("title") && !isSymbol("(", at: 1) {
                next()
                guard case let .string(s) = tok.kind else { throw error("expected title string") }
                f.title = s
                next()
            } else if isIdent("state") || isIdent("let") || isIdent("var") {
                let isConstant = isIdent("let")
                next()
                let l = loc
                let name = try ident()
                if isConstant { f.constantNames.insert(name) }
                if isSymbol(":") {
                    next()
                    f.stateTypes[name] = try typeName()
                }
                try expect("=")
                f.state.append((name, try expr(), l))
                if isIdent("from") {
                    next()
                    let cl = loc
                    guard isQualifiedCall(importedOnly: false) else { throw error("expected library.source(…) after from") }
                    let (call, args) = try qualifiedCall()
                    f.sources.append((name, call, args, cl))
                }
            } else if isIdent("shader"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind {
                var l = loc
                next()
                let name = try ident()
                guard case let .string(source) = tok.kind else { throw error("expected \"\"\" Metal source \"\"\" after shader \(name)") }
                l.line = tok.contentLine
                next()
                guard !f.shaders.contains(where: { $0.name == name }) else { throw error("shader \(name) is declared twice") }
                f.shaders.append((name, source, l))
            } else if isIdent("component") {
                next()
                let name = try ident()
                var params: [(String, ExprAST?)] = []
                var annotations: [String: LoomType] = [:]
                if isSymbol("(") {
                    next()
                    while !isSymbol(")") {
                        let pn = try ident()
                        if isSymbol(":") { next(); annotations[pn] = try typeName() }
                        var def: ExprAST? = nil
                        if isSymbol("=") { next(); def = try expr() }
                        guard !params.contains(where: { $0.0 == pn }) else { throw error("duplicate parameter \(pn)") }
                        params.append((pn, def))
                        if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
                    }
                    try expect(")")
                }
                f.components[name] = ComponentAST(name: name, params: params, body: try viewBlock(), paramTypes: annotations)
            } else {
                f.roots.append(try view())
            }
        }
        f.spans = spans
        return f
    }

    mutating func parseHandler(_ f: inout FileAST, names: inout Set<String>, exclusive: Bool) throws {
        next()
        let l = loc
        let name = try ident()
        var params: [String] = []
        if isSymbol("(") {
            next()
            while !isSymbol(")") {
                params.append(try ident())
                if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
            }
            next()
        }
        guard names.insert(name).inserted else { throw error("duplicate handler \(name)") }
        f.handlers.append((name, params, try actionBlock(), exclusive, l))
    }

    mutating func parseFunc(_ f: inout FileAST, names: inout Set<String>, forceAsync: Bool) throws {
        next()
        let l = loc
        let name = try ident()
        var generics = Set<String>()
        if isSymbol("<") {
            next()
            while true {
                let parameter = try ident()
                guard generics.count < 8, generics.insert(parameter).inserted, !LoomType.builtins.contains(parameter) else { throw error("invalid type parameter \(parameter)") }
                if !isSymbol(",") { break }
                next()
            }
            try expect(">")
        }
        try expect("(")
        var params: [String] = []
        var annotations: [String: LoomType] = [:]
        while !isSymbol(")") {
            let parameter = try ident()
            guard !params.contains(parameter) else { throw error("duplicate parameter \(parameter)") }
            params.append(parameter)
            if isSymbol(":") { next(); annotations[parameter] = try typeName() }
            if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
        }
        next()
        let result: LoomType?
        if isSymbol("->") { next(); result = try typeName() } else { result = nil }
        if !annotations.isEmpty || result != nil || !generics.isEmpty { f.functionTypes[name] = FunctionTypes(parameters: annotations, result: result, generics: generics) }
        guard names.insert(name).inserted else { throw error("duplicate func \(name)") }
        guard params.count <= 16 else { throw error("func \(name) takes at most 16 parameters") }
        if forceAsync {
            f.actionFunctions[name] = ActionFuncAST(name: name, params: params, body: try actionBlock(), isAsync: true, loc: l)
            return
        }
        if isSymbol("{") {
            let savedP = p
            let savedDepth = depth
            var pureFailure: CompileError? = nil
            var actionFailure: CompileError? = nil
            do {
                let pureBlock = try parsePureFunctionBlock()
                if !pureBlock.bindings.isEmpty { f.funcBindings[name] = pureBlock.bindings }
                f.functions.append((name, params, pureBlock.body, l))
                return
            } catch let failure as CompileError {
                pureFailure = failure
            }
            p = savedP
            depth = savedDepth
            var actionBody: [StmtAST]? = nil
            do {
                actionBody = try actionBlock()
            } catch let failure as CompileError {
                actionFailure = failure
            }
            if let stmts = actionBody {
                let isPureBuiltinCall: Bool
                if stmts.count == 1, case let .callAction(cname, _, _) = stmts[0], Builtin.named(cname) != nil || EachOp.named(cname) != nil {
                    isPureBuiltinCall = true
                } else {
                    isPureBuiltinCall = false
                }
                if !isPureBuiltinCall {
                    guard generics.isEmpty else { throw error("type parameters need a pure function") }
                    f.actionFunctions[name] = ActionFuncAST(name: name, params: params, body: stmts, isAsync: false, loc: l)
                    return
                }
            }
            p = savedP
            depth = savedDepth
            next()
            do {
                let body = try expr()
                try expect("}")
                f.functions.append((name, params, body, l))
                return
            } catch let failure as CompileError {
                throw Parser.furthest([actionFailure, pureFailure, failure].compactMap { $0 })
            }
        }
        try expect("=")
        f.functions.append((name, params, try expr(), l))
    }

    static func furthest(_ failures: [CompileError]) -> CompileError {
        var best = failures[0]
        for failure in failures.dropFirst() where (failure.line, failure.column) > (best.line, best.column) {
            best = failure
        }
        return best
    }

    mutating func parsePureFunctionBlock() throws -> (bindings: [PureBinding], body: ExprAST) {
        try expect("{")
        var bindings: [PureBinding] = []
        while isIdent("let"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("=", at: 2) || isSymbol(":", at: 2) {
            next()
            let bl = loc
            let bname = try ident()
            var btype: LoomType? = nil
            if isSymbol(":") {
                next()
                btype = try typeName()
            }
            try expect("=")
            let value = try expr()
            bindings.append(PureBinding(name: bname, type: btype, value: value, loc: bl))
        }
        if isIdent("return") {
            next()
            let body = try expr()
            try expect("}")
            return (bindings, body)
        }
        if !bindings.isEmpty {
            let body = try expr()
            try expect("}")
            return (bindings, body)
        }
        throw error("not a pure let/return block")
    }

    func isQualifiedCall(at offset: Int = 0, importedOnly: Bool = true) -> Bool {
        guard p + offset + 3 < tokens.count, case let .ident(lib) = tokens[p + offset].kind,
              !importedOnly || imports.contains(lib) else { return false }
        var index = offset
        while p + index + 3 < tokens.count, isSymbol(".", at: index + 1),
              case .ident = tokens[p + index + 2].kind {
            index += 2
            if isSymbol("(", at: index + 1) { return index == offset + 2 || imports.contains(lib) || moduleAliases.contains(lib) }
        }
        return false
    }

    mutating func qualifiedCall() throws -> (String, [ExprAST]) {
        var name = try ident()
        try expect(".")
        name += "." + (try ident())
        while isSymbol(".") {
            next()
            name += "." + (try ident())
        }
        try expect("(")
        var args: [ExprAST] = []
        while !isSymbol(")") {
            if case .ident = tok.kind, isSymbol(":", at: 1) { next(); next() }
            args.append(try expr())
            if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
        }
        next()
        return (name, args)
    }

    mutating func viewBlock() throws -> [ViewAST] {
        try expect("{")
        var out: [ViewAST] = []
        while !isSymbol("}") {
            guard tok.kind != .eof else { throw error("unexpected end of file, expected '}'") }
            out.append(try view())
        }
        next()
        return out
    }

    mutating func view() throws -> ViewAST {
        try enter()
        defer { depth -= 1 }
        if isIdent("if") {
            next()
            let cond = try expr()
            let then = try viewBlock()
            var otherwise: [ViewAST]? = nil
            if isIdent("else") {
                next()
                otherwise = isIdent("if") ? [try view()] : try viewBlock()
            }
            return .conditional(cond, then, otherwise)
        }
        if isIdent("for") || isIdent("ForEach") {
            let l = loc
            next()
            let item = try ident()
            var index: String? = nil
            if isSymbol(",") { next(); index = try ident() }
            guard isIdent("in") else { throw error("expected 'in'") }
            next()
            let items = try expr()
            var key: ExprAST? = nil
            if isIdent("key") || isIdent("id") { next(); key = try expr() }
            let body = try viewBlock()
            return .forEach(item: item, index: index, items: items, key: key, body: body, modifiers: try modifierList(), loc: l)
        }
        if isIdent("slot"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind {
            let l = loc
            next()
            let name = try ident()
            var arguments: [ExprAST] = []
            if isSymbol("(") {
                next()
                while !isSymbol(")") {
                    arguments.append(try expr())
                    if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
                }
                next()
            }
            let body = isSymbol("{") ? try viewBlock() : nil
            return .slot(name, arguments, body, l)
        }
        if isIdent("content") && !isSymbol("(", at: 1) {
            next()
            return .content
        }
        if isIdent("let") || isIdent("var"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("=", at: 2) || isSymbol(":", at: 2) {
            next()
            let l = loc
            let name = try ident()
            var declaredType: LoomType? = nil
            if isSymbol(":") {
                next()
                declaredType = try typeName()
            }
            try expect("=")
            return .local(name, try expr(), l, declaredType)
        }
        let l = loc
        var name = try ident()
        if moduleAliases.contains(name), isSymbol("."), case .ident = tokens[p + 1].kind {
            next()
            name += "." + (try ident())
        }
        var args: [Arg] = []
        if isSymbol("(") { args = try argList() }
        var children: [ViewAST]? = nil
        var trailing: [StmtAST]? = nil
        if isSymbol("{") {
            let takesAction = name == "Button" && args.contains { $0.label == nil }
            if takesAction { trailing = try actionBlock() } else { children = try viewBlock() }
            if isSymbol("{") {
                throw error(name == "Button" ? "Button takes (\"title\") { actions } or { label views }.onTap { actions }, not two blocks" : "\(name) takes one { … } block")
            }
        }
        let modifiers = try modifierList()
        spans[l.offset] = tokens[p - 1].end
        return .call(name: name, args: args, children: children, trailingAction: trailing, modifiers: modifiers, loc: l)
    }

    mutating func modifierList() throws -> [Modifier] {
        var modifiers: [Modifier] = []
        while isSymbol("."), case .ident = tokens[p + 1].kind {
            next()
            let ml = loc
            let mname = try ident()
            var margs: [Arg] = []
            if isSymbol("(") { margs = try argList() }
            if mname == "mask" && margs.isEmpty && isSymbol("{") {
                modifiers.append(Modifier(name: mname, args: [], loc: ml, views: try viewBlock()))
                continue
            }
            if isSymbol("{") { margs.append(Arg(label: nil, value: .action(try actionBlock()))) }
            modifiers.append(Modifier(name: mname, args: margs, loc: ml))
        }
        return modifiers
    }

    mutating func argList() throws -> [Arg] {
        try expect("(")
        var args: [Arg] = []
        while !isSymbol(")") {
            var label: String? = nil
            if case let .ident(s) = tok.kind, isSymbol(":", at: 1) {
                label = s
                next(); next()
            }
            if isSymbol("{") {
                args.append(Arg(label: label, value: .action(try actionBlock())))
            } else {
                args.append(Arg(label: label, value: .expr(try expr())))
            }
            if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
        }
        next()
        return args
    }

    mutating func actionBlock() throws -> [StmtAST] {
        try expect("{")
        var out: [StmtAST] = []
        while !isSymbol("}") {
            guard tok.kind != .eof else { throw error("unexpected end of file in action") }
            out.append(try statement())
        }
        next()
        return out
    }

    mutating func parseAwaitTarget() throws -> (name: String, args: [ExprAST], timeout: ExprAST?) {
        var timeout: ExprAST? = nil
        if isSymbol("(") {
            next()
            if isIdent("timeout"), isSymbol(":", at: 1) { next(); next() }
            timeout = try expr()
            try expect(")")
        }
        if isQualifiedCall(importedOnly: false) {
            let (name, args) = try qualifiedCall()
            return (name, args, timeout)
        }
        if case let .ident(name) = tok.kind, isSymbol("(", at: 1) {
            next()
            try expect("(")
            var args: [ExprAST] = []
            while !isSymbol(")") {
                if case .ident = tok.kind, isSymbol(":", at: 1) { next(); next() }
                args.append(try expr())
                if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
            }
            next()
            return (name, args, timeout)
        }
        throw error("expected a function call after await")
    }

    mutating func statement() throws -> StmtAST {
        try enter()
        defer { depth -= 1 }
        let l = loc
        if isTimerAction, hasTimerBody() { return try timerAction(.discard, loc: l) }
        if isIdent("await") {
            next()
            let target = try parseAwaitTarget()
            return .awaitStmt(name: target.name, args: target.args, timeout: target.timeout, loc: l)
        }
        if isIdent("try") {
            next()
            let body = try actionBlock()
            guard isIdent("catch") else { throw error("expected 'catch' after try block") }
            next()
            var errName: String? = nil
            if case let .ident(n) = tok.kind, !isSymbol("{") { errName = n; next() }
            let catchBody = try actionBlock()
            return .tryCatch(body: body, error: errName, catchBody: catchBody, loc: l)
        }
        if isIdent("for") {
            next()
            let item = try ident()
            var index: String? = nil
            if isSymbol(",") { next(); index = try ident() }
            guard isIdent("in") else { throw error("expected 'in'") }
            next()
            let items = try expr()
            return .forEach(item: item, index: index, items: items, body: try actionBlock(), loc: l)
        }
        if isIdent("return") {
            let retLine = l.line
            next()
            if isSymbol("}") || tok.kind == .eof || loc.line > retLine {
                return .returnStmt(nil, l)
            }
            return .returnStmt(try expr(), l)
        }
        if isQualifiedCall() {
            let (name, args) = try qualifiedCall()
            return .host(name, args, l)
        }
        if isIdent("emit") || isIdent("send") {
            let word = isIdent("send") ? "send" : "emit"
            next()
            try expect("(")
            guard case let .string(name) = tok.kind else {
                throw error(word == "send" ? "send(…) is emit(…), which needs an event name as a string literal first: send(\"name\", …); name a function of your own something else" : "emit needs an event name as a string literal first: emit(\"name\", value, …); the name cannot be a variable")
            }
            next()
            var args: [ExprAST] = []
            while isSymbol(",") { next(); args.append(try expr()) }
            try expect(")")
            return .emit(name, args)
        }
        if isIdent("withAnimation") || isIdent("animate") {
            next()
            var d = 0.25
            if isSymbol("(") {
                next()
                if case let .number(v, _) = tok.kind { d = v; next() }
                try expect(")")
            }
            return .animate(d, try actionBlock())
        }
        if isIdent("let") || isIdent("var"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("=", at: 2) || isSymbol(":", at: 2) {
            let mutable = isIdent("var")
            next()
            let name = try ident()
            var declaredType: LoomType? = nil
            if isSymbol(":") {
                next()
                declaredType = try typeName()
            }
            try expect("=")
            if isTimerAction, hasTimerBody() { return try timerAction(.local(name, mutable: mutable), loc: l) }
            return .local(name, try expr(), mutable: mutable, l, declaredType)
        }
        if isIdent("if") {
            next()
            let c = try expr()
            let t = try actionBlock()
            var o: [StmtAST] = []
            if isIdent("else") {
                next()
                o = isIdent("if") ? [try statement()] : try actionBlock()
            }
            return .ifElse(c, t, o)
        }
        let name = try ident()
        if isSymbol("(") {
            next()
            var args: [ExprAST] = []
            while !isSymbol(")") {
                if case .ident = tok.kind, isSymbol(":", at: 1) { next(); next() }
                args.append(try expr())
                if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
            }
            next()
            return .callAction(name: name, args: args, loc: l)
        }
        var index: ExprAST? = nil
        var field: String? = nil
        var fieldLocation = l
        if isSymbol("[") {
            next()
            index = try expr()
            try expect("]")
        }
        if isSymbol("."), case let .ident(member) = tokens[min(p + 1, tokens.count - 1)].kind, !isSymbol("(", at: 2) {
            next()
            fieldLocation = loc
            next()
            field = member
        }
        let target = Parser.targetText(name, index: index, field: field)
        if isSymbol("[") || (isSymbol(".") && !isSymbol("(", at: 2)) {
            throw error("\(target) cannot be extended here: an assignment target is name, name.field, name[i] or name[i].field; to change something deeper, assign the whole item (name[i] = [...name[i], \"field\": value])")
        }
        if isSymbol(".") {
            next()
            let method = try ident()
            switch method {
            case "cancel" where index == nil && field == nil:
                try expect("("); try expect(")")
                return .cancelTimer(name, l)
            case "toggle":
                try expect("("); try expect(")")
                guard index != nil || field != nil else { return .toggle(name, l) }
                return Parser.store(name, index, field, .unary(.not, Parser.read(name, index, field, l, fieldLocation)), l)
            case "append":
                try expect("(")
                let e = try expr()
                try expect(")")
                guard index != nil || field != nil else { return .append(name, e, l) }
                let current = Parser.read(name, index, field, l, fieldLocation)
                let appended = ExprAST.binary(.add, .binary(.coalesce, current, .list([])), .list([e]))
                return Parser.store(name, index, field, .binary(.coalesce, appended, current), l)
            case "remove":
                try expect("(")
                if isIdent("at") { next(); try expect(":") }
                let e = try expr()
                try expect(")")
                guard index != nil || field != nil else { return .remove(name, e, l) }
                return Parser.store(name, index, field, .call("removeAt", [Parser.read(name, index, field, l, fieldLocation), e], l), l)
            default:
                throw error("unknown mutation .\(method)(): \(target) takes = value, += value, -= value, *= value, .toggle(), .append(value) or .remove(at: index)")
            }
        }
        if isSymbol("=") {
            next()
            switch (index, field) {
            case (nil, nil):
                if isTimerAction, hasTimerBody() { return try timerAction(.assign(name), loc: l) }
                return .assign(name, try expr(), l)
            case let (i?, nil): return .setIndex(name, i, try expr(), l)
            case let (i?, f?): return .setField(name, i, f, try expr(), l)
            case let (nil, f?): return .setField(name, .literal(.null), f, try expr(), l)
            }
        }
        let compound: BinaryOp?
        switch tok.kind {
        case .symbol("+="): compound = .add
        case .symbol("-="): compound = .sub
        case .symbol("*="): compound = .mul
        default: compound = nil
        }
        if let op = compound {
            next()
            let e = try expr()
            guard index != nil || field != nil else { return .compound(name, op, e, l) }
            return Parser.store(name, index, field, .binary(op, Parser.read(name, index, field, l, fieldLocation), e), l)
        }
        if index == nil && field == nil { throw error("expected an assignment") }
        throw error("expected =, +=, -=, *=, .toggle(), .append(value) or .remove(at: index) after \(target)")
    }

    static func targetText(_ name: String, index: ExprAST?, field: String?) -> String {
        name + (index == nil ? "" : "[…]") + (field.map { "." + $0 } ?? "")
    }

    static func read(_ name: String, _ index: ExprAST?, _ field: String?, _ l: Location, _ fieldLocation: Location) -> ExprAST {
        var e = ExprAST.ident(name, l)
        if let i = index { e = .index(e, i) }
        if let f = field { e = .field(e, f, fieldLocation) }
        return e
    }

    static func store(_ name: String, _ index: ExprAST?, _ field: String?, _ value: ExprAST, _ l: Location) -> StmtAST {
        switch (index, field) {
        case (nil, nil): return .assign(name, value, l)
        case let (i?, nil): return .setIndex(name, i, value, l)
        case let (i?, f?): return .setField(name, i, f, value, l)
        case let (nil, f?): return .setField(name, .literal(.null), f, value, l)
        }
    }

    mutating func expr() throws -> ExprAST {
        let c = try binary(0)
        if isSymbol("?") {
            next()
            let a = try expr()
            try expect(":")
            let b = try expr()
            return .ternary(c, a, b)
        }
        return c
    }

    static let precedence: [(String, BinaryOp, Int)] = [
        ("??", .coalesce, 1), ("||", .or, 2), ("&&", .and, 3),
        ("==", .eq, 4), ("!=", .ne, 4),
        ("<", .lt, 5), ("<=", .le, 5), (">", .gt, 5), (">=", .ge, 5),
        ("+", .add, 6), ("-", .sub, 6), ("*", .mul, 7), ("/", .div, 7), ("%", .mod, 7),
    ]

    mutating func binary(_ minPrec: Int) throws -> ExprAST {
        var lhs = try unary()
        var operators = 0
        while case let .symbol(s) = tok.kind, let op = Parser.precedence.first(where: { $0.0 == s }), op.2 > minPrec {
            operators += 1
            guard operators <= Parser.maxDepth else { throw error("too many operators in one expression") }
            next()
            let rhs = try binary(op.2)
            lhs = .binary(op.1, lhs, rhs)
        }
        return lhs
    }

    mutating func unary() throws -> ExprAST {
        try enter()
        defer { depth -= 1 }
        if isSymbol("!") { next(); return .unary(.not, try unary()) }
        if isSymbol("-") { next(); return .unary(.neg, try unary()) }
        if isIdent("await") {
            let l = loc
            next()
            let target = try parseAwaitTarget()
            return try postfix(.awaitCall(name: target.name, args: target.args, timeout: target.timeout, loc: l))
        }
        return try postfix(try primary())
    }

    mutating func postfix(_ base: ExprAST) throws -> ExprAST {
        var e = base
        var count = 0
        while true {
            guard count < Parser.maxDepth else { throw error("too many member operations in one expression") }
            count += 1
            if isSymbol("."), case let .ident(f) = tokens[p + 1].kind {
                if isSymbol("(", at: 2), Builtin.named(f) != nil || EachOp.named(f) != nil {
                    next(); next()
                    var args = [e]
                    try expect("(")
                    while !isSymbol(")") {
                        if case .ident = tok.kind, isSymbol(":", at: 1) { next(); next() }
                        args.append(try expr())
                        if isSymbol(",") { next() }
                    }
                    next()
                    e = .call(f, args, loc)
                } else {
                    next()
                    let fieldLocation = loc
                    next()
                    e = .field(e, f, fieldLocation)
                }
            } else if isSymbol("?.") {
                next()
                let fieldLocation = loc
                e = .field(e, try ident(), fieldLocation)
            } else if isSymbol("[") {
                next()
                let i = try expr()
                try expect("]")
                e = .index(e, i)
            } else {
                return e
            }
        }
    }

    func colorArguments(_ args: [ExprAST], _ labels: [String?], _ l: Location) throws -> [ExprAST] {
        guard labels.contains(where: { $0 != nil }) else { return args }
        var named: [String: ExprAST] = [:]
        var positional: [ExprAST] = []
        for (a, label) in zip(args, labels) {
            if let label = label {
                guard ["light", "dark", "opacity", "alpha"].contains(label) else { throw CompileError(message: "color() takes light:, dark: and opacity:, not \(label):", line: l.line, column: l.column) }
                named[label == "alpha" ? "opacity" : label] = a
            } else {
                positional.append(a)
            }
        }
        var out = positional
        if let light = named["light"] { out.append(light) }
        if let dark = named["dark"] { out.append(dark) }
        if let o = named["opacity"] { out.append(o) }
        guard out.count <= 3 else { throw CompileError(message: "too many color() arguments", line: l.line, column: l.column) }
        return out
    }

    mutating func primary() throws -> ExprAST {
        try enter()
        defer { depth -= 1 }
        let l = loc
        switch tok.kind {
        case let .number(v, isInt):
            next()
            return .literal(isInt && v < 9e15 ? .int(Int(v)) : .double(v))
        case let .string(s):
            let starts = tok.interpolations
            next()
            return try interpolate(s, l, starts: starts)
        case .ident where isQualifiedCall(importedOnly: false) && !isMethodCall():
            let (name, args) = try qualifiedCall()
            return .call(name, args, l)
        case let .ident(name) where isSymbol("=>", at: 1):
            next(); next()
            return .lambda([name], try expr(), l)
        case .symbol("(") where isLambdaHead():
            next()
            var params: [String] = []
            while !isSymbol(")") {
                params.append(try ident())
                if isSymbol(",") { next() }
            }
            next(); next()
            return .lambda(params, try expr(), l)
        case let .ident(name):
            next()
            switch name {
            case "true": return .literal(.bool(true))
            case "false": return .literal(.bool(false))
            case "nil", "null": return .literal(.null)
            case "infinity": return .literal(.string("infinity"))
            default: break
            }
            if isSymbol("(") {
                next()
                var args: [ExprAST] = []
                var labels: [String?] = []
                while !isSymbol(")") {
                    if case let .ident(label) = tok.kind, isSymbol(":", at: 1) { labels.append(label); next(); next() } else { labels.append(nil) }
                    args.append(try expr())
                    if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
                }
                next()
                if name == "color" || name == "colour" { args = try colorArguments(args, labels, l) }
                return .call(name, args, l)
            }
            return .ident(name, l)
        case .symbol("$"):
            next()
            return .binding(try ident(), l)
        case .symbol("."):
            next()
            let name = try ident()
            guard isSymbol("(") else { return .enumCase(name) }
            next()
            var fields: [(String, ExprAST)] = [("case", .literal(.string(name)))]
            var position = 0
            while !isSymbol(")") {
                var key = "_\(position)"
                if case let .ident(label) = tok.kind, isSymbol(":", at: 1) { key = label; next(); next() } else { position += 1 }
                guard !fields.contains(where: { $0.0 == key }) else { throw error("duplicate argument \(key)") }
                fields.append((key, try expr()))
                guard fields.count <= 16 else { throw error("at most 16 arguments") }
                if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
            }
            next()
            return .record(fields)
        case .symbol("("):
            next()
            let e = try expr()
            try expect(")")
            return e
        case .symbol("{") where isSymbol("...", at: 1):
            next()
            return try parseSpreadRecord(closing: "}", loc: l)
        case .symbol("["):
            next()
            if isSymbol(":") { next(); try expect("]"); return .record([]) }
            if isSymbol("...") { return try parseSpreadRecord(closing: "]", loc: l) }
            var items: [ExprAST] = []
            var fields: [(String, ExprAST)] = []
            var spreadParts: [ExprAST] = []
            while !isSymbol("]") {
                if isSymbol("...") {
                    guard items.isEmpty else { throw error("record spread cannot mix with list items") }
                    if !fields.isEmpty { spreadParts.append(.record(fields)); fields = [] }
                    next()
                    spreadParts.append(try expr())
                } else {
                    let first = try expr()
                    if isSymbol(":") {
                        next()
                        let key: String
                        switch first {
                        case let .literal(v): key = v.text
                        case let .ident(n, _): key = n
                        default: throw error("record keys must be names or strings")
                        }
                        fields.append((key, try expr()))
                    } else {
                        guard spreadParts.isEmpty else { throw error("record spread entries need key: value") }
                        items.append(first)
                    }
                }
                if isSymbol(",") { next() } else if !isSymbol("]") { throw error("expected ',' or ']'") }
            }
            next()
            if !spreadParts.isEmpty {
                if !fields.isEmpty { spreadParts.append(.record(fields)) }
                return .call("mergeRecord", spreadParts, l)
            }
            if !fields.isEmpty && items.isEmpty { return .record(fields) }
            return .list(items)
        default:
            throw error("expected an expression")
        }
    }

    mutating func parseSpreadRecord(closing: String, loc l: Location) throws -> ExprAST {
        var parts: [ExprAST] = []
        var fields: [(String, ExprAST)] = []
        while !isSymbol(closing) {
            if isSymbol("...") {
                if !fields.isEmpty { parts.append(.record(fields)); fields = [] }
                next()
                parts.append(try expr())
            } else {
                let first = try expr()
                try expect(":")
                let key: String
                switch first {
                case let .literal(v): key = v.text
                case let .ident(n, _): key = n
                default: throw error("record keys must be names or strings")
                }
                fields.append((key, try expr()))
            }
            if isSymbol(",") { next() } else if !isSymbol(closing) { throw error("expected ',' or '\(closing)'") }
        }
        next()
        if !fields.isEmpty { parts.append(.record(fields)) }
        guard !parts.isEmpty, parts.count <= 16 else { throw error("record spread needs 1…16 segments") }
        return .call("mergeRecord", parts, l)
    }

    func isMethodCall() -> Bool {
        guard case let .ident(base) = tok.kind, !imports.contains(base), !moduleAliases.contains(base), !enumNames.contains(base), p + 2 < tokens.count, case let .ident(f) = tokens[p + 2].kind else { return false }
        return Builtin.named(f) != nil || EachOp.named(f) != nil
    }

    func isLambdaHead() -> Bool {
        var k = 1
        while p + k < tokens.count {
            if isSymbol(")", at: k) { return isSymbol("=>", at: k + 1) }
            guard case .ident = tokens[p + k].kind else { return false }
            k += 1
            if isSymbol(",", at: k) { k += 1 } else if !isSymbol(")", at: k) { return false }
        }
        return false
    }

    func interpolate(_ s: String, _ l: Location, starts: [Location] = []) throws -> ExprAST {
        guard s.contains("\u{1}") else { return .literal(.string(s)) }
        var parts: [ExprAST] = []
        var literal = ""
        var code = ""
        var inCode = false
        var segment = 0
        for ch in s {
            if ch == "\u{1}" {
                if !literal.isEmpty { parts.append(.literal(.string(literal))); literal = "" }
                inCode = true
            } else if ch == "\u{2}" {
                let start = segment < starts.count ? starts[segment] : l
                segment += 1
                var lexer = Lexer(code, offsetBase: start.offset)
                lexer.line = start.line
                lexer.col = start.column
                var sub = Parser(try lexer.tokens())
                sub.imports = imports
                sub.moduleAliases = moduleAliases
                sub.enumNames = enumNames
                sub.depth = depth
                parts.append(try sub.expr())
                guard sub.tok.kind == .eof else { throw CompileError(message: "bad interpolation", line: sub.loc.line, column: sub.loc.column) }
                code = ""
                inCode = false
            } else if inCode {
                code.append(ch)
            } else {
                literal.append(ch)
            }
        }
        if !literal.isEmpty { parts.append(.literal(.string(literal))) }
        return .interpolation(parts)
    }
}
