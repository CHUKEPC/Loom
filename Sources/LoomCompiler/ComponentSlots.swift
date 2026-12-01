import LoomCore

final class ComponentSlots {
    struct Binding {
        let parameters: [String]
        let body: [ViewAST]
    }

    let scope: Scope
    let bindings: [String: Binding]
    var unused: Set<String>

    init(_ children: [ViewAST], scope: Scope, loc: Location) throws {
        self.scope = scope
        var bindings: [String: Binding] = [:]
        var content: [ViewAST] = []
        for child in children {
            guard case let .slot(name, arguments, body?, l) = child else {
                content.append(child)
                continue
            }
            func error(_ message: String) -> CompileError {
                CompileError(message: message, line: l.line, column: l.column)
            }
            var parameters: [String] = []
            for argument in arguments {
                guard case let .ident(parameter, _) = argument else { throw error("slot parameters must be names") }
                guard !parameters.contains(parameter) else { throw error("duplicate slot parameter \(parameter)") }
                parameters.append(parameter)
            }
            guard bindings[name] == nil else { throw error("duplicate slot \(name)") }
            bindings[name] = Binding(parameters: parameters, body: body)
        }
        unused = Set(bindings.keys)
        if !content.isEmpty {
            guard bindings["content"] == nil else {
                throw CompileError(message: "use either trailing content or an explicit content slot", line: loc.line, column: loc.column)
            }
            bindings["content"] = Binding(parameters: [], body: content)
        }
        self.bindings = bindings
    }
}

extension Codegen {
    mutating func expandSlot(_ name: String, arguments: [ExprAST], fallback: [ViewAST]?, scope: Scope, loc: Location?) throws -> [Int32] {
        if loc != nil, !scope.inComponent {
            throw error("slot \(name) must be inside a component", loc)
        }
        guard let slots = scope.slotsInScope, let binding = slots.bindings[name] else {
            guard let fallback else { throw error("missing slot \(name)", loc) }
            return try views(fallback, scope)
        }
        slots.unused.remove(name)
        guard binding.parameters.count == arguments.count else {
            throw error("slot \(name) takes \(arguments.count) parameters", loc)
        }
        guard !arguments.isEmpty || slots.scope.localCount != scope.localCount else {
            return try views(binding.body, slots.scope)
        }
        let inner = Scope(parent: slots.scope)
        inner.localCount = scope.localCount
        for (parameter, argument) in zip(binding.parameters, arguments) {
            inner.params[parameter] = (argument, scope)
        }
        return try views(binding.body, inner)
    }
}
