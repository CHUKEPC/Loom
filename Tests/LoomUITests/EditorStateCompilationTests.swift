import LoomCore
@testable import LoomTools
import LoomUI
import XCTest

final class EditorStateCompilationTests: XCTestCase {
    func testStateExpressionUsesInstalledCompilerAndPolicy() throws {
        let previous = LoomCompilation.compile
        defer { LoomCompilation.compile = previous }
        let text = "[\"title\": \"東京\"]"
        var calls = 0
        LoomCompilation.compile = { source, prelude, libraries, trust in
            calls += 1
            XCTAssertEqual(source, "state v = \(text)\nText(\"\")")
            XCTAssertNil(prelude)
            XCTAssertNil(libraries)
            XCTAssertEqual(trust, .untrusted)
            return (Document(state: [StateSlot(name: "v", initial: .int(17))]), [:])
        }
        XCTAssertEqual(try EditorCompilation.stateValue(text, trust: .untrusted), .int(17))
        XCTAssertEqual(calls, 1)
        LoomCompilation.compile = { _, _, _, _ in throw LoomCompilation.Failure(message: "unavailable") }
        XCTAssertThrowsError(try EditorCompilation.stateValue(text, trust: .user))
    }
}
