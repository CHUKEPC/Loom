import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools

final class OverrideHistoryTests: XCTestCase {
    let key = Data((0..<32).map { UInt8($0 &* 7 &+ 3) })
    var build = "100"
    let abi = String(repeating: "b", count: 64)
    var base = """
    state on = false
    VStack {
        Text("title")
        Text("one")
        Text("two")
        Text("three")
        Text("four")
        Text("five")
        Toggle(value: on)
    }
    """

    override func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
        build = "100"
        LoomScreenResolver.lockedScreen = nil
        LoomScreenResolver.versioning = nil
    }

    override func tearDown() {
        LoomScreenResolver.versioning = nil
        LoomScreenResolver.lockedScreen = nil
        super.tearDown()
    }

    func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-history-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func track() {
        LoomScreenResolver.versioning = LoomOverrideVersioning(flavour: "beta", build: build, abi: abi)
    }

    func host(_ root: URL, extra: [String: String] = [:]) throws -> LoomDirectoryHost {
        let screens = root.appendingPathComponent("screens")
        try FileManager.default.createDirectory(at: screens, withIntermediateDirectories: true)
        var bundled: [String: URL] = [:]
        for (id, text) in ["s": base].merging(extra, uniquingKeysWith: { _, new in new }) {
            let url = screens.appendingPathComponent(id + ".loom")
            try text.write(to: url, atomically: true, encoding: .utf8)
            bundled[id] = url
        }
        return LoomDirectoryHost(bundled: { bundled }, overrides: root.appendingPathComponent("overrides"), renderDirectory: root.appendingPathComponent("renders"), prelude: nil,
                                 context: { LoomUIContext(theme: .light, localize: { $0 }) }, signer: LoomOverrideSigner { [key] in key }, requireSignatures: true)
    }

    func edit(_ tools: LoomAgentTools, _ old: String, _ new: String, _ request: String, id: String = "s") -> [String: Any] {
        tools.call("loom_edit_screen", ["id": id, "edits": [["old": old, "new": new]], "request": request])
    }

    func shown(_ host: LoomDirectoryHost, _ id: String = "s") throws -> String? {
        let bundled = try XCTUnwrap(host.bundledDocument(of: id))
        guard case let .override(url) = host.resolver.resolve(id: id, bundled: bundled).1 else { return nil }
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testUndoRedoAndOriginalWalkTheVersions() throws {
        let host = try host(tempDir())
        let tools = LoomAgentTools(host: host)
        let first = edit(tools, "Text(\"title\")", "Text(\"Big title\")", "make the title bigger")
        XCTAssertEqual(first["version"] as? Int, 1, "\(first)")
        XCTAssertEqual(first["versions"] as? Int, 2)
        XCTAssertEqual(first["canUndo"] as? Bool, true)
        XCTAssertEqual(first["canRedo"] as? Bool, false)
        let second = edit(tools, "Text(\"one\")", "Text(\"uno\")", "translate one")
        XCTAssertEqual(second["version"] as? Int, 2, "\(second)")
        XCTAssertEqual(second["versions"] as? Int, 3)
        XCTAssertTrue(try shown(host)?.contains("Text(\"uno\")") == true)

        let undo = tools.call("loom_undo", ["id": "s"])
        XCTAssertEqual(undo["version"] as? Int, 1, "\(undo)")
        XCTAssertEqual(undo["canRedo"] as? Bool, true)
        XCTAssertTrue((undo["diff"] as? String)?.contains("-    Text(\"uno\")") == true, "\(undo)")
        let afterUndo = try XCTUnwrap(try shown(host))
        XCTAssertTrue(afterUndo.contains("Text(\"Big title\")") && afterUndo.contains("Text(\"one\")"), afterUndo)
        XCTAssertEqual(host.resolver.signature(of: host.resolver.overrideURL(id: "s")!), .signed)

        let redo = tools.call("loom_redo", ["id": "s"])
        XCTAssertEqual(redo["version"] as? Int, 2, "\(redo)")
        XCTAssertEqual(redo["canRedo"] as? Bool, false)
        XCTAssertTrue(try shown(host)?.contains("Text(\"uno\")") == true)

        let original = tools.call("loom_revert_screen", ["id": "s"])
        XCTAssertEqual(original["version"] as? Int, 0, "\(original)")
        XCTAssertEqual(original["canUndo"] as? Bool, false)
        XCTAssertEqual(original["canRedo"] as? Bool, true)
        XCTAssertNil(try shown(host))
        XCTAssertNil(host.resolver.overrideURL(id: "s"))
        XCTAssertEqual(tools.call("loom_undo", ["id": "s"])["ok"] as? Bool, false)

        let back = tools.call("loom_redo", ["id": "s", "steps": 2])
        XCTAssertEqual(back["version"] as? Int, 2, "\(back)")
        XCTAssertTrue(try shown(host)?.contains("Text(\"uno\")") == true)

        let jump = tools.call("loom_goto", ["id": "s", "version": 1])
        XCTAssertEqual(jump["version"] as? Int, 1, "\(jump)")
        XCTAssertEqual(tools.call("loom_goto", ["id": "s", "version": 9])["ok"] as? Bool, false)

        let history = tools.call("loom_history", ["id": "s"])
        XCTAssertEqual(history["current"] as? Int, 1)
        let versions = try XCTUnwrap(history["versions"] as? [[String: Any]])
        XCTAssertEqual(versions.map { $0["version"] as? Int }, [0, 1, 2])
        XCTAssertEqual(versions.map { $0["request"] as? String }, ["", "make the title bigger", "translate one"])
        XCTAssertEqual(versions[1]["summary"] as? String, "Changed 1 line")
    }

    func testNewChangeAfterUndoDropsTheRedoBranch() throws {
        let host = try host(tempDir())
        let tools = LoomAgentTools(host: host)
        _ = edit(tools, "Text(\"one\")", "Text(\"1\")", "a")
        _ = edit(tools, "Text(\"two\")", "Text(\"2\")", "b")
        _ = edit(tools, "Text(\"three\")", "Text(\"3\")", "c")
        XCTAssertEqual(tools.call("loom_undo", ["id": "s", "steps": 2])["version"] as? Int, 1)
        let branch = edit(tools, "Text(\"four\")", "Text(\"4\")", "d")
        XCTAssertEqual(branch["version"] as? Int, 2, "\(branch)")
        XCTAssertEqual(branch["versions"] as? Int, 3)
        XCTAssertEqual(branch["canRedo"] as? Bool, false)
        let source = try XCTUnwrap(try shown(host))
        XCTAssertTrue(source.contains("Text(\"1\")") && source.contains("Text(\"4\")") && !source.contains("Text(\"2\")"), source)
        let history = try host.history(id: "s")
        XCTAssertEqual(history.versions.map { $0.request }, ["a", "d"])
        XCTAssertEqual(history.requests(upTo: 2), "a\nd")
    }

    func testHistoryKeepsTheLastFiftyVersions() throws {
        let host = try host(tempDir())
        let tools = LoomAgentTools(host: host)
        for index in 1...55 {
            let result = tools.call("loom_edit_screen", ["id": "s", "edits": [["old": "VStack {", "new": "VStack {\n    Text(\"v\(index)\")"]], "request": "add \(index)"])
            XCTAssertEqual(result["version"] as? Int, index, "\(result)")
        }
        let history = try host.history(id: "s")
        XCTAssertEqual(history.versions.count, LoomOverrideHistory.maxVersions)
        XCTAssertEqual(history.versions.first?.version, 6)
        XCTAssertEqual(history.count, 51)
        XCTAssertEqual(tools.call("loom_undo", ["id": "s", "steps": 100])["version"] as? Int, 0)
        XCTAssertEqual(tools.call("loom_redo", ["id": "s"])["version"] as? Int, 6)
        XCTAssertTrue(try shown(host)?.contains("Text(\"v6\")") == true)
    }

    func testTamperedHistoryIsRefusedButOriginalStillWorks() throws {
        let host = try host(tempDir())
        let tools = LoomAgentTools(host: host)
        _ = edit(tools, "Text(\"one\")", "Text(\"1\")", "a")
        _ = edit(tools, "Text(\"two\")", "Text(\"2\")", "b")
        let url = try XCTUnwrap(host.historyStore.url(id: "s"))
        XCTAssertEqual(host.resolver.signature(of: url), .signed)
        let copied = try XCTUnwrap(host.historyStore.url(id: "other"))
        try FileManager.default.copyItem(at: url, to: copied)
        try FileManager.default.copyItem(at: LoomScreenResolver.signatureURL(url), to: LoomScreenResolver.signatureURL(copied))
        XCTAssertThrowsError(try host.historyStore.load(id: "other"))
        let text = try String(contentsOf: url, encoding: .utf8)
        try text.replacingOccurrences(of: "Text(\\\"1\\\")", with: "Text(\\\"injected\\\")").write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(host.resolver.signature(of: url), .mismatch)
        XCTAssertThrowsError(try host.historyStore.load(id: "s"))
        let undo = tools.call("loom_undo", ["id": "s"])
        XCTAssertEqual(undo["ok"] as? Bool, false, "\(undo)")
        XCTAssertTrue((undo["error"] as? String)?.contains("signature") == true, "\(undo)")
        XCTAssertFalse(try shown(host)?.contains("injected") == true)

        try FileManager.default.removeItem(at: LoomScreenResolver.signatureURL(url))
        XCTAssertThrowsError(try host.historyStore.load(id: "s"))

        let original = tools.call("loom_revert_screen", ["id": "s"])
        XCTAssertEqual(original["version"] as? Int, 0, "\(original)")
        XCTAssertNil(try shown(host))
        XCTAssertEqual(try host.history(id: "s").versions.count, 0)
    }

    func testRestoreGoesThroughTheSignedWritePathWithItsRecord() throws {
        track()
        let host = try host(tempDir())
        let tools = LoomAgentTools(host: host)
        _ = edit(tools, "Text(\"one\")", "Text(\"1\")", "first wish")
        _ = edit(tools, "Text(\"two\")", "Text(\"2\")", "second wish")
        XCTAssertEqual(host.resolver.record(id: "s")?.request, "first wish\nsecond wish")
        XCTAssertEqual(tools.call("loom_undo", ["id": "s"])["version"] as? Int, 1)
        let url = try XCTUnwrap(host.resolver.overrideURL(id: "s"))
        XCTAssertEqual(host.resolver.signature(of: url), .signed)
        let record = try XCTUnwrap(host.resolver.record(id: "s"))
        XCTAssertEqual(record.request, "first wish")
        XCTAssertEqual(record.state, .current)
        XCTAssertEqual(record.source, LoomOverrideRecord.sha256(try Data(contentsOf: url)))
        XCTAssertNil(host.resolver.versionProblem(id: "s", data: try Data(contentsOf: url)))
        XCTAssertTrue(try shown(host)?.contains("Text(\"1\")") == true)

        XCTAssertEqual(tools.call("loom_goto", ["id": "s", "version": 0])["version"] as? Int, 0)
        XCTAssertNil(host.resolver.record(id: "s"))
        XCTAssertEqual(tools.call("loom_redo", ["id": "s"])["version"] as? Int, 1)
        XCTAssertEqual(host.resolver.record(id: "s")?.request, "first wish")
    }

    func testReapplyAfterABaseChangeKeepsTheCurrentVersion() throws {
        track()
        let root = tempDir()
        var host = try self.host(root)
        let tools = LoomAgentTools(host: host)
        _ = edit(tools, "Text(\"one\")", "Text(\"1\")", "a")
        _ = edit(tools, "Text(\"two\")", "Text(\"2\")", "b")

        base = base.replacingOccurrences(of: "Text(\"five\")", with: "Text(\"five\")\n    Text(\"six\")")
        build = "101"
        track()
        host = try self.host(root)
        XCTAssertNil(try shown(host))
        XCTAssertEqual(host.reconciler.reconcile(id: "s"), .reapplied)
        let reapplied = try XCTUnwrap(try shown(host))
        XCTAssertTrue(reapplied.contains("Text(\"2\")") && reapplied.contains("Text(\"six\")"), reapplied)
        XCTAssertEqual(try host.history(id: "s").current, 2)

        let tools2 = LoomAgentTools(host: host)
        let undo = tools2.call("loom_undo", ["id": "s"])
        XCTAssertEqual(undo["version"] as? Int, 1, "\(undo)")
        let older = try XCTUnwrap(try shown(host))
        XCTAssertTrue(older.contains("Text(\"1\")") && older.contains("Text(\"two\")") && older.contains("Text(\"six\")"), older)
        XCTAssertEqual(tools2.call("loom_redo", ["id": "s"])["version"] as? Int, 2)
        let newer = try XCTUnwrap(try shown(host))
        XCTAssertTrue(newer.contains("Text(\"2\")") && newer.contains("Text(\"six\")"), newer)
    }

    func testResultsMatchTheContractShapes() throws {
        let host = try host(tempDir())
        let tools = LoomAgentTools(host: host)
        let move: Set<String> = ["diff", "version", "versions", "canUndo", "canRedo"]
        func keys(_ result: [String: Any]) -> Set<String> { Set(result.keys).subtracting(["ok"]) }
        func check(_ result: [String: Any], _ label: String) {
            XCTAssertEqual(result["ok"] as? Bool, true, "\(label): \(result)")
            XCTAssertEqual(keys(result), move, label)
            XCTAssertNotNil(result["diff"] as? String, label)
            XCTAssertNotNil(result["version"] as? Int, label)
            XCTAssertNotNil(result["versions"] as? Int, label)
            XCTAssertNotNil(result["canUndo"] as? Bool, label)
            XCTAssertNotNil(result["canRedo"] as? Bool, label)
        }
        check(edit(tools, "Text(\"one\")", "Text(\"1\")", "a"), "edit")
        check(tools.call("loom_write_screen", ["id": "s", "source": base.replacingOccurrences(of: "Text(\"two\")", with: "Text(\"2\")"), "request": "b"]), "write")
        check(tools.call("loom_undo", ["id": "s"]), "undo")
        check(tools.call("loom_redo", ["id": "s", "steps": 1]), "redo")
        check(tools.call("loom_goto", ["id": "s", "version": 1]), "goto")
        check(tools.call("loom_revert_screen", ["id": "s"]), "revert")
        check(tools.call("loom_write_components", ["source": "component Badge(n) { Text(\"#\\(n)\") }", "request": "a badge"]), "components")
        check(tools.call("loom_revert_components", [:]), "revert components")
        check(tools.call("loom_redo", ["id": "components"]), "redo components")
        let history = tools.call("loom_history", ["id": "s"])
        XCTAssertEqual(keys(history), ["current", "versions"])
        for entry in try XCTUnwrap(history["versions"] as? [[String: Any]]) {
            XCTAssertEqual(Set(entry.keys), ["version", "request", "date", "summary"])
            XCTAssertNotNil(entry["date"] as? String)
        }
        let json = tools.callJSON("loom_undo", "{\"id\": \"components\"}")
        let decoded = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(keys(decoded), move, json)
        let dry = tools.call("loom_edit_screen", ["id": "s", "edits": [["old": "Text(\"three\")", "new": "Text(\"3\")"]], "dry_run": true])
        XCTAssertEqual(dry["installed"] as? Bool, false)
    }

    func testComponentsKeepTheirOwnHistory() throws {
        let host = try host(tempDir())
        let tools = LoomAgentTools(host: host)
        let first = tools.call("loom_write_components", ["source": "component Badge(n) { Text(\"#\\(n)\") }", "request": "a badge"])
        XCTAssertEqual(first["version"] as? Int, 1, "\(first)")
        let second = tools.call("loom_write_components", ["source": "component Badge(n) { Text(\"No. \\(n)\") }", "request": "longer badge"])
        XCTAssertEqual(second["version"] as? Int, 2, "\(second)")
        XCTAssertTrue(host.components().contains("No. "))
        XCTAssertEqual(tools.call("loom_undo", ["id": "components"])["version"] as? Int, 1)
        XCTAssertTrue(host.components().contains("#"))
        XCTAssertEqual(host.resolver.signature(of: host.resolver.componentsURL!), .signed)
        XCTAssertEqual(tools.call("loom_goto", ["id": "components", "version": 0])["version"] as? Int, 0)
        XCTAssertEqual(host.components(), "")
        XCTAssertEqual(tools.call("loom_redo", ["id": "components"])["version"] as? Int, 1)
        XCTAssertTrue(host.components().contains("#"))
        XCTAssertEqual(tools.call("loom_history", ["id": "components"])["current"] as? Int, 1)
    }

    func testAnEarlierOverrideBecomesTheFirstVersion() throws {
        let host = try host(tempDir())
        try host.resolver.writeOverride(id: "s", source: base.replacingOccurrences(of: "Text(\"one\")", with: "Text(\"earlier\")"), request: "earlier wish")
        let tools = LoomAgentTools(host: host)
        let history = tools.call("loom_history", ["id": "s"])
        XCTAssertEqual(history["current"] as? Int, 1, "\(history)")
        let next = edit(tools, "Text(\"two\")", "Text(\"2\")", "new wish")
        XCTAssertEqual(next["version"] as? Int, 2, "\(next)")
        XCTAssertEqual(tools.call("loom_undo", ["id": "s"])["version"] as? Int, 1)
        XCTAssertTrue(try shown(host)?.contains("Text(\"earlier\")") == true)
    }

    func testLockedAndSensitiveScreensRefuseHistoryMoves() throws {
        let sensitive = "meta sensitive = true\nstate on = false\nText(\"secret\")"
        let host = try host(tempDir(), extra: ["auth.code": base, "pay": sensitive])
        LoomScreenResolver.lockedScreen = { $0.hasPrefix("auth.") }
        let tools = LoomAgentTools(host: host)
        for name in ["loom_undo", "loom_redo", "loom_history"] {
            let locked = tools.call(name, ["id": "auth.code"])
            XCTAssertEqual(locked["ok"] as? Bool, false, "\(name): \(locked)")
            let refused = tools.call(name, ["id": "pay"])
            XCTAssertEqual(refused["ok"] as? Bool, false, "\(name): \(refused)")
        }
        XCTAssertEqual(tools.call("loom_goto", ["id": "pay", "version": 0])["ok"] as? Bool, false)
        let write = tools.call("loom_write_screen", ["id": "pay", "source": sensitive + "\nText(\"x\")"])
        XCTAssertEqual(write["ok"] as? Bool, false, "\(write)")
    }
}
