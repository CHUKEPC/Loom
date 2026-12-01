import AppKit
import XCTest
import LoomUI
@testable import Loom2D
@testable import Loom3D

final class PluginKeyNameTests: XCTestCase {
    private func keyEvent(code: UInt16, characters: String) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: code
        ))
    }

    func testPhysicsAndScenePluginsMapKeyCodesIdentically() throws {
        let cases: [(UInt16, String, String)] = [
            (123, "", "left"),
            (124, "", "right"),
            (125, "", "down"),
            (126, "", "up"),
            (49, " ", "space"),
            (36, "\r", "return"),
            (76, "\r", "return"),
            (53, "\u{1b}", "escape"),
            (48, "\t", "tab"),
            (51, "\u{7f}", "delete"),
            (0, "A", "a"),
            (13, "w", "w"),
            (1, "", ""),
        ]
        for (code, characters, expected) in cases {
            let event = try keyEvent(code: code, characters: characters)
            XCTAssertEqual(LoomPlugins.keyName(event), expected)
            XCTAssertEqual(LoomPhysicsPlugin.keyName(event), expected)
            XCTAssertEqual(LoomScenePlugin.keyName(event), expected)
        }
    }
}
