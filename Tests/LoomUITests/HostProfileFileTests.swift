import XCTest
import LoomCompiler
@testable import LoomCore
@testable import LoomTools

final class HostProfileFileTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-profile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private let library = LoomLibrary(name: "shop", summary: "A sample host library.", functions: [
        LoomFunction("price", ["item", "currency"], parameterTypes: ["string", "string?"], optional: 1, returnType: "string", example: "shop.price(\"tea\")", summary: "The price of an item."),
        LoomFunction("buy", ["item"], kind: .action, access: .user, permission: "shop.buy", summary: "Buys an item."),
        LoomFunction("stock", kind: .source, access: .app, summary: "Items in stock."),
        LoomFunction("search", ["query"], kind: .async, summary: "Searches the shop."),
    ])

    func testWrittenProfileLoadsBackTheSamePreludeDocsAndLibraries() throws {
        let prelude = "component Price(item) { Text(shop.price(item)) }"
        let library = self.library
        let profile = LoomHostProfile(name: "Shop", prelude: { prelude }, preludeDocs: { "# Shop prelude" }, libraries: {
            LoomLibraries.standard.merged(with: LoomLibraries([library]))
        })
        let folder = try directory()
        try LoomHostProfileFile.write(profile, to: folder)
        let loaded = try LoomHostProfileFile.load(folder)
        XCTAssertEqual(loaded.name, "Shop")
        XCTAssertEqual(loaded.prelude, prelude)
        XCTAssertEqual(loaded.preludeDocs, "# Shop prelude")
        XCTAssertEqual(loaded.libraries().libraries["shop"], library)
        let source = "import shop\nVStack { Price(item: \"tea\")\nButton(\"Buy\") { shop.buy(\"tea\") } }"
        let expected = try LoomCompiler.compile(source, prelude: profile.prelude, libraries: profile.libraries(), trust: .app).encoded()
        XCTAssertEqual(try LoomCompiler.compile(source, prelude: loaded.prelude, libraries: loaded.libraries(), trust: .app).encoded(), expected)
    }

    func testHostDocTopicsAreServedSearchedAndExported() throws {
        let guide = "# Shop guidelines\n\n## Colours\n\nPrices use the accent colour.\n\n## Spacing\n\nRows are 40 high."
        let profile = LoomHostProfile(name: "Shop", prelude: { nil }, docs: ["shopdesign": { guide }, "start": { "shadowed" }], libraries: { LoomLibraries.standard })
        let previous = LoomHostProfile.current
        LoomHostProfile.current = profile
        defer { LoomHostProfile.current = previous }
        XCTAssertEqual(LoomDocs.topics.last, "shopdesign")
        XCTAssertEqual(LoomDocs.text("shopdesign"), guide)
        XCTAssertNotEqual(LoomDocs.text("start"), "shadowed")
        let section = try XCTUnwrap(LoomDocs.lookup("shopdesign spacing"))
        XCTAssertTrue(section.hasPrefix("## Spacing") && section.hasSuffix("Rows are 40 high.") && !section.contains("Colours"), section)
        XCTAssertTrue(LoomDocs.search("accent colour")?.contains("shopdesign › Colours") ?? false)
        let folder = try directory()
        try LoomHostProfileFile.write(profile, to: folder)
        XCTAssertEqual(try LoomHostProfileFile.load(folder).doc("shopdesign"), guide)
    }

    func testProfileFilesStayInsideTheProfileFolder() throws {
        let folder = try directory()
        try Data(#"{"name":"Escape","libraries":["../outside.json"]}"#.utf8).write(to: folder.appendingPathComponent(LoomHostProfileFile.fileName))
        XCTAssertThrowsError(try LoomHostProfileFile.load(folder))
    }

    func testProfileRejectsInvalidUTF8AndSymbolicLinkEscapes() throws {
        let folder = try directory()
        let profile = folder.appendingPathComponent(LoomHostProfileFile.fileName)
        var invalid = Data(#"{"name":"Shop","libraries":[]}"#.utf8)
        invalid[10] = 0xff
        try invalid.write(to: profile)
        XCTAssertThrowsError(try LoomHostProfileFile.load(folder))

        let outside = try directory().appendingPathComponent("prelude.loom")
        try Data("outside".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("prelude.loom"), withDestinationURL: outside)
        try Data(#"{"name":"Shop","prelude":"prelude.loom","libraries":[]}"#.utf8).write(to: profile)
        XCTAssertThrowsError(try LoomHostProfileFile.load(folder))
    }
}
