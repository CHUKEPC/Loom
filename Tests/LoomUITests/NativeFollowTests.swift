import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class FollowedNative: LoomNativeControl {
    let view = NSView()
    let followsAncestorOpacity: Bool
    let followsAncestorMotion: Bool

    init(followsOpacity: Bool = true, followsMotion: Bool = true) {
        followsAncestorOpacity = followsOpacity
        followsAncestorMotion = followsMotion
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class NativeFollowTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, scrolls: Bool = true, followsOpacity: Bool = true, followsMotion: Bool = true) throws -> LoomView {
        let view = LoomView(document: try Document(data: LoomCompiler.compile(source).encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        view.hostedViewsFollowScroll = scrolls
        view.mediaFollowsScroll = scrolls
        view.media = { _, _ in FollowedNative(followsOpacity: followsOpacity, followsMotion: followsMotion) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        CATransaction.flush()
        return view
    }

    private func mirrors(_ layer: CALayer?) -> [String: CAAnimation] {
        var found: [String: CAAnimation] = [:]
        for key in layer?.animationKeys() ?? [] where key.hasPrefix(LoomNativeFollow.keyPrefix) {
            if let animation = layer?.animation(forKey: key) { found[key] = animation }
        }
        return found
    }

    private func natives(_ view: LoomView) -> [NSView] {
        var found: [NSView] = []
        view.runtime.root.forEachDescendant { e in
            if e.kind == .media, let v = view.nativeView(for: e) { found.append(v) }
        }
        return found
    }

    private func single(_ layer: CALayer?) throws -> CAPropertyAnimation {
        let all = mirrors(layer)
        XCTAssertEqual(all.count, 1, "\(all.keys)")
        return try XCTUnwrap(all.values.first as? CAPropertyAnimation)
    }

    func testFeedJumpSpringOfTheScrollViewIsMirroredOntoItsMediaContainer() throws {
        let view = try makeView(#"""
        state rows = [1, 2, 3, 4, 5]
        ScrollView {
            List(spacing: 0) {
                for r in rows key r { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }
            }
        }.fillWidth().fillHeight().id("feed")
        """#)
        let container = try XCTUnwrap(view.mediaContainers.values.first)
        XCTAssertTrue(mirrors(container.layer).isEmpty)
        let feed = try XCTUnwrap(view.element(id: "feed")?.renderObject as? ScrollLayer)
        let curve = LoomCurve(kind: .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), duration: 0.5, delay: 0)
        feed.add(curve.animation(keyPath: "transform", from: NSValue(caTransform3D: CATransform3DMakeTranslation(0, 40, 0))), forKey: "transform")
        view.syncNativesAfterPluginMove()
        let spring = try XCTUnwrap(try single(container.layer) as? CASpringAnimation)
        XCTAssertEqual(spring.keyPath, "transform")
        XCTAssertTrue(spring.isAdditive)
        XCTAssertNil(spring.delegate)
        let from = try XCTUnwrap((spring.fromValue as? NSValue)?.caTransform3DValue)
        XCTAssertEqual(from.m42, 40, accuracy: 0.001)
        XCTAssertTrue(CATransform3DIsIdentity(try XCTUnwrap((spring.toValue as? NSValue)?.caTransform3DValue)))
        XCTAssertEqual(spring.mass, 3)
        XCTAssertTrue(natives(view).allSatisfy { mirrors($0.layer).isEmpty })
        feed.removeAnimation(forKey: "transform")
        view.syncNativesAfterPluginMove()
        XCTAssertTrue(mirrors(container.layer).isEmpty)
    }

    func testRowKeyframesAreMirroredOntoTheHostedNativesIncludingOnesCreatedLater() throws {
        let view = try makeView(#"""
        state rows = [1, 2, 3]
        state show = false
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    VStack(spacing: 0) { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }
                        .fillWidth()
                        .keyframes(opacity: show ? [0, 1] : [], y: show ? [12, 0] : [], duration: 0.4, curve: "linear")
                        .id("row\(r)")
                }
            }
        }
        """#)
        XCTAssertTrue(natives(view).allSatisfy { mirrors($0.layer).isEmpty })
        view.runtime.set("show", .bool(true))
        view.runtime.set("rows", .list([1, 2, 3, 4].map { .int($0) }))
        view.updateNow()
        let all = natives(view)
        XCTAssertEqual(all.count, 4)
        for native in all {
            let opacity = try XCTUnwrap(mirrors(native.layer).values.compactMap { $0 as? CAPropertyAnimation }.first { $0.keyPath == "opacity" })
            XCTAssertEqual(opacity.keyPath, "opacity")
            XCTAssertFalse(opacity.isAdditive)
            XCTAssertNil(opacity.delegate)
            let offset = try XCTUnwrap(mirrors(native.layer).first { $0.value is CAKeyframeAnimation && ($0.value as? CAPropertyAnimation)?.keyPath == "position.y" }?.value as? CAKeyframeAnimation)
            XCTAssertTrue(offset.isAdditive)
            XCTAssertEqual((offset.values as? [NSNumber])?.map { $0.doubleValue }, [12, 0])
        }
        view.runtime.set("show", .bool(false))
        view.updateNow()
        XCTAssertTrue(natives(view).allSatisfy { mirrors($0.layer).isEmpty })
    }

    func testKeyframesWithSinceKeepTheirAbsoluteStartOnTheNative() throws {
        let view = try makeView(#"""
        state rows = [1, 2]
        state at = 0.0
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    VStack(spacing: 0) { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }
                        .fillWidth()
                        .keyframes(opacity: at > 0 ? [0, 1] : [], duration: 0.4, since: at, curve: "linear")
                }
            }
        }
        """#)
        let start = CACurrentMediaTime()
        view.runtime.set("at", .double(start))
        view.updateNow()
        for native in natives(view) {
            let opacity = try single(native.layer)
            XCTAssertEqual(opacity.beginTime, native.layer?.convertTime(start, from: nil) ?? -1, accuracy: 0.001)
            XCTAssertEqual(opacity.fillMode, .backwards)
        }
    }

    func testStaticOpacityOfTheNativeAndItsAncestorsScalesTheMirroredOpacityAndIsAppliedToTheView() throws {
        let view = try makeView(#"""
        state show = false
        VStack(spacing: 0) {
            Media("a").frame(height: 50).fillWidth().opacity(0.5).id("m")
        }.fillWidth().keyframes(opacity: show ? [0, 1] : [], duration: 0.4, curve: "linear").id("row")
        """#, scrolls: false)
        let native = try XCTUnwrap(natives(view).first)
        XCTAssertEqual(native.layer?.opacity, 0.5)
        view.runtime.set("show", .bool(true))
        view.updateNow()
        let keyframes = try XCTUnwrap(try single(native.layer) as? CAKeyframeAnimation)
        XCTAssertEqual((keyframes.values as? [NSNumber])?.map { $0.floatValue }, [0, 0.5])
        XCTAssertEqual(native.layer?.opacity, 0.5)
    }

    func testStaticAncestorOpacityDimsHostedNativesAndTheMediaContainer() throws {
        let view = try makeView(#"""
        state dim = false
        ScrollView {
            List(spacing: 0) {
                for r in range(3) key r {
                    VStack(spacing: 0) { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }
                        .fillWidth().opacity(dim ? 0.5 : 1).id("row\(r)")
                }
            }
        }.opacity(dim ? 0.4 : 1).id("feed")
        """#)
        XCTAssertTrue(natives(view).allSatisfy { $0.layer?.opacity == 1 })
        view.runtime.set("dim", .bool(true))
        view.updateNow()
        let container = try XCTUnwrap(view.mediaContainers.values.first)
        XCTAssertEqual(container.layer?.opacity ?? 0, 0.4, accuracy: 0.0001)
        XCTAssertTrue(natives(view).allSatisfy { abs(($0.layer?.opacity ?? 0) - 0.5) < 0.0001 })
        view.runtime.set("dim", .bool(false))
        view.updateNow()
        XCTAssertEqual(container.layer?.opacity, 1)
        XCTAssertTrue(natives(view).allSatisfy { $0.layer?.opacity == 1 })
    }

    func testNativesInAMediaContainerAppearAndLeaveWithTheirOwnerTransition() throws {
        let view = try makeView(#"""
        state rows = [1, 2]
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    Media("row:\(r)").frame(height: 50).fillWidth().transition("fade/0.5|fade/0.5").animation(duration: 0.5).id("m\(r)")
                }
            }
        }
        """#)
        let before = natives(view)
        XCTAssertEqual(before.count, 2)
        XCTAssertTrue(before.allSatisfy { $0.layer?.animation(forKey: "loom.appearOpacity") == nil })
        view.runtime.set("rows", .list([1, 2, 3].map { .int($0) }))
        view.updateNow()
        let added = natives(view).filter { v in !before.contains { $0 === v } }
        XCTAssertEqual(added.count, 1)
        XCTAssertNotNil(added.first?.layer?.animation(forKey: "loom.appearOpacity"))
        view.runtime.set("rows", .list([1, 3].map { .int($0) }))
        view.updateNow()
        let leaving = try XCTUnwrap(before.last)
        XCTAssertNotNil(leaving.superview)
        XCTAssertNotNil(leaving.layer?.animation(forKey: "loom.retire"))
        let deadline = Date().addingTimeInterval(5)
        while leaving.superview != nil && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(leaving.superview)
    }

    func testScaleKeyframesPivotOnTheAncestorCentre() throws {
        let view = try makeView(#"""
        state show = false
        VStack(spacing: 0) {
            Media("a").frame(width: 100, height: 50).id("m")
        }.frame(width: 200, height: 100).keyframes(scale: show ? [0.5, 1] : [], duration: 0.4, curve: "linear").id("row")
        """#, scrolls: false)
        view.runtime.set("show", .bool(true))
        view.updateNow()
        let native = try XCTUnwrap(natives(view).first)
        let keyframes = try XCTUnwrap(try single(native.layer) as? CAKeyframeAnimation)
        XCTAssertEqual(keyframes.keyPath, "transform")
        XCTAssertTrue(keyframes.isAdditive)
        let first = try XCTUnwrap((keyframes.values?.first as? NSValue)?.caTransform3DValue)
        XCTAssertEqual(first.m11, 0.5, accuracy: 0.001)
        let row = try XCTUnwrap(view.element(id: "row")?.renderObject as? CALayer)
        let layer = try XCTUnwrap(native.layer)
        let space = try XCTUnwrap(layer.superlayer)
        let centre = space.convert(row.position, from: row.superlayer)
        let pivot = CGPoint(x: centre.x - layer.position.x, y: centre.y - layer.position.y)
        XCTAssertEqual(first.m41, (1 - 0.5) * pivot.x, accuracy: 0.01)
        XCTAssertEqual(first.m42, (1 - 0.5) * pivot.y, accuracy: 0.01)
    }

    func testPagerSettleSpringIsMirroredOntoThePageNativesAndCancelledWithTheReveal() throws {
        let view = try makeView(#"""
        state page = 0
        Pager(selection: $page) {
            Media("p0").frame(width: 300, height: 200).id("p0")
            Media("p1").frame(width: 300, height: 200).id("p1")
        }.frame(width: 300, height: 200).id("pager")
        """#, scrolls: false)
        XCTAssertTrue(natives(view).allSatisfy { mirrors($0.layer).isEmpty })
        view.runtime.set("page", .int(1))
        view.updateNow()
        let pager = try XCTUnwrap(view.element(id: "pager"))
        let scroll = try XCTUnwrap(pager.renderObject as? ScrollLayer)
        let content = try XCTUnwrap(scroll.content.animation(forKey: LoomView.revealKey) as? CASpringAnimation)
        let all = natives(view)
        XCTAssertFalse(all.isEmpty)
        for native in all {
            let spring = try XCTUnwrap(try single(native.layer) as? CASpringAnimation)
            XCTAssertEqual(spring.keyPath, "position.x")
            XCTAssertTrue(spring.isAdditive)
            XCTAssertNil(spring.delegate)
            XCTAssertEqual(spring.speed, content.speed)
            let from = (spring.fromValue as? NSNumber)?.doubleValue ?? .nan
            let expected = ((content.fromValue as? NSNumber)?.doubleValue ?? .nan) - ((content.toValue as? NSNumber)?.doubleValue ?? .nan)
            XCTAssertEqual(from, expected, accuracy: 0.001)
        }
        scroll.cancelReveal()
        view.updateNow()
        XCTAssertTrue(natives(view).allSatisfy { mirrors($0.layer).isEmpty })
    }

    private func transformMirrors(_ layer: CALayer?) -> [CAPropertyAnimation] {
        mirrors(layer).values.compactMap { $0 as? CAPropertyAnimation }.filter { $0.keyPath != "opacity" }
    }

    func testAnAncestorAppearIsDrivenOnlyByTheNativeAppear() throws {
        let view = try makeView(#"""
        state show = false
        ZStack(alignment: .topLeading) {
            if show {
                VStack(spacing: 0) { Media("a").frame(height: 50).fillWidth().id("m") }
                    .fillWidth().transition("springGrow@0.1|fade").animation(duration: 0.4).id("owner")
            }
        }
        """#, scrolls: false)
        view.runtime.set("show", .bool(true))
        view.updateNow()
        let native = try XCTUnwrap(natives(view).first)
        XCTAssertNotNil(native.layer?.animation(forKey: "loom.appear"))
        XCTAssertTrue(transformMirrors(native.layer).isEmpty)
        XCTAssertTrue(mirrors(native.layer).isEmpty)
    }

    func testSwipeRevealAndPressScaleAnimationsAreNotMirrored() throws {
        let view = try makeView(#"""
        VStack(spacing: 0) { Media("a").frame(height: 50).fillWidth().id("m") }.fillWidth().background(.card).id("row")
        """#, scrolls: false)
        let row = try XCTUnwrap(view.element(id: "row")?.renderObject as? LoomLayer)
        let reveal = CAKeyframeAnimation(keyPath: "transform.translation.x")
        reveal.values = [0, -40]
        reveal.duration = 0.3
        row.add(reveal, forKey: "loom.reveal.transform")
        let press = CABasicAnimation(keyPath: "transform.scale")
        press.fromValue = 1.03
        press.toValue = 1
        press.duration = 0.3
        row.add(press, forKey: LoomView.pressScaleKey)
        view.syncNativesAfterPluginMove()
        XCTAssertTrue(mirrors(try XCTUnwrap(natives(view).first).layer).isEmpty)
        let ordinary = CABasicAnimation(keyPath: "transform.translation.x")
        ordinary.fromValue = 30
        ordinary.toValue = 0
        ordinary.duration = 0.3
        row.add(ordinary, forKey: "other")
        view.syncNativesAfterPluginMove()
        XCTAssertEqual(mirrors(try XCTUnwrap(natives(view).first).layer).count, 1)
    }

    func testFollowedOpacityIsResetWhenAViewLeavesAndIsNotAppliedWithoutTheFlag() throws {
        let source = #"""
        state dim = false
        state rows = [1, 2]
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    VStack(spacing: 0) { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }.fillWidth().opacity(dim ? 0.5 : 1).id("row\(r)")
                }
            }
        }
        """#
        let view = try makeView(source)
        view.runtime.set("dim", .bool(true))
        view.updateNow()
        let leaving = try XCTUnwrap(natives(view).last)
        XCTAssertEqual(leaving.layer?.opacity ?? 0, 0.5, accuracy: 0.0001)
        view.runtime.set("rows", .list([.int(1)]))
        view.updateNow()
        XCTAssertEqual(leaving.layer?.opacity, 1)
        let plain = try makeView(source, followsOpacity: false)
        plain.runtime.set("dim", .bool(true))
        plain.updateNow()
        XCTAssertTrue(natives(plain).allSatisfy { $0.layer?.opacity == 1 })
    }

    func testOnlyTheInnermostOpacityAnimationIsFollowed() throws {
        let view = try makeView(#"""
        state show = false
        VStack(spacing: 0) {
            VStack(spacing: 0) { Media("a").frame(height: 50).fillWidth().id("m") }
                .fillWidth().keyframes(opacity: show ? [0, 1] : [], duration: 0.4, curve: "linear").id("inner")
        }.fillWidth().keyframes(opacity: show ? [1, 0.5] : [], duration: 0.4, curve: "linear").id("outer")
        """#, scrolls: false)
        view.runtime.set("show", .bool(true))
        view.updateNow()
        let native = try XCTUnwrap(natives(view).first)
        let opacity = try XCTUnwrap(try single(native.layer) as? CAKeyframeAnimation)
        XCTAssertEqual((opacity.values as? [NSNumber])?.map { $0.floatValue }, [0, 1])
        XCTAssertEqual(native.layer?.opacity, 1)
    }

    func testCombinedOffsetAndScaleTransformMirrorsAndRotationDoesNot() throws {
        let view = try makeView(#"""
        VStack(spacing: 0) { Media("a").frame(width: 100, height: 50).id("m") }.frame(width: 200, height: 100).background(.card).id("row")
        """#, scrolls: false)
        let row = try XCTUnwrap(view.element(id: "row")?.renderObject as? LoomLayer)
        let native = try XCTUnwrap(natives(view).first)
        var from = CATransform3DMakeScale(0.5, 0.5, 1)
        from = CATransform3DConcat(from, CATransform3DMakeTranslation(0, 20, 0))
        let combined = CABasicAnimation(keyPath: "transform")
        combined.fromValue = NSValue(caTransform3D: from)
        combined.duration = 0.3
        row.add(combined, forKey: "combined")
        view.syncNativesAfterPluginMove()
        let mirrored = try XCTUnwrap(try single(native.layer) as? CABasicAnimation)
        let delta = try XCTUnwrap((mirrored.fromValue as? NSValue)?.caTransform3DValue)
        XCTAssertEqual(delta.m11, 0.5, accuracy: 0.001)
        XCTAssertNotEqual(delta.m42, 0)
        row.removeAnimation(forKey: "combined")
        view.syncNativesAfterPluginMove()
        XCTAssertTrue(mirrors(native.layer).isEmpty)
        let rotated = CABasicAnimation(keyPath: "transform")
        rotated.fromValue = NSValue(caTransform3D: CATransform3DMakeRotation(0.5, 0, 0, 1))
        rotated.duration = 0.3
        row.add(rotated, forKey: "rotated")
        view.syncNativesAfterPluginMove()
        XCTAssertTrue(mirrors(native.layer).isEmpty)
    }

    func testANativeMovingOnItsOwnFrameAnimationIgnoresAncestorTranslation() throws {
        let view = try makeView(#"""
        VStack(spacing: 0) { Media("a").frame(height: 50).fillWidth().id("m") }.fillWidth().background(.card).id("row")
        """#, scrolls: false)
        let row = try XCTUnwrap(view.element(id: "row")?.renderObject as? LoomLayer)
        let media = try XCTUnwrap(view.element(id: "m"))
        let native = try XCTUnwrap(natives(view).first)
        view.suppressFollow(ObjectIdentifier(media), for: 1)
        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.fromValue = 20
        slide.toValue = 0
        slide.duration = 0.3
        row.add(slide, forKey: "slide")
        view.syncNativesAfterPluginMove()
        XCTAssertTrue(mirrors(native.layer).isEmpty)
    }

    func testNativesScrolledOutOfTheViewportDoNotRunTheirExit() throws {
        let view = try makeView(#"""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r { Media("row:\(r)").frame(height: 50).fillWidth().transition("fade/0.5|fade/0.5").animation(duration: 0.5).id("m\(r)") }
            }
        }
        """#)
        view.runtime.set("rows", .list((1...60).map { .int($0) }))
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, by: scroll.maxScrollOffset)
        view.updateNow()
        let container = try XCTUnwrap(view.mediaContainers.values.first)
        XCTAssertTrue(container.document.subviews.allSatisfy { $0.layer?.animation(forKey: "loom.retire") == nil })
    }

    func testPlainScrollingAndRecyclingWalksNothing() throws {
        let view = try makeView(#"""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r { VStack(spacing: 0) { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }.fillWidth().id("row\(r)") }
            }
        }
        """#)
        view.runtime.set("rows", .list((1...60).map { .int($0) }))
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll())
        let hub = view.renderer.followHub
        view.syncNativesAfterPluginMove()
        let walks = hub.dirtyWalks
        for offset in stride(from: 0, through: scroll.maxScrollOffset, by: 400) {
            view.scroll(scroll, by: CGFloat(offset) - scroll.scrollOffset.y)
        }
        for offset in stride(from: scroll.maxScrollOffset, through: 0, by: -400) {
            view.scroll(scroll, by: CGFloat(offset) - scroll.scrollOffset.y)
        }
        XCTAssertGreaterThan(natives(view).count, 0)
        XCTAssertEqual(hub.dirtyWalks, walks)
        XCTAssertTrue(hub.dirty.isEmpty)
    }

    func testNativesThatDoNotOptInAreLeftAloneEntirely() throws {
        let source = #"""
        state show = false
        ScrollView {
            List(spacing: 0) {
                for r in range(3) key r {
                    VStack(spacing: 0) { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }
                        .fillWidth().opacity(show ? 0.5 : 1)
                        .keyframes(opacity: show ? [0, 1] : [], y: show ? [12, 0] : [], scale: show ? [0.5, 1] : [], duration: 0.4, curve: "linear").id("row\(r)")
                }
            }
        }.id("feed")
        """#
        let view = try makeView(source, followsOpacity: false, followsMotion: false)
        let feed = try XCTUnwrap(view.element(id: "feed")?.renderObject as? ScrollLayer)
        view.runtime.set("show", .bool(true))
        feed.add(CABasicAnimation(keyPath: "transform.translation.y"), forKey: "other")
        view.updateNow()
        let container = try XCTUnwrap(view.mediaContainers.values.first)
        XCTAssertTrue(mirrors(container.layer).isEmpty)
        XCTAssertTrue(natives(view).allSatisfy { mirrors($0.layer).isEmpty && $0.layer?.opacity == 1 })
        XCTAssertFalse(view.renderer.followHub.active)
        XCTAssertTrue(view.renderer.followHub.dirty.isEmpty)
        XCTAssertEqual(view.renderer.followHub.walks, 0)
    }

    func testMotionOnlyControlsFollowTranslationButNotOpacity() throws {
        let view = try makeView(#"""
        state show = false
        VStack(spacing: 0) { Media("a").frame(height: 50).fillWidth().id("m") }
            .fillWidth().keyframes(opacity: show ? [0, 1] : [], y: show ? [12, 0] : [], duration: 0.4, curve: "linear").id("row")
        """#, scrolls: false, followsOpacity: false)
        view.runtime.set("show", .bool(true))
        view.updateNow()
        let native = try XCTUnwrap(natives(view).first)
        let kinds = mirrors(native.layer).values.compactMap { ($0 as? CAPropertyAnimation)?.keyPath }
        XCTAssertEqual(kinds, ["position.y"])
    }

    func testTheHubDeactivatesWhenTheLastNativeLeavesWithoutWork() throws {
        let view = try makeView(#"""
        state rows = [1]
        ScrollView { List(spacing: 0) { for r in rows key r { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") } } }
        """#)
        let hub = view.renderer.followHub
        XCTAssertTrue(hub.active)
        view.runtime.set("rows", .list([]))
        view.updateNow()
        view.syncNativesAfterPluginMove()
        XCTAssertTrue(natives(view).isEmpty)
        XCTAssertFalse(hub.active)
        XCTAssertTrue(hub.dirty.isEmpty)
        XCTAssertTrue(hub.pending.isEmpty)
    }
}
