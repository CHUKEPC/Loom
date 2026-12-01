import AppKit
import XCTest
@testable import LoomTools

final class LoomCodeScannerTests: XCTestCase {
    func testColorTokenScannerCoversModifiersNamedColorAndHexLiterals() {
        XCTAssertEqual(
            LoomCodeTextView.scanInlineColorTokens(in: #"Text("Hi").color(.accent).background(.surface).fill(.red_1)"#),
            [.token("accent"), .token("surface"), .token("red_1")]
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineColorTokens(in: #"Rect().tint(  .blue ).border(1.5, .separator)"#),
            [.token("blue"), .token("separator")]
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineColorTokens(in: #"Style(color: .primaryText, other: mycolor : .secondary_2)"#),
            [.token("primaryText"), .token("secondary_2")]
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineColorTokens(in: ##"let a = "#FF00aa"; let b = "#12345678"; let bad = "#12345" "#1234567" "#GGGGGG""##),
            [.hex("#FF00aa"), .hex("#12345678")]
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineColorTokens(in: ##"Rect().background("#112233").fill(color: .accent)"##),
            [.hex("#112233"), .token("accent")]
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineColorTokens(in: ##"Rect().background("#112233", .accent)"##),
            [.token("accent")]
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineColorTokens(in: #"Rect().background(.first, .second)"#),
            [.token("first")]
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineColorTokens(in: #"Rect().background(12, 34).color(.a).fill(.b).tint(.c).border(.d)"#),
            [.token("a"), .token("b"), .token("c")]
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineColorTokens(in: "Rect().background(\n.accent)"),
            []
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineColorTokens(in: #"Text("plain").opacity(0.5).padding(.all)"#),
            []
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineColorTokens(in: #"Rect().color(._bad).color(.a1_B2)"#),
            [.token("a1_B2")]
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineColorTokens(in: ##"foo.color: .accent; ""#FF00AA"""##),
            [.token("accent"), .hex("#FF00AA")]
        )
    }

    func testImageCallScannerCoversImageAndRowIconSyntax() {
        XCTAssertEqual(
            LoomCodeTextView.scanInlineImageCalls(in: #"Image("star.fill") RowIcon(name: "sf:gear") Image("third")"#),
            ["star.fill", "sf:gear"]
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineImageCalls(in: #"RowIcon (  "icon.chat" ) Image( name : "a/b.png" )"#),
            ["icon.chat", "a/b.png"]
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineImageCalls(in: #"Image("") Image("bad\nline") Image("esc\"quote") Image(varName)"#),
            []
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineImageCalls(in: "Image(\"bad\nline\")"),
            []
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineImageCalls(in: #"Image(RowIcon("nested"))"#),
            ["nested"]
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineImageCalls(in: #"CustomImage("ok") MyRowIcon("ok2")"#),
            ["ok", "ok2"]
        )
        XCTAssertEqual(
            LoomCodeTextView.scanInlineImageCalls(in: "Image(\n  \"multi\")"),
            ["multi"]
        )
    }

    func testBracketMatchingHandlesNestingBoundariesAndNonMatches() {
        let view = LoomCodeTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.string = "VStack { HStack([1, 2]) }"

        view.setSelectedRange(NSRange(location: 7, length: 0))
        XCTAssertEqual(view.findMatchingBrackets().map { [$0.0, $0.1] }, [7, 24])

        view.setSelectedRange(NSRange(location: 25, length: 0))
        XCTAssertEqual(view.findMatchingBrackets().map { [$0.0, $0.1] }, [7, 24])

        view.setSelectedRange(NSRange(location: 16, length: 0))
        XCTAssertEqual(view.findMatchingBrackets().map { [$0.0, $0.1] }, [15, 22])

        view.setSelectedRange(NSRange(location: 17, length: 0))
        XCTAssertEqual(view.findMatchingBrackets().map { [$0.0, $0.1] }, [16, 21])

        view.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertNil(view.findMatchingBrackets())

        view.setSelectedRange(NSRange(location: 7, length: 1))
        XCTAssertNil(view.findMatchingBrackets())

        view.string = "((("
        view.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertNil(view.findMatchingBrackets())
    }
}
