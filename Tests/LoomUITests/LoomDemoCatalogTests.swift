import XCTest
@testable import LoomTools

final class LoomDemoCatalogTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("LoomDemoCatalogTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("engine/hello"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("telegram/Pages"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ text: String, _ path: String) throws {
        try text.write(to: folder.appendingPathComponent(path), atomically: true, encoding: .utf8)
    }

    func testReadsEnginePagesWithModulesAndTelegramPages() throws {
        try write(#"{"format":1,"pages":[{"id":"hello","section":"Basics","title":"Hello","summary":"Greets","path":"engine/hello/hello.loom","modules":[{"import":"./parts.loom","file":"parts.loom"}]}]}"#, "engine-manifest.json")
        try write("import \"./parts.loom\"\nText(\"Hello\")\n", "engine/hello/hello.loom")
        try write("component Part() { Text(\"Part\") }\n", "engine/hello/parts.loom")
        try write(#"{"format":1,"pages":[{"id":"telegram-inbox","section":"Telegram","title":"Inbox","summary":"Unread","path":"telegram/Pages/telegram.inbox.loom"}]}"#, "telegram-manifest.json")
        try write("Text(\"Inbox\")\n", "telegram/Pages/telegram.inbox.loom")

        let snapshot = LoomDemoCatalog.read(folder)

        XCTAssertEqual(snapshot.engine.map(\.id), ["hello"])
        XCTAssertEqual(snapshot.engine.first?.section, "Basics")
        XCTAssertEqual(snapshot.engine.first?.modules["./parts.loom"], "component Part() { Text(\"Part\") }\n")
        XCTAssertEqual(snapshot.telegram.map(\.title), ["Inbox"])
    }

    func testSkipsPagesWhoseFilesAreMissingOrOutsideTheFolder() throws {
        try write(#"{"format":1,"pages":[{"id":"missing","section":"S","title":"T","summary":"","path":"engine/missing/missing.loom"},{"id":"escape","section":"S","title":"T","summary":"","path":"../escape.loom"},{"id":"badmodule","section":"S","title":"T","summary":"","path":"engine/hello/hello.loom","modules":[{"import":"./x.loom","file":"../x.loom"}]}]}"#, "engine-manifest.json")
        try write("Text(\"Hello\")\n", "engine/hello/hello.loom")

        XCTAssertTrue(LoomDemoCatalog.read(folder).engine.isEmpty)
    }

    func testRejectsUnsupportedManifestFormats() throws {
        try write(#"{"format":2,"pages":[{"id":"hello","section":"S","title":"T","summary":"","path":"engine/hello/hello.loom"}]}"#, "engine-manifest.json")
        try write("Text(\"Hello\")\n", "engine/hello/hello.loom")

        XCTAssertTrue(LoomDemoCatalog.read(folder).engine.isEmpty)
    }

    func testPathSafety() {
        XCTAssertTrue(LoomDemoCatalog.isSafe("engine/layout/layout.loom"))
        XCTAssertFalse(LoomDemoCatalog.isSafe("/etc/passwd"))
        XCTAssertFalse(LoomDemoCatalog.isSafe("engine/../../secret"))
        XCTAssertFalse(LoomDemoCatalog.isSafe("engine//x.loom"))
        XCTAssertFalse(LoomDemoCatalog.isSafe("./x.loom"))
        XCTAssertFalse(LoomDemoCatalog.isSafe(""))
    }

    func testEmptyFolderGivesAnEmptySnapshot() {
        XCTAssertTrue(LoomDemoCatalog.read(folder).engine.isEmpty)
        XCTAssertTrue(LoomDemoCatalog.read(folder).telegram.isEmpty)
    }
}
