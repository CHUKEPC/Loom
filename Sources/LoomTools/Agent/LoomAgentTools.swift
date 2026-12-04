import AppKit
import LoomCompiler
@_spi(LoomTools) import LoomUI
import LoomCore

public protocol LoomAgentHost: AnyObject {
    var context: LoomUIContext { get }
    var prelude: String? { get }
    var vocabulary: LoomDocs.HostVocabulary { get }
    var themes: [(name: String, theme: LoomTheme)] { get }
    var renderDirectory: URL { get }
    func screens() -> [(id: String, origin: String)]
    func source(of id: String) -> String?
    func bundledDocument(of id: String) -> Document?
    func moduleContext(for id: String?, useCurrentSource: Bool) -> (resolver: LoomModuleResolver?, sourceID: String?)
    func writeScreen(id: String, source: String) throws
    func writeScreen(id: String, source: String, request: String) throws
    func revertScreen(id: String) throws
    func versionReport() -> [String: Any]?
    func pendingChanges() -> [[String: Any]]
    func markChangeFailed(id: String, reason: String) throws
    func retryChange(id: String) throws
    func components() -> String
    func writeComponents(_ source: String) throws
    func revertComponents() throws
    func strings(matching query: String, limit: Int) -> [(key: String, value: String)]
    func demo(source: String, title: String, id: String?)
    var libraries: LoomLibraries { get }
    var overrideLibraries: LoomLibraries { get }
    var overrideTrust: LoomTrust { get }
    func changeRefusal(id: String) -> String?
    func draft(of id: String) -> String?
    func writeDraft(id: String, source: String) -> Bool
    func writeComponents(_ source: String, request: String) throws
    func history(id: String) throws -> LoomOverrideHistory
    func moveHistory(id: String, _ move: LoomOverrideHistory.Move) throws -> (history: LoomOverrideHistory, diff: String)
}

extension LoomAgentHost {
    public var libraries: LoomLibraries { context.libraries }
    public var overrideLibraries: LoomLibraries { libraries.refusingSensitive() }
    public var overrideTrust: LoomTrust { .user }
    public func changeRefusal(id: String) -> String? { nil }
    public func draft(of id: String) -> String? { nil }
    public func writeDraft(id: String, source: String) -> Bool { false }
    public func moduleContext(for id: String?, useCurrentSource: Bool) -> (resolver: LoomModuleResolver?, sourceID: String?) { (nil, nil) }
    public func writeScreen(id: String, source: String, request: String) throws { try writeScreen(id: id, source: source) }
    public func versionReport() -> [String: Any]? { nil }
    public func pendingChanges() -> [[String: Any]] { [] }
    public func markChangeFailed(id: String, reason: String) throws { throw LoomToolError("this host does not keep change records") }
    public func retryChange(id: String) throws { throw LoomToolError("this host does not keep change records") }
    public func revertComponents() throws { throw LoomToolError("this host has no user component library to remove") }
    public func writeComponents(_ source: String, request: String) throws { try writeComponents(source) }
    public func history(id: String) throws -> LoomOverrideHistory { throw LoomToolError("this host keeps no change history") }
    public func moveHistory(id: String, _ move: LoomOverrideHistory.Move) throws -> (history: LoomOverrideHistory, diff: String) { throw LoomToolError("this host keeps no change history") }
}

public struct LoomToolSpec {
    public let name: String
    public let description: String
    public let parameters: [(name: String, type: String, description: String)]
    public let required: [String]
}

public struct LoomToolError: Error, CustomStringConvertible {
    public let description: String
    init(_ description: String) { self.description = description }
}

public final class LoomAgentTools {
    public let host: LoomAgentHost

    public init(host: LoomAgentHost) {
        self.host = host
    }

    public static var specs: [LoomToolSpec] { specs(exampleScreen: LoomHostProfile.current.tooling.exampleScreenID) }

