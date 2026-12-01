import AppKit
import XCTest
@testable import LoomCore
import LoomCompiler
@testable import LoomUI

#if DEBUG
final class LiveReloadHostDataTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private final class Session {
        var push: ((Value) -> Void)?
        var live = false
        var rows: [Value] = []
        func publish() { push?(.record(["giftRows": .list(rows)])) }
    }

    private func libraries(_ session: Session) -> LoomLibraries {
        let l = LoomLibraries([LoomLibrary(name: "probe", summary: "Test probe.", functions: [
            LoomFunction("state", kind: .source, access: .app, summary: "Session data."),
        ])])
        l.implementSource("probe.state") { [weak session] _, _, push in
            guard let session else { return {} }
            session.push = push
            push(.record(["giftRows": .list(session.rows)]))
            guard !session.live else { return { [weak session] in session?.push = nil } }
            session.live = true
            return { [weak session] in
                session?.push = nil
                session?.live = false
            }
        }
        return l
    }

    private func document(_ title: String, _ session: Session) throws -> Document {
        let source = """
        import probe
        state data = ["giftRows": []] from probe.state()
        VStack(spacing: 0) {
            Text("\(title)")
            if count(data.giftRows) == 0 { Text("no gifts") }
            for row in data.giftRows key row { Text("gift \\(row)") }
        }
        """
        return try Document(data: LoomCompiler.compile(source, libraries: libraries(session), trust: .app).encoded())
    }

    private func texts(_ view: LoomView) -> [String] {
        var out: [String] = []
        view.runtime.root.forEachDescendant { if $0.kind == .text { out.append($0.style.text) } }
        return out
    }

    func testLiveSwapKeepsHostPublishedListAndUpdates() throws {
        let session = Session()
        let libs = libraries(session)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libs
        let view = LoomView(document: try document("Old", session), context: context, frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.trust = .app
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        session.rows = [.string("a"), .string("b")]
        session.publish()
        view.updateNow()
        XCTAssertTrue(texts(view).contains("gift a"))

        autoreleasepool { view.reload(context: context, document: try! document("New", session)) }
        view.updateNow()
        XCTAssertTrue(texts(view).contains("New"))
        XCTAssertTrue(texts(view).contains("gift a"), "\(texts(view))")
        XCTAssertFalse(texts(view).contains("no gifts"))

        XCTAssertNotNil(session.push, "the new runtime must stay subscribed after the swap")
        session.rows = [.string("c")]
        session.publish()
        view.updateNow()
        XCTAssertTrue(texts(view).contains("gift c"), "\(texts(view))")
    }
}
#endif
