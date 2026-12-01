import XCTest
import LoomCore
@testable import LoomCompiler

final class CompilerSymbolScanTests: XCTestCase {
    func testPreludeEntriesScanTypedAndNestedDefaultParameters() {
        let source = """
        component Empty {
            Spacer()
        }

        component Card(
            title: string,
            counts: [string: int] = ["a": 1, "b": (2 + 3)],
            tags: [string]? = [fmt("x", "y"), "z"],
            flag: bool = false
        ) {
            VStack {
                Text(title)
                Text("1")
                Text("2")
                Text("3")
                Text("4")
                Text("5")
                Text("6")
                Text("7")
                Text("8")
                Text("9")
                Text("10")
                Text("11")
            }
        }
        """
        let entries = LoomDocCatalog.preludeEntries(from: source)
        XCTAssertEqual(entries.map(\.name), ["Empty", "Card"])
        XCTAssertTrue(entries[0].parameters.isEmpty)
        XCTAssertEqual(entries[0].signature, "Empty()")
        XCTAssertEqual(entries[0].insertTemplate, "Empty()")

        let params = entries[1].parameters
        XCTAssertEqual(params.count, 4)
        XCTAssertEqual(params[0].name, "title")
        XCTAssertEqual(params[0].type, "string")
        XCTAssertNil(params[0].defaultValue)
        XCTAssertFalse(params[0].optional)

        XCTAssertEqual(params[1].name, "counts")
        XCTAssertEqual(params[1].type, "[string: int]")
        XCTAssertEqual(params[1].defaultValue, "[\"a\": 1, \"b\": (2 + 3)]")
        XCTAssertTrue(params[1].optional)

        XCTAssertEqual(params[2].name, "tags")
        XCTAssertEqual(params[2].type, "[string]?")
        XCTAssertEqual(params[2].defaultValue, "[fmt(\"x\", \"y\"), \"z\"]")
        XCTAssertTrue(params[2].optional)

        XCTAssertEqual(params[3].name, "flag")
        XCTAssertEqual(params[3].type, "bool")
        XCTAssertEqual(params[3].defaultValue, "false")
        XCTAssertTrue(params[3].optional)

        if case let .prelude(symbol, _, snippet)? = entries[1].sourceLocation {
            XCTAssertEqual(symbol, "Card")
            XCTAssertTrue(snippet.hasSuffix("\n    …"))
        } else {
            XCTFail("expected prelude sourceLocation")
        }
    }

