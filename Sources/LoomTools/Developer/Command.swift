import AppKit
import LoomCompiler
import LoomCore
import LoomUI

public struct LoomDeveloperCommand {
    public struct Result {
        public let ok: Bool
        public let message: String
        public let payload: [String: Any]

        public var json: Data {
            (try? JSONSerialization.data(withJSONObject: payload.merging(["ok": ok]) { _, ok in ok }, options: [.sortedKeys])) ?? Data()
        }
    }

    public static let commands: Set<String> = ["new", "check", "test", "shot", "tree", "profile", "run", "find", "docs", "help", "--help", "-h"]
    public static func usage(_ program: String = "loomc") -> String {
        """
    \(program) new <screen|component|plugin> [name]
    \(program) check [screen|file|dir]
    \(program) test <file|dir|screen> [--filter text] [--scenario name]
    \(program) shot <screen> [--scenario name] [--dark] <out.png>
    \(program) shot <screen> --all <dir>        every scenario of the mock file, light and dark, into <dir>
    \(program) tree <screen> [--scenario name]   the element tree: kind, id, frame and text of every view
    \(program) profile <screen> [--scenario name]
    \(program) run <screen> [--scenario name] --journal <out.json>
    \(program) find <visible text>
    \(program) docs [topic [heading|part] | name | search <english words> | <section id> [part] | grep <words>]
    Every command accepts --json and --repo <path>.
    Check, test, shot, tree, profile and run accept --library <manifest.json>, --profile <dir> (a host profile written by
    loomc export-profile) and --trust <untrusted|user|app> (default app; plugins and widgets are checked at the trust their host gives them).
    """
    }

    private let currentDirectory: URL
    public let program: String

