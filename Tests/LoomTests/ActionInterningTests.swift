import XCTest
import LoomCompiler
import LoomCore

final class ActionInterningTests: XCTestCase {
    func testInternsTheFirstMatchingActionAcrossAsyncContinuations() throws {
        let buttons = (0..<40).map { "Button(\"Choice \($0)\") { selected = \($0) }" }.joined(separator: "\n")
        let library = LoomLibrary(name: "api", summary: "Test API", functions: [
            LoomFunction("fetch", [], kind: .async, access: .public, summary: "Fetch.")
        ])
        let document = try LoomCompiler.compile("""
        import api
        state selected = -1
        VStack {
            \(buttons)
            Button("Async") { await api.fetch(); selected = 99 }
            Button("Sync continuation") { selected = 99 }
            Button("First choice again") { selected = 0 }
        }
        """, libraries: LoomLibraries.standard.merged(with: LoomLibraries([library])))
        let decoded = try Document(data: document.encoded())
        let children = decoded.nodes[Int(decoded.root)].children
        let refs = children.compactMap { node -> Int32? in
            guard case let .action(index)? = decoded.nodes[Int(node)].prop(.onTap) else { return nil }
            return index
        }
        XCTAssertEqual(refs.count, 43)
        guard refs.count == 43,
              case let .awaitHost(_, _, _, _, resume, _, _)? = decoded.actions[Int(refs[40])].ops.first else {
            return XCTFail("Expected the compiled await followed by its continuation")
        }
        XCTAssertEqual(refs[41], resume)
        XCTAssertEqual(refs[42], refs[0])
        XCTAssertEqual(decoded.encoded(), document.encoded())
    }
}
