import LoomCore

enum TimerBinding {
    case discard
    case local(String, mutable: Bool)
    case assign(String)
}

extension Parser {
    var isTimerAction: Bool {
        timerKind != nil && isSymbol("(", at: 1)
    }

    private var timerKind: LoomTimerKind? {
        guard case let .ident(name) = tok.kind else { return nil }
        switch name {
        case "after": return .after
        case "every": return .every
        case "debounce": return .debounce
        case "throttle": return .throttle
        default: return nil
        }
    }

    func hasTimerBody(at offset: Int = 0) -> Bool {
        var depth = 0
        for i in (p + offset + 1)..<tokens.count {
            if tokens[i].kind == .symbol("(") { depth += 1 }
            if tokens[i].kind == .symbol(")") {
                depth -= 1
                if depth == 0 { return i + 1 < tokens.count && tokens[i + 1].kind == .symbol("{") }
            }
        }
        return false
    }

    mutating func timerAction(_ binding: TimerBinding, loc: Location) throws -> StmtAST {
        guard let kind = timerKind else { throw error("expected timer action") }
        next()
        try expect("(")
        let key: ExprAST?
        if kind == .debounce || kind == .throttle {
            key = try expr()
            try expect(",")
        } else {
            key = nil
        }
        let delay = try expr()
        try expect(")")
        return .timer(kind, key, delay, binding, try actionBlock(), loc)
    }
}

extension Codegen {
    mutating func timerOperation(_ kind: LoomTimerKind, key: ExprAST?, delay: ExprAST, binding: TimerBinding, body: [StmtAST], scope: inout Scope, loc: Location) throws -> ActionOp {
        let delayRef = try exprRef(delay, scope)
        let keyRef = try key.map { try exprRef($0, scope) }
        let target: LoomTimerTarget
        switch binding {
        case .discard: target = .discard
        case let .local(name, mutable):
            guard scope.localCount < Self.maxLocals else { throw error("more than \(Self.maxLocals) locals in scope", loc) }
            let inner = Scope(parent: scope)
            inner.bindLocal(name, mutable: mutable)
            scope = inner
            target = .bind
        case let .assign(name):
            if let index = scope.lookupLocal(name) {
                guard scope.lookupMutable(name) != nil else { throw error("\(name) is a let; declare it with var to change it", loc) }
                target = .local(index)
            } else {
                target = .state(try slot(name, loc, scope: scope))
            }
        }
        return .timer(kind: kind, key: keyRef, delay: delayRef, target: target, ops: try actionOps(body, scope))
    }
}
