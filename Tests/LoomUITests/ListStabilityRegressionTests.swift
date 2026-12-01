import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ListStabilityRegressionTests: XCTestCase {
    func replay(_ kind: String, _ seed: UInt64, steps: Int = 100) throws -> [String] {
        var rng = FuzzRNG(seed: seed)
        let t = ListStabilityFuzzTests()
        let h: ListStabilityHarness
        switch kind {
        case "top":
            h = try ListStabilityHarness(mode: .top, spacing: [0, 0, 4][Int(seed % 3)], seed: seed, initial: t.initial(&rng, count: rng.int(0...400), sticky: seed % 4 == 0 ? 0.1 : 0))
            h.run(&rng, steps: steps)
        case "elastic":
            h = try ListStabilityHarness(mode: seed % 2 == 0 ? .top : .chat, spacing: 0, seed: seed, initial: t.initial(&rng, count: rng.int(20...300), sticky: 0))
            h.elasticStream(&rng, steps: steps)
        default:
            h = try ListStabilityHarness(mode: .chat, spacing: [0, 4][Int(seed % 2)], seed: seed, initial: t.initial(&rng, count: rng.int(0...200), sticky: 0))
            h.run(&rng, steps: steps)
        }
        return h.failures
    }

    func testResidualTimingOutputIsClamped() throws {
        for seed: UInt64 in [288, 398] { XCTAssertEqual(try replay("top", seed, steps: 60), [], "top seed \(seed)") }
    }

    func testResumedNavigationDoesNotReplayTheUpdatesRowShifts() throws {
        for seed: UInt64 in [488, 700] { XCTAssertEqual(try replay("top", seed, steps: 60), [], "top seed \(seed)") }
    }

    func testRowsUnderAContentResidualAreVisible() throws {
        for seed: UInt64 in [161, 185] { XCTAssertEqual(try replay("elastic", seed, steps: 60), [], "elastic seed \(seed)") }
    }

    func testRowsMeasuredWhileANavigationMovesAreCompensated() throws {
        for seed: UInt64 in [560, 1025] { XCTAssertEqual(try replay("top", seed, steps: 60), [], "top seed \(seed)") }
    }

    func testEachLayerTakesTheShiftOncePerRender() throws {
        for seed: UInt64 in [952, 1360, 1425] { XCTAssertEqual(try replay("top", seed, steps: 60), [], "top seed \(seed)") }
        for seed: UInt64 in [1512, 1739, 1829, 204] { XCTAssertEqual(try replay("chat", seed, steps: 60), [], "chat seed \(seed)") }
        XCTAssertEqual(try replay("top", 841, steps: 60), [])
    }

    func testNavigationRecordsTheSettledTarget() throws {
        for seed: UInt64 in [2090, 2152, 2318] { XCTAssertEqual(try replay("top", seed, steps: 60), [], "top seed \(seed)") }
    }

    func testScrollToBottomJudgesItsDistanceAfterTheSettleClamp() throws {
        XCTAssertEqual(try replay("top", 1669, steps: 60), [])
    }

    func testPinnedHeaderTakesOnlyThePinCounterWhenANavigationResumes() throws {
        for seed: UInt64 in [30028, 30029, 30064] { XCTAssertEqual(try replay("top", seed, steps: 120), [], "top seed \(seed)") }
        for seed: UInt64 in [30014, 30027] { XCTAssertEqual(try replay("chat", seed, steps: 120), [], "chat seed \(seed)") }
    }

    func testUpdateDuringANavigationPinsHeadersForTheResumedTarget() throws {
        for seed: UInt64 in [40021, 40024, 40088] { XCTAssertEqual(try replay("top", seed, steps: 120), [], "top seed \(seed)") }
        for seed: UInt64 in [40003, 40025] { XCTAssertEqual(try replay("chat", seed, steps: 120), [], "chat seed \(seed)") }
    }

    func testUpdateBetweenTwoRevealsKeepsTheUnpinnedHeader() throws {
        XCTAssertEqual(try replay("top", 30099, steps: 120), [])
        XCTAssertEqual(try replay("chat", 30074, steps: 120), [])
    }

    func testSettleShiftMovesTheNavigationTrail() throws {
        XCTAssertEqual(try replay("top", 40103, steps: 120), [])
    }

    func testRubberBandSurvivesAHostSyncInsideTheBounce() throws {
        XCTAssertEqual(try replay("elastic", 40054, steps: 120), [])
    }

    func testUpdateSettleHoldsTheUpdatesAnchorRow() throws {
        for seed: UInt64 in [50054, 50072] { XCTAssertEqual(try replay("top", seed, steps: 120), [], "top seed \(seed)") }
        for seed: UInt64 in [50024, 50053, 50077] { XCTAssertEqual(try replay("chat", seed, steps: 120), [], "chat seed \(seed)") }
    }

    func testBottomAnchoredListGrowingFromNoContentKeepsShrinkingRows() throws {
        XCTAssertEqual(try replay("chat", 50097, steps: 120), [])
    }

    func testIdleRealisationAboveRenderedRowsRendersThem() throws {
        XCTAssertEqual(try replay("chat", 60034, steps: 120), [])
    }

    func testAnchorHeaderThatPinsInAnUpdateMayMoveToItsPin() throws {
        XCTAssertEqual(try replay("top", 60004, steps: 120), [])
    }

    func testNavigationAfterASettleShiftIsMeasuredFromTheShiftedView() throws {
        XCTAssertEqual(try replay("top", 678, steps: 60), [])
    }

    func testUnpinnedStickyHeaderUnderAConditionIsPlacedBack() throws {
        for seed: UInt64 in [3, 4] { XCTAssertEqual(try replay("top", seed), [], "top seed \(seed)") }
    }

    func testRecycledLayersDropTheStickyZPosition() throws {
        for seed: UInt64 in [1, 12] { XCTAssertEqual(try replay("top", seed), [], "top seed \(seed)") }
    }

    func testMeasurePassReflowIsFollowedByAPlacePass() throws {
        XCTAssertEqual(try replay("top", 16), [])
    }

    func testStickyPinUsesTheModelViewportDuringScrollAnimations() throws {
        XCTAssertEqual(try replay("chat", 19), [])
        XCTAssertEqual(try replay("top", 13), [])
    }

    func testRowsWithRunningAnimationsAreNeverStill() throws {
        XCTAssertEqual(try replay("chat", 5), [])
    }

    static let stickySource = """
    state items = []
    ScrollView {
        List(spacing: 0) {
            for item in items key item.id {
                if item.s {
                    Rect().fill("#808080").frame(height: 30).fillWidth().sticky()
                } else {
                    Rect().fill("#3366cc").frame(height: 44).fillWidth()
                }
            }
        }
    }
    """

    func testUnpinnedHeaderReturnsToItsRow() throws {
        let doc = try Document(data: LoomCompiler.compile(ListStabilityRegressionTests.stickySource).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let items: [Value] = (0..<200).map { .record(["id": .int($0), "s": .bool($0 % 10 == 0)]) }
        view.runtime.set("items", .list(items))
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, by: 100)
        view.scroll(scroll, by: 400)
        CATransaction.flush()
        let fe = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let pinned = fe.pinnedRow?.row
        for row in fe.children where row !== pinned {
            func top(_ e: Element) -> Element? { e.renderObject != nil ? e : e.children.lazy.compactMap(top).first }
            guard let e = top(row), let l = e.renderObject as? CALayer, l.superlayer != nil else { continue }
            XCTAssertEqual(l.frame.minY, view.absoluteFrame(e).minY + scroll.scrollOffset.y, accuracy: 0.5, "row \(row.locals.last?.asInt ?? -1)")
            XCTAssertEqual(l.zPosition, 0)
        }
    }
}