    public init(currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath), program: String = "loomc") {
        self.currentDirectory = currentDirectory.standardizedFileURL
        self.program = program
    }

    public func run(_ input: [String]) -> Result {
        do {
            return try dispatch(input)
        } catch {
            let message = String(describing: error)
            return Result(ok: false, message: message, payload: ["error": message])
        }
    }

    private func dispatch(_ arguments: [String]) throws -> Result {
        let input = arguments.filter { $0 != "--json" }
        guard let command = input.first, !["help", "--help", "-h"].contains(command) else {
            let usage = Self.usage(program)
            return Result(ok: true, message: usage, payload: ["usage": usage])
        }
        let optionsByCommand: [String: Set<String>] = [
            "new": [], "check": ["--library", "--profile", "--trust"], "test": ["--filter", "--scenario", "--library", "--profile", "--trust"],
            "shot": ["--scenario", "--all", "--library", "--profile", "--trust"], "tree": ["--scenario", "--library", "--profile", "--trust"], "profile": ["--scenario", "--library", "--profile", "--trust"],
            "run": ["--scenario", "--journal", "--library", "--profile", "--trust"], "find": [], "docs": []
        ]
        guard let allowed = optionsByCommand[command] else { throw LoomToolError("unknown command \(command). Run \(program) help.") }
        var positionals: [String] = []
        var values: [String: String] = [:]
        var dark = false
        var args = input.dropFirst()
        while let arg = args.popFirst() {
            if arg == "--dark", command == "shot" { dark = true; continue }
            if arg == "--repo" || allowed.contains(arg) {
                guard values[arg] == nil, let value = args.popFirst(), !value.hasPrefix("--") else {
                    throw LoomToolError("\(arg) requires one value")
                }
                values[arg] = value
            } else if arg.hasPrefix("-") {
                throw LoomToolError("unknown option \(arg) for \(program) \(command)")
            } else {
                positionals.append(arg)
            }
        }
        let root = values["--repo"].map(local) ?? repository()
        let library = try values["--library"].map { try LoomLibraryManifest.load(local($0)) }
        let profile = try values["--profile"].map { try LoomHostProfileFile.load(local($0)).with(tooling: LoomHostProfile.current.tooling) } ?? .current
        let trust = try values["--trust"].map { name in
            guard let trust = LoomTrust.allCases.first(where: { $0.name == name }) else { throw LoomToolError("--trust takes untrusted, user or app") }
            return trust
        } ?? .app
        lazy var tools = LoomDeveloperTools(root: root, libraries: library.map { [$0] } ?? [], profile: profile, trust: trust)
        let scenario = values["--scenario"]
        func result(_ message: String, _ payload: [String: Any], ok: Bool = true) -> Result {
            Result(ok: ok, message: message, payload: payload)
        }
        func require(_ count: ClosedRange<Int>) throws {
            guard count.contains(positionals.count) else { throw LoomToolError("wrong number of arguments for \(program) \(command). Run \(program) help.") }
        }
        func screen(_ value: String) throws -> URL {
            let path = local(value)
            if FileManager.default.fileExists(atPath: path.path) { return path }
            if let root, let file = LoomDirectoryHost.repositoryScreens(root: root)[value] { return file }
            throw LoomToolError("screen or path not found: \(value)")
        }
        switch command {
        case "new":
            try require(1...2)
            let target = local(positionals.count == 2 ? positionals[1] : "example.\(positionals[0])")
            var isDirectory: ObjCBool = false
            let folder = target.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                isDirectory = true
            }
            guard isDirectory.boolValue else { throw LoomToolError("not a folder: \(folder.path)") }
            let paths = try scaffold(positionals[0], name: target.lastPathComponent, in: folder)
            let shown = folder.standardizedFileURL.path == currentDirectory.path ? paths.map(\.lastPathComponent) : paths.map(\.path)
            return result("Created \(shown.joined(separator: ", "))", ["files": paths.map(\.path)])
        case "check":
            try require(0...1)
            let path = try positionals.first.map(screen)
            return try runCheck(path, root: root, tools: tools)
        case "test":
            try require(1...1)
            let report = try tools.test(screen(positionals[0]), filter: values["--filter"], scenario: scenario)
            let failures = report.tests.compactMap { test in test.error.map { "\(test.file):\(test.line) \(test.name): \($0)" } }
            return result((["\(report.passed) passed, \(report.failed) failed"] + failures).joined(separator: "\n"),
                          try object(report), ok: report.failed == 0)
        case "shot":
            if let allDir = values["--all"] {
                try require(1...1)
                guard scenario == nil, !dark else { throw LoomToolError("--all renders every scenario in both themes; leave out --scenario and --dark") }
                return try runShotAll(try screen(positionals[0]), folder: local(allDir), tools: tools)
            }
            try require(2...2)
            let output = local(positionals[1])
            let report = try tools.shotSummary(screen(positionals[0]), scenario: scenario, dark: dark, to: output)
            return result("Rendered \(output.path) (\(report.width)×\(report.height), scenario \(report.scenario), theme \(report.theme))", report.dictionary)
        case "tree":
            try require(1...1)
            let elements = try tools.tree(screen(positionals[0]), scenario: scenario)
            return result(LoomDeveloperTools.describeTree(elements), ["elements": elements])
        case "profile":
            try require(1...1)
            let report = try tools.profile(screen(positionals[0]), scenario: scenario)
            return result(report.summary, try object(report))
        case "run":
            try require(1...1)
            guard let path = values["--journal"] else { throw LoomToolError("\(program) run requires --journal <out.json>") }
            let output = local(path)
            let journal = try tools.run(screen(positionals[0]), scenario: scenario, writing: output)
            return result("Recorded \(journal.entries.count) entries in \(output.path)", ["journal": output.path, "entries": journal.entries.count])
        case "find":
            guard !positionals.isEmpty, let root else { throw LoomToolError("\(program) find requires visible text and a repository") }
            return try runFind(positionals.joined(separator: " "), at: root, tools: tools)
        case "docs":
            let cliText = root.flatMap(cliDocs)
            let topics = LoomDocs.topics + (cliText == nil ? [] : ["cli"])
            guard !positionals.isEmpty else { return result(topics.joined(separator: "\n"), ["topics": topics]) }
            let topic = positionals.joined(separator: " ")
            if LoomDocs.repositoryRoot == nil, let root { LoomDocs.repositoryRoot = root }
            let whole = LoomDocs.text(topic) ?? (topic == "prelude" ? LoomAgentTools.noPreludeText : nil)
            let found = whole.map { LoomDocs.bounded(topic, $0) } ?? LoomDocs.lookup(topic)
            let text = topic == "cli" ? cliText : found
            guard let text else { throw LoomToolError("unknown docs topic \(topic). Available: \(topics.joined(separator: ", "))") }
            return result(text, ["topic": topic, "text": text])
        default:
            throw LoomToolError("unknown command \(command)")
        }
    }

    private func object<T: Encodable>(_ value: T) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any] else {
            throw LoomToolError("invalid report")
        }
        return object
    }

    private func local(_ path: String) -> URL {
        URL(fileURLWithPath: path, relativeTo: currentDirectory).standardizedFileURL
    }

    private func cliDocs(in root: URL) -> String? {
        for path in LoomHostProfile.current.tooling.cliGuidePaths {
            if let text = try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) {
                return text
            }
        }
        return nil
    }

    private func repository() -> URL? {
        LoomHostProfile.current.tooling.repositoryRoot(from: currentDirectory)
    }

    private func checkFiles(_ path: URL?, root: URL?) throws -> [URL] {
        func withSidecars(_ screen: URL) -> [URL] {
            let stem = screen.deletingPathExtension()
            let companions = ["test.loom", "mock.loom", "mock.json"].map(stem.appendingPathExtension)
            return [screen] + companions.filter { FileManager.default.fileExists(atPath: $0.path) }
        }
        var directory: ObjCBool = false
        if let path, FileManager.default.fileExists(atPath: path.path, isDirectory: &directory), !directory.boolValue {
            return path.pathExtension == "loom" && !path.deletingPathExtension().lastPathComponent.hasSuffix(".test") &&
                !path.deletingPathExtension().lastPathComponent.hasSuffix(".mock") ? withSidecars(path) : [path]
        }
        if path == nil, let root {
            return LoomDirectoryHost.repositoryScreens(root: root).values.flatMap(withSidecars).sorted { $0.path < $1.path }
        }
        let folder = path ?? currentDirectory
        let files = walk(folder) { $0.pathExtension == "loom" || $0.lastPathComponent.hasSuffix(".mock.json") }
        guard !files.isEmpty else { throw LoomToolError("no Loom sources in \(folder.path)") }
        return files
    }

    private func walk(_ folder: URL, matching: (URL) -> Bool) -> [URL] {
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [], options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var urls: [URL] = []
        while let url = walker?.nextObject() as? URL {
            if ["submodules", "third-party", "node_modules"].contains(url.lastPathComponent) { walker?.skipDescendants() }
            if matching(url) { urls.append(url) }
        }
        return urls.sorted { $0.path < $1.path }
    }

    private func scaffold(_ kind: String, name: String, in folder: URL) throws -> [URL] {
        guard ["screen", "component", "plugin"].contains(kind) else { throw LoomToolError("choose screen, component or plugin") }
        guard LoomAgentTools.isValidScreenId(name), !["test", "mock", "default"].contains(name.split(separator: ".").last.map(String.init) ?? "") else {
            throw LoomToolError("use a file name with letters, digits, dots, underscores or hyphens")
        }
        let type = name.split(whereSeparator: { ".-_".contains($0) }).map { $0.prefix(1).uppercased() + String($0.dropFirst()) }.joined()
        let symbol = type.first?.isNumber == true ? "Loom" + type : type
        let body = "Text(label).id(\"title\")"
        let view = kind == "component" ? "component \(symbol)(label) { \(body) }\n\(symbol)(label: label)" : "VStack { \(body) }.id(\"root\")"
        var files = [
            ("\(name).loom", "state label = \"Preview\"\n\(kind == "plugin" ? "meta plugin = \"\(name)\"\n" : "")\(view)\n"),
            ("\(name).test.loom", "test \"renders the fixture\" { expect(element(\"title\").visible); expect(element(\"title\").text == \"Example\") }\n"),
            ("\(name).mock.json", "{\n  \"state\": {\"label\": \"Example\"},\n  \"scenarios\": {\"dark\": {\"theme\": \"dark\"}}\n}\n")
        ]
        if kind == "plugin" {
            files.append(("\(symbol)Plugin.swift", """
            import AppKit
            import LoomCore
            import LoomUI

            final class \(symbol)Plugin: LoomViewPlugin {
                static let install: Void = LoomPlugins.register { _, document in
                    document.meta["plugin"]?.asString == "\(name)" ? \(symbol)Plugin() : nil
                }

                func didRender(_ view: LoomView) {}
                func transform(for element: Element) -> CATransform3D? { nil }
                func mouseDown(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool { false }
                func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
                func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
                func detach(_ view: LoomView) {}
            }

            """))
        }
        let paths = files.map { folder.appendingPathComponent($0.0) }
        if let existing = paths.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            throw LoomToolError("already exists: \(existing.path)")
        }
        var created: [URL] = []
        do {
            for (path, file) in zip(paths, files) {
                try Data(file.1.utf8).write(to: path, options: .withoutOverwriting)
                created.append(path)
            }
        } catch {
            for path in created { try? FileManager.default.removeItem(at: path) }
            throw error
        }
        return paths
    }

    private struct CheckIssue {
        let file: String
        let line: Int?
        let column: Int?
        let severity: String
        let message: String

        init(file: String, line: Int? = nil, column: Int? = nil, severity: String, message: String) {
            self.file = file
            self.line = line
            self.column = column
            self.severity = severity
            self.message = message
        }

        var formattedLine: String {
            let location = line.map { ":\($0)" + (column.map { $0 > 0 ? ":\($0)" : "" } ?? "") } ?? ""
            return "\(file)\(location) \(message)"
        }

        var dictionary: [String: Any] {
            var dict: [String: Any] = ["file": file, "severity": severity, "message": message]
            if let line { dict["line"] = line }
            if let column { dict["column"] = column }
            return dict
        }
    }

    private struct FindScreenMatch {
        let id: String
        let file: String
        var hosts: [String] = []
        var libraries: [String] = []
        let imports: [String]

        mutating func recordReferences(in source: String, canImplementLibrary: Bool, relativePath: @autoclosure () -> String) {
            if source.contains("\"\(id)\"") { hosts.append(relativePath()) }
            if canImplementLibrary, imports.contains(where: { source.contains("\"\($0).") }) {
                libraries.append(relativePath())
            }
        }

        var formattedLines: [String] {
            ["  \(file)"] + (hosts + libraries).map { "    \($0)" }
        }

        var dictionary: [String: Any] {
            ["id": id, "file": file, "hosts": hosts, "libraries": libraries, "imports": imports]
        }
    }

    private struct FindMatch {
        let key: String
        let text: String
        let screens: [FindScreenMatch]

        var formattedText: String {
            (["\(key) — \(text)"] + screens.flatMap(\.formattedLines)).joined(separator: "\n")
        }

        var dictionary: [String: Any] {
            ["key": key, "text": text, "screens": screens.map(\.dictionary)]
        }
    }

    private func runCheck(_ path: URL?, root: URL?, tools: LoomDeveloperTools) throws -> Result {
        let files = try checkFiles(path, root: root)
        var issues: [CheckIssue] = []
        var nodes = 0
        var checked = 0
        var skipped = 0
        var previousScreen: (url: URL, document: Document)?
        for file in files {
            do {
                if file.lastPathComponent.hasSuffix(".test.loom") {
                    let source = try String(contentsOf: file, encoding: .utf8)
                    guard try !LoomFixtureBlock.parse(source, keyword: "test").isEmpty else { throw LoomToolError("expected at least one test") }
                } else if file.lastPathComponent.hasSuffix(".mock.loom") || file.lastPathComponent.hasSuffix(".mock.json") {
                    let screen = file.deletingPathExtension().deletingPathExtension().appendingPathExtension("loom")
                    let doc: Document
                    do {
                        if let previousScreen, previousScreen.url == screen.standardizedFileURL {
                            doc = previousScreen.document
                        } else {
                            doc = try tools.compile(screen)
                        }
                    } catch let error as CompileError {
                        if files.contains(where: { $0.standardizedFileURL.path == screen.standardizedFileURL.path }) {
                            skipped += 1
                            issues.append(CheckIssue(file: file.path, severity: "skipped", message: "skipped: \(screen.lastPathComponent) does not compile"))
                        } else {
                            issues.append(CheckIssue(file: error.file ?? screen.path, line: error.line, column: error.column, severity: "error", message: error.message))
                        }
                        continue
                    }
                    let scenarios = try LoomScenarioFile.load(beside: screen)
                    for name in scenarios.names {
                        do {
                            try scenarios.resolve(name).validate(document: doc, registry: tools.registry)
                        } catch {
                            throw LoomToolError("\(name): \(error)")
                        }
                    }
                } else {
                    previousScreen = nil
                    func checkLocalization(_ references: [(key: String, line: Int)]) {
                        for reference in references where tools.strings[reference.key] == nil {
                            issues.append(CheckIssue(file: file.path, line: reference.line, severity: "error", message: "unknown localization key \(reference.key)"))
                        }
                    }
                    let doc = try tools.compile(file, localizationReferences: tools.strings.isEmpty ? nil : checkLocalization) { warning in
                        issues.append(CheckIssue(file: warning.file ?? file.path, line: warning.line, column: warning.column, severity: warning.strict ? "error" : "warning", message: warning.message))
                    }
                    previousScreen = (file.standardizedFileURL, doc)
                    nodes += doc.nodes.count
                }
                checked += 1
            } catch let error as CompileError {
                issues.append(CheckIssue(file: error.file ?? file.path, line: error.line, column: error.column, severity: "error", message: error.message))
            } catch {
                issues.append(CheckIssue(file: file.path, severity: "error", message: String(describing: error)))
            }
        }
        let lines = issues.prefix(12).map(\.formattedLine)
        let errors = issues.filter { $0.severity == "error" }.count
        let sidecars = files.filter { file in [".test.loom", ".mock.loom", ".mock.json"].contains { file.lastPathComponent.hasSuffix($0) } }.count
        let counts = sidecars > 0 ? " (\(files.count - sidecars) screens, \(sidecars) sidecars)" : ""
        let summary = "Checked \(checked)/\(files.count) files\(counts), \(errors) errors, \(issues.count - errors - skipped) warnings" + (skipped > 0 ? ", \(skipped) skipped" : "")
        return Result(ok: errors == 0, message: ([summary] + lines).joined(separator: "\n"),
                      payload: ["files": files.count, "checked": checked, "nodes": nodes, "issues": issues.map(\.dictionary)])
    }

    private func runShotAll(_ file: URL, folder: URL, tools: LoomDeveloperTools) throws -> Result {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stem = file.deletingPathExtension().lastPathComponent
        var written: [String] = []
        let scenarios = try LoomScenarioFile.load(beside: file)
        let document = try tools.compile(file)
        for name in scenarios.names {
            let scenario = try scenarios.resolve(name)
            for dark in scenario.theme == nil ? [false, true] : [false] {
                let output = folder.appendingPathComponent("\(stem)-\(name)\(dark ? "-dark" : "").png")
                _ = try tools.shotSummary(document, scenario: scenario, name: name, dark: dark, to: output)
                written.append(output.path)
            }
        }
        return Result(ok: true,
                      message: "Rendered \(written.count) shots into \(folder.path):\n" + written.map { "  " + ($0 as NSString).lastPathComponent }.joined(separator: "\n"),
                      payload: ["png": written])
    }

    private func runFind(_ query: String, at root: URL, tools: LoomDeveloperTools) throws -> Result {
        let matches = try find(query, at: root, strings: tools.strings, hostSources: tools.profile.tooling.hostSourceDirectories)
        let lines = matches.map(\.formattedText)
        return Result(ok: !matches.isEmpty,
                      message: lines.isEmpty ? "No localization matches" : lines.joined(separator: "\n"),
                      payload: ["matches": matches.map(\.dictionary)])
    }

    private func find(_ query: String, at root: URL, strings: [String: String], hostSources: [String]) throws -> [FindMatch] {
        let host = LoomDirectoryHost(bundled: { [:] }, overrides: root, renderDirectory: root, prelude: nil,
                                     context: { LoomUIContext(theme: .light, localize: { $0 }) }, strings: { strings })
        let found = host.strings(matching: query, limit: 15)
        if found.isEmpty { return [] }
        let keys = Set(found.map(\.key))
        var matchedScreens: [(keys: Set<String>, screen: FindScreenMatch)] = []
        var screenIndicesByPackage: [URL: [Int]] = [:]
        let screens = LoomDirectoryHost.repositoryScreens(root: root)
        func relative(_ url: URL) -> String { url.path.replacingOccurrences(of: root.path + "/", with: "") }
        for (id, file) in screens.sorted(by: { $0.key < $1.key }) {
            guard let source = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let matching = keys.filter { source.contains("\"\($0)\"") }
            if matching.isEmpty { continue }
            let index = try LoomSourceIndex.scan(source)
            let pkg = file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            screenIndicesByPackage[pkg, default: []].append(matchedScreens.count)
            matchedScreens.append((keys: matching, screen: FindScreenMatch(id: id, file: relative(file), imports: index.imports)))
        }
        func scan<Indices: Collection>(_ files: [URL], for indices: Indices) where Indices.Element == Int {
            let hasImports = indices.contains { !matchedScreens[$0].screen.imports.isEmpty }
            for file in files {
                guard let source = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let canImplement = hasImports && (file.lastPathComponent.hasSuffix("LoomLibrary.swift") || source.contains(".implement"))
                for i in indices {
                    matchedScreens[i].screen.recordReferences(in: source, canImplementLibrary: canImplement, relativePath: relative(file))
                }
            }
        }
        for (package, indices) in screenIndicesByPackage {
            scan(walk(package) { $0.pathExtension == "swift" }, for: indices)
        }
        if !matchedScreens.isEmpty {
            let appFiles = hostSources.flatMap { path in walk(root.appendingPathComponent(path)) { $0.pathExtension == "swift" } }
            scan(appFiles, for: matchedScreens.indices)
        }
        var matches: [String: [FindScreenMatch]] = [:]
        for (keys, screen) in matchedScreens {
            for key in keys { matches[key, default: []].append(screen) }
        }
        return found.map { FindMatch(key: $0.key, text: $0.value, screens: matches[$0.key] ?? []) }
    }
}
