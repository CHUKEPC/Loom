import LoomCore

extension Codegen {
    static let menuPointNames = ["x", "y", "rootX", "rootY"]

    mutating func actionProp(_ key: PropKey, _ stmts: [StmtAST], scope: Scope, exclusive: Bool, props: inout [Prop]) throws {
        let free = key == .onMenu || key == .onTap ? try freeMenuPointNames(stmts, scope) : []
        guard !free.isEmpty else {
            props.append(Prop(key, .action(try action(stmts, actionScope(key, scope), exclusive: exclusive))))
            return
        }
        let inner = Scope(parent: scope)
        for (i, name) in Codegen.menuPointNames.enumerated() where free.contains(name) { inner.locals[name] = scope.localCount + Int32(i) }
        inner.localCount = scope.localCount + Int32(Codegen.menuPointNames.count)
        props.append(Prop(key, .action(try action(stmts, inner, exclusive: exclusive))))
        props.append(Prop(key == .onMenu ? .menuPoint : .tapPoint, .constant(true)))
    }

    static let pointlessTapKinds: Set<NodeKind> = [.textField, .searchField, .codeField, .tokenField, .segments]

    func checkTapPoint(_ kind: NodeKind, _ props: [Prop], _ loc: Location) throws {
        guard Codegen.pointlessTapKinds.contains(kind), props.contains(where: { $0.key == .tapPoint }) else { return }
        throw error("the .onTap of a \(kind) gets no pointer position (x, y, rootX, rootY); read the position on a view around it", loc)
    }

    func checkSecretField(_ kind: NodeKind, _ props: [Prop], _ loc: Location) throws {
        guard props.contains(where: { $0.key == .secretField }) else { return }
        guard kind == .textField || kind == .codeField else {
            throw error(".secretField belongs on a TextField or a CodeField, not on a \(kind)", loc)
        }
        if props.contains(where: { $0.key == .binding }) {
            throw error(".secretField keeps the text out of state: leave out text: / code: on this \(kind)", loc)
        }
    }

    func checkSecretText(_ kind: NodeKind, _ props: [Prop], _ loc: Location) throws {
        guard props.contains(where: { $0.key == .secretText }) else { return }
        guard kind == .text else {
            throw error(".secretText belongs on a Text, not on a \(kind)", loc)
        }
        for key in [PropKey.selectable, .markdown, .spans] where props.contains(where: { $0.key == key }) {
            throw error(".secretText draws the host's plain text: leave out .\(key) on this Text", loc)
        }
    }

    func checkScrollInsets(_ kind: NodeKind, _ props: [Prop], _ loc: Location) throws {
        for key in [PropKey.contentInsets, .scrollerInsets] where props.contains(where: { $0.key == key }) && kind != .scroll {
            throw error(".\(key) belongs on a vertical ScrollView, not on a \(kind)", loc)
        }
    }

    mutating func freeMenuPointNames(_ stmts: [StmtAST], _ scope: Scope) throws -> Set<String> {
        var found = Set<String>()
        Codegen.collectFree(Set(Codegen.menuPointNames), stmts, bound: [], into: &found)
        var free = Set<String>()
        for name in found {
            if scope.lookupLocal(name) != nil || scope.lookupParam(name) != nil { continue }
            if scope.module == 0, slots[name] != nil { continue }
            var scratch: [Instr] = []
            if (try? emitModuleConstant(name, scope: scope, code: &scratch)) == true { continue }
            free.insert(name)
        }
        return free
    }

    static func collectFree(_ names: Set<String>, _ stmts: [StmtAST], bound: Set<String>, into found: inout Set<String>) {
        var bound = bound
        for s in stmts {
            switch s {
            case let .assign(_, e, _), let .compound(_, _, e, _), let .append(_, e, _), let .remove(_, e, _):
                collectFree(names, e, bound: bound, into: &found)
            case let .setField(_, a, _, b, _), let .setIndex(_, a, b, _):
                collectFree(names, a, bound: bound, into: &found)
                collectFree(names, b, bound: bound, into: &found)
            case let .emit(_, args), let .host(_, args, _), let .callAction(_, args, _):
                for a in args { collectFree(names, a, bound: bound, into: &found) }
            case let .awaitStmt(_, args, timeout, _):
                for a in args { collectFree(names, a, bound: bound, into: &found) }
                if let timeout { collectFree(names, timeout, bound: bound, into: &found) }
            case let .animate(_, body):
                collectFree(names, body, bound: bound, into: &found)
            case let .timer(_, key, delay, _, body, _):
                if let key { collectFree(names, key, bound: bound, into: &found) }
                collectFree(names, delay, bound: bound, into: &found)
                collectFree(names, body, bound: bound, into: &found)
            case let .ifElse(c, a, b):
                collectFree(names, c, bound: bound, into: &found)
                collectFree(names, a, bound: bound, into: &found)
                collectFree(names, b, bound: bound, into: &found)
            case let .local(name, e, _, _, _):
                collectFree(names, e, bound: bound, into: &found)
                bound.insert(name)
            case let .forEach(item, index, items, body, _):
                collectFree(names, items, bound: bound, into: &found)
                var inner = bound
                inner.insert(item)
                if let index { inner.insert(index) }
                collectFree(names, body, bound: inner, into: &found)
            case let .tryCatch(body, error, catchBody, _):
                collectFree(names, body, bound: bound, into: &found)
                var inner = bound
                if let error { inner.insert(error) }
                collectFree(names, catchBody, bound: inner, into: &found)
            case let .returnStmt(e, _):
                if let e { collectFree(names, e, bound: bound, into: &found) }
            case .toggle, .cancelTimer:
                break
            }
        }
    }

    static func collectFree(_ names: Set<String>, _ e: ExprAST, bound: Set<String>, into found: inout Set<String>) {
        switch e {
        case let .ident(name, _):
            if names.contains(name), !bound.contains(name) { found.insert(name) }
        case .literal, .binding, .enumCase:
            break
        case let .interpolation(items), let .list(items):
            for i in items { collectFree(names, i, bound: bound, into: &found) }
        case let .record(fields):
            for (_, v) in fields { collectFree(names, v, bound: bound, into: &found) }
        case let .unary(_, a), let .field(a, _, _):
            collectFree(names, a, bound: bound, into: &found)
        case let .binary(_, a, b), let .index(a, b):
            collectFree(names, a, bound: bound, into: &found)
            collectFree(names, b, bound: bound, into: &found)
        case let .ternary(a, b, c):
            collectFree(names, a, bound: bound, into: &found)
            collectFree(names, b, bound: bound, into: &found)
            collectFree(names, c, bound: bound, into: &found)
        case let .call(_, args, _):
            for a in args { collectFree(names, a, bound: bound, into: &found) }
        case let .lambda(params, body, _):
            collectFree(names, body, bound: bound.union(params), into: &found)
        case let .awaitCall(_, args, timeout, _):
            for a in args { collectFree(names, a, bound: bound, into: &found) }
            if let timeout { collectFree(names, timeout, bound: bound, into: &found) }
        }
    }
}
