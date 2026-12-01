import XCTest
import LoomCompiler
@testable import LoomCore

final class CodegenSafetyTests: XCTestCase {
    private func collectText(_ runtime: LoomRuntime) -> [String] {
        var result: [String] = []
        func visit(_ element: Element) {
            if element.kind == .text { result.append(element.style.text) }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return result
    }

    func testModuleConstantsUserFunctionsAndClosuresCompileAndEvaluate() throws {
        let modules: LoomModuleResolver = { path, _ in
            LoomModuleSource(id: path, text: """
            let base = 10
            let doubled = base * 2
            func addBase(x: int) -> int = x + doubled
            """)
        }
        let source = """
        import math from "./math.loom"
        state input = 5
        func applyTwice(x: int, f: fn) -> int = f(f(x))
        VStack {
            let bump = n => n + 1
            Text(str(math.addBase(input)))
            Text(str(applyTwice(input, bump)))
            Text(str(reduce([1, 2, 3], 0, (acc, n) => acc + n)))
            Text(str(bump(10)))
        }
        """
        let document = try LoomCompiler.compile(source, modules: modules)
        let runtime = LoomRuntime(document: document)
        XCTAssertEqual(collectText(runtime), ["25", "7", "6", "11"])
    }

    func testEnumConstructorsMatchAndJsonSchemaCompileAndEvaluate() throws {
        let source = """
        enum Status { idle, busy(string) }
        type Entry { id: int, status: Status, tags: [string], meta: [string: int]? }
        state raw = "{\\"id\\": 7, \\"status\\": {\\"$enum\\": \\"Status\\", \\"$case\\": \\"busy\\", \\"$payload\\": \\"sync\\"}, \\"tags\\": [\\"a\\"], \\"meta\\": {\\"n\\": 2}}"
        state parsed = "idle"
        VStack {
            let direct = Status.busy("work")
            let fromIdle = Status.from(parsed)
            let fromBad = Status.from("other")
            let decoded = jsonDecode(raw, Entry)
            Text(match(direct, Status.busy, msg => msg, "none"))
            Text(fromIdle ?? "nil")
            Text(fromBad ?? "nil")
            Text(decoded == nil ? "bad" : str(decoded.id))
        }
        """
        let document = try LoomCompiler.compile(source)
        let runtime = LoomRuntime(document: document)
        XCTAssertEqual(collectText(runtime), ["work", "idle", "nil", "7"])
    }

    func testActionFunctionInExpressionProducesExpectedDiagnostic() {
        let syncSource = """
        state n = 0
        func bump() { n = n + 1 }
        VStack {
            Text(str(bump()))
        }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(syncSource)) { error in
            XCTAssertTrue("\(error)".contains("action function"), "\(error)")
        }

        let asyncSource = """
        state n = 0
        async func load() { n = 1 }
        VStack {
            Text(str(load()))
        }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(asyncSource)) { error in
            XCTAssertTrue("\(error)".contains("async"), "\(error)")
        }
    }
}
