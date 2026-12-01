import Foundation
import LoomCore

public enum LoomScreenBuild {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    public struct Input: Codable, Equatable {
        public let path: String
        public let size: Int
        public let hash: String

        init(path: String, text: String?) {
            self.path = path
            self.size = text?.utf8.count ?? -1
            self.hash = text.map { LoomScreenBuild.digest($0) } ?? ""
        }
    }

    public struct Compiled {
        public let binary: Data?
        public let inputs: [Input]
    }

    public static func moduleFiles(root: URL) -> LoomModuleResolver {
        let root = root.standardizedFileURL.resolvingSymlinksInPath()
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        return { path, importer in
            let base: URL
            if let importer {
                guard importer.hasPrefix(prefix) else { throw Failure(description: "module importer leaves the source directory") }
                base = root.appendingPathComponent(String(importer.dropFirst(prefix.count))).deletingLastPathComponent()
            } else {
                base = root
            }
            let file = base.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
            guard file.path.hasPrefix(prefix) else { throw Failure(description: "module path leaves the source directory") }
            let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard info.isRegularFile == true, let size = info.fileSize, size <= 1_048_576 else {
                throw Failure(description: "module must be a regular file of at most 1 MiB")
            }
            let bytes = try Data(contentsOf: file)
            guard bytes.count <= 1_048_576, let text = String(data: bytes, encoding: .utf8) else {
                throw Failure(description: "module must be UTF-8 and at most 1 MiB")
            }
            return LoomModuleSource(id: file.path, text: text)
        }
    }

    public static func isCompiled(_ name: String) -> Bool {
        name.hasSuffix(".loom") && !name.hasSuffix(".test.loom") && !name.hasSuffix(".mock.loom")
    }

