import AppKit
import CoreText
import XCTest
import LoomCompiler
import LoomCore
@testable import LoomUI

final class RenderedTextFindTests: XCTestCase {
    private var application: NSApplication?

    override func setUp() {
        super.setUp()
        application = NSApp
        if ProcessInfo.processInfo.environment["LOOM_WINDOWLESS_TESTS"] == "1" { XCTAssertNil(application) }
    }

    override func tearDown() {
        XCTAssertTrue(NSApp === application)
        super.tearDown()
    }

    private func view(_ source: String, height: CGFloat = 300) throws -> LoomView {
        XCTAssertTrue(NSApp === application)
        let document = try LoomCompiler.compile(source, trust: .app)
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 360, height: height), trust: .app, startsSources: false)
        view.updateNow()
        XCTAssertNil(view.window)
        XCTAssertTrue(NSApp === application)
        return view
    }

    private func text(_ source: String) throws -> LoomView {
        try view("VStack(alignment: .leading) { \(source) }")
    }

    func testUTF16LiteralCaseInsensitiveAndSegmentBoundaries() throws {
        let view = try text("""
        Text("A😀café .*[x] 😀").selectable().id("one")
        Text("CAFÉ").selectable().id("two")
        """)
        let snapshot = view.renderedTextSnapshot()
        XCTAssertTrue(snapshot.isComplete)
        XCTAssertEqual(snapshot.segments.map(\.text), ["A😀café .*[x] 😀", "CAFÉ"])
        XCTAssertEqual(snapshot.matches("😀").map(\.range), [NSRange(location: 1, length: 2), NSRange(location: 14, length: 2)])
        XCTAssertEqual(snapshot.matches("café").count, 2)
        XCTAssertEqual(snapshot.matches(".*[x]").first?.range, NSRange(location: 8, length: 5))
        XCTAssertTrue(snapshot.matches("x] 😀CAFÉ").isEmpty)
        XCTAssertTrue(snapshot.matches("").isEmpty)
    }

    func testBidiUsesGlyphClustersNotEndpointRectangle() throws {
        let view = try text("Text(\"abc אבג def\").selectable()")
        let snapshot = view.renderedTextSnapshot()
        let latin = view.rects(for: try XCTUnwrap(snapshot.matches("abc").first))
        let hebrew = view.rects(for: try XCTUnwrap(snapshot.matches("אבג").first))
        let trailing = view.rects(for: try XCTUnwrap(snapshot.matches("def").first))
        XCTAssertEqual(latin.count, 1)
        XCTAssertEqual(hebrew.count, 1)
        XCTAssertEqual(trailing.count, 1)
        XCTAssertLessThanOrEqual(latin[0].maxX, hebrew[0].minX)
        XCTAssertLessThanOrEqual(hebrew[0].maxX, trailing[0].minX)
        XCTAssertEqual(view.rects(for: try XCTUnwrap(snapshot.matches(" א").first)).count, 2)
    }

    func testLigaturesCombiningMarksAndWrappedRanges() throws {
        let view = try text("Text(\"office é 😀 first second third fourth\").font(size: 18).frame(width: 115).selectable()")
        let snapshot = view.renderedTextSnapshot()
        for query in ["f", "é", "😀"] {
            let rects = view.rects(for: try XCTUnwrap(snapshot.matches(query).first))
            XCTAssertFalse(rects.isEmpty)
            XCTAssertTrue(rects.allSatisfy { $0.width > 0 && $0.height > 0 })
        }
        XCTAssertGreaterThan(view.rects(for: try XCTUnwrap(snapshot.matches("first second third").first)).count, 1)
    }

    func testTailHeadMiddleTruncationExcludesTokensAndUndrawnUTF16() throws {
        for mode in ["tail", "head", "middle"] {
            let view = try text("Text(\"PREFIX a long hidden middle SUFFIX\").font(size: 16).lineLimit(1).lineBreak(.\(mode)).frame(width: 125).selectable().id(\"t\")")
            let snapshot = view.renderedTextSnapshot()
            XCTAssertTrue(snapshot.matches("hidden").isEmpty)
            XCTAssertTrue(snapshot.matches("…").isEmpty)
            XCTAssertLessThan(snapshot.segments.reduce(0) { $0 + ($1.text as NSString).length }, 33)
            XCTAssertTrue(snapshot.segments.allSatisfy { !$0.text.contains("hidden") })
            if mode == "head" { XCTAssertFalse(snapshot.matches("SUFFIX").isEmpty); XCTAssertTrue(snapshot.matches("PREFIX").isEmpty) }
            if mode == "tail" { XCTAssertFalse(snapshot.matches("PREFIX").isEmpty); XCTAssertTrue(snapshot.matches("SUFFIX").isEmpty) }
        }
    }

    func testQuotedTruncationDoesNotExposeTail() throws {
        let view = try text("Text(spans: [[\"text\": \"visible long quoted secret suffix\", \"quote\": [\"id\": \"q\", \"color\": \"accent\"]]]).lineLimit(1).frame(width: 80).selectable()")
        let snapshot = view.renderedTextSnapshot()
        XCTAssertFalse(snapshot.segments.isEmpty)
        XCTAssertTrue(snapshot.matches("secret").isEmpty)
        XCTAssertTrue(snapshot.matches("…").isEmpty)
    }

    func testInlineAndSpoilersAreSeparateBoundariesUntilRevealed() throws {
        let view = try text("""
        Text(spans: [["text": "ab"], ["text": "SECRET", "spoiler": true], ["text": "cd"], ["text": "INLINE", "emoji": "emoji"], ["text": "ef"]]).selectable().id("t")
        """)
        let before = view.renderedTextSnapshot()
        XCTAssertEqual(before.segments.map(\.text), ["ab", "cd", "ef"])
        for query in ["SECRET", "INLINE", "abcd", "cdef"] { XCTAssertTrue(before.matches(query).isEmpty) }
        let layer = try XCTUnwrap(view.element(id: "t")?.renderObject as? TextLayer)
        layer.reveal()
        XCTAssertFalse(view.isCurrent(before))
        let after = view.renderedTextSnapshot()
        XCTAssertEqual(after.matches("SECRET").count, 1)
        XCTAssertTrue(after.matches("INLINE").isEmpty)
        XCTAssertTrue(NSApp === application)
    }

    func testCollapsedHiddenOpacityAndTransparentInkExcluded() throws {
        let view = try view("""
        state expanded = false
        VStack(alignment: .leading) {
            Text("visible").selectable()
            if expanded { Text("collapsed").selectable() }
            VStack { Text("hidden child").selectable() }.hidden()
            VStack { Text("transparent parent").selectable() }.opacity(0)
            Text(spans: [["text": "before"], ["text": "invisible", "color": "#00000000"], ["text": "after"]]).selectable()
        }
        """)
        let snapshot = view.renderedTextSnapshot()
        for query in ["collapsed", "hidden", "transparent", "invisible", "beforeafter"] { XCTAssertTrue(snapshot.matches(query).isEmpty, "\(query): \(snapshot.segments.map(\.text))") }
        view.runtime.set("expanded", .bool(true))
        XCTAssertFalse(view.isCurrent(snapshot))
        XCTAssertEqual(view.renderedTextSnapshot().omissions, [.pendingUpdate])
        view.updateNow()
        XCTAssertEqual(view.renderedTextSnapshot().matches("collapsed").count, 1)
    }

    func testClippingExcludesUndrawnLinesAndClipsGeometry() throws {
        let view = try view("""
        VStack(alignment: .leading) {
            ZStack(alignment: .topLeading) {
                Text("visible\nhidden").font(size: 16).selectable().id("t")
            }.frame(width: 100, height: 16).clip().id("clip")
        }
        """)
        let snapshot = view.renderedTextSnapshot()
        XCTAssertFalse(snapshot.matches("visible").isEmpty)
        XCTAssertTrue(snapshot.matches("hidden").isEmpty)
        let clip = view.rect(of: try XCTUnwrap(view.element(id: "clip")))
        XCTAssertTrue(view.rects(for: try XCTUnwrap(snapshot.matches("visible").first)).allSatisfy { clip.contains($0) })
    }

    func testSelectionPreservedAndHighlightsAreIndependent() throws {
        let view = try text("Text(\"cat cat\").selectable().id(\"t\")")
        let element = try XCTUnwrap(view.element(id: "t"))
        view.setTextSelection(element, NSRange(location: 0, length: 3))
        let snapshot = view.renderedTextSnapshot()
        let matches = snapshot.matches("cat")
        XCTAssertEqual(matches.count, 2)
        let normal = view.theme.color(.token("accent"), default: "accent").copy(alpha: 0.2)!
        XCTAssertTrue(view.setFindHighlights(matches, selected: matches.last, color: normal, selectedColor: normal))
        XCTAssertEqual(view.selectedText, "cat")
        XCTAssertEqual(view.selectedTextRange, NSRange(location: 0, length: 3))
        XCTAssertFalse(view.renderedTextState!.overlays.isEmpty)
        view.clearFindHighlights()
        XCTAssertEqual(view.selectedText, "cat")
        XCTAssertTrue(view.renderedTextState!.overlays.isEmpty)
        XCTAssertTrue(view.isCurrent(snapshot))
    }

    func testRelayoutReplacementAndForeignViewsRejectOldResults() throws {
        let view = try view("state value = \"old target\"\nVStack { Text(value).selectable().id(\"t\") }")
        let snapshot = view.renderedTextSnapshot()
        let match = try XCTUnwrap(snapshot.matches("target").first)
        let other = try text("Text(\"old target\").selectable()")
        XCTAssertTrue(other.rects(for: match).isEmpty)
        view.runtime.set("value", .string("new text"))
        XCTAssertTrue(view.rects(for: match).isEmpty)
        view.updateNow()
        XCTAssertFalse(view.reveal(match))
        XCTAssertTrue(view.renderedTextSnapshot().matches("target").isEmpty)
    }

    func testScrollRevealAndViewportGeometryDoNotChangeSelection() throws {
        let view = try view("""
        ScrollView {
            VStack(spacing: 0, alignment: .leading) {
                Text("selected").selectable().id("selection")
                Rect().frame(height: 180)
                Text("target").selectable().id("target")
                Rect().frame(height: 180)
            }
        }.id("scroll")
        """, height: 100)
        let selection = try XCTUnwrap(view.element(id: "selection"))
        view.setTextSelection(selection, NSRange(location: 0, length: 8))
        let snapshot = view.renderedTextSnapshot()
        let match = try XCTUnwrap(snapshot.matches("target").first)
        XCTAssertTrue(view.rects(for: match).isEmpty)
        XCTAssertTrue(view.reveal(match))
        XCTAssertEqual(view.selectedText, "selected")
        XCTAssertGreaterThan(try XCTUnwrap(view.element(id: "scroll")).scrollOffset.y, 0)
        let next = view.renderedTextSnapshot()
        XCTAssertFalse(view.rects(for: try XCTUnwrap(next.matches("target").first)).isEmpty)
        XCTAssertFalse(view.isCurrent(snapshot))
    }

    func testLazyListsReportIncompleteAndRecycleIDs() throws {
        let view = try view("""
        state items = range(0, 1000)
        ScrollView { List(spacing: 0) {
            for i in items key i { Text("row \\(i)").frame(height: 30).selectable().id("row_\\(i)") }
        } }.id("scroll")
        """, height: 100)
        let snapshot = view.renderedTextSnapshot()
        XCTAssertTrue(snapshot.omissions.contains(.unrealizedContent))
        XCTAssertTrue(snapshot.matches("row 999").isEmpty)
        let first = try XCTUnwrap(snapshot.matches("row 0").first)
        XCTAssertTrue(view.reveal(id: "row_999", animated: false, flash: false))
        XCTAssertTrue(view.rects(for: first).isEmpty)
        XCTAssertFalse(view.reveal(first))
        let next = view.renderedTextSnapshot()
        XCTAssertFalse(next.matches("row 999").isEmpty)
    }

    func testFlattenedTextIsSearchableWithoutRebuildingLayout() throws {
        let view = try view("""
        ScrollView { List { for i in range(0, 3) key i {
            VStack(alignment: .leading) { Text("flat \\(i)").id("text_\\(i)") }.padding(8)
        } } }
        """)
        let layouts = view.textSystem.layouts
        let passes = view.renderPasses
        let snapshot = view.renderedTextSnapshot()
        XCTAssertFalse(snapshot.matches("flat 0").isEmpty)
        XCTAssertFalse(view.rects(for: try XCTUnwrap(snapshot.matches("flat 0").first)).isEmpty)
        XCTAssertEqual(view.textSystem.layouts, layouts)
        XCTAssertEqual(view.renderPasses, passes)
    }

    func testLazyProjectionFindsNeverRealizedRowsWithoutChangingLiveTree() throws {
        let view = try view("""
        state items = range(0, 100)
        state expanded = false
        ScrollView { List(spacing: 0) {
            for i in items key i {
                VStack(alignment: .leading) {
                    Text("row \\(i) needle").selectable().id("row_\\(i)")
                    if expanded { Text("collapsed").selectable() }
                }.frame(height: 32)
            }
        } }.id("scroll")
        """, height: 100)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let count = view.runtime.liveElements
        let realized = list.children.map(ObjectIdentifier.init)
        let scroll = try XCTUnwrap(view.firstScroll()).scrollOffset
        let search = try XCTUnwrap(view.makeTextSearch(in: list, query: "needle"))
        search.advance(maximumRows: 3)
        XCTAssertEqual(search.processedRows, 3)
        XCTAssertEqual(search.status, .searching)
        while search.status == .searching { search.advance(maximumRows: 8) }
        XCTAssertEqual(search.status, .complete)
        XCTAssertEqual(search.matches.count, 100)
        XCTAssertEqual(view.runtime.liveElements, count)
        XCTAssertEqual(list.children.map(ObjectIdentifier.init), realized)
        XCTAssertFalse(view.runtime.hasPendingChanges)
        XCTAssertEqual(view.firstScroll()?.scrollOffset, scroll)
        XCTAssertNil(view.element(id: "row_99"))
        let rendered = try XCTUnwrap(search.reveal(try XCTUnwrap(search.matches.last)))
        XCTAssertFalse(view.rects(for: rendered).isEmpty)
        XCTAssertNotNil(view.element(id: "row_99"))
        XCTAssertTrue(NSApp === application)
    }

    func testLazyProjectionBudgetCancelAndStateInvalidation() throws {
        let view = try view("""
        state value = "old"
        ScrollView { List { for i in range(0, 80) key i { Text(value).selectable() } } }
        """, height: 80)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let cancelled = try XCTUnwrap(view.makeTextSearch(in: list, query: "old"))
        cancelled.advance(maximumRows: 1)
        XCTAssertEqual(cancelled.processedRows, 1)
        cancelled.cancel()
        cancelled.advance(maximumRows: 100)
        XCTAssertEqual(cancelled.processedRows, 1)
        XCTAssertEqual(cancelled.status, .cancelled)
        XCTAssertTrue(cancelled.matches.isEmpty)
        let stale = try XCTUnwrap(view.makeTextSearch(in: list, query: "old"))
        stale.advance(maximumRows: 1)
        view.runtime.set("value", .string("new"))
        stale.advance(maximumRows: 1)
        XCTAssertEqual(stale.status, .invalidated)
        XCTAssertTrue(stale.matches.isEmpty)
    }

    func testLazyProjectionHonorsTruncationCollapseAndSpoilers() throws {
        let view = try view("""
        state expanded = false
        ScrollView { List { for i in range(0, 20) key i {
            VStack(alignment: .leading) {
                Text("prefix a very long hidden tail").lineLimit(1).frame(width: 50)
                Text(spans: [["text": "before "], ["text": "secret", "spoiler": true]]).selectable()
                if expanded { Text("collapsed") }
            }
        } } }
        """, height: 80)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        for query in ["tail", "secret", "collapsed"] {
            let search = try XCTUnwrap(view.makeTextSearch(in: list, query: query))
            while search.status == .searching { search.advance() }
            XCTAssertEqual(search.status, .complete)
            XCTAssertTrue(search.matches.isEmpty, query)
        }
    }

    func testLazyProjectionNeverInvokesLiveLibrariesSourcesOrActions() throws {
        var calls = 0, subscriptions = 0, actions = 0
        let libraries = LoomLibraries([LoomLibrary(name: "probe", summary: "", functions: [
            LoomFunction("label", ["index"], access: .app, summary: ""),
            LoomFunction("feed", kind: .source, access: .app, summary: ""),
            LoomFunction("action", kind: .action, access: .app, summary: "")
        ])])
        libraries.implement("probe.label") { args in calls += 1; return .string("target \(args[0].text)") }
        libraries.implementSource("probe.feed") { _, _, _ in subscriptions += 1; return {} }
        libraries.implementAction("probe.action") { _, _ in actions += 1 }
        let source = """
        import probe
        state feed = 0 from probe.feed()
        on appear() { probe.action() }
        ScrollView { List { for i in range(0, 40) key i { Text(probe.label(i)).selectable().onTap { probe.action() } } } }
        """
        let document = try LoomCompiler.compile(source, libraries: libraries, trust: .app)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 360, height: 80), trust: .app, startsSources: false)
        view.updateNow()
        let liveCalls = calls
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let denied = try XCTUnwrap(view.makeTextSearch(in: list, query: "target"))
        while denied.status == .searching { denied.advance() }
        XCTAssertEqual(denied.status, .incomplete)
        XCTAssertTrue(denied.matches.isEmpty)
        XCTAssertEqual(calls, liveCalls)
        let explicit = LoomTextFindProjection(evaluate: { name, args in
            name == "probe.label" ? .string("target \(args[0].text)") : nil
        })
        let allowed = try XCTUnwrap(view.makeTextSearch(in: list, query: "target", projection: explicit))
        while allowed.status == .searching { allowed.advance() }
        XCTAssertEqual(allowed.status, .complete)
        XCTAssertEqual(allowed.matches.count, 40)
        XCTAssertEqual(calls, liveCalls)
        XCTAssertEqual(subscriptions, 0)
        XCTAssertEqual(actions, 0)
        XCTAssertTrue(NSApp === application)
    }

    func testLazyProjectionIncludesOffscreenHorizontalTableAndPreservesScrollBinding() throws {
        let view = try view("""
        state scrollY = 0
        ScrollView(offset: $scrollY) { List(spacing: 0) {
            for i in range(0, 40) key i {
                VStack(alignment: .leading) {
                    Text("header \\(i)").selectable().id("header_\\(i)")
                    ScrollView(.horizontal) {
                        HList { for table in [i] key table {
                            ZStack(alignment: .topLeading) {
                                Text("left").selectable()
                                Text("cell target \\(i)").selectable().margin(leading: 800).id("cell_\\(i)")
                            }.frame(width: 1000, height: 40)
                        } }
                    }.frame(height: 40).id("table_\\(i)")
                }
            }
        } }.id("outer")
        """, height: 100)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first { $0.layoutParent?.kind == .list })
        let search = try XCTUnwrap(view.makeTextSearch(in: list, query: "cell target"))
        while search.status == .searching { search.advance(maximumRows: 4) }
        XCTAssertEqual(search.status, .complete)
        XCTAssertEqual(search.matches.count, 40)
        let rendered = try XCTUnwrap(search.reveal(try XCTUnwrap(search.matches.last)))
        XCTAssertFalse(view.rects(for: rendered).isEmpty)
        XCTAssertGreaterThan(try XCTUnwrap(view.element(id: "table_39")).scrollOffset.x, 0)
        XCTAssertEqual(search.status, .complete)
        XCTAssertNotNil(search.reveal(search.matches[0]))
    }

    func testLazyProjectionDeclinesOversizedRowAndSupportsFixedMediaCaptions() throws {
        let view = try view("""
        ScrollView { List {
            for i in range(0, 2) key i {
                VStack(alignment: .leading) {
                    Media("never-load").frame(width: 100, height: 40)
                    Text("caption").selectable()
                    if i == 1 { for j in range(0, 3000) { Text("too many") } }
                }
            }
        } }
        """, height: 60)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let search = try XCTUnwrap(view.makeTextSearch(in: list, query: "caption"))
        search.advance()
        XCTAssertEqual(search.status, .incomplete)
        XCTAssertEqual(search.matches.count, 1)
    }

    func testLogicalLocationSurvivesRelayoutWithoutMovingSelection() throws {
        let view = try view("""
        state ignored = 0
        ScrollView { List { for i in range(0, 30) key i { Text("target target").selectable().id("t_\\(i)") } } }
        """, height: 80)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let search = try XCTUnwrap(view.makeTextSearch(in: list, query: "target"))
        while search.status == .searching { search.advance() }
        let location = try XCTUnwrap(search.location(of: search.matches[41]))
        view.runtime.set("ignored", .int(1))
        view.updateNow()
        let replacement = try XCTUnwrap(view.makeTextSearch(in: list, query: "target"))
        while replacement.status == .searching { replacement.advance() }
        XCTAssertEqual(replacement.match(at: location), replacement.matches[41])
        XCTAssertNotNil(replacement.reveal(replacement.matches[41]))
        let text = try XCTUnwrap(view.element(id: "t_20"))
        view.setTextSelection(text, NSRange(location: 0, length: 6))
        let selected = view.selectedTextRange
        let snapshot = view.renderedTextSnapshot()
        XCTAssertNotNil(replacement.renderedMatch(replacement.matches[41], in: snapshot))
        XCTAssertEqual(view.selectedTextRange, selected)
    }

    func testThousandRowProjectionBatchesAreBoundedAndDoNotRetainRows() throws {
        let view = try view("ScrollView { List { for i in range(0, 1000) key i { Text(\"needle \\(i)\").selectable() } } }", height: 80)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let count = view.runtime.liveElements
        let search = try XCTUnwrap(view.makeTextSearch(in: list, query: "needle"))
        let start = CACurrentMediaTime()
        var maximumBatch: Double = 0
        var batches = 0
        while search.status == .searching {
            let before = search.processedRows
            let clock = CACurrentMediaTime()
            search.advance(maximumRows: 64)
            maximumBatch = max(maximumBatch, CACurrentMediaTime() - clock)
            XCTAssertLessThanOrEqual(search.processedRows - before, 64)
            XCTAssertEqual(view.runtime.liveElements, count)
            batches += 1
        }
        XCTAssertEqual(search.status, .complete)
        XCTAssertEqual(search.matches.count, 1000)
        print("FIND_PROJECTION_1000 seconds=\(CACurrentMediaTime() - start) maxBatchSeconds=\(maximumBatch) batches=\(batches)")
    }

    func testLazyCustomEmojiExcludesOnlyInlineRange() throws {
        let view = try view("""
        ScrollView { List { for i in range(0, 20) key i {
            Text(spans: [["text": "before"], ["text": "INLINE", "emoji": "123"], ["text": "after"]]).selectable()
        } } }
        """, height: 80)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        for (query, expected) in [("before", 20), ("after", 20), ("INLINE", 0), ("beforeafter", 0)] {
            let search = try XCTUnwrap(view.makeTextSearch(in: list, query: query))
            while search.status == .searching { search.advance() }
            XCTAssertEqual(search.status, .complete)
            XCTAssertEqual(search.matches.count, expected)
        }
    }

    func testFindKeepsOnlySelectedLazyRowOutOfRecycling() throws {
        let view = try view("ScrollView { List { for i in range(0, 1000) key i { Text(\"row \\(i)\").selectable().frame(height: 30).id(\"t_\\(i)\") } } }", height: 80)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let element = try XCTUnwrap(view.element(id: "t_0"))
        view.setTextSelection(element, NSRange(location: 0, length: 5))
        _ = view.renderedTextSnapshot()
        let search = try XCTUnwrap(view.makeTextSearch(in: list, query: "row 999"))
        let before = view.staleRows(list, list.rowOffsets, keepLo: 29_000, keepHi: 30_000, pinned: -1, retained: -1, limit: 100)
        XCTAssertFalse(before.contains(0))
        XCTAssertFalse(before.isEmpty)
        while search.status == .searching { search.advance() }
        XCTAssertNotNil(search.reveal(try XCTUnwrap(search.matches.first)))
        XCTAssertEqual(view.selectedText, "row 0")
        search.cancel()
        XCTAssertEqual(view.activeTextSearches, 0)
        let after = view.staleRows(list, list.rowOffsets, keepLo: 29_000, keepHi: 30_000, pinned: -1, retained: -1, limit: 100)
        XCTAssertTrue(after.contains(0))
    }

    func testStateFreeRowReorderInvalidatesLogicalMatches() throws {
        let view = try view("ScrollView { List { for i in range(0, 10) key i { Text(\"row \\(i)\").selectable() } } }", height: 80)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let search = try XCTUnwrap(view.makeTextSearch(in: list, query: "row"))
        while search.status == .searching { search.advance() }
        XCTAssertEqual(search.matches.count, 10)
        XCTAssertTrue(view.runtime.moveRow(list, from: 0, to: 5))
        view.updateNow()
        XCTAssertFalse(search.isCurrent)
        XCTAssertEqual(search.status, .invalidated)
        XCTAssertTrue(search.matches.isEmpty)
        XCTAssertEqual(view.activeTextSearches, 0)
    }

    func testBoundTextStateInvalidatesProjectedMatches() throws {
        let view = try view("state value = \"old\"\nScrollView { List { for i in range(0, 20) key i { Text($value).selectable() } } }")
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let search = try XCTUnwrap(view.makeTextSearch(in: list, query: "old"))
        while search.status == .searching { search.advance() }
        XCTAssertEqual(search.matches.count, 20)
        view.runtime.set("value", .string("new"))
        view.updateNow()
        XCTAssertFalse(search.isCurrent)
        XCTAssertTrue(search.matches.isEmpty)
    }

    func testHiddenViewAndInteractionHiddenContentCannotBeProjected() throws {
        let view = try view("ScrollView { List { for i in range(0, 20) key i { Text(\"target\").selectable().id(\"row_\\(i)\") } } }")
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let first = try XCTUnwrap(view.makeTextSearch(in: list, query: "target"))
        while first.status == .searching { first.advance() }
        view.isHidden = true
        XCTAssertFalse(first.isCurrent)
        XCTAssertTrue(first.matches.isEmpty)
        XCTAssertNil(view.makeTextSearch(in: list, query: "target"))
        view.isHidden = false
        let second = try XCTUnwrap(view.makeTextSearch(in: list, query: "target"))
        while second.status == .searching { second.advance() }
        view.setInteractionHidden(true, id: "row_0")
        XCTAssertFalse(second.isCurrent)
        XCTAssertTrue(second.matches.isEmpty)
        XCTAssertNil(view.makeTextSearch(in: list, query: "target"))
    }

    func testCachedDrawnBoxRemainsSearchableWhenImageIsUnchanged() throws {
        let view = try view("""
        state label = "first"
        VStack {
            HStack(spacing: 0) { Text("needle").padding(h: 4) }.justify(.center).frame(minWidth: 80, height: 24).background(.accent).cornerRadius(12, curve: "drawn").accessibility(label).id("box")
        }
        """)
        let flat = try XCTUnwrap(view.element(id: "box")?.renderObject as? FlatLayer)
        let original = try XCTUnwrap(flat.contents)
        XCTAssertEqual(view.renderedTextSnapshot().matches("needle").count, 1)
        view.runtime.set("label", .string("second"))
        view.updateNow()
        XCTAssertTrue(flat.contents as AnyObject === original as AnyObject)
        XCTAssertEqual(flat.displayedGeneration, flat.generation)
        XCTAssertEqual(view.renderedTextSnapshot().matches("needle").count, 1)
    }

    func testInactiveFitAlternativeAndPagerListsAreNotProjected() throws {
        let fits = try view("""
        ViewThatFits {
            ScrollView { List { for i in range(0, 10) { Text("hidden target") } } }.frame(width: 1000)
            Text("chosen")
        }
        """)
        let inactive = try XCTUnwrap(fits.runtime.lazyForEaches.first)
        XCTAssertTrue(inactive.isInactiveAlternative)
        XCTAssertNil(fits.makeTextSearch(in: inactive, query: "target"))
        let pager = try view("""
        state page = 0
        Pager(selection: $page) {
            Text("chosen")
            ScrollView { List { for i in range(0, 10) { Text("hidden target") } } }
        }
        """)
        let unselected = try XCTUnwrap(pager.runtime.lazyForEaches.first)
        XCTAssertNil(pager.makeTextSearch(in: unselected, query: "target"))
    }

    func testBoundedSnapshotReportsOmittedWork() throws {
        let view = try text("Text(\"more glyphs than the budget\").selectable()")
        let snapshot = view.renderedTextSnapshot(maximumGlyphs: 2)
        XCTAssertTrue(snapshot.omissions.contains(.limitExceeded))
        XCTAssertTrue(snapshot.segments.isEmpty)
    }
}
