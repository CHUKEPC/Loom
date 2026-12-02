import XCTest
import LoomCompiler

final class FormatterTests: XCTestCase {
    func testIndentationPreservesRepeatedMultilineStringsAndSourcePositions() {
        let source = #"""
        VStack {
         Text("""
          Café 👩🏽‍💻 (unchanged)
            café [indent]
          """)

         Text("""
         second verbatim
        """)
          // bracket in a comment [
         Text("Value \(3 + 2)")
        }
        """#
        let expected = #"""
        VStack {
            Text("""
          Café 👩🏽‍💻 (unchanged)
            café [indent]
          """)

            Text("""
         second verbatim
        """)
            // bracket in a comment [
            Text("Value \(3 + 2)")
        }
        """#
        XCTAssertTrue(LoomFormatter.format(source).utf8.elementsEqual(expected.utf8))

        let crlfSource = source.replacingOccurrences(of: "\n\n", with: "\n")
            .replacingOccurrences(of: "\n", with: "\r\n")
        let crlfExpected = expected.replacingOccurrences(of: "\n\n", with: "\n")
            .replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertTrue(LoomFormatter.format(crlfSource).utf8.elementsEqual(crlfExpected.utf8))
    }
}