    public static func digest(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    public static func identity(tool: URL, prelude: String?) -> String {
        let path = tool.standardizedFileURL.resolvingSymlinksInPath().path
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? -1
        let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(path):\(size):\(modified):\(prelude.map(digest) ?? "-")"
    }

    public static func compile(file: URL, prelude: LoomCompiler.PreparedPrelude, libraries: LoomLibraries) throws -> Compiled {
        let source: String
        do {
            source = try String(contentsOf: file, encoding: .utf8)
        } catch {
            throw Failure(description: "\(file.path): error: \(error.localizedDescription)")
        }
        let input = file.standardizedFileURL.resolvingSymlinksInPath()
        let base = input.deletingLastPathComponent()
        var moduleRoot = base
        while moduleRoot.path != "/", moduleRoot.lastPathComponent != "Loom" {
            moduleRoot.deleteLastPathComponent()
        }
        if moduleRoot.path == "/" { moduleRoot = base }
        let files = moduleFiles(root: moduleRoot)
        let svg = LoomSVG.fileResolver(base: base)
        var inputs = [Input(path: input.path, text: source)]
        let modules: LoomModuleResolver = { path, importer in
            let module = try files(path, importer)
            inputs.append(Input(path: module.id, text: module.text))
            return module
        }
        let resources: (String) -> String? = { name in
            let text = svg(name)
            inputs.append(Input(path: base.appendingPathComponent(name).path, text: text))
            return text
        }
        var document: Document
        do {
            document = try LoomCompiler.compile(source, prelude: prelude, libraries: libraries, trust: .app, resources: resources, modules: modules, sourceID: input.path)
        } catch let error as CompileError where error.message == "no views" && LoomCompiler.isModuleSource(source) {
            return Compiled(binary: nil, inputs: inputs)
        } catch let error as CompileError {
            throw Failure(description: "\(error.file ?? file.path):\(error.line):\(error.column): error: \(error.message)")
        } catch {
            throw Failure(description: "\(file.path): error: \(error)")
        }
        do {
            try LoomShaderBuild.embedLibrary(&document, file: file.path)
        } catch {
            throw Failure(description: "\(file.path): error: \(error)")
        }
        let data = document.encoded()
        do {
            _ = try Document(data: data, limits: .bundled)
        } catch {
            throw Failure(description: "\(file.path): error: does not decode with the bundled limits (maxDepth \(DecodeLimits.bundled.maxDepth)): \(error)")
        }
        return Compiled(binary: data, inputs: inputs)
    }

    public static func binary(at url: URL, profile: LoomHostProfile) throws -> Data {
        guard url.pathExtension == "loomb" else { return try Data(contentsOf: url) }
        let file = url.deletingPathExtension().appendingPathExtension("loom")
        let prelude = try LoomCompiler.PreparedPrelude(profile.prelude ?? "")
        guard let binary = try compile(file: file, prelude: prelude, libraries: profile.libraries()).binary else {
            throw Failure(description: "\(file.path): error: a module has no bytecode")
        }
        return binary
    }

    private struct Record: Codable {
        let inputs: [Input]
        let module: Bool
    }

    private static func current(_ input: Input) -> Input {
        Input(path: input.path, text: try? String(contentsOf: URL(fileURLWithPath: input.path), encoding: .utf8))
    }

    public struct FolderResult {
        public var ok = true
        public var compiled: [String] = []
        public var sources = 0
    }

    public static func buildFolder(source: URL, output: URL, cache: URL, identity: String, prelude: () throws -> LoomCompiler.PreparedPrelude, libraries: () -> LoomLibraries, log: (String) -> Void) -> FolderResult {
        var result = FolderResult()
        let manager = FileManager.default
        let names: [String]
        do {
            names = try manager.contentsOfDirectory(atPath: source.path).filter { !$0.hasPrefix(".") && !$0.hasSuffix(".loomb") }.sorted()
        } catch {
            log("\(source.path): error: \(error.localizedDescription)")
            result.ok = false
            return result
        }
        let identityURL = cache.appendingPathComponent("identity")
        if (try? String(contentsOf: identityURL, encoding: .utf8)) != identity {
            try? manager.removeItem(at: cache)
        }
        do {
            try? manager.removeItem(at: output)
            try manager.createDirectory(at: output, withIntermediateDirectories: true)
            try manager.createDirectory(at: cache, withIntermediateDirectories: true)
            try identity.write(to: identityURL, atomically: true, encoding: .utf8)
            for name in names {
                try manager.copyItem(at: source.appendingPathComponent(name), to: output.appendingPathComponent(name))
            }
        } catch {
            log("\(output.path): error: \(error.localizedDescription)")
            result.ok = false
            return result
        }
        var prepared: (prelude: LoomCompiler.PreparedPrelude, libraries: LoomLibraries)?
        for name in names where isCompiled(name) {
            result.sources += 1
            let id = String(name.dropLast(".loom".count))
            let recordURL = cache.appendingPathComponent(id + ".inputs")
            let binaryURL = cache.appendingPathComponent(id + ".loomb")
            if let data = try? Data(contentsOf: recordURL), let record = try? JSONDecoder().decode(Record.self, from: data),
               record.inputs.first?.path == source.appendingPathComponent(name).standardizedFileURL.resolvingSymlinksInPath().path,
               record.inputs.allSatisfy({ current($0) == $0 }) {
                if record.module { continue }
                if let binary = try? Data(contentsOf: binaryURL) {
                    do {
                        try binary.write(to: output.appendingPathComponent(id + ".loomb"))
                        continue
                    } catch {}
                }
            }
            do {
                if prepared == nil { prepared = (try prelude(), libraries()) }
                guard let prepared else { continue }
                let compiled = try compile(file: source.appendingPathComponent(name), prelude: prepared.prelude, libraries: prepared.libraries)
                result.compiled.append(name)
                if let binary = compiled.binary {
                    try binary.write(to: binaryURL)
                    try binary.write(to: output.appendingPathComponent(id + ".loomb"))
                } else {
                    try? manager.removeItem(at: binaryURL)
                }
                try JSONEncoder().encode(Record(inputs: compiled.inputs, module: compiled.binary == nil)).write(to: recordURL)
            } catch {
                try? manager.removeItem(at: recordURL)
                log(String(describing: error))
                result.ok = false
            }
        }
        return result
    }
}
