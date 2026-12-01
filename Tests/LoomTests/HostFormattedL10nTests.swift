import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class HostFormattedL10nTests: XCTestCase {
    private final class PluralEnvironment: LoomEnvironment {
        var calls: [(String, [Value])] = []
        func localized(_ key: String) -> String { key == "Files_other" ? "%d files" : key }
        func formatted(_ key: String, _ args: [Value]) -> String? {
            calls.append((key, args))
            guard key == "Files_other", let n = args.first?.asInt else { return nil }
            return n == 1 ? "1 file" : "\(n) files"
        }
    }

    private func texts(_ e: Element) -> [String] {
        var out: [String] = []
        if e.kind == .text { out.append(e.style.text) }
        for c in e.children { out += texts(c) }
        return out
    }

    func testHostFormatterPicksThePluralForm() throws {
        let env = PluralEnvironment()
        let rt = LoomRuntime(document: try LoomCompiler.compile("state n = 1\nText(l10n(\"Files_other\", n))"), environment: env)
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["1 file"])
        rt.set("n", .int(3))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["3 files"])
        XCTAssertEqual(env.calls.last?.0, "Files_other")
        XCTAssertEqual(env.calls.last?.1, [.int(3)])
    }

    func testPluralsStillReachTheHostWhenTheScreenUsesLibraryFunctions() throws {
        let env = PluralEnvironment()
        let source = "import format\nstate n = 1\nVStack { Text(format.bytes(1536)); Text(l10n(\"Files_other\", n)) }"
        let rt = LoomRuntime(document: try LoomCompiler.compile(source, libraries: .standard), environment: env, libraries: .standard)
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["1.5 KB", "1 file"], "the library wrapper forwards formatted() to the host")
        rt.set("n", .int(0))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root).last, "0 files")
        XCTAssertEqual(env.calls.last?.1, [.int(0)])
    }

    func testKeysWithoutArgumentsNeverReachTheFormatter() throws {
        let env = PluralEnvironment()
        let rt = LoomRuntime(document: try LoomCompiler.compile("Text(l10n(\"Title\"))"), environment: env)
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["Title"])
        XCTAssertTrue(env.calls.isEmpty)
    }

    func testEngineFormattingRunsWhenTheHostDeclines() throws {
        let env = PluralEnvironment()
        let rt = LoomRuntime(document: try LoomCompiler.compile("Text(l10n(\"%2$@ and %1$@\", \"a\", \"b\"))"), environment: env)
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["b and a"])
    }

    func testEngineFormattingWithoutAHostFormatter() throws {
        let rt = LoomRuntime(document: try LoomCompiler.compile("Text(l10n(\"K\", 2))"), environment: DefaultEnvironment(strings: ["K": "%d items"]))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["2 items"])
    }
}
