import XCTest
import LoomCore
@testable import LoomCompiler
import LoomTools

final class EmbeddedDocPagesTests: XCTestCase {
    static let docs = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/LoomCompiler/Docs")

    func markdownFiles() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: Self.docs, includingPropertiesForKeys: nil).filter { $0.pathExtension == "md" }.sorted { $0.path < $1.path }
    }

    func testEveryPageTopicPrintsText() {
        XCTAssertEqual(Array(LoomDocs.topics.prefix(5)), ["start", "state", "language", "layout", "lists"])
        for topic in LoomDocs.pages {
            XCTAssertFalse(LoomDocs.text(topic)?.isEmpty ?? true, topic)
        }
        XCTAssertNotNil(LoomDocs.text("reference"))
        XCTAssertNotNil(LoomDocs.text("libraries"))
        XCTAssertNil(LoomDocs.text("../Package"))
        XCTAssertEqual(Set(LoomDocs.pages), Set(try markdownFiles().map { $0.deletingPathExtension().lastPathComponent }))
    }

    func testPagesStayWithinSizeAndLineBudgets() throws {
        for file in try markdownFiles() {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertLessThanOrEqual(text.utf8.count, 30_000, file.lastPathComponent)
            for (i, line) in text.components(separatedBy: "\n").enumerated() where line.count > 400 {
                XCTFail("\(file.lastPathComponent):\(i + 1) is \(line.count) characters")
            }
            XCTAssertFalse(text.contains("github.com/macosswift"), file.lastPathComponent)
            XCTAssertFalse(text.contains("github.com/TelegramMessenger"), file.lastPathComponent)
            XCTAssertTrue(text.hasPrefix("# "), file.lastPathComponent)
        }
    }

    func testEveryViewHasExactlyOneEntry() {
        let entries = LoomDocs.symbolPages.flatMap { LoomDocs.sections($0) }.filter { $0.level == 3 }
        for view in LoomSyntax.views {
            XCTAssertEqual(entries.filter { $0.names.contains(view) }.count, 1, view)
        }
    }

    func testEveryPropertyAndFunctionIsDocumented() {
        let doc = LoomDocs.pages.compactMap { LoomDocs.page($0) }.joined(separator: "\n")
        let properties = PropKey.allCases.filter { !$0.isInternal }.map { String(describing: $0) }
        let undocumentedProperties = properties.filter { p in !["`\(p)`", "`\(p)(", "`\(p) {", ".\(p)(", "\(p):"].contains { doc.contains($0) } }
        XCTAssertEqual(undocumentedProperties, [])
        XCTAssertEqual(Builtin.allCases.map { String(describing: $0) }.filter { !doc.contains("`\($0)") }, [])
    }

    func testLoomBlocksCompileWithoutWarnings() throws {
        var count = 0
        for file in try markdownFiles() {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            var i = 0
            while i < lines.count {
                guard lines[i].hasPrefix("```loom") else { i += 1; continue }
                let fragment = lines[..<i].reversed().first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } == "<!-- fragment -->"
                var j = i + 1
                while j < lines.count, !lines[j].hasPrefix("```") { j += 1 }
                if !fragment {
                    let source = lines[(i + 1)..<j].joined(separator: "\n")
                    var warnings: [String] = []
                    XCTAssertNoThrow(try LoomCompiler.compile(source, warnings: { warnings.append($0.message) }), "\(file.lastPathComponent):\(i + 1)")
                    XCTAssertEqual(warnings, [], "\(file.lastPathComponent):\(i + 1)")
                    count += 1
                }
                i = j + 1
            }
        }
        XCTAssertGreaterThan(count, 20)
    }

    func testRelativeLinksAndAnchorsResolve() throws {
        let pages = Set(try markdownFiles().map { $0.lastPathComponent })
        for file in try markdownFiles() {
            let raw = try String(contentsOf: file, encoding: .utf8)
            let text = raw.replacingOccurrences(of: "`[^`\n]*`", with: "", options: .regularExpression)
            let anchors = Set(raw.components(separatedBy: "\n").compactMap { line -> String? in
                guard let level = LoomDocs.headingLevel(line) else { return nil }
                return Self.slug(String(line.dropFirst(level + 1)))
            })
            let regex = try NSRegularExpression(pattern: #"\]\(([^)\s]+)\)"#)
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let target = String(text[Range(match.range(at: 1), in: text)!])
                if target.hasPrefix("../../../docs/") || target.hasPrefix("http") { continue }
                if target.hasPrefix("#") {
                    XCTAssertTrue(anchors.contains(String(target.dropFirst())), "\(file.lastPathComponent): \(target)")
                } else {
                    XCTAssertTrue(pages.contains(String(target.split(separator: "#")[0])), "\(file.lastPathComponent): \(target)")
                }
            }
        }
    }

    static func slug(_ heading: String) -> String {
        let lowered = heading.trimmingCharacters(in: .whitespaces).lowercased()
        let kept = lowered.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == " " }
        return kept.replacingOccurrences(of: " ", with: "-")
    }

    func testRecipesCompileAtEveryTrustAndPassTheirTests() throws {
        let folder = Self.docs.appendingPathComponent("recipes")
        let screens = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasSuffix(".recipe.loom") }
        XCTAssertEqual(screens.count, 3)
        for screen in screens {
            let source = try String(contentsOf: screen, encoding: .utf8)
            for trust in [LoomTrust.app, .user, .untrusted] {
                var warnings: [String] = []
                XCTAssertNoThrow(try LoomCompiler.compile(source, trust: trust, warnings: { warnings.append($0.message) }), "\(screen.lastPathComponent) at \(trust)")
                XCTAssertEqual(warnings, [], "\(screen.lastPathComponent) at \(trust)")
            }
        }
        let result = LoomDeveloperCommand().run(["test", folder.path])
        XCTAssertTrue(result.ok, result.message)
        XCTAssertTrue(result.message.contains("20 passed"), result.message)
        for trust in ["user", "untrusted"] {
            let atTrust = LoomDeveloperCommand().run(["test", folder.path, "--trust", trust])
            XCTAssertTrue(atTrust.ok && atTrust.message.contains("20 passed"), "\(trust): \(atTrust.message)")
        }
    }

    func testRecipesPageShowsTheRecipeFilesVerbatim() throws {
        let page = try XCTUnwrap(LoomDocs.page("recipes"))
        let folder = Self.docs.appendingPathComponent("recipes")
        for name in ["chat", "media", "profile"] {
            let source = try String(contentsOf: folder.appendingPathComponent("\(name).recipe.loom"), encoding: .utf8)
            XCTAssertTrue(page.contains("```loom\n" + source.trimmingCharacters(in: .newlines) + "\n```"), name)
            let tests = try String(contentsOf: folder.appendingPathComponent("\(name).recipe.test.loom"), encoding: .utf8)
            let blocks = try LoomFixtureBlock.parse(tests, keyword: "test")
            let shown = blocks.filter { page.contains("test \"\($0.name)\" {") }
            XCTAssertGreaterThanOrEqual(shown.count, 2, name)
        }
    }

    func testNewTopicsAnswerTheQuestionsTheyOwn() throws {
        for (query, expected) in [("search Toggle(value:", "Toggle(value:"), ("search assignment targets", "state ›"), ("overlays Drop-down", "zIndex(1)"),
                                  ("search lazy viewports", "4 viewports"), ("on key", "on key(name, modifiers)"), ("keyframes", "### keyframes"), ("motion.reduced", "### motion.reduced")] {
            let text = try XCTUnwrap(LoomDocs.lookup(query), query)
            XCTAssertTrue(text.contains(expected), "\(query): \(text.prefix(300))")
        }
    }

    func testLookupFindsEntriesSectionsAndSearchResults() throws {
        let toggle = try XCTUnwrap(LoomDocs.lookup("Toggle"))
        XCTAssertTrue(toggle.contains("### Toggle"))
        let reveal = try XCTUnwrap(LoomDocs.lookup(".reveal"))
        XCTAssertTrue(reveal.hasPrefix("lists topic"))
        let sticky = try XCTUnwrap(LoomDocs.lookup("lists sticky"))
        XCTAssertTrue(sticky.contains("### sticky"))
        let morph = try XCTUnwrap(LoomDocs.lookup("search morph"))
        XCTAssertTrue(morph.contains("animation ›"))
        XCTAssertTrue(try XCTUnwrap(LoomDocs.lookup("formatCurrency")).contains("formatCurrency("))
        for text in [toggle, reveal, sticky] { XCTAssertLessThan(text.utf8.count, 4_100) }
        XCTAssertLessThan(morph.utf8.count, 6_200)
        XCTAssertNil(LoomDocs.lookup("NoSuchSymbol"))
        XCTAssertEqual(LoomDocs.lookup("start"), LoomDocs.text("start"))
    }

    func testGrepMatchesEveryWordInAnyOrderAndSaysWhenNothingMatches() throws {
        let both = try XCTUnwrap(LoomDocs.lookup("grep bottom anchor"))
        XCTAssertTrue(both.contains("anchor: .bottom"), both)
        for line in both.components(separatedBy: "\n") where !line.hasPrefix("…") {
            XCTAssertTrue(line.lowercased().contains("bottom") && line.lowercased().contains("anchor"), line)
        }
        let none = try XCTUnwrap(LoomDocs.lookup("grep zzqx anchor"))
        XCTAssertTrue(none.hasPrefix("No line or section of the docs mentions all of zzqx, anchor."), none)
        XCTAssertTrue(none.contains("- zzqx: no lines"), none)
        XCTAssertNotNil(LoomDocs.lookup("search formatCurrency"))
    }

    func testRankedSearchKeepsTyposWithinTheEditLimit() {
        let index = LoomDocIndex([
            LoomDocSection(id: "topic/flower", title: "Chrysanthemum", kind: "topic", text: "Chrysanthemum description."),
            LoomDocSection(id: "topic/bounds", title: "Bounds", kind: "topic", text: "Bounds description.")
        ])
        for query in ["chrsanthemum", "chrysanxthemum", "chrxxanthemum", "chrysantheum", "boumd"] {
            XCTAssertFalse(index.rank(query).isEmpty, query)
        }
        for query in ["chxxxanthemum", "boqmd"] {
            XCTAssertTrue(index.rank(query).isEmpty, query)
        }
    }

    func testRankedSearchFindsSectionsByMeaningAndReadsThemInBoundedParts() throws {
        let cases: [(String, String)] = [
            ("how to animate a list row", "animation"), ("keep scroll position at the bottom of a chat", "ScrollView"),
            ("Toggle", "view/Toggle"), ("formatCurrency", "function/formatCurrency"), ("paddng", "padding"),
            ("two way binding of a text field", "state"), ("keyboard shortcut", "input")
        ]
        for (query, expected) in cases {
            let hits = LoomDocs.searchIndex.rank(query, limit: 3).map(\.section.id)
            XCTAssertTrue(hits.contains { $0.hasPrefix(expected) || $0.contains(expected) }, "\(query): \(hits)")
        }
        let text = try XCTUnwrap(LoomDocs.lookup("search animate a list row"))
        XCTAssertLessThanOrEqual(text.utf8.count, 6_200, text)
        let id = try XCTUnwrap(LoomDocs.searchIndex.rank("animate a list row", limit: 1).first?.section.id)
        XCTAssertTrue(text.contains(id))
        let read = try XCTUnwrap(LoomDocs.lookup(id))
        XCTAssertLessThanOrEqual(read.utf8.count, 8_000)
        for section in LoomDocs.searchIndex.sections {
            XCTAssertLessThanOrEqual(section.text.utf8.count, 8_200, section.id)
        }
        let metrics = try XCTUnwrap(LoomDocs.text("metrics"))
        let first = LoomDocs.bounded("metrics", metrics)
        XCTAssertLessThanOrEqual(first.utf8.count, LoomDocs.topicLimit + 200)
        XCTAssertTrue(first.contains("Contents:") && first.contains("`loom docs metrics 2`"), String(first.prefix(400)))
        let second = try XCTUnwrap(LoomDocs.lookup("metrics 2"))
        XCTAssertTrue(second.contains("part 2 of"), String(second.prefix(200)))
    }

    func testSwiftUINamesLoomLacksPrintWhatToDoInstead() throws {
        for (name, row) in [("onAppear", "Appear and disappear"), ("sheet", "Sheets"), ("NSPasteboard", "Clipboard")] {
            let text = try XCTUnwrap(LoomDocs.lookup(name), name)
            XCTAssertTrue(text.hasPrefix("start topic, What a document cannot see or do"), name)
            XCTAssertTrue(text.contains(row), name)
            XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.hasPrefix("| ") }.count, 2, name)
        }
        for (name, row) in [("onScrollGeometryChange", "ScrollView(offset: $y)"), ("GeometryReader", ".geometry($size)"), ("ScrollViewReader", "scroll.to("), ("scrollTo", "scroll.to("),
                            ("TextEditor", ".lineLimit(5)"), ("contextMenu", "rootX"), ("onKeyPress", "on key(name, modifiers)")] {
            let text = try XCTUnwrap(LoomDocs.lookup(name), name)
            XCTAssertTrue(text.hasPrefix("start topic, SwiftUI names with a Loom form"), name)
            XCTAssertTrue(text.contains(row), name)
            XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.hasPrefix("| ") }.count, 2, name)
        }
        XCTAssertTrue(try XCTUnwrap(LoomDocs.lookup("onMenu")).contains("### onMenu"))
        XCTAssertTrue(try XCTUnwrap(LoomDocs.lookup("onScroll")).contains("### onScroll"))
    }

    func testHoverDocsAndLocationsComeFromThePages() {
        let toggle = LoomDocCatalog.viewEntries.first { $0.name == "Toggle" }
        XCTAssertEqual(toggle?.sourceLocation, .languageDoc(topic: "controls", section: "Toggle"))
        XCTAssertTrue(toggle?.detail.contains("44x24") ?? false)
        let reveal = LoomDocCatalog.modifierEntries.first { $0.name == "reveal" }
        XCTAssertEqual(reveal?.sourceLocation, .languageDoc(topic: "lists", section: "reveal"))
        XCTAssertFalse(reveal?.detail.isEmpty ?? true)
    }
}