    static func specs(exampleScreen: String) -> [LoomToolSpec] { [
        LoomToolSpec(name: "loom_docs", description: "Loom documentation embedded in the engine. Start with start, then state, then the topic for the task (layout, lists, overlays, input, controls, animation, testing, …); recipes shows three complex screens built from the primitives. Generated: reference (every view, property, function, component, colour token, font and image), libraries (every host library function), prelude (host components). A view, modifier or function name prints its entry (a SwiftUI name Loom lacks, such as onScroll, prints what to do instead); \"<topic> <heading>\" prints one section; \"search <words>\" ranks sections of every docs source by relevance (write the words in English, translating the user's request) and returns ids, titles, excerpts and the best section; a section id prints that section (at most 8 KB; add a part number for the rest); \"grep <words>\" finds lines that contain every word. A topic longer than 12 KB prints its contents and part 1; add the part number for more (\"metrics 2\"). Without a topic, lists topics." + hostTopicsDescription, parameters: [("topic", "string", "a topic such as start or lists, a name such as Toggle, \"lists sticky\", \"search morph a list row\", or a section id from a search")], required: []),
        LoomToolSpec(name: "loom_strings", description: "Searches localisation keys and English text, for l10n(\"Key\").", parameters: [("query", "string", "words or key fragment"), ("limit", "integer", "maximum results, default 20")], required: ["query"]),
        LoomToolSpec(name: "loom_list_screens", description: "Lists the screens the host has, with origin bundled or override.", parameters: [], required: []),
        LoomToolSpec(name: "loom_read_screen", description: "Returns a screen's current source and its state contract.", parameters: [("id", "string", "screen id, e.g. \(exampleScreen)")], required: ["id"]),
        LoomToolSpec(name: "loom_check", description: "Compiles Loom source and reports errors with line and column; with id, also checks the screen contract and returns a diff against the screen's current source. With id and edits instead of source, checks the screen with the edits applied.", parameters: [("source", "string", "Loom source"), ("id", "string", "screen id to check the contract against"), ("edits", "array", editsDescription)], required: []),
        LoomToolSpec(name: "loom_render", description: "Renders Loom source or a screen to a PNG and returns its path, the element tree, emitted events and timings. With id and edits, renders the screen with the edits applied. Actions run in order: {\"tap\": \"text or id\"}, {\"set\": {\"slot\": value}}, {\"scroll\": dy}.", parameters: [("source", "string", "Loom source"), ("id", "string", "screen id (instead of source)"), ("edits", "array", editsDescription), ("state", "object", "initial state slot values"), ("width", "number", "default 400"), ("height", "number", "default 700"), ("theme", "string", "theme name, e.g. Day or Night"), ("actions", "array", "interactions to run before capturing")], required: []),
        LoomToolSpec(name: "loom_write_screen", description: "Checks and installs a screen override; the running screen updates live. Ask the user first. Pass request, the user's wish in their words, so the change can be redone when the bundled screen changes. For a small change, loom_edit_screen sends only the edits.", parameters: [("id", "string", "screen id"), ("source", "string", "Loom source"), ("request", "string", "what the user asked for, kept with the change"), ("apply", "boolean", "while the screen is open in an editor that keeps drafts, true installs the change; without it the change becomes the editor's unapplied draft")], required: ["id", "source"]),
        LoomToolSpec(name: "loom_edit_screen", description: "Changes a screen by exact text replacements on its current source (the user's change if there is one, else the original), checks the result like loom_write_screen and installs it. Every old text must occur exactly once; the edits apply in order, all or none. Returns a short diff, or compile errors with line numbers and the line's text. dry_run checks without installing. Read the screen with loom_read_screen first and copy old text from it exactly.", parameters: [("id", "string", "screen id"), ("edits", "array", editsDescription), ("request", "string", "what the user asked for, kept with the change"), ("dry_run", "boolean", "check and return the diff without installing"), ("apply", "boolean", "while the screen is open in an editor that keeps drafts, true installs the change; without it the change becomes the editor's unapplied draft")], required: ["id", "edits"]),
        LoomToolSpec(name: "loom_revert_screen", description: "Goes back to the original screen (version 0, the same as loom_goto with version 0). The history is kept, so loom_redo brings the change back.", parameters: [("id", "string", "screen id")], required: ["id"]),
        LoomToolSpec(name: "loom_history", description: "Lists the versions of a screen (or of components) with the user's request, date and a short summary; version 0 is the original. Returns {current, versions}.", parameters: [("id", "string", "screen id, or components for the user component library")], required: ["id"]),
        LoomToolSpec(name: "loom_undo", description: "Steps a screen back to its previous version and installs it live. Returns {diff, version, versions, canUndo, canRedo}.", parameters: [("id", "string", "screen id, or components"), ("steps", "integer", "how many versions back, default 1")], required: ["id"]),
        LoomToolSpec(name: "loom_redo", description: "Steps a screen forward to the version an undo left and installs it live. A new change after an undo drops the versions ahead of it. Returns {diff, version, versions, canUndo, canRedo}.", parameters: [("id", "string", "screen id, or components"), ("steps", "integer", "how many versions forward, default 1")], required: ["id"]),
        LoomToolSpec(name: "loom_goto", description: "Installs one version from loom_history live; version 0 is the original screen. Returns {diff, version, versions, canUndo, canRedo}.", parameters: [("id", "string", "screen id, or components"), ("version", "integer", "a version number from loom_history")], required: ["id", "version"]),
        LoomToolSpec(name: "loom_version", description: "Reports the host's flavour, build, Loom revision and ABI, and every screen change with the base it was made against and its state: current, reapplied (merged onto a newer screen), pending (waiting to be redone) or failed.", parameters: [], required: []),
        LoomToolSpec(name: "loom_pending_changes", description: "Lists changes that could not follow a newer bundled screen, with the user's request, the old diff and the reason. Redo one with loom_read_screen (now the new screen) and loom_write_screen; mark it failed if it can't be redone, or retry a failed one.", parameters: [("failed", "string", "screen id whose redo failed"), ("reason", "string", "why it failed"), ("retry", "string", "screen id of a failed change to queue again")], required: []),
        LoomToolSpec(name: "loom_read_components", description: "Returns the user component library (components.loom) and the host prelude's shared constants with their values. The library follows the prelude in every override and, where the host recompiles its screens with it, in every screen that is not locked or sensitive.", parameters: [], required: []),
        LoomToolSpec(name: "loom_write_components", description: "Checks and replaces the user component library. It may redefine a prelude constant (let pageInset = 24) or a prelude component; the later definition wins. Changing a shared constant is the preferred way to change spacing everywhere. Every installed library is a version that loom_undo, loom_redo and loom_goto reach with the id components. dry_run returns the diff without writing.", parameters: [("source", "string", "Loom source with constant and component declarations only"), ("request", "string", "what the user asked for, kept with the version"), ("dry_run", "boolean", "check and return the diff without writing")], required: ["source"]),
        LoomToolSpec(name: "loom_revert_components", description: "Goes back to no user component library (version 0 of components, the same as loom_goto with version 0), so every screen uses the host prelude again. The history is kept, so loom_redo brings the library back.", parameters: [], required: []),
        LoomToolSpec(name: "loom_demo", description: "Opens the Loom editor with a live preview so the user can see and try the source.", parameters: [("source", "string", "Loom source"), ("id", "string", "screen id (instead of source, or to save into)"), ("title", "string", "window title")], required: []),
    ] }

