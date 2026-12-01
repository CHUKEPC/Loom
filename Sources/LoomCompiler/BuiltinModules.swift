import Foundation
import LoomCore

public enum LoomBuiltinModules {
    public static let names = ["loom:vec3", "loom:vec2", "loom:flight", "loom:wind", "loom:chase", "loom:steer"]
    private static let lock = NSLock()
    private static var cache: [String: String] = [:]

    public static func text(_ path: String) -> String? {
        guard names.contains(path) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let t = cache[path] { return t }
        let name = String(path.dropFirst(5))
        guard let url = LoomCompilerResources.bundle.url(forResource: name, withExtension: "loom", subdirectory: "Docs/modules"),
              let t = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        cache[path] = t
        return t
    }

    static func source(_ path: String) -> LoomModuleSource? {
        text(path).map { LoomModuleSource(id: path, text: $0) }
    }

    static let noFiles: LoomModuleResolver = { path, _ in
        throw CompileError(message: "module imports other than loom: modules require a resolver", line: 1, column: 1)
    }
}
