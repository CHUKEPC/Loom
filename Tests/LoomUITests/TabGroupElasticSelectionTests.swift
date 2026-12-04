import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TabGroupElasticSelectionTests: XCTestCase {
    private var views: [LoomView] = []
    private var application: NSApplication?
    private var savedReduceMotion = LoomTabGroup.reduceMotion
    private var savedLensEnabled = LoomTabGroup.lensEnabled
    private var savedNow = LoomTabGroup.now
    private var savedEventTime = LoomTabGroup.eventTime

    override func setUp() {
        super.setUp()
        application = NSApp
        if ProcessInfo.processInfo.environment["LOOM_WINDOWLESS_TESTS"] == "1" { XCTAssertNil(application) }
        savedReduceMotion = LoomTabGroup.reduceMotion
        savedLensEnabled = LoomTabGroup.lensEnabled
        savedNow = LoomTabGroup.now
        savedEventTime = LoomTabGroup.eventTime
        LoomTabGroup.install()
        LoomTabGroup.reduceMotion = { false }
        LoomTabGroup.lensEnabled = { false }
        LoomTabGroup.now = { 10 }
        LoomTabGroup.eventTime = { 10 }
    }

    override func tearDown() {
        for view in views {
            view.plugin(LoomTabGroupPlugin.self)?.detach(view)
            XCTAssertNil(view.window)
        }
        views.removeAll()
        LoomTabGroup.reduceMotion = savedReduceMotion
        LoomTabGroup.lensEnabled = savedLensEnabled
        LoomTabGroup.now = savedNow
        LoomTabGroup.eventTime = savedEventTime
        XCTAssertTrue(NSApp === application)
        super.tearDown()
    }

    private func document(elastic: Bool? = true, reorder: Bool = false, width: CGFloat = 333, count: Int = 4, selected: Int = 1) throws -> Document {
        try Document(data: LoomCompiler.compile("""
        meta tabGroup = "tabs"
        meta tabGroupState = "group"
        meta structuralAnimation = 0
        \(elastic.map { "meta tabGroupElasticSelection = \($0)" } ?? "")
        state group = ["selected": \(selected), "reorder": \(reorder), "hidden": false]
        state tabs = range(\(count))
        state width = \(width)
        state log = ""
        on tabPreview(index, animated) { log = log + "p" + str(index) + ";" }
        on tabSelect(index, dragged) {
            log = log + "s" + str(index) + (dragged ? "d" : "") + ";"
            group = ["selected": index, "reorder": group.reorder, "hidden": group.hidden]
        }
        on tabRepeat(index) { log = log + "r" + str(index) + ";" }
        on tabReorder(from, to) { log = log + "m" + str(from) + str(to) + ";" }
        func left(i) = floor((4 + (width - 8) * i / max(1, count(tabs))) * 2) / 2
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    for i in range(count(tabs)) key tabs[i] {
                        Rect().background(.text).frame(width: left(i + 1) - left(i), height: 40)
                            .margin(leading: left(i), top: 4).id("tabs.item." + str(tabs[i]))
                            .accessibility(str(tabs[i]), role: "radioButton", value: i == group.selected)
                    }
                }.id("tabs.items").frame(width: width, height: 48).background(.surface)
            }.id("tabs").frame(width: width, height: 48).background(.surface)
                .margin(leading: 20, top: 100).accessibility("Tabs", role: "tabGroup")
        }.frame(width: 560, height: 200)
        """).encoded())
    }

    private func makeView(elastic: Bool? = true, reorder: Bool = false, width: CGFloat = 333, count: Int = 4, selected: Int = 1) throws -> LoomView {
        let view = LoomView(document: try document(elastic: elastic, reorder: reorder, width: width, count: count, selected: selected), frame: CGRect(x: 0, y: 0, width: 560, height: 200))
        views.append(view)
        view.updateNow()
        XCTAssertNil(view.window)
        XCTAssertTrue(NSApp === application)
        return view
    }

    private func plugin(_ view: LoomView) throws -> LoomTabGroupPlugin {
        try XCTUnwrap(view.plugin(LoomTabGroupPlugin.self))
    }

    private func layer(_ plugin: LoomTabGroupPlugin) throws -> LoomLayer {
        try XCTUnwrap(plugin.group?.renderObject as? LoomLayer)
    }

    private func layout(_ plugin: LoomTabGroupPlugin) throws -> LoomTabGroupLayout {
        LoomTabGroupLayout(size: try layer(plugin).bounds.size, count: plugin.count, scale: 2)
    }

    private func center(_ plugin: LoomTabGroupPlugin, _ index: Int) throws -> CGPoint {
        let frame = try layout(plugin).itemFrames[index]
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func assertTransform(_ actual: CATransform3D, _ expected: CATransform3D, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.m11, expected.m11, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(actual.m22, expected.m22, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(actual.m41, expected.m41, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(actual.m42, expected.m42, accuracy: 0.000001, file: file, line: line)
    }

    private func assertSpring(_ layer: CALayer, _ spring: LoomSpring, file: StaticString = #filePath, line: UInt = #line) throws {
        let animation = try XCTUnwrap(layer.animation(forKey: LoomGlassTouch.key) as? CASpringAnimation, file: file, line: line)
        XCTAssertEqual(animation.mass, spring.mass, file: file, line: line)
        XCTAssertEqual(animation.stiffness, spring.stiffness, file: file, line: line)
        XCTAssertEqual(animation.damping, spring.damping, file: file, line: line)
        XCTAssertEqual(animation.duration, animation.settlingDuration, file: file, line: line)
        XCTAssertTrue(animation.isRemovedOnCompletion, file: file, line: line)
    }

    private func assertResting(_ plugin: LoomTabGroupPlugin, selected: Int, animated: Bool = false, file: StaticString = #filePath, line: UInt = #line) throws {
        let layer = try layer(plugin)
        XCTAssertNil(plugin.gesture, file: file, line: line)
        XCTAssertNil(layer.pressTransform, file: file, line: line)
        XCTAssertTrue(CATransform3DIsIdentity(layer.transform), file: file, line: line)
        XCTAssertEqual(plugin.selectedIndex, selected, file: file, line: line)
        XCTAssertEqual(plugin.selectionFrame, try layout(plugin).selectionFrame(at: CGFloat(selected), lifted: false, nativeLens: plugin.lens != nil), file: file, line: line)
        if animated {
            try assertSpring(layer, .liftOff, file: file, line: line)
        } else {
            XCTAssertNil(layer.animation(forKey: LoomGlassTouch.key), file: file, line: line)
        }
    }

    func testFallbackTwoAxisTrackingAndLensCompensationWithStableSlots() throws {
        try checkTwoAxisTracking(nativeLens: false)
    }

    func testNativeTwoAxisTrackingAndLensCompensationWithStableSlots() throws {
        guard LoomLensRuntime.shared != nil else {
            if ProcessInfo.processInfo.environment["LOOM_REQUIRE_NATIVE_LENS"] == "1" { XCTFail("Native lens runtime required") }
            throw XCTSkip("Native lens runtime unavailable")
        }
        try checkTwoAxisTracking(nativeLens: true)
    }

    private func checkTwoAxisTracking(nativeLens: Bool) throws {
        LoomTabGroup.lensEnabled = { nativeLens }
        for width: CGFloat in [280, 333, 500] {
            for count in [3, 4] {
                let view = try makeView(width: width, count: count)
                let plugin = try plugin(view)
                XCTAssertEqual(plugin.lens != nil, nativeLens)
                let layer = try layer(plugin)
                let items = plugin.items
                let slots = items.map(\.frame)
                let start = try center(plugin, 1)
                plugin.beginSelection(at: start, timestamp: 1)
                XCTAssertGreaterThan(layer.transform.m11, 1)
                try assertSpring(layer, .liftOn)
                for delta in [CGPoint(x: 0, y: -80), CGPoint(x: 2, y: 70), CGPoint(x: 140, y: -60), CGPoint(x: -1000, y: -1000), CGPoint(x: 1000, y: 1000), .zero] {
                    plugin.updateSelection(at: CGPoint(x: start.x + delta.x, y: start.y + delta.y), timestamp: 10)
                    let expected = LoomGlassTouch.transform(size: layer.bounds.size, tracking: true, stretch: delta)
                    assertTransform(layer.transform, expected)
                    XCTAssertLessThan(abs(layer.transform.m41), 24)
                    XCTAssertLessThan(abs(layer.transform.m42), 24)
                    XCTAssertEqual(plugin.items.map(ObjectIdentifier.init), items.map(ObjectIdentifier.init))
                    XCTAssertEqual(items.map(\.frame), slots)
                    XCTAssertTrue(items.allSatisfy { ($0.renderObject as? CALayer)?.zPosition == 0 })
                    XCTAssertEqual(plugin.selectedIndex, 1)
                    XCTAssertFalse(plugin.gesture?.reordersTabs ?? true)
                    XCTAssertNil(layer.animation(forKey: LoomGlassTouch.key))
                    let base = try layout(plugin).selectionFrame(at: try XCTUnwrap(plugin.gesture?.position), lifted: true, nativeLens: nativeLens)
                    XCTAssertEqual((plugin.selectionFrame.midX - base.midX) * expected.m11, expected.m41 / 3, accuracy: 0.000001)
                    XCTAssertEqual((plugin.selectionFrame.midY - base.midY) * expected.m22, expected.m42 / 3, accuracy: 0.000001)
                    let held = layer.transform
                    view.updateNow()
                    assertTransform(layer.transform, held)
                    XCTAssertFalse(view.runtime.value(of: "log")?.text.contains("s") ?? true)
                }
                let target = try center(plugin, count - 1)
                plugin.endSelection(at: target)
                try assertResting(plugin, selected: count - 1, animated: true)
                let log = view.runtime.value(of: "log")?.text ?? ""
                XCTAssertTrue(log.contains("s\(count - 1)d;"))
                XCTAssertFalse(log.contains("m"))
                plugin.endSelection(at: target)
                XCTAssertEqual(view.runtime.value(of: "log")?.text, log)
            }
        }
    }

    func testSubthresholdAndClampedMovementUpdateTheForegroundOnBothAxes() throws {
        let view = try makeView(selected: 0)
        let plugin = try plugin(view)
        let layer = try layer(plugin)
        let start = try center(plugin, 0)
        plugin.beginSelection(at: start, timestamp: 1)
        for delta in [CGPoint(x: 0, y: -100), CGPoint(x: 2, y: 100), CGPoint(x: -1000, y: 100), CGPoint(x: -1100, y: -200)] {
            plugin.updateSelection(at: CGPoint(x: start.x + delta.x, y: start.y + delta.y), timestamp: 5)
            let base = try layout(plugin).selectionFrame(at: 0, lifted: true, nativeLens: false)
            XCTAssertEqual(plugin.gesture?.position, 0)
            XCTAssertEqual((plugin.selectionFrame.midX - base.midX) * layer.transform.m11, layer.transform.m41 / 3, accuracy: 0.000001)
            XCTAssertEqual((plugin.selectionFrame.midY - base.midY) * layer.transform.m22, layer.transform.m42 / 3, accuracy: 0.000001)
            XCTAssertNotEqual(layer.transform.m42, 0)
        }
        plugin.endSelection(at: CGPoint(x: -1100, y: -200))
        try assertResting(plugin, selected: 0, animated: true)
        XCTAssertEqual(view.runtime.value(of: "log")?.text, "p0;r0;p-1;")
    }

    func testOptInDoesNotAffectOtherGroupsOrReorderingEnabledSelection() throws {
        for elastic in [nil, false, true] as [Bool?] {
            for reorder in [false, true] where elastic != true || reorder {
                let view = try makeView(elastic: elastic, reorder: reorder)
                let plugin = try plugin(view)
                let layer = try layer(plugin)
                plugin.beginSelection(at: try center(plugin, 0), timestamp: 1)
                plugin.updateSelection(at: try center(plugin, 3), timestamp: 1.1)
                XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
                XCTAssertNil(layer.pressTransform)
                XCTAssertNil(layer.animation(forKey: LoomGlassTouch.key))
                XCTAssertFalse(plugin.gesture?.reordersTabs ?? true)
                plugin.endSelection(at: try center(plugin, 3))
                try assertResting(plugin, selected: 3)
            }
        }
    }

    func testAnimatedAndImmediateCancellationAndNewPressCleanup() throws {
        for animated in [false, true] {
            let view = try makeView(selected: 2)
            let plugin = try plugin(view)
            plugin.beginSelection(at: try center(plugin, 0), timestamp: 1)
            plugin.updateSelection(at: CGPoint(x: 200, y: -100), timestamp: 10)
            plugin.cancelSelection(animated: animated)
            try assertResting(plugin, selected: 2, animated: animated)
            plugin.cancelSelection(animated: false)
            try assertResting(plugin, selected: 2)
            plugin.beginSelection(at: try center(plugin, 0), timestamp: 20)
            plugin.updateSelection(at: CGPoint(x: 200, y: -100), timestamp: 30)
            plugin.beginSelection(at: try center(plugin, 3), timestamp: 40)
            let layer = try layer(plugin)
            assertTransform(layer.transform, LoomGlassTouch.transform(size: layer.bounds.size, tracking: true, stretch: .zero))
            XCTAssertEqual(plugin.gesture?.sourceIndex, 3)
            plugin.cancelSelection(animated: false)
            try assertResting(plugin, selected: 2)
        }
    }

    func testStructuralChangesAndProgrammaticSelectionCancelTracking() throws {
        for change in ["resize", "remove", "replace", "reorder", "hidden", "policy", "selected", "motion", "transparency", "viewHidden", "viewDetached"] {
            let view = try makeView(selected: 2)
            let plugin = try plugin(view)
            let originalLayer = try layer(plugin)
            plugin.beginSelection(at: try center(plugin, 0), timestamp: 1)
            plugin.updateSelection(at: CGPoint(x: 200, y: -100), timestamp: 10)
            switch change {
            case "resize": view.runtime.set("width", .int(400))
            case "remove": view.runtime.set("tabs", .list([.int(0), .int(1), .int(2)]))
            case "replace": view.runtime.set("tabs", .list([.int(4), .int(1), .int(2), .int(3)]))
            case "reorder": view.runtime.set("tabs", .list([.int(3), .int(2), .int(1), .int(0)]))
            case "hidden": view.runtime.set("group", .record(["selected": .int(2), "hidden": .bool(true)]))
            case "policy": view.runtime.set("group", .record(["selected": .int(2), "reorder": .bool(true)]))
            case "selected": view.runtime.set("group", .record(["selected": .int(3)]))
            case "motion":
                LoomTabGroup.reduceMotion = { true }
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
            case "transparency":
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
            case "viewHidden": view.viewDidHide()
            case "viewDetached": view.viewDidMoveToWindow()
            default: XCTFail(change)
            }
            view.updateNow()
            XCTAssertNil(plugin.gesture, change)
            XCTAssertTrue(CATransform3DIsIdentity(originalLayer.transform), change)
            XCTAssertNil(originalLayer.pressTransform, change)
            XCTAssertNil(originalLayer.animation(forKey: LoomGlassTouch.key), change)
            XCTAssertEqual(plugin.selectedIndex, change == "selected" ? 3 : 2, change)
            let log = view.runtime.value(of: "log")?.text
            plugin.endSelection(at: try center(plugin, 0))
            XCTAssertEqual(view.runtime.value(of: "log")?.text, log, change)
            XCTAssertFalse(log?.contains("s") ?? true, change)
            LoomTabGroup.reduceMotion = { false }
        }
    }

    func testStructuralChangesAfterReleaseRemoveTheRemainingSpring() throws {
        for change in ["resize", "replace", "hidden", "motion", "document"] {
            let view = try makeView()
            let plugin = try plugin(view)
            let oldLayer = try layer(plugin)
            plugin.beginSelection(at: try center(plugin, 0), timestamp: 1)
            plugin.updateSelection(at: CGPoint(x: 200, y: -100), timestamp: 10)
            plugin.endSelection(at: try center(plugin, 3))
            try assertResting(plugin, selected: 3, animated: true)
            switch change {
            case "resize": view.runtime.set("width", .int(400))
            case "replace": view.runtime.set("tabs", .list([.int(4), .int(1), .int(2), .int(3)]))
            case "hidden": view.runtime.set("group", .record(["selected": .int(3), "hidden": .bool(true)]))
            case "motion":
                LoomTabGroup.reduceMotion = { true }
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
            case "document": view.update(context: LoomUIContext(theme: .light, localize: { $0 }), document: try document(elastic: false))
            default: XCTFail(change)
            }
            view.updateNow()
            XCTAssertNil(oldLayer.animation(forKey: LoomGlassTouch.key), change)
            XCTAssertNil(oldLayer.pressTransform, change)
            XCTAssertTrue(CATransform3DIsIdentity(oldLayer.transform), change)
            XCTAssertNil(plugin.gesture, change)
            LoomTabGroup.reduceMotion = { false }
        }
    }

    func testCancellationNeverChangesALayerReusedByAnotherElement() throws {
        let view = try makeView()
        let plugin = try plugin(view)
        let group = try XCTUnwrap(plugin.group)
        let oldLayer = try layer(plugin)
        let other = try XCTUnwrap(plugin.items.first)
        let original = other.renderObject
        plugin.beginSelection(at: try center(plugin, 0), timestamp: 1)
        plugin.endSelection(at: try center(plugin, 0))
        oldLayer.owner = other
        other.renderObject = oldLayer
        let unrelated = CATransform3DMakeScale(0.7, 0.8, 1)
        oldLayer.transform = unrelated
        oldLayer.pressTransform = unrelated
        defer {
            other.renderObject = original
            oldLayer.owner = group
            oldLayer.pressTransform = nil
            oldLayer.transform = CATransform3DIdentity
        }
        plugin.cancelSelection(animated: false)
        assertTransform(oldLayer.transform, unrelated)
        assertTransform(try XCTUnwrap(oldLayer.pressTransform), unrelated)
    }

    func testReduceMotionPreventsStretchAndReleaseSpringAfterEffectReuse() throws {
        let view = try makeView()
        let plugin = try plugin(view)
        plugin.beginSelection(at: try center(plugin, 0), timestamp: 1)
        plugin.cancelSelection(animated: false)
        LoomTabGroup.reduceMotion = { true }
        plugin.beginSelection(at: try center(plugin, 0), timestamp: 2)
        plugin.updateSelection(at: CGPoint(x: 1000, y: -1000), timestamp: 20)
        let layer = try layer(plugin)
        XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
        XCTAssertNil(layer.animation(forKey: LoomGlassTouch.key))
        XCTAssertFalse(plugin.isLifted)
        XCTAssertEqual(plugin.selectionFrame.height, 40)
        XCTAssertEqual(plugin.selectionFrame.midY, 24)
        plugin.endSelection(at: try center(plugin, 3))
        try assertResting(plugin, selected: 3)
    }

    func testDocumentReplacementDetachesTheOldGestureAndLayers() throws {
        let view = try makeView()
        let plugin = try plugin(view)
        let oldLayer = try layer(plugin)
        plugin.beginSelection(at: try center(plugin, 0), timestamp: 1)
        plugin.updateSelection(at: CGPoint(x: 200, y: -100), timestamp: 10)
        view.update(context: LoomUIContext(theme: .light, localize: { $0 }), document: try document(elastic: false, selected: 3))
        XCTAssertNil(plugin.gesture)
        XCTAssertNil(plugin.host.superlayer)
        XCTAssertNil(oldLayer.pressTransform)
        XCTAssertNil(oldLayer.animation(forKey: LoomGlassTouch.key))
        XCTAssertTrue(CATransform3DIsIdentity(oldLayer.transform))
        let replacement = try self.plugin(view)
        XCTAssertFalse(plugin === replacement)
        try assertResting(replacement, selected: 1)
    }

    func testPluginMouseDispatchUsesUntransformedLayoutCoordinates() throws {
        let view = try makeView()
        let plugin = try plugin(view)
        let origin = try XCTUnwrap(plugin.group).frame.origin
        let start = try center(plugin, 0)
        let down = CGPoint(x: origin.x + start.x, y: origin.y + start.y)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: down, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        XCTAssertTrue(plugin.mouseDown(view, at: down, event: event))
        let dragged = CGPoint(x: down.x + 2, y: down.y - 100)
        XCTAssertTrue(plugin.mouseDragged(view, at: dragged))
        let layer = try layer(plugin)
        assertTransform(layer.transform, LoomGlassTouch.transform(size: layer.bounds.size, tracking: true, stretch: CGPoint(x: 2, y: -100)))
        XCTAssertTrue(plugin.mouseUp(view, at: dragged))
        try assertResting(plugin, selected: 0, animated: true)
        XCTAssertFalse(plugin.mouseUp(view, at: dragged))
    }
}
