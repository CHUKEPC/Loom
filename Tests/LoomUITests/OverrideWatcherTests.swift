import Foundation
import XCTest
import LoomCompiler
import LoomCore
@testable import LoomUI

final class OverrideWatcherTests: XCTestCase {
    private var directory: URL!
    private var savedCompile: ((String, String?, LoomLibraries?, LoomTrust) throws -> (document: Document, sourceMap: [Int32: Range<Int>]))!
    private let counter = Counter()

    final class Counter {
        private let lock = NSLock()
        private var main = 0
        private var background = 0
        func record() {
            lock.lock()
            if Thread.isMainThread { main += 1 } else { background += 1 }
            lock.unlock()
        }
        var counts: (main: Int, background: Int) {
            lock.lock()
            defer { lock.unlock() }
            return (main, background)
        }
    }

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-watch-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        savedCompile = LoomCompilation.compile
        let counter = self.counter
        LoomCompilation.compile = { source, prelude, libraries, trust in
            counter.record()
            return try LoomCompiler.compileWithSourceMap(source, prelude: prelude, libraries: libraries, trust: trust)
        }
    }

    override func tearDown() {
        LoomOverrideWatcher.shared(directory).stop()
        LoomCompilation.compile = savedCompile
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private let bundledSource = """
    state count = 0
    Text("bundled")
    """

    private func override(_ text: String) -> String {
        """
        state count = 0
        Text("\(text)")
        """
    }

    private func write(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    private func resolver(_ watcher: LoomOverrideWatcher) -> LoomScreenResolver {
        var resolver = LoomScreenResolver(directory: directory, prelude: nil)
        resolver.cache = watcher.cache
        return resolver
    }

    private func bundled() throws -> Document {
        try LoomCompiler.compile(bundledSource)
    }

    private func wait(_ timeout: TimeInterval = 3, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    func testOpeningAScreenWithAnOverrideDoesNoMainThreadCompile() throws {
        try write("demo.screen.loom", override("override"))
        let watcher = LoomOverrideWatcher.shared(directory)
        watcher.coalescing = 10
        let resolver = self.resolver(watcher)
        watcher.start { resolver.warm(id: $0) }
        _ = watcher.scans
        XCTAssertEqual(counter.counts.main, 0)
        XCTAssertEqual(counter.counts.background, 1, "the watcher compiles present overrides once, off the main thread")
        let bundled = try bundled()
        for _ in 0..<3 {
            let (document, origin) = resolver.resolve(id: "demo.screen", bundled: bundled)
            XCTAssertEqual(origin, .override(directory.appendingPathComponent("demo.screen.loom")))
            XCTAssertNotEqual(document, bundled)
        }
        XCTAssertEqual(counter.counts.main, 0, "opening the screen again reuses the compiled override")
        XCTAssertEqual(watcher.cache.compiles, 1)
    }

    func testACompilerInstalledAfterTheWatcherStartedStillAppliesTheOverride() throws {
        try write("demo.screen.loom", override("override"))
        let installed = LoomCompilation.compile
        LoomCompilation.compile = savedCompile
        let watcher = LoomOverrideWatcher.shared(directory)
        watcher.coalescing = 10
        let resolver = self.resolver(watcher)
        watcher.start { resolver.warm(id: $0) }
        _ = watcher.scans
        XCTAssertEqual(watcher.cache.compiles, 1, "the launch warm-up ran before the compiler was installed")
        LoomCompilation.compile = installed
        let bundled = try bundled()
        let (document, origin) = resolver.resolve(id: "demo.screen", bundled: bundled)
        XCTAssertEqual(origin, .override(directory.appendingPathComponent("demo.screen.loom")))
        XCTAssertNotEqual(document, bundled)
        try write("demo.screen.loom", override("edited"))
        watcher.flush()
        let (edited, editedOrigin) = resolver.resolve(id: "demo.screen", bundled: bundled)
        XCTAssertEqual(editedOrigin, .override(directory.appendingPathComponent("demo.screen.loom")))
        XCTAssertNotEqual(edited, document)
    }

    func testATransientCompileFailureIsNotRemembered() throws {
        try write("demo.screen.loom", override("override"))
        let installed = LoomCompilation.compile
        var down = true
        LoomCompilation.compile = { source, prelude, libraries, trust in
            if down { throw LoomCompilation.Failure(message: "the Loom compiler service is restarting", transient: true) }
            return try installed(source, prelude, libraries, trust)
        }
        let watcher = LoomOverrideWatcher.shared(directory)
        watcher.coalescing = 10
        let resolver = self.resolver(watcher)
        let bundled = try bundled()
        XCTAssertEqual(resolver.resolve(id: "demo.screen", bundled: bundled).0, bundled)
        down = false
        let (document, origin) = resolver.resolve(id: "demo.screen", bundled: bundled)
        XCTAssertEqual(origin, .override(directory.appendingPathComponent("demo.screen.loom")))
        XCTAssertNotEqual(document, bundled)
    }

    func testASourceErrorIsRememberedUntilTheFileChanges() throws {
        try write("demo.screen.loom", "state count = 0\nFoo(")
        let watcher = LoomOverrideWatcher.shared(directory)
        let resolver = self.resolver(watcher)
        let bundled = try bundled()
        for _ in 0..<3 {
            XCTAssertEqual(resolver.resolve(id: "demo.screen", bundled: bundled).0, bundled)
        }
        XCTAssertEqual(watcher.cache.compiles, 1)
    }

    func testTemplateWritesNeitherNotifyNorCompile() throws {
        let watcher = LoomOverrideWatcher.shared(directory)
        watcher.coalescing = 10
        let resolver = self.resolver(watcher)
        watcher.start { resolver.warm(id: $0) }
        var calls = 0
        let subscription = watcher.subscribe(id: "demo.screen") { calls += 1 }
        try write("demo.screen.default.loom", bundledSource)
        try write("other.screen.default.loom", bundledSource)
        watcher.flush()
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(counter.counts.main + counter.counts.background, 0)
        withExtendedLifetime(subscription) {}
    }

    func testAChangedOverrideCompilesOffMainOnceAndNotifiesItsScreenOnly() throws {
        let watcher = LoomOverrideWatcher.shared(directory)
        watcher.coalescing = 10
        let resolver = self.resolver(watcher)
        watcher.start { resolver.warm(id: $0) }
        var mine: [Bool] = []
        var others = 0
        let a = watcher.subscribe(id: "demo.screen") { mine.append(Thread.isMainThread) }
        let b = watcher.subscribe(id: "other.screen") { others += 1 }
        try write("demo.screen.loom", override("one"))
        watcher.flush()
        XCTAssertEqual(mine, [false], "handlers run off the main thread")
        XCTAssertEqual(others, 0)
        XCTAssertEqual(counter.counts.main, 0)
        XCTAssertEqual(counter.counts.background, 1)
        watcher.flush()
        XCTAssertEqual(mine.count, 1, "an unchanged folder notifies nobody")
        let (document, _) = resolver.resolve(id: "demo.screen", bundled: try bundled())
        XCTAssertEqual(counter.counts.main, 0, "the watcher already compiled this content")
        XCTAssertNotEqual(document, try bundled())
        try write("components.loom", "component Extra() { Text(\"x\") }")
        watcher.flush()
        XCTAssertEqual(mine.count, 2)
        XCTAssertEqual(others, 1, "a components change reaches every screen")
        withExtendedLifetime((a, b)) {}
    }

    func testABurstOfWritesIsCoalescedIntoOneUpdate() throws {
        let watcher = LoomOverrideWatcher.shared(directory)
        watcher.coalescing = 0.15
        let resolver = self.resolver(watcher)
        watcher.start { resolver.warm(id: $0) }
        _ = watcher.scans
        let lock = NSLock()
        var calls = 0
        let subscription = watcher.subscribe(id: "demo.screen") { lock.lock(); calls += 1; lock.unlock() }
        for i in 0..<8 { try write("demo.screen.loom", override("step \(i)")) }
        wait { lock.lock(); defer { lock.unlock() }; return calls > 0 }
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        lock.lock()
        XCTAssertEqual(calls, 1)
        lock.unlock()
        XCTAssertEqual(counter.counts.main, 0)
        XCTAssertEqual(counter.counts.background, 1, "only the last content compiles")
        withExtendedLifetime(subscription) {}
    }

    private func overwriteInPlace(_ name: String, _ text: String) throws {
        let handle = try FileHandle(forWritingTo: directory.appendingPathComponent(name))
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func testAnOverrideRewrittenInPlaceReloadsItsScreen() throws {
        try write("demo.screen.loom", override("first"))
        let watcher = LoomOverrideWatcher.shared(directory)
        watcher.coalescing = 0.05
        let resolver = self.resolver(watcher)
        watcher.start { resolver.warm(id: $0) }
        _ = watcher.scans
        let lock = NSLock()
        var calls = 0
        func count() -> Int { lock.lock(); defer { lock.unlock() }; return calls }
        let subscription = watcher.subscribe(id: "demo.screen") { lock.lock(); calls += 1; lock.unlock() }
        let bundled = try bundled()
        func shown() -> Document { resolver.resolve(id: "demo.screen", bundled: bundled).0 }
        let first = shown()
        try overwriteInPlace("demo.screen.loom", override("second"))
        wait { count() == 1 }
        XCTAssertEqual(count(), 1, "a cp over an existing override changes no directory entry, but still reloads")
        let second = shown()
        XCTAssertNotEqual(second, first)
        try overwriteInPlace("demo.screen.loom", override("third"))
        wait { count() == 2 }
        XCTAssertEqual(count(), 2, "the file stays watched after a write")
        try write("demo.screen.loom", override("fourth"))
        wait { count() == 3 }
        XCTAssertEqual(count(), 3, "an atomic save replaces the file")
        try overwriteInPlace("demo.screen.loom", override("fifth"))
        wait { count() == 4 }
        XCTAssertEqual(count(), 4, "the replaced file is watched again")
        try FileManager.default.removeItem(at: directory.appendingPathComponent("demo.screen.loom"))
        wait { count() == 5 }
        XCTAssertEqual(count(), 5, "deleting the override goes back to the bundled screen")
        XCTAssertEqual(shown(), bundled)
        withExtendedLifetime(subscription) {}
    }

    func testAReleasedSubscriptionStopsListening() throws {
        let watcher = LoomOverrideWatcher.shared(directory)
        watcher.coalescing = 10
        watcher.start { _ in }
        var subscription: LoomOverrideWatcher.Subscription? = watcher.subscribe(id: "demo.screen") {}
        XCTAssertEqual(watcher.subscriberCount, 1)
        subscription = nil
        XCTAssertNil(subscription)
        XCTAssertEqual(watcher.subscriberCount, 0)
    }

    func testOnlyScreenFilesCount() {
        XCTAssertEqual(LoomOverrideWatcher.screenId(ofFile: "a.b.loom"), "a.b")
        XCTAssertEqual(LoomOverrideWatcher.screenId(ofFile: "a.b.loomb"), "a.b")
        XCTAssertEqual(LoomOverrideWatcher.screenId(ofFile: "a.b.loom.sig"), "a.b")
        XCTAssertNil(LoomOverrideWatcher.screenId(ofFile: "a.b.default.loom"))
        XCTAssertNil(LoomOverrideWatcher.screenId(ofFile: "a.b.default.loom.sig"))
        XCTAssertNil(LoomOverrideWatcher.screenId(ofFile: ".a.b.loom.swp"))
        XCTAssertNil(LoomOverrideWatcher.screenId(ofFile: "notes.txt"))
    }
}
