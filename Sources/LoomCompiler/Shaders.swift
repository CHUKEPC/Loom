import LoomCore

extension Codegen {
    static let shaderModifiers: Set<String> = ["shader", "colorEffect", "distortionEffect", "layerEffect"]

    func shaderTable() throws -> Value {
        var table: [String: Value] = [:]
        for s in file.shaders {
            guard trust == .app else { throw error("shader \(s.name): custom Metal needs app trust; this document is \(trust.name), which may only use the built-in shaders", s.loc) }
            guard let info = LoomShaderCode.analyze(name: s.name, source: s.source, line: s.loc.line) else {
                throw error("shader \(s.name) must define LOOM_COLOR_EFFECT(\(s.name)), LOOM_DISTORTION_EFFECT(\(s.name)), LOOM_LAYER_EFFECT(\(s.name)) or LOOM_FILL(\(s.name))", s.loc)
            }
            table[s.name] = info.value
        }
        return .record(table)
    }

    func checkShaderCall(_ name: ExprAST, _ positional: [ExprAST], via: String, fill: Bool, loc: Location) throws {
        guard case let .literal(.string(n)) = name else { return }
        guard let decl = file.shaders.first(where: { $0.name == n }) else {
            if trust < .app && !LoomShaderCode.curated.contains(n) {
                throw error("shader \(n) is not one of the built-in shaders (\(LoomShaderCode.curated.sorted().joined(separator: ", "))) that a \(trust.name) document may use", loc)
            }
            return
        }
        guard let info = LoomShaderCode.analyze(name: n, source: decl.source, line: decl.loc.line) else { return }
        if fill && info.kind != "fill" { throw error("MetalView needs a LOOM_FILL shader; \(n) is a \(info.kind) shader", loc) }
        if !fill && info.kind == "fill" { throw error("\(n) is a LOOM_FILL shader; use it with MetalView(\"\(n)\")", loc) }
        if let want = LoomShaderCode.modifierKinds[via], want != info.kind { throw error(".\(via) needs a \(want) shader; \(n) is a \(info.kind) shader", loc) }
        if positional.count > info.argCount { throw error("shader \(n) reads \(info.argCount) argument\(info.argCount == 1 ? "" : "s") but gets \(positional.count)", loc) }
        for (i, a) in positional.enumerated() {
            guard case let .literal(v) = a else { continue }
            let isColor = info.colorArgs.contains(i)
            switch v {
            case .int, .double, .bool:
                if isColor { throw error("argument \(i + 1) of shader \(n) is a colour (loom_color(u.args[\(i)])); got a number", loc) }
            case .string:
                if !isColor { throw error("argument \(i + 1) of shader \(n) is a number; got a colour", loc) }
            default: break
            }
        }
    }

    mutating func shaderValue(_ args: [Arg], fill: Bool, via: String = "shader", scope: Scope, loc: Location) throws -> PropValue {
        var name: ExprAST?
        var positional: [ExprAST] = []
        var fields: [(String, ExprAST)] = []
        for a in args {
            guard case let .expr(e) = a.value else { throw error("shader takes values, not actions", loc) }
            switch a.label {
            case nil:
                if name == nil { name = e } else { positional.append(e) }
            case "shader", "name":
                name = e
            case "animated":
                fields.append(("animated", e))
            case "args":
                guard case let .list(items) = e else { throw error("shader args: takes a list", loc) }
                positional += items
            case let label?:
                throw error("unknown shader argument \(label)", loc)
            }
        }
        guard let n = name else { throw error("shader needs a function name", loc) }
        guard positional.count <= 8 else { throw error("shader takes at most 8 arguments", loc) }
        try checkShaderCall(n, positional, via: via, fill: fill, loc: loc)
        fields.insert(("value", n), at: 0)
        fields.append(("args", .list(positional)))
        if fill { fields.append(("fill", .literal(.bool(true)))) }
        return try propValue(.record(fields), scope)
    }
}
