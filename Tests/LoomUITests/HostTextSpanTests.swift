import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI

final class HostTextSpanTests: XCTestCase {
    func testDictionarySpanRecordHasSortedGenHostTextShape() throws {
        let dictionarySpan: Value = .record([
            "text": .string("Hello world"),
            "host": .string("chat/message/1"),
            "gen": .int(42),
        ])
        guard case let .record(record) = dictionarySpan else {
            return XCTFail("expected record value")
        }
        XCTAssertEqual(record.shape.keys, ["gen", "host", "text"])
        XCTAssertEqual(record["gen"], .int(42))
        XCTAssertEqual(record["host"], .string("chat/message/1"))
        XCTAssertEqual(record["text"], .string("Hello world"))
        XCTAssertEqual(LoomHostText.id(.list([dictionarySpan])), "chat/message/1")

        let intSpan = LoomHostText.span(id: "chat/message/1", generation: 42, text: "Hello world")
        let uintSpan = LoomHostText.span(id: "chat/message/1", generation: UInt64(42), text: "Hello world")
        XCTAssertEqual(intSpan, dictionarySpan)
        XCTAssertEqual(uintSpan, dictionarySpan)
        if case let .record(built) = intSpan {
            XCTAssertTrue(built.shape === LoomHostText.spanShape)
            XCTAssertTrue(built.shape === record.shape)
        } else {
            XCTFail("expected record from LoomHostText.span")
        }
        XCTAssertEqual(LoomHostText.spans(id: "chat/message/1", generation: 42, text: "Hello world"), .list([dictionarySpan]))
        XCTAssertEqual(LoomHostText.spans(id: "chat/message/1", generation: UInt64(42), text: "Hello world"), .list([dictionarySpan]))
        XCTAssertEqual(LoomHostText.id(LoomHostText.spans(id: "chat/message/1", generation: UInt64(42), text: "")), "chat/message/1")
    }

    func testAttributedTextPopulatesHostTextSpanRecordAndClearsOnEmpty() throws {
        let view = LoomAttributedText(frame: .zero)
        let loom = try XCTUnwrap(view.subviews.first as? LoomView)
        let attributed = NSAttributedString(
            string: "Host text sample",
            attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]
        )
        view.update(attributed, width: 200, lineLimit: 1)

        let populated = try XCTUnwrap(loom.runtime.value(of: "content"))
        XCTAssertEqual(LoomHostText.id(populated), "text")
        guard case let .list(items) = populated, items.count == 1, case let .record(record) = items[0] else {
            return XCTFail("expected single span record")
        }
        XCTAssertEqual(record.shape.keys, ["gen", "host", "text"])
        XCTAssertEqual(record["host"], .string("text"))
        XCTAssertEqual(record["text"], .string("Host text sample"))
        let firstGen = try XCTUnwrap(record["gen"]?.asInt)
        XCTAssertGreaterThan(firstGen, 0)

        view.update(NSAttributedString(string: ""), width: 200, lineLimit: 1)
        let cleared = try XCTUnwrap(loom.runtime.value(of: "content"))
        XCTAssertEqual(cleared, .list([]))
        XCTAssertNil(LoomHostText.id(cleared))
    }
}