    static let editsDescription = "[{\"old\": exact text from the current source, \"new\": its replacement}, ...]; each old must occur exactly once"

    public func callJSON(_ name: String, _ arguments: String) -> String {
        let args = LoomJSON.decodeUTF8(Data(arguments.utf8), maxBytes: 1 << 20, maxNodes: 32_768)?.json as? [String: Any] ?? [:]
        let result = call(name, args)
        let data = (try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    public func call(_ name: String, _ args: [String: Any]) -> [String: Any] {
        do {
            var result = try dispatch(name, args)
            result["ok"] = true
            return result
        } catch {
            return ["ok": false, "error": "\(error)"]
        }
    }

    var fullPrelude: String {
        [host.prelude, host.components()].compactMap { $0 }.joined(separator: "\n")
    }

    private func dispatch(_ name: String, _ args: [String: Any]) throws -> [String: Any] {
        switch name {
        case "loom_docs":
            guard let topic = args["topic"] as? String, !topic.isEmpty else { return ["topics": LoomDocs.topics] }
            guard let text = Self.docsText(topic, host: host).map({ LoomDocs.bounded(topic, $0) }) ?? LoomDocs.lookup(topic) else { throw LoomToolError("nothing named \(topic) in the docs; \"search \(topic)\" finds lines that mention it. Topics: \(LoomDocs.topics.joined(separator: ", ")); also a view, modifier or function name, \"<topic> <heading>\" or \"search <words>\"") }
            return ["text": text]
        case "loom_strings":
            let query = try string(args, "query")
            let found = host.strings(matching: query, limit: (args["limit"] as? Int) ?? 20)
            return ["strings": found.map { ["key": $0.key, "text": $0.value] }]
        case "loom_list_screens":
            return ["screens": host.screens().map { ["id": $0.id, "origin": $0.origin] }]
        case "loom_read_screen":
            let id = try screenId(args)
            let draft = host.draft(of: id)
            guard let source = draft ?? host.source(of: id) else { throw LoomToolError("no screen \(id)") }
            let contract = host.bundledDocument(of: id)?.state.map { ["name": $0.name, "initial": $0.initial.json] } ?? []
            var out: [String: Any] = ["id": id, "source": source, "contract": contract]
            if draft != nil { out["draft"] = true }
            return out
        case "loom_check":
            if args["edits"] != nil {
                let id = try screenId(args)
                return try check(try patched(id: id, args["edits"]), id: id)
            }
            return try check(try string(args, "source"), id: args["id"] as? String)
        case "loom_render":
            return try render(args)
        case "loom_write_screen":
            let id = try screenId(args)
            let source = try string(args, "source")
            let report = try check(source, id: id)
            guard report["errors"] == nil, report["contract"] == nil else { return report.merging(["installed": false]) { a, _ in a } }
            if args["apply"] as? Bool != true, host.writeDraft(id: id, source: source) {
                return LoomAgentTools.drafted(id, report: report)
            }
            try host.writeScreen(id: id, source: source, request: (args["request"] as? String) ?? "")
            return applied(id, diff: report["diff"])
        case "loom_edit_screen":
            let id = try screenId(args)
            let source = try patched(id: id, args["edits"])
            var report = try check(source, id: id)
            guard report["errors"] == nil, report["contract"] == nil, args["dry_run"] as? Bool != true else {
                report["installed"] = false
                return report
            }
            if args["apply"] as? Bool != true, host.writeDraft(id: id, source: source) {
                return LoomAgentTools.drafted(id, report: report)
            }
            try host.writeScreen(id: id, source: source, request: (args["request"] as? String) ?? "")
            return applied(id, diff: report["diff"])
        case "loom_revert_screen":
            let id = try screenId(args)
            let before = host.source(of: id) ?? ""
            try host.revertScreen(id: id)
            return applied(id, diff: LoomAgentTools.shortDiff(from: before, to: host.source(of: id) ?? "", name: id))
        case "loom_history":
            return try host.history(id: try historyId(args)).report
        case "loom_undo", "loom_redo", "loom_goto":
            let id = try historyId(args)
            let move: LoomOverrideHistory.Move
            switch name {
            case "loom_undo": move = .undo(try count(args, "steps") ?? 1)
            case "loom_redo": move = .redo(try count(args, "steps") ?? 1)
            default:
                guard let version = try count(args, "version") else { throw LoomToolError("missing version; see loom_history") }
                move = .goto(version)
            }
            let moved = try host.moveHistory(id: id, move)
            var out = moved.history.cursor
            out["diff"] = moved.diff
            return out
        case "loom_version":
            return host.versionReport() ?? ["tracked": false]
        case "loom_pending_changes":
            if let id = args["failed"] as? String, !id.isEmpty {
                try host.markChangeFailed(id: id, reason: (args["reason"] as? String) ?? "")
            }
            if let id = args["retry"] as? String, !id.isEmpty {
                try host.retryChange(id: id)
            }
            return ["changes": host.pendingChanges()]
        case "loom_read_components":
            let source = host.components()
            return ["source": source, "constants": LoomAgentTools.constantsReport(prelude: host.prelude, components: source)]
        case "loom_write_components":
            let source = try string(args, "source")
            do {
                let libraries = host.overrideLibraries
                let document = try LoomCompilation.document(source + "\nText(\"\")", prelude: host.prelude, libraries: libraries, trust: host.overrideTrust)
                if let problem = libraries.violation(document, trust: host.overrideTrust) { throw LoomToolError(problem) }
                let asPrelude = try LoomCompilation.document("Text(\"\")", prelude: [host.prelude, source].compactMap { $0 }.joined(separator: "\n"), libraries: libraries, trust: host.overrideTrust)
                if let problem = libraries.violation(asPrelude, trust: host.overrideTrust) { throw LoomToolError(problem) }
            } catch { throw LoomToolError("components do not compile: \(error)") }
            if args["dry_run"] as? Bool == true {
                let diff = LoomTextMerge.unifiedDiff(from: host.components(), to: source, name: "components.loom") ?? ""
                return ["written": false, "components": LoomSyntax.components(source).map { $0.name }, "constants": LoomAgentTools.constants(in: source).map { $0.name }, "diff": diff]
            }
            let before = host.components()
            try host.writeComponents(source, request: (args["request"] as? String) ?? "")
            return applied(LoomOverrideHistory.componentsID, diff: LoomAgentTools.shortDiff(from: before, to: host.components(), name: LoomOverrideHistory.componentsID))
        case "loom_revert_components":
            let before = host.components()
            try host.revertComponents()
            return applied(LoomOverrideHistory.componentsID, diff: LoomAgentTools.shortDiff(from: before, to: host.components(), name: LoomOverrideHistory.componentsID))
        case "loom_demo":
            let id = try args["id"] == nil ? nil : screenId(args)
            guard let source = (args["source"] as? String) ?? id.flatMap({ host.source(of: $0) }) else { throw LoomToolError("pass source or id") }
            host.demo(source: source, title: (args["title"] as? String) ?? id ?? "Loom demo", id: id)
            return ["shown": true]
        default:
            throw LoomToolError("unknown tool \(name); tools: \(LoomAgentTools.specs.map { $0.name }.joined(separator: ", "))")
        }
    }

    func applied(_ id: String, diff: Any?) -> [String: Any] {
        var out = (try? host.history(id: id))?.cursor ?? [:]
        out["diff"] = diff as? String ?? ""
        return out
    }

    private func historyId(_ args: [String: Any]) throws -> String {
        let id = try string(args, "id")
        guard id != LoomOverrideHistory.componentsID else { return id }
        let screen = try screenId(args)
        if let problem = host.changeRefusal(id: screen) { throw LoomToolError(problem) }
        return screen
    }

    private func count(_ args: [String: Any], _ key: String) throws -> Int? {
        guard let value = args[key] else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue == number.doubleValue.rounded(),
              number.doubleValue >= 0, number.doubleValue <= 1_000_000 else { throw LoomToolError("\(key) must be a whole number") }
        return number.intValue
    }

    public static func componentsProblem(_ source: String, host: LoomAgentHost) -> String? {
        do {
            let libraries = host.overrideLibraries
            let document = try LoomCompilation.document(source + "\nText(\"\")", prelude: host.prelude, libraries: libraries, trust: host.overrideTrust)
            if let problem = libraries.violation(document, trust: host.overrideTrust) { return problem }
            let asPrelude = try LoomCompilation.document("Text(\"\")", prelude: [host.prelude, source].compactMap { $0 }.joined(separator: "\n"), libraries: libraries, trust: host.overrideTrust)
            return libraries.violation(asPrelude, trust: host.overrideTrust)
        } catch {
            return "components do not compile: \(error)"
        }
    }

    private func screenId(_ args: [String: Any]) throws -> String {
        let id = try string(args, "id")
        guard LoomAgentTools.isValidScreenId(id), host.screens().contains(where: { $0.id == id }) else { throw LoomToolError("unknown screen \(id); see loom_list_screens") }
        return id
    }

    static var hostTopicsDescription: String {
        var topics: [String] = []
        for topic in LoomDocs.hostTopics {
            let lines = (LoomDocs.hostPage(topic) ?? "").split(separator: "\n")
            if let title = lines.first(where: { $0.hasPrefix("# ") }) {
                topics.append("\(topic) (\(title.dropFirst(2)))")
            } else {
                topics.append(topic)
            }
        }
        guard !topics.isEmpty else { return "" }
        return " Host topics: " + topics.joined(separator: ", ") + "."
    }

    public static let noPreludeText = "No host profile is loaded, so there are no prelude components. The built-in views are listed in `loomc docs reference`. A host's prelude comes with its profile: pass `--profile <dir>`, a folder written by `loomc export-profile`, or use the host's own loomc.\n"

    public static func docsText(_ topic: String, host: LoomAgentHost) -> String? {
        LoomDocs.text(topic, prelude: host.prelude, components: host.components(), host: host.vocabulary, libraries: host.libraries) ?? (topic == "prelude" ? noPreludeText : nil)
    }

    public static func isValidScreenId(_ id: String) -> Bool {
        LoomScreenResolver.isValidScreenId(id)
    }

    public static func constants(in source: String?) -> [(name: String, value: String)] {
        var found: [(name: String, value: String)] = []
        for line in (source ?? "").split(separator: "\n", omittingEmptySubsequences: true) where line.hasPrefix("let ") {
            let declaration = line.dropFirst(4)
            guard let equals = declaration.firstIndex(of: "=") else { continue }
            let name = declaration[..<equals].trimmingCharacters(in: .whitespaces)
            let value = declaration[declaration.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            guard let first = name.first, first.isLetter || first == "_", name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }), !value.isEmpty else { continue }
            found.append((name, value))
        }
        return found
    }

    static func constantsReport(prelude: String?, components: String) -> [[String: String]] {
        let overridden = Dictionary(constants(in: components).map { ($0.name, $0.value) }, uniquingKeysWith: { _, last in last })
        return constants(in: prelude).map { constant in
            var entry = ["name": constant.name, "value": constant.value]
            if let value = overridden[constant.name] { entry["user"] = value }
            return entry
        }
    }

    private func string(_ args: [String: Any], _ key: String) throws -> String {
        guard let v = args[key] as? String, !v.isEmpty else { throw LoomToolError("missing \(key)") }
        return v
    }

    func check(_ source: String, id: String?) throws -> [String: Any] {
        if let id, let problem = host.changeRefusal(id: id) { throw LoomToolError(problem) }
        let t0 = CACurrentMediaTime()
        var out: [String: Any] = [:]
        if let id, let current = host.source(of: id) {
            let diff = LoomAgentTools.shortDiff(from: current, to: source, name: id)
            if !diff.isEmpty { out["diff"] = diff }
        }
        do {
            let doc = try compile(source, id: id, useCurrentSource: false)
            out["compileMs"] = round((CACurrentMediaTime() - t0) * 10000) / 10
            out["nodes"] = doc.nodes.count
            out["bytes"] = doc.encoded().count
            out["state"] = doc.state.map { $0.name }
            if let id = id {
                guard LoomAgentTools.isValidScreenId(id), let bundled = host.bundledDocument(of: id) else { throw LoomToolError("no screen \(id)") }
                if let problem = LoomScreenResolver.contractViolation(doc, against: bundled) { out["contract"] = problem }
            }
            return out
        } catch let e as LoomCompilation.Failure {
            return out.merging(compileErrors(e, source: source)) { _, new in new }
        }
    }

    private func compile(_ source: String, id: String?, useCurrentSource: Bool) throws -> Document {
        let modules = host.moduleContext(for: id, useCurrentSource: useCurrentSource)
        let libraries = host.overrideLibraries
        let trust = host.overrideTrust
        let document = try LoomCompilation.document(source, prelude: fullPrelude, libraries: libraries, trust: trust,
                                                    modules: modules.resolver, sourceID: modules.sourceID)
        if let problem = libraries.violation(document, trust: trust) {
            throw LoomCompilation.Failure(message: problem, line: LoomAgentTools.firstLine(mentioning: problem, in: source), column: 1)
        }
        return document
    }

    private func compileErrors(_ failure: LoomCompilation.Failure, source: String? = nil) -> [String: Any] {
        var error: [String: Any] = ["line": failure.line, "column": failure.column, "message": failure.message]
        if let source, failure.line > 0 {
            let lines = source.components(separatedBy: "\n")
            if failure.line <= lines.count { error["text"] = String(lines[failure.line - 1].prefix(200)) }
        }
        return ["errors": [error]]
    }

    static func firstLine(mentioning problem: String, in source: String) -> Int {
        guard let name = problem.split(separator: " ").first.map(String.init), name.contains(".") else { return 0 }
        let lines = source.components(separatedBy: "\n")
        guard let index = lines.firstIndex(where: { $0.contains(name) }) else { return 0 }
        return index + 1
    }

    static let maxDiffLines = 80

    static func shortDiff(from old: String, to new: String, name: String) -> String {
        guard old != new else { return "" }
        guard let diff = LoomTextMerge.unifiedDiff(from: old, to: new, name: name + ".loom") else { return "the change is too large to diff" }
        let lines = diff.components(separatedBy: "\n")
        guard lines.count > maxDiffLines else { return diff }
        return lines.prefix(maxDiffLines).joined(separator: "\n") + "\n… \(lines.count - maxDiffLines) more diff lines"
    }

    func patched(id: String, _ value: Any?) throws -> String {
        guard let base = host.draft(of: id) ?? host.source(of: id) else { throw LoomToolError("no screen \(id)") }
        guard let edits = value as? [[String: Any]], !edits.isEmpty else { throw LoomToolError("edits is a list of {\"old\": text, \"new\": text}") }
        return try LoomAgentTools.apply(edits, to: base)
    }

    static let maxEdits = 64

    static func drafted(_ id: String, report: [String: Any]) -> [String: Any] {
        var out: [String: Any] = ["installed": false, "draft": true, "id": id,
                                  "note": "Saved as the unapplied change in the open editor. The user applies it with Run; to apply it yourself when asked, call again with apply true."]
        out["diff"] = report["diff"]
        return out
    }

    static func apply(_ edits: [[String: Any]], to base: String) throws -> String {
        guard edits.count <= maxEdits else { throw LoomToolError("at most \(maxEdits) edits at a time; send the whole source with loom_write_screen instead") }
        var text = base
        for (index, edit) in edits.enumerated() {
            let number = index + 1
            guard let old = edit["old"] as? String, !old.isEmpty else { throw LoomToolError("edit \(number) has no old text") }
            let new = (edit["new"] as? String) ?? ""
            guard let first = text.range(of: old) else {
                throw LoomToolError("edit \(number): old text is not in the screen; copy it exactly from loom_read_screen, including spaces")
            }
            if text.range(of: old, range: text.index(after: first.lowerBound)..<text.endIndex) != nil {
                throw LoomToolError("edit \(number): old text occurs more than once; include more of the surrounding lines")
            }
            text.replaceSubrange(first, with: new)
        }
        guard text != base else { throw LoomToolError("the edits change nothing") }
        return text
    }

    private func render(_ args: [String: Any]) throws -> [String: Any] {
        let id = try args["id"] == nil ? nil : screenId(args)
        let supplied: String?
        if let id, args["edits"] != nil {
            supplied = try patched(id: id, args["edits"])
        } else {
            supplied = args["source"] as? String
        }
        guard let source = supplied ?? id.flatMap({ host.source(of: $0) }) else { throw LoomToolError("pass source or id") }
        let doc: Document
        do {
            doc = try compile(source, id: id, useCurrentSource: supplied == nil)
        } catch let e as LoomCompilation.Failure {
            return compileErrors(e)
        }
        var context = host.context
        if let name = args["theme"] as? String {
            guard let theme = host.themes.first(where: { $0.name.lowercased() == name.lowercased() })?.theme else { throw LoomToolError("unknown theme \(name); themes: \(host.themes.map { $0.name }.joined(separator: ", "))") }
            context.theme = theme
        }
        context.nativeControls = []
        func dimension(_ key: String, _ fallback: Double) -> CGFloat {
            let v = (args[key] as? NSNumber)?.doubleValue ?? fallback
            return CGFloat(v.isFinite ? max(1, min(4096, v.rounded())) : fallback)
        }
        let size = CGSize(width: dimension("width", 400), height: dimension("height", 700))
        let state = ((args["state"] as? [String: Any]) ?? [:]).mapValues { Value(json: $0) }
        let t0 = CACurrentMediaTime()
        let view = LoomView(document: doc, context: context, initialState: state, frame: NSRect(origin: .zero, size: size))
        view.trust = .user
        var events: [[String: Any]] = []
        view.onEmit = { [unowned view] name, values in
            let redactor = view.runtime.redactor()
            events.append(["event": name, "args": values.map { redactor.value($0).json }])
        }
        view.updateNow()
        let firstMs = (CACurrentMediaTime() - t0) * 1000
        var notes: [String] = []
        for action in (args["actions"] as? [[String: Any]]) ?? [] {
            if let target = action["tap"] as? String {
                guard let e = view.findTappable(target) else {
                    notes.append("nothing tappable matches \"\(target)\"")
                    continue
                }
                view.tap(e)
            } else if let values = action["set"] as? [String: Any] {
                for (k, v) in values { view.runtime.set(k, Value(json: v)) }
            } else if let dy = (action["scroll"] as? NSNumber)?.doubleValue, let scroll = view.firstScroll() {
                view.scroll(scroll, by: CGFloat(dy))
            }
            view.updateNow()
        }
        let url = host.renderDirectory.appendingPathComponent("loom-\(UUID().uuidString.prefix(8)).png")
        try? FileManager.default.createDirectory(at: host.renderDirectory, withIntermediateDirectories: true)
        guard let png = view.snapshotPNG(scale: 2) else { throw LoomToolError("render failed") }
        try png.write(to: url)
        let redactor = view.runtime.redactor()
        var finalState: [String: Any] = [:]
        for slot in doc.state { finalState[slot.name] = view.runtime.value(of: slot.name).map { redactor.slot(slot.name, $0).json } ?? NSNull() }
        var out: [String: Any] = ["png": url.path, "width": size.width, "height": size.height, "renderMs": round(firstMs * 10) / 10, "layers": view.metrics.liveLayers, "events": events, "state": finalState, "tree": view.agentTree(limit: 400)]
        if !notes.isEmpty { out["notes"] = notes }
        return out
    }
}

extension Value {
    public init(json: Any) {
        switch json {
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): self = .bool(n.boolValue)
        case let n as NSNumber: self = n.doubleValue == n.doubleValue.rounded() && abs(n.doubleValue) < 1e15 ? .int(n.intValue) : .double(n.doubleValue)
        case let s as String: self = .string(s)
        case let a as [Any]: self = .list(a.map { Value(json: $0) })
        case let d as [String: Any]: self = .record(d.mapValues { Value(json: $0) })
        default: self = .null
        }
    }

    public var json: Any {
        switch self {
        case .null: return NSNull()
        case let .bool(b): return b
        case let .int(i): return i
        case let .double(d): return d.isFinite ? d : (d.isNaN ? "nan" : (d > 0 ? "infinity" : "-infinity"))
        case let .string(s): return s
        case let .list(l): return l.map { $0.json }
        case let .record(r): return r.dictionary.mapValues { $0.json }
        case let .spans(s): return s.asValueList().json
        }
    }
}
