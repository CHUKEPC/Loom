import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TabGroupSegmentsTests: XCTestCase {
    private func makeView(overlapping: Bool, hidden: Bool = false) throws -> LoomView {
        let titles = overlapping
            ? #"[["id": "a", "title": "One"], ["id": "b", "title": "Two"], ["id": "c", "title": "Three"]]"#
            : #"["One", "Two", "Three"]"#
        let doc = try LoomCompiler.compile("""
        state selected = 1
        state hidden = \(hidden)
        VStack(alignment: .leading) {
            HStack(spacing: 0) {
                Segments(titles: \(titles), selected: selected\(overlapping ? ", overlapping: true" : ""))
                    .onChange { selected = newValue }
                    .hidden(hidden)
                    .id("s")
            }.accessibility("Filter", role: "tabGroup").id("group")
            Text("After").id("after")
        }
        """)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 600, height: 200))
        window.contentView = view
        view.updateNow()
        addTeardownBlock { window.contentView = nil; window.close() }
        return view
    }

    private func group(_ view: LoomView) throws -> NSAccessibilityElement {
        try XCTUnwrap(view.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first { $0.accessibilityRole() == .tabGroup })
    }

    private func tabs(_ view: LoomView) throws -> [LoomSegmentAccessibilityItem] {
        try XCTUnwrap(group(view).accessibilityChildren()).compactMap { $0 as? LoomSegmentAccessibilityItem }
    }

    private func assertExpanded(overlapping: Bool) throws {
        let view = try makeView(overlapping: overlapping)
        let group = try group(view)
        XCTAssertEqual(group.accessibilityLabel(), "Filter")
        let children = try XCTUnwrap(group.accessibilityChildren())
        XCTAssertEqual(children.count, 3)
        let items = try tabs(view)
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items.map { $0.accessibilityRole() }, Array(repeating: .radioButton, count: 3))
        XCTAssertEqual(items.map { $0.accessibilityLabel() }, ["One", "Two", "Three"])
        XCTAssertEqual(items.map { $0.isAccessibilitySelected() }, [false, true, false])
        XCTAssertEqual(items.map { ($0.accessibilityValue() as? NSNumber)?.intValue }, [0, 1, 0])
        XCTAssertEqual(items.map { $0.isAccessibilityEnabled() }, [true, true, true])
        XCTAssertTrue(items.allSatisfy { ($0.accessibilityParent() as AnyObject?) === group })
        XCTAssertTrue(items.allSatisfy { !$0.accessibilityFrame().isEmpty })
    }

    func testOverlappingSegmentsExposeTheirRadioItemsAsTheTabGroupChildren() throws {
        try assertExpanded(overlapping: true)
    }

    func testDefaultSegmentsExposeTheirRadioItemsAsTheTabGroupChildren() throws {
        try assertExpanded(overlapping: false)
    }

    func testPressingAnItemPicksItsSegment() throws {
        for overlapping in [true, false] {
            let view = try makeView(overlapping: overlapping)
            let items = try tabs(view)
            XCTAssertTrue(items[2].accessibilityPerformPress())
            view.updateNow()
            XCTAssertEqual(view.runtime.value(of: "selected"), .int(2))
            XCTAssertEqual(try tabs(view).map { $0.isAccessibilitySelected() }, [false, false, true])
        }
    }

    func testTheItemsAreStableAcrossQueries() throws {
        let view = try makeView(overlapping: true)
        let first = try tabs(view)
        let second = try tabs(view)
        XCTAssertEqual(first.count, 3)
        XCTAssertTrue(zip(first, second).allSatisfy { $0 === $1 })
    }

    func testAHiddenSegmentsExposesNoItems() throws {
        for overlapping in [true, false] {
            let view = try makeView(overlapping: overlapping, hidden: true)
            XCTAssertEqual(try tabs(view).count, 0)
        }
    }

    func testTheTabGroupIsTheOnlyElementForItsSegments() throws {
        for overlapping in [true, false] {
            let view = try makeView(overlapping: overlapping)
            let top = try XCTUnwrap(view.accessibilityChildren())
            XCTAssertEqual(top.compactMap { $0 as? LoomSegmentAccessibilityItem }.count, 0)
            XCTAssertEqual(top.compactMap { $0 as? NSAccessibilityElement }.filter { $0.accessibilityRole() == .tabGroup }.count, 1)
        }
    }

    func testAGroupWithoutSegmentsKeepsItsRoleChildren() throws {
        let doc = try LoomCompiler.compile("""
        VStack(alignment: .leading) {
            HStack(spacing: 0) {
                Text("a").accessibility("a", role: "radioButton", value: true)
                Text("b").accessibility("b", role: "radioButton", value: false)
            }.accessibility("Tabs", role: "tabGroup").id("group")
        }
        """)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        window.contentView = view
        view.updateNow()
        addTeardownBlock { window.contentView = nil; window.close() }
        let tabGroup = try group(view)
        let children = try XCTUnwrap(tabGroup.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement })
        XCTAssertEqual(children.map { $0.accessibilityLabel() }, ["a", "b"])
        XCTAssertEqual(children.compactMap { $0 as? LoomSegmentAccessibilityItem }.count, 0)
    }
}