    func testDocumentSymbolsScanComponentsFunctionsTypesAndDeepestScope() {
        let source = """
        type Row {
            id: string,
            meta: [string: int]?
        }
        enum Status { idle, busy }
        state items: [Row] = []
        func helper(a: [string], b: int?) -> string {
            return "ok"
        }
        component Badge(label: string, config: [string: any] = ["n": fn(1, 2), "k": [3, 4]], active: bool = true) {
            VStack {
                Text(label).onTap {
                    let tapped = active
                }
            }
        }
        VStack {
            Badge(label: "hi")
        }
        """
        let symbols = DocumentSymbols.scan(source)

        XCTAssertEqual(symbols.types["Row"]?.fields.map(\.0), ["id", "meta"])
        XCTAssertEqual(symbols.types["Row"]?.fields.map(\.1), ["string", "[string: int]?"])
        XCTAssertEqual(symbols.enums["Status"]?.cases, ["idle", "busy"])
        XCTAssertEqual(symbols.functions.map(\.name), ["helper"])
        XCTAssertEqual(symbols.functions[0].params.map(\.type), ["[string]", "int?"])
        XCTAssertEqual(symbols.functions[0].returnType, "string")

        XCTAssertEqual(symbols.components.count, 1)
        let badge = symbols.components[0]
        XCTAssertEqual(badge.name, "Badge")
        XCTAssertEqual(badge.params.count, 3)
        XCTAssertEqual(badge.params[0].name, "label")
        XCTAssertEqual(badge.params[0].type, "string")
        XCTAssertNil(badge.params[0].defaultValue)
        XCTAssertEqual(badge.params[1].name, "config")
        XCTAssertEqual(badge.params[1].type, "[string: any]")
        XCTAssertEqual(badge.params[1].defaultValue, "[\"n\": fn(1, 2), \"k\": [3, 4]]")
        XCTAssertEqual(badge.params[2].name, "active")
        XCTAssertEqual(badge.params[2].type, "bool")
        XCTAssertEqual(badge.params[2].defaultValue, "true")

        let ns = source as NSString
        let actionOffset = ns.range(of: "let tapped").location
        let viewOffset = ns.range(of: "Text(label)").location
        XCTAssertEqual(symbols.scope(at: actionOffset), .action)
        XCTAssertEqual(symbols.scope(at: viewOffset), .view)
        XCTAssertEqual(symbols.scope(at: 0), .topLevel)

        let nestedScopes = """
        state x: string
        state y from store.
        VStack {
            Text {
                Span("hi")
            }
            Scene3D {
                Box()
            }
        }
        """
        let nestedSymbols = DocumentSymbols.scan(nestedScopes)
        let nestedNS = nestedScopes as NSString
        XCTAssertEqual(nestedSymbols.scope(at: nestedNS.range(of: "string").location + 3), .typeAnnotation)
        XCTAssertEqual(nestedSymbols.scope(at: nestedNS.range(of: "store.").location + 6), .source)
        XCTAssertEqual(nestedSymbols.scope(at: nestedNS.range(of: "Span").location), .textSpans)
        XCTAssertEqual(nestedSymbols.scope(at: nestedNS.range(of: "Box").location), .scene3D)
    }

    func testTypeValidationAndModuleRemappingPinRecordEnumAndImportSemantics() throws {
        let validSource = """
        type Card {
            title: string,
            subtitle: string?
        }
        enum Kind { plain, accent }
        state kind: Kind = Kind.plain
        state card: Card = ["title": "Hello"]
        VStack {
            Text(card.title)
        }
        """
        _ = try LoomCompiler.compile(validSource, trust: .app)

        let missingField = """
        type Card {
            title: string,
            count: int
        }
        state card: Card = ["title": "Hello"]
        VStack { Text(card.title) }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(missingField, trust: .app)) { error in
            XCTAssertTrue("\(error)".contains("missing field count"))
        }

        let unknownField = """
        type Card { title: string }
        state card: Card = ["title": "Hello", "extra": 1]
        VStack { Text(card.title) }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(unknownField, trust: .app)) { error in
            XCTAssertTrue("\(error)".contains("unknown field extra"))
        }

        let unknownEnumCase = """
        enum Kind { plain, accent }
        state kind: Kind = Kind.missing
        VStack { Text("x") }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(unknownEnumCase, trust: .app)) { error in
            XCTAssertTrue("\(error)".contains("unknown case missing"))
        }

        let moduleSource = """
        type Box { label: string }
        let defaultLabel: string = "FromModule"
        func formatLabel(box: Box) -> string {
            return box.label
        }
        component Pill(box: Box) {
            Text(formatLabel(box))
        }
        """
        let mainSource = """
        import m from "./mod.loom"
        state item: m.Box = ["label": m.defaultLabel]
        VStack {
            m.Pill(box: item)
        }
        """
        let doc = try LoomCompiler.compile(mainSource, trust: .app, modules: { path, _ in
            XCTAssertEqual(path, "./mod.loom")
            return LoomModuleSource(id: "mod.loom", text: moduleSource)
        })
        let rt = LoomRuntime(document: try Document(data: doc.encoded()), trust: .app)
        _ = rt.flush()
        XCTAssertEqual(rt.value(of: "item"), Value.record(["label": .string("FromModule")]))
    }
}
