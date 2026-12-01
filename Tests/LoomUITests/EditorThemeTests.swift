import AppKit
import XCTest
@testable import LoomCore
@testable import LoomTools

final class EditorThemeTests: XCTestCase {
    func testLayoutStoreDefaultsClampingAndPersistence() {
        let suite = "LoomEditorLayoutStoreTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("expected isolated UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = LoomEditorLayoutStore(defaults: defaults, prefix: "test.")
        XCTAssertEqual(store.sidebarWidth, 260)
        XCTAssertFalse(store.sidebarCollapsed)
        XCTAssertEqual(store.editorFraction, 0.48)
        XCTAssertEqual(store.bottomPanelHeight, 210)
        XCTAssertFalse(store.bottomPanelCollapsed)
        XCTAssertEqual(store.selectedBottomTab, "state")
        XCTAssertFalse(store.minimapVisible)
        XCTAssertEqual(store.previewPreset, .fit)
        XCTAssertEqual(store.previewZoom, 1.0)

        store.sidebarWidth = 100
        XCTAssertEqual(store.sidebarWidth, 228)
        store.sidebarWidth = 500
        XCTAssertEqual(store.sidebarWidth, 360)
        store.sidebarWidth = 300
        XCTAssertEqual(store.sidebarWidth, 300)

        store.editorFraction = 0.05
        XCTAssertEqual(store.editorFraction, 0.24, accuracy: 0.0001)
        store.editorFraction = 0.95
        XCTAssertEqual(store.editorFraction, 0.76, accuracy: 0.0001)
        store.editorFraction = 0.55
        XCTAssertEqual(store.editorFraction, 0.55, accuracy: 0.0001)

        store.bottomPanelHeight = 40
        XCTAssertEqual(store.bottomPanelHeight, 120)
        store.bottomPanelHeight = 800
        XCTAssertEqual(store.bottomPanelHeight, 480)
        store.bottomPanelHeight = 250
        XCTAssertEqual(store.bottomPanelHeight, 250)

        store.previewZoom = 0.1
        XCTAssertEqual(store.previewZoom, 0.5, accuracy: 0.0001)
        store.previewZoom = 5.0
        XCTAssertEqual(store.previewZoom, 2.0, accuracy: 0.0001)
        store.previewZoom = 1.25
        XCTAssertEqual(store.previewZoom, 1.25, accuracy: 0.0001)

        store.sidebarCollapsed = true
        store.bottomPanelCollapsed = true
        store.selectedBottomTab = "tree"
        store.minimapVisible = true
        store.previewPreset = .floatingPanel
        XCTAssertTrue(store.sidebarCollapsed)
        XCTAssertTrue(store.bottomPanelCollapsed)
        XCTAssertEqual(store.selectedBottomTab, "tree")
        XCTAssertTrue(store.minimapVisible)
        XCTAssertEqual(store.previewPreset, .floatingPanel)

        defaults.set(-10.0, forKey: "test.sidebarWidth")
        XCTAssertEqual(store.sidebarWidth, 260)
        defaults.set("invalidPreset", forKey: "test.previewPreset")
        XCTAssertEqual(store.previewPreset, .fit)
    }

    func testPreviewDevicePresetsAndChromeThemeParity() {
        XCTAssertEqual(LoomPreviewDevicePreset.allCases.count, 9)
        XCTAssertNil(LoomPreviewDevicePreset.fit.size)
        XCTAssertEqual(LoomPreviewDevicePreset.fit.frameStyle, .none)
        XCTAssertEqual(LoomPreviewDevicePreset.sheet380.size, CGSize(width: 380, height: 0))
        XCTAssertEqual(LoomPreviewDevicePreset.sheet380.frameStyle, .sheet)
        XCTAssertEqual(LoomPreviewDevicePreset.floatingPanel.size, CGSize(width: 360, height: 480))
        XCTAssertEqual(LoomPreviewDevicePreset.floatingPanel.frameStyle, .floatingPanel)
        XCTAssertEqual(LoomPreviewDevicePreset.sidePanel.frameStyle, .sidePanel)
        XCTAssertEqual(LoomPreviewDevicePreset.widgetLarge.frameStyle, .widget)

        let light = EditorDesign.chromeTheme(dark: false)
        let dark = EditorDesign.chromeTheme(dark: true)
        XCTAssertFalse(light.isDark)
        XCTAssertTrue(dark.isDark)
        XCTAssertEqual(Set(light.colors.keys), Set(dark.colors.keys))
    }

    func testEditorDesignHexColorParsingFormattingAndSearchStyle() {
        let rgb = EditorDesign.parseHexColor("#2EA6FF")
        XCTAssertNotNil(rgb)
        XCTAssertEqual(EditorDesign.hexString(rgb!.cgColor), "#2EA6FF")

        let rgba = EditorDesign.parseHexColor("#2ea6ff80")
        XCTAssertNotNil(rgba)
        XCTAssertEqual(EditorDesign.hexString(rgba!.cgColor), "#2EA6FF (50%)")

        let nearOpaque = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.996)
        XCTAssertEqual(EditorDesign.hexString(nearOpaque.cgColor), "#FF0000")

        let gray = CGColor(gray: 0.5, alpha: 1)
        XCTAssertFalse(EditorDesign.hexString(gray).isEmpty)

        for invalid in ["", "2EA6FF", "#123", "#1234", "#12345", "#1234567", "#123456789", "#GGGGGG", "#12345Z"] {
            XCTAssertNil(EditorDesign.parseHexColor(invalid), invalid)
        }

        let style = EditorDesign.searchStyle(dark: true)
        XCTAssertEqual(style.searchImage.width, 32)
        XCTAssertEqual(style.searchImage.height, 32)
        XCTAssertEqual(style.clearImage.width, 32)
        XCTAssertEqual(style.clearImage.height, 32)
        XCTAssertEqual(style.placeholder, "Search")
        XCTAssertEqual(style.cornerRadius, 15)
    }
}
