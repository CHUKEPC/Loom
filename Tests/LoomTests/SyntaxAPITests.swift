import XCTest
@testable import LoomCompiler

final class SyntaxAPITests: XCTestCase {
    func testComponentsParsesDeclarationsAndParameters() {
        let source = """
        component Header
        component Card(title, subtitle = "none", count: Int = 0) {
            VStack { Text(title) }
        }
        component Empty() {
            Spacer()
        }
        component   Spaced_Name2   (  first : String ,  second = 1 , , = ignored , : alsoIgnored , third ) {
            Text(first)
        }
        component Multiline
        (
            alpha,
            beta = 2
        ) {
            Text(alpha)
        }
        """

        XCTAssertEqual(LoomSyntax.components(source), [
            LoomComponentInfo(name: "Header", parameters: []),
            LoomComponentInfo(name: "Card", parameters: ["title", "subtitle", "count"]),
            LoomComponentInfo(name: "Empty", parameters: []),
            LoomComponentInfo(name: "Spaced_Name2", parameters: ["first", "second", "third"]),
            LoomComponentInfo(name: "Multiline", parameters: ["\n    alpha", "\n    beta"])
        ])
    }

    func testComponentsEdgeCases() {
        let source = """
        component BackToBack(x) component Second(y = 1)
        component _LeadingUnderscore(a: String = "x,y")
        component 1Invalid(a)
        mycomponent Prefixed(p)
        component Café1(ok)
        component UnclosedAtEOF(a, b
        """

        XCTAssertEqual(LoomSyntax.components(source), [
            LoomComponentInfo(name: "BackToBack", parameters: ["x"]),
            LoomComponentInfo(name: "Second", parameters: ["y"]),
            LoomComponentInfo(name: "_LeadingUnderscore", parameters: ["a", "y\""]),
            LoomComponentInfo(name: "Prefixed", parameters: ["p"]),
            LoomComponentInfo(name: "Café1", parameters: ["ok"]),
            LoomComponentInfo(name: "UnclosedAtEOF", parameters: [])
        ])

        XCTAssertEqual(LoomSyntax.components("component\nmycomponent Prefixed(p)"), [
            LoomComponentInfo(name: "mycomponent", parameters: [])
        ])
        XCTAssertEqual(LoomSyntax.components("component Span(a, b\ncomponent Inner(x)"), [
            LoomComponentInfo(name: "Span", parameters: ["a", "b\ncomponent Inner(x"])
        ])
        XCTAssertEqual(LoomSyntax.components(""), [])
        XCTAssertEqual(LoomSyntax.components("Text(\"component\")"), [])
        XCTAssertEqual(LoomSyntax.components("component\tTabbed\t(\ta\t=\t1\t)"), [
            LoomComponentInfo(name: "Tabbed", parameters: ["a"])
        ])
        XCTAssertEqual(LoomSyntax.components("component NextLine\n\n(a, b)"), [
            LoomComponentInfo(name: "NextLine", parameters: ["a", "b"])
        ])
        XCTAssertEqual(LoomSyntax.components("component LeadingSep(=bar,:baz, :skip,===, = skip2)"), [
            LoomComponentInfo(name: "LeadingSep", parameters: ["bar", "baz"])
        ])
        XCTAssertEqual(LoomSyntax.components("component Unclosed( component After"), [
            LoomComponentInfo(name: "Unclosed", parameters: []),
            LoomComponentInfo(name: "After", parameters: [])
        ])
    }

    func testStateSlotsParsesMultilineDeclarations() {
        let source = """
        state count = 0
          let title = "hello"
        \tvar _hidden2 = false
        Text("state ignored")
          state inline1 = 1 let inline2 = 2
        stateX notKeyword = 1
        state 1invalid = 2
        state
        nextLineName = 3
        state state = 4

          let afterBlank = 5
        var café_3 = 6
        """

        XCTAssertEqual(LoomSyntax.stateSlots(source), [
            "count",
            "title",
            "_hidden2",
            "inline1",
            "nextLineName",
            "state",
            "afterBlank",
            "café_3"
        ])
    }

    func testStateSlotsHandlesCRLFAndLeadingBlankLines() {
        let source = "\r\n\r\n  state first = 1\r\nfoo\r\n\tlet second = 2\rvar third = 3\n  var\t\tfourth = 4"
        XCTAssertEqual(LoomSyntax.stateSlots(source), ["first", "second", "third", "fourth"])
        XCTAssertEqual(LoomSyntax.stateSlots(""), [])
        XCTAssertEqual(LoomSyntax.stateSlots("   "), [])
        XCTAssertEqual(LoomSyntax.stateSlots("state\n1invalid\nlet recovered = 1"), ["recovered"])
    }

    func testDiagnosticRangesMatchCompilerLocationsAcrossLineEndings() throws {
        let lines = ["VStack {", #"  Text("👩🏽‍💻")"#, "  Text(unknownValue)", "}"]
        let sources = [lines.joined(separator: "\n"), lines.joined(separator: "\r\n"),
                       lines[0] + "\n" + lines[1] + "\r\n" + lines[2] + "\n" + lines[3]]
        for source in sources {
            let diagnostic = try XCTUnwrap(LoomSyntax.diagnose(source, prelude: nil, trust: .user))
            XCTAssertEqual(diagnostic.line, 3)
            XCTAssertEqual(diagnostic.column, 8)
            XCTAssertEqual(diagnostic.range, (source as NSString).range(of: "unknownValue"))
        }
        XCTAssertEqual(LoomSyntax.range("one\r\ntwo", line: 1, column: 99), NSRange(location: 3, length: 1))
    }

    func testRangeComputesUTF16OffsetsAndWordLength() {
        let source = "VStack {\n  Text(\"😀\", value123)\n}"
        XCTAssertEqual(LoomSyntax.range(source, line: 0, column: 1), NSRange(location: 0, length: 0))
        XCTAssertEqual(LoomSyntax.range(source, line: 1, column: 1), NSRange(location: 0, length: 6))
        XCTAssertEqual(LoomSyntax.range(source, line: 2, column: 3), NSRange(location: 11, length: 4))
        XCTAssertEqual(LoomSyntax.range(source, line: 2, column: 13), NSRange(location: 22, length: 8))
        XCTAssertEqual(LoomSyntax.range(source, line: 2, column: 99), NSRange(location: 31, length: 1))
    }
}
