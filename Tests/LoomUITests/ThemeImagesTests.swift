import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ThemeImagesTests: XCTestCase {
    private final class Provider {
        private let lock = NSLock()
        private var images: [String: CGImage] = [:]
        private(set) var calls: [String] = []
        private(set) var mainCalls: [String] = []
        private var running = 0
        private(set) var overlapped = false
        var delay: TimeInterval = 0
        var beforeGenerate: ((String) -> Void)?

        func make(_ name: String) -> CGImage? {
            lock.lock()
            calls.append(name)
            if Thread.isMainThread { mainCalls.append(name) }
            running += 1
            if running > 1 { overlapped = true }
            let hook = beforeGenerate
            let wait = delay
            lock.unlock()
            hook?(name)
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            lock.lock()
            defer {
                running -= 1
                lock.unlock()
            }
            guard name.hasPrefix("icon.") || name.hasPrefix("symbol:") else { return nil }
            if let image = images[name] { return image }
            let image = ThemeImagesTests.image(side: name.hasPrefix("icon.") ? 80 : 36)
            images[name] = image
            return image
        }
    }

    static func image(side: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        return ctx.makeImage()!
    }

    private let source = """
    state custom = "icon.dynamic"
    component Option(icon, title) {
        HStack(spacing: 0, alignment: .top) {
            Image(icon)
            Text(title).fillWidth()
        }
    }
    VStack(spacing: 4) {
        Image("icon.logo").frame(width: 40, height: 40)
        Option(icon: "symbol:a:18:accent", title: "Reads chats")
        Option(icon: "symbol:b:18:accent", title: "Asks first")
        Option(icon: "symbol:a:18:accent", title: "Again")
        Image(custom)
    }
    """

    private func view(_ theme: LoomTheme) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), theme: theme, frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        return view
    }

    private func imageLayers(_ view: LoomView) -> [(CGRect, CGImage?)] {
        var out: [(CGRect, CGImage?)] = []
        view.runtime.root.forEachDescendant { element in
            guard element.kind == .image else { return }
            let layer = element.renderObject as? CALayer
            out.append((element.frame, layer?.contents.map { $0 as! CGImage }))
        }
        return out
    }

    func testNamesAreTheDocumentsConstantImagesInOrder() throws {
        let names = LoomThemeImages.names(in: try LoomCompiler.compile(source))
        XCTAssertEqual(names, ["icon.logo", "symbol:a:18:accent", "symbol:b:18:accent"])
    }

    func testPrefetchedImagesReachTheFirstLayoutWithoutMainThreadDrawing() throws {
        let provider = Provider()
        let store = LoomThemeImages(provider.make)
        var theme = LoomTheme.light
        theme.images = store.image
        theme.prefetchImages = store.prefetch
        theme.prefetchImages?(LoomThemeImages.names(in: try LoomCompiler.compile(source)))
        let view = try view(theme)
        XCTAssertTrue(provider.mainCalls.contains("icon.dynamic"), "the state-driven name is drawn by its consumer")
        let constants = provider.mainCalls.filter { $0 != "icon.dynamic" }
        XCTAssertEqual(constants.count, Set(constants).count, "the main thread draws a prefetched name at most once")
        XCTAssertEqual(provider.calls.filter { $0 != "icon.dynamic" }.sorted(), ["icon.logo", "symbol:a:18:accent", "symbol:b:18:accent"], "each constant name is drawn once")
        XCTAssertFalse(provider.overlapped, "the provider never runs on two threads at once")
        let layers = imageLayers(view)
        XCTAssertEqual(layers.count, 5)
        XCTAssertTrue(layers.allSatisfy { $0.1 != nil }, "every image is in the first frame")
    }

    func testPrefetchedLayoutMatchesTheSynchronousOne() throws {
        let direct = Provider()
        direct.delay = 0
        var plain = LoomTheme.light
        plain.images = direct.make
        let expected = imageLayers(try view(plain)).map { $0.0 }
        let provider = Provider()
        let store = LoomThemeImages(provider.make)
        var theme = LoomTheme.light
        theme.images = store.image
        store.prefetch(LoomThemeImages.names(in: try LoomCompiler.compile(source)))
        XCTAssertEqual(imageLayers(try view(theme)).map { $0.0 }, expected)
    }

    func testLaterOpensDoNoExtraWork() throws {
        let provider = Provider()
        let store = LoomThemeImages(provider.make)
        let names = LoomThemeImages.names(in: try LoomCompiler.compile(source))
        store.prefetch(names)
        for name in names { XCTAssertNotNil(store.image(name)) }
        let before = provider.calls.count
        XCTAssertEqual(before, 3)
        store.prefetch(names)
        for name in names { XCTAssertNotNil(store.image(name)) }
        XCTAssertEqual(provider.calls.count, before)
        XCTAssertEqual(store.landedCount, 3)
        store.prefetch(["icon.other"])
        XCTAssertNotNil(store.image("icon.other"))
        XCTAssertEqual(store.landedCount, 1, "a new batch drops the previous screen's results")
    }

    func testMainThreadLookupsWhileTheQueueWorkStaySerial() throws {
        let provider = Provider()
        let store = LoomThemeImages(provider.make)
        let names = (0..<20).map { "icon.n\($0)" }
        store.prefetch(names)
        for name in names.reversed() { _ = store.image(name + ".main") }
        for name in names { XCTAssertNotNil(store.image(name)) }
        XCTAssertFalse(provider.overlapped)
        XCTAssertEqual(provider.calls.filter { !$0.hasSuffix(".main") }.count, names.count)
    }

    func testVisibleLookupTakesItsQueuedPrefetchInsteadOfWaitingForTheQueue() throws {
        let provider = Provider()
        let store = LoomThemeImages(provider.make)
        let names = (0..<20).map { "icon.q\($0)" }
        let startedFirst = DispatchSemaphore(value: 0)
        provider.beforeGenerate = { [weak store] name in
            guard name == names[0] else { return }
            startedFirst.signal()
            _ = store?.waitForVisibleWaiter()
        }
        store.prefetch(names)
        XCTAssertEqual(startedFirst.wait(timeout: .now() + 5), .success)
        XCTAssertNotNil(store.image(names[19]))
        let index = try XCTUnwrap(provider.calls.firstIndex(of: names[19]))
        XCTAssertLessThanOrEqual(index, 1, "the visible lookup waits for at most the generation already running")
        XCTAssertNotNil(store.image(names[19]))
        for name in names { XCTAssertNotNil(store.image(name)) }
        XCTAssertEqual(provider.calls.count, names.count, "a claimed name is not drawn again by the queue")
        XCTAssertFalse(provider.overlapped)
    }
}

extension EngineLeakTests {
    func testThemeImagesAreFreedWithPendingPrefetch() throws {
        weak var weakStore: LoomThemeImages?
        let release = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)
        autoreleasepool {
            let store = LoomThemeImages { name in
                if name == "icon.0" {
                    started.signal()
                    _ = release.wait(timeout: .now() + 5)
                }
                return nil
            }
            store.prefetch((0..<10).map { "icon.\($0)" })
            _ = started.wait(timeout: .now() + 5)
            weakStore = store
        }
        release.signal()
        let deadline = Date().addingTimeInterval(5)
        while weakStore != nil && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
        XCTAssertNil(weakStore, "LoomThemeImages leaked")
    }
}
