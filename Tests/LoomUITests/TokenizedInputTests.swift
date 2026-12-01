import AppKit
import XCTest
@testable import LoomUI

final class TokenizedInputTests: XCTestCase {
    func make(width: CGFloat = 340) -> (NSWindow, LoomTokenizedView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let clear = CGContext(data: nil, width: 26, height: 26, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let style = LoomTokenizedView.Style(background: .white, grayBackground: .lightGray, textColor: .black, grayTextColor: .gray, underSelectColor: .white, accentColor: .blue, accentSelectColor: .systemBlue, redColor: .red, clearImage: clear, placeholder: "Search")
        let view = LoomTokenizedView(frame: NSRect(x: 10, y: 10, width: width, height: 30), style: style)
        window.contentView!.addSubview(view)
        return (window, view)
    }

    func tokens(_ titles: [String], from: Int64 = 1) -> [LoomInputToken] {
        titles.enumerated().map { LoomInputToken(id: from + Int64($0.offset), title: $0.element) }
    }

    func visible(_ v: LoomTokenizedView) -> [LoomTokenizedView.TokenLayer] {
        (v.container.sublayers ?? []).compactMap { $0 as? LoomTokenizedView.TokenLayer }.filter { !$0.removing }
    }

    func testEmptyFieldShowsThePlaceholderAndKeepsTheMinimumHeight() {
        let (_, v) = make()
        XCTAssertEqual(v.frame.height, 30)
        XCTAssertEqual(v.container.bounds.size, NSSize(width: 340, height: 30))
        XCTAssertEqual(v.placeholder.frame.origin, NSPoint(x: 11, y: 7))
        XCTAssertEqual(v.placeholder.opacity, 1)
        XCTAssertEqual(v.input.frame, NSRect(x: 5, y: 7, width: 330, height: 16))
    }

    func testTokensWrapWhenTheNextOneOrAThirdOfTheWidthDoesNotFit() {
        let (_, v) = make()
        var heights: [CGFloat] = []
        v.onHeight = { h, _ in heights.append(h) }
        v.addTokens(tokens(["Alice", "Bob Smith", "Charlie Brown"]), animated: false)
        let layers = visible(v)
        XCTAssertEqual(layers.map { $0.frame.minX }, [5, 5 + layers[0].frame.width + 5, 5 + layers[0].frame.width + 5 + layers[1].frame.width + 5])
        XCTAssertTrue(layers.allSatisfy { $0.frame.minY == 4 && $0.frame.height == 22 })
        XCTAssertEqual(v.input.frame.minY, 33)
        XCTAssertEqual(v.frame.height, 56)
        XCTAssertEqual(heights, [56])
        XCTAssertEqual(v.placeholder.opacity, 0)
    }

    func testHeightStopsAt108AndScrollsToTheInput() {
        let (_, v) = make()
        v.addTokens(tokens((0..<16).map { "Participant \($0)" }), animated: false)
        XCTAssertEqual(v.frame.height, 108)
        XCTAssertGreaterThan(v.container.bounds.height, 108)
        XCTAssertEqual(v.bounds.minY, v.container.bounds.height - 108)
    }

    func testDeclarativeTokensScrollToPreviousExtentAndExposeOnlyLiveTokenRects() {
        let (_, v) = make()
        let participants = tokens((0..<16).map { "Participant \($0)" })
        v.setTokens(participants, animated: false)
        XCTAssertEqual(v.bounds.minY, 0)
        let previousExtent = v.container.bounds.height - v.bounds.height
        XCTAssertGreaterThan(previousExtent, 0)

        let newToken = LoomInputToken(id: 4_611_686_018_427_387_911, title: "Another Participant")
        v.setTokens(participants + [newToken], animated: false)
        XCTAssertEqual(v.bounds.minY, previousExtent)
        XCTAssertEqual(v.rect(forToken: newToken.id), visible(v).last?.frame)

        v.removeTokens([newToken.id], animated: true)
        XCTAssertNil(v.rect(forToken: newToken.id))

        v.setTokens(Array(participants.prefix(1)), animated: false)
        XCTAssertEqual(v.bounds.minY, 0)
        XCTAssertNotNil(v.rect(forToken: participants[0].id))
    }

    func testLongTitlesAreTruncatedToTheFieldWidth() {
        let (_, v) = make(width: 200)
        v.addTokens(tokens([String(repeating: "Long name ", count: 10)]), animated: false)
        let width = visible(v).first?.frame.width ?? 0
        XCTAssertLessThanOrEqual(width, 190)
        XCTAssertGreaterThan(width, 170)
    }

    func testBackspaceSelectsThenRemovesAndArrowsMoveTheSelection() {
        let (_, v) = make()
        var reported: [[Int64]] = []
        v.onTokens = { reported.append($0.map(\.id)) }
        v.addTokens(tokens(["A", "B", "C"]), animated: false)
        XCTAssertTrue(v.perform(command: #selector(NSResponder.deleteBackward(_:))))
        XCTAssertEqual(visible(v).map(\.isSelected), [false, false, true])
        XCTAssertTrue(v.perform(command: #selector(NSResponder.moveLeft(_:))))
        XCTAssertEqual(visible(v).map(\.isSelected), [false, true, false])
        XCTAssertTrue(v.perform(command: #selector(NSResponder.moveRight(_:))))
        XCTAssertTrue(v.perform(command: #selector(NSResponder.deleteBackward(_:))))
        XCTAssertEqual(v.tokens.map(\.id), [1, 2])
        XCTAssertEqual(visible(v).map(\.isSelected), [false, false])
        XCTAssertFalse(v.perform(command: #selector(NSResponder.moveRight(_:))))
        XCTAssertEqual(reported, [[1, 2, 3], [1, 2]])
        v.setString("x")
        XCTAssertTrue(v.perform(command: #selector(NSResponder.insertNewline(_:))))
    }

    func testTypingClearsTheSelectionAndHidesThePlaceholder() {
        let (_, v) = make()
        var texts: [String] = []
        v.onText = { texts.append($0) }
        v.addTokens(tokens(["A"]), animated: false)
        v.perform(command: #selector(NSResponder.deleteBackward(_:)))
        v.setString("Hello")
        XCTAssertEqual(visible(v).map(\.isSelected), [false])
        XCTAssertTrue(v.placeholder.isHidden)
        XCTAssertEqual(texts.last, "Hello")
        XCTAssertEqual(v.query, "Hello")
    }

    func testAnimatedChangesUseLegacyTimings() {
        let (_, v) = make()
        v.addTokens(tokens(["Alice", "Bob"]), animated: false)
        v.addTokens(tokens(["Charlie Brown"], from: 3), animated: true)
        let fresh = visible(v)[2]
        let fade = fresh.animation(forKey: "opacity") as? CABasicAnimation
        XCTAssertEqual(fade?.duration ?? 0, 0.2, accuracy: 0.0001)
        XCTAssertEqual(fade?.timingFunction, CAMediaTimingFunction(name: .easeOut))
        XCTAssertNotNil(fresh.clear.animation(forKey: "opacity"))
        XCTAssertNil(fresh.animation(forKey: "position"))
        XCTAssertNotNil(v.container.animation(forKey: "bounds"))
        XCTAssertNotNil(v.layer?.animation(forKey: "bounds"))
        v.removeTokens([1], animated: true)
        XCTAssertNotNil(visible(v).first?.animation(forKey: "position"))
        XCTAssertEqual(v.tokens.map(\.id), [2, 3])
    }

    func testSetTokensDiffsAndFailedTokensTurnRed() {
        let (_, v) = make()
        v.setTokens(tokens(["A", "B", "C"]), animated: false)
        v.setTokens([LoomInputToken(id: 1, title: "A"), LoomInputToken(id: 3, title: "C"), LoomInputToken(id: 4, title: "D")], animated: false)
        XCTAssertEqual(v.tokens.map(\.id), [1, 3, 4])
        v.markAsFailed([3], animated: false)
        XCTAssertEqual(visible(v).map(\.isFailed), [false, true, false])
        XCTAssertEqual(visible(v)[1].backgroundColor, NSColor.red.cgColor)
        v.removeAllFailed(animated: false)
        XCTAssertEqual(visible(v).map(\.isFailed), [false, false, false])
    }

    func testAccessibilityListsTokensAndTheInput() {
        let (_, v) = make()
        v.addTokens(tokens(["Alice", "Bob"]), animated: false)
        let children = v.accessibilityChildren() ?? []
        XCTAssertEqual(children.count, 3)
        XCTAssertEqual((children[0] as? NSAccessibilityElement)?.accessibilityLabel(), "Alice")
        XCTAssertTrue(children[2] as AnyObject === v.input)
        XCTAssertEqual(v.input.accessibilityPlaceholderValue(), "Search")
    }
}
