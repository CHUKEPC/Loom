import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class CompilerDiagnosticsTests: XCTestCase {
    func compileError(_ source: String) -> CompileError? {
        do {
            _ = try LoomCompiler.compile(source)
            return nil
        } catch {
            return error as? CompileError
        }
    }

    func testSyntaxErrorInActionFuncBodyIsReportedWhereItIs() {
        let error = compileError("""
        state n = 0
        state items = [["id": 1, "n": 1]]
        func bump() {
            n += 1
            if n > 3 { n = 0 }
            items[0].n == 1
        }
        Button("x") { bump() }
        """)
        XCTAssertEqual(error?.line, 6)
        XCTAssertEqual(error?.column, 16)
    }

    func testSyntaxErrorDeepInsideNestedActionFuncIsReportedAtItsLine() {
        let error = compileError("""
        state n = 0
        func bump(k) {
            if k > 0 {
                for i in range(k) {
                    n = n + (i *
                }
            }
        }
        Button("x") { bump(2) }
        """)
        XCTAssertEqual(error?.line, 6)
    }

    func testPureAndExpressionFunctionErrorsStillPointInsideTheBody() {
        XCTAssertEqual(compileError("func f(x) {\n    let a = x + 1\n    return a +\n}\nText(\"\\(f(1))\")")?.line, 4)
        XCTAssertEqual(compileError("func f(x) { x + }\nText(\"\\(f(1))\")")?.column, 17)
        XCTAssertEqual(compileError("state n = 0\nfunc f() {\n    let a = 1\n    n = a\n    n = (\n}\nButton(\"x\") { f() }")?.line, 6)
        XCTAssertNil(compileError("func f(x) { x + 1 }\nfunc g(x) {\n    let y = x * 2\n    return y\n}\nText(\"\\(f(1)) \\(g(2))\")"))
    }

    func testDuplicateHandlersAndFunctionsKeepTheirNamespacesAndLocations() throws {
        let pure = "func calculate(value) { value + 1 }"
        let action = "func calculate() { count = count + 1 }"
        let asynchronous = "async func calculate() { emit done() }"
        let regularHandler = "on select() { count = count + 1 }"
        let exclusiveHandler = "exclusive on select() { count = count + 3 }"
        let cases = [
            (pure, pure, "duplicate func calculate", 23),
            (action, pure, "duplicate func calculate", 23),
            (pure, asynchronous, "duplicate func calculate", 24),
            (regularHandler, exclusiveHandler, "duplicate handler select", 23)
        ]
        for (first, duplicate, message, column) in cases {
            let error = try XCTUnwrap(compileError("state count = 0\n\(first)\n\(duplicate)\nText(\"OK\")"))
            XCTAssertEqual(error.message, message)
            XCTAssertEqual(error.line, 3)
            XCTAssertEqual(error.column, column)
        }
        let document = try LoomCompiler.compile("""
        state count = 0
        func calculate(value) { value + 3 }
        on calculate(value) { count = calculate(value) }
        Text("OK")
        """)
        let runtime = LoomRuntime(document: document)
        XCTAssertTrue(runtime.handle("calculate", [.int(5)]))
        XCTAssertEqual(runtime.value(of: "count"), .int(8))
    }

    func testTypedRecordPresenceKeepsDeterministicDiagnostics() throws {
        let declaration = "type Reading { zeta: int, b: int?, alpha: int, kept: int }\n"
        func source(_ fields: String) -> String {
            declaration + "state reading: Reading = [\(fields)]\nText(\"sample\")"
        }
        XCTAssertNoThrow(try LoomCompiler.compile(source(#""kept": 1, "alpha": 2, "zeta": 3, "b": 4"#)))
        XCTAssertNoThrow(try LoomCompiler.compile(source(#""kept": 1, "alpha": 2, "zeta": 3"#)))
        let missing = try XCTUnwrap(compileError(source(#""kept": 1"#)))
        XCTAssertEqual(missing.message, "missing field alpha on Reading")
        XCTAssertEqual(missing.line, 2)
        XCTAssertEqual(compileError(source(#""kept": 1, "alpha": 2"#))?.message, "missing field zeta on Reading")
        XCTAssertEqual(compileError(source(#""kept": 1, "typo": 4"#))?.message, "unknown field typo on Reading")
        XCTAssertEqual(compileError(source(#""kept": 1, "kept": 4"#))?.message, "duplicate field kept on Reading")
        XCTAssertEqual(compileError(source(#""kept": "four""#))?.message, "expected int, got string")
    }

    func testForwardingChainsResolvePureFunctionsWithoutPromotingActions() throws {
        let source = #"""
        import probe
        state n = 1
        func begin(value) { second(value) }
        func second(value) { leaf(value) }
        func sibling(value) { leaf(value) }
        func leaf(value) = value * 2
        func host(value) { probe.identity(value) }
        func viaHost(value) { host(value) }
        func update(value) { n = value }
        func viaAction(value) { update(value) }
        on select(value) { viaAction(value) }
        Text("\(begin(n)) \(sibling(n)) \(viaHost(n))")
        """#
        let library = LoomLibrary(name: "probe", summary: "Test functions", functions: [
            LoomFunction("identity", ["value"], kind: .pure, access: .public, summary: "Return the value")
        ])
        let libraries = LoomLibraries([library])
        libraries.implement("probe.identity") { $0.first ?? .null }
        let document = try LoomCompiler.compile(source, libraries: libraries)
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        XCTAssertEqual(runtime.root.style.text, "2 2 1")
        XCTAssertTrue(runtime.handle("select", [.int(4)]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.root.style.text, "8 8 4")
    }

    func testUnresolvedForwardingCyclesRemainActions() throws {
        let source = #"""
        state n = 1
        func a(value) { b(value) }
        func b(value) { a(value) }
        Text("\(a(n))")
        """#
        let error = try XCTUnwrap(compileError(source))
        XCTAssertEqual(error.message, "a is an action function; call it inside an action")
        XCTAssertEqual(error.line, 4)
    }

    func testStateInitialiserOverTheFoldBudgetIsAnError() {
        let error = compileError("""
        state small = map(range(3), i => ["id": i])
        state contacts = map(range(20000), i => ["id": i + 1])
        Text("\\(count(contacts))")
        """)
        XCTAssertEqual(error?.line, 2)
        XCTAssertEqual(error?.message.hasPrefix("state contacts: computing its value when compiling takes more than 100000 evaluation steps"), true)
    }

    func testRecordsOverTheFoldBudgetAreAnErrorAtEveryTrust() {
        let source = "state contacts = map(range(5000), i => [\"id\": i + 1, \"name\": \"N\" + str(i), \"status\": [\"a\", \"b\", \"c\"][i % 3], \"letter\": \"A\"])\nText(\"x\")"
        for trust in [LoomTrust.app, .user, .untrusted] {
            XCTAssertThrowsError(try LoomCompiler.compile(source, trust: trust)) { error in
                XCTAssertEqual((error as? CompileError)?.message.hasPrefix("state contacts: computing its value"), true)
            }
        }
    }

    func testMetaOverTheFoldBudgetIsAnError() {
        let error = compileError("meta rows = map(range(40000), i => [\"id\": i])\nText(\"x\")")
        XCTAssertEqual(error?.message.hasPrefix("meta rows: computing its value"), true)
    }

    func testFoldsUnderTheBudgetAndNullInitialisersStillCompile() throws {
        let document = try LoomCompiler.compile("""
        state rows = map(range(1000), i => ["id": i, "name": "N" + str(i)])
        state missing = first([])
        state plain = 3
        Text("\\(count(rows))")
        """)
        XCTAssertEqual(document.state[0].initial.asList?.count, 1000)
        XCTAssertEqual(document.state[1].initial, .null)
        XCTAssertEqual(document.state[2].initial, .int(3))
    }

    func testUnknownActionModifiersAreErrors() {
        let scroll = compileError("state y = 0\nScrollView { Text(\"a\") }.onScrollGeometryChange { y = 1 }")
        XCTAssertEqual(scroll?.line, 2)
        XCTAssertEqual(scroll?.message.hasPrefix("unknown action modifier .onScrollGeometryChange: bind the offset with ScrollView(offset: $y)"), true)
        XCTAssertEqual(scroll?.message.hasSuffix("(`loomc docs onScrollGeometryChange`)"), true)
        XCTAssertEqual(compileError("state y = 0\nText(\"x\").onAppear { y = 5 }")?.message.hasPrefix("unknown action modifier .onAppear: a document has no appear"), true)
        XCTAssertEqual(compileError("state y = 0\nText(\"x\").onTapp { y = 5 }")?.message.hasPrefix("unknown action modifier .onTapp (did you mean .onTap?)"), true)
        XCTAssertEqual(compileError("state y = 0\nText(\"x\").banana { y = 5 }")?.message.hasPrefix("unknown action modifier .banana; a block goes on .onTap"), true)
        XCTAssertEqual(compileError("state y = 0\nButton(\"x\", onScrollGeometryChange: { y = 2 })")?.message.hasPrefix("unknown action argument onScrollGeometryChange: bind the offset"), true)
        XCTAssertNil(compileError("state y = 0\nVStack { Button(\"x\", action: { y = 2 }); Text(\"t\").onTap { y = 1 }.onMenu { y = 2 }.onLongPress { y = 3 } }"))
    }

    func testANonConstantInitialiserKeepsItsMessage() {
        XCTAssertEqual(compileError("state a = 1\nstate b = a + 1\nText(\"x\")")?.message, "state b needs a constant initial value")
    }

    func testAViewLetOverTheFoldBudgetIsEvaluatedAtRunTime() throws {
        let document = try LoomCompiler.compile("""
        VStack {
            let total = count(map(range(20000), i => ["id": i]))
            Text("\\(total)").id("total")
        }
        """)
        let runtime = LoomRuntime(document: document, initialState: [:], trust: .app)
        _ = runtime.flush()
        var texts: [String] = []
        runtime.root?.forEachDescendant { if $0.style.id == "total" { texts.append($0.style.text) } }
        XCTAssertEqual(texts, ["20000"])
    }

    let theme = LoomThemeVocabulary(colors: ["accent", "background", "card", "secondary", "text", "clear"], fonts: ["body", "title", "largeTitle"])

    func warnings(_ source: String, theme: LoomThemeVocabulary?) throws -> [CompileError] {
        var found: [CompileError] = []
        _ = try LoomCompiler.compile(source, theme: theme, warnings: { found.append($0) })
        return found
    }

    func testUnknownColourTokensAndFontStylesAreStrictWarnings() throws {
        let found = try warnings("""
        state on = false
        VStack {
            Text("a").color(.nonexistentToken).background(on ? .card : .bacground)
            Text("b").font(.hugeTitle)
            Text("c", color: .secondry)
        }
        """, theme: theme)
        XCTAssertEqual(found.map(\.line), [3, 3, 4, 5])
        XCTAssertTrue(found.allSatisfy(\.strict))
        XCTAssertEqual(found[0].message.hasPrefix("unknown colour token .nonexistentToken; the theme's colour tokens: accent, background"), true)
        XCTAssertEqual(found[1].message, "unknown colour token .bacground (did you mean .background?)")
        XCTAssertEqual(found[2].message.hasPrefix("unknown font style .hugeTitle (did you mean .largeTitle?)"), true)
        XCTAssertEqual(found[3].message, "unknown colour token .secondry (did you mean .secondary?)")
    }

    func testKnownTokensShadesHexAndOpacityPass() throws {
        let found = try warnings("""
        VStack {
            Text("a").color(.accent, opacity: 0.5).background("#fff|#000").tint(.accent.darker).font(.title)
            Rect().fill(.clear).border(.card, width: 1).background("#11223344").tint("text|none")
        }
        """, theme: theme)
        XCTAssertEqual(found.map(\.message), [])
    }

    func testMalformedHexIsReportedWithoutAVocabulary() throws {
        let found = try warnings("VStack {\n    Rect().fill(\"#12345\")\n    Text(\"x\").color(.anything).font(.anything)\n}", theme: nil)
        XCTAssertEqual(found.map(\.line), [2])
        XCTAssertEqual(found.first?.message.hasPrefix("malformed colour \"#12345\""), true)
        XCTAssertEqual(found.first?.strict, true)
    }

    func testThemeLintDoesNotChangeTheBytecode() throws {
        let source = "VStack { Text(\"a\").color(.nonexistentToken).font(.hugeTitle) }"
        let plain = try LoomCompiler.compile(source).encoded()
        let linted = try LoomCompiler.compile(source, theme: theme, warnings: { _ in }).encoded()
        XCTAssertEqual(plain, linted)
    }

    func testAnErrorInsideInterpolationReportsItsOwnLineAndColumn() {
        let error = compileError("state a = 1\n\nVStack {\n    Text(\"x \\(a) and \\(nosuch)\")\n}")
        XCTAssertEqual(error?.message, "unknown name nosuch")
        XCTAssertEqual(error?.line, 4)
        XCTAssertEqual(error?.column, 24)
    }

    func testAnErrorInAMultilineInterpolationCountsLines() {
        let error = compileError("VStack {\n    Text(\"\\(1 +\n        missing)\")\n}")
        XCTAssertEqual(error?.line, 3)
        XCTAssertEqual(error?.column, 9)
    }

    func testAMalformedInterpolationPointsInsideTheString() {
        let error = compileError("VStack {\n    Text(\"\\(1 2)\")\n}")
        XCTAssertEqual(error?.line, 2)
        XCTAssertEqual(error?.column, 15)
    }

    func testCastsTopLevelLetsAndTwoBlockButtonsGetHints() {
        XCTAssertEqual(compileError("state s = 1\nProgress(Double(s) / 3.0)")?.message.hasPrefix("unknown function Double. Numbers need no casts: / is real division"), true)
        XCTAssertEqual(compileError("Text(String(3))")?.message, "unknown function String. Use str(x) or \"\\(x)\"")
        XCTAssertEqual(compileError("Text(nosuch(3))")?.message, "unknown function nosuch")
        XCTAssertEqual(compileError("state a = 1\nlet valid = a > 0\nText(\"x\")")?.message,
                       "state valid needs a constant initial value. A top-level let is a state slot; to compute a value from state, move the let inside the root view, where it is a local")
        let button = compileError("state on = false\nVStack {\n    Button { on.toggle() } { Text(\"x\") }\n}")
        XCTAssertEqual(button?.message, "Button takes (\"title\") { actions } or { label views }.onTap { actions }, not two blocks")
        XCTAssertEqual(button?.line, 3)
        XCTAssertEqual(compileError("VStack { Text(\"a\") } { Text(\"b\") }")?.message, "VStack takes one { … } block")
    }

    func testATextTransitionOutsideATextIsAWarning() throws {
        var found: [CompileError] = []
        let source = """
        state on = false
        VStack {
            Button(on ? "Following" : "Follow") { on.toggle() }.contentTransition("textMorph")
            Button { Text(on ? "On" : "Off").contentTransition("textMorph") }.onTap { on.toggle() }
            HStack { Text(on ? "a" : "b") }.contentTransition("pushUp")
            VStack { if on { Text("x") } }.contentTransition("fade")
        }
        """
        let plain = try LoomCompiler.compile(source).encoded()
        let linted = try LoomCompiler.compile(source, warnings: { found.append($0) }).encoded()
        XCTAssertEqual(plain, linted)
        XCTAssertEqual(found.map(\.line), [3, 5])
        XCTAssertEqual(found.first?.message.hasPrefix(".contentTransition(\"textMorph\") on Button(\"title\") does nothing"), true)
        XCTAssertEqual(found.last?.message.hasPrefix(".contentTransition(\"pushUp\") animates the string of a Text; on HStack"), true)
        XCTAssertFalse(found.contains(where: \.strict))
    }

    func testATitledButtonWhoseTitleMatchesItsFillIsAWarning() throws {
        var found: [CompileError] = []
        let source = """
        state on = false
        VStack {
            Button("Save") { on.toggle() }
            Button("Update") { on.toggle() }.font(size: 11).color(.accent).padding(10)
            Button("Plain") { on.toggle() }.color(.accent).background(.clear)
            Button("Tab") { on.toggle() }.color(on ? .accentText : .secondary).background(on ? .accent : "")
            Button("Same") { on.toggle() }.color(.red).background(.red)
            Button("Cleared") { on.toggle() }.background("").color(.accent)
            Button { Text("Label").color(.accent) }.onTap { on.toggle() }
        }
        """
        let plain = try LoomCompiler.compile(source).encoded()
        let linted = try LoomCompiler.compile(source, warnings: { found.append($0) }).encoded()
        XCTAssertEqual(plain, linted)
        XCTAssertEqual(found.map(\.line), [4, 7])
        XCTAssertEqual(found.first?.message, "Button(\"title\") draws its title in .accent on a .accent fill, so the title is invisible. A title-form Button is filled with .accent by default; a plain text button is .background(.clear).color(.accent).")
        XCTAssertEqual(found.last?.message, "Button(\"title\") draws its title in .red on a .red fill, so the title is invisible.")
        XCTAssertFalse(found.contains(where: \.strict))
    }
}
