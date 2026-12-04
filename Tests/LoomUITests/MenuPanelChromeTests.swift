import AppKit
import XCTest
@testable import LoomUI

final class MenuPanelChromeTests: XCTestCase {
    private let fill = CGColor(gray: 1, alpha: 1)

    private func panel(_ backdrop: LoomMenuPanel.Backdrop, size: NSSize = NSSize(width: 200, height: 100), configure: (inout Options) -> Void = { _ in }) -> LoomMenuPanel {
        var options = Options()
        configure(&options)
        let content = NSView(frame: .zero)
        content.wantsLayer = true
        let panel = LoomMenuPanel(content: content, backdrop: backdrop, dark: false, fill: fill, scale: 2, cornerRadius: options.cornerRadius, rim: options.rim, shadow: options.shadow, glassHostsContent: options.glassHostsContent, rasterizesVeil: options.rasterizesVeil)
        panel.frame = NSRect(origin: .zero, size: size)
        return panel
    }

    private struct Options {
        var cornerRadius = LoomMenuPanel.cornerRadius
        var rim = true
        var shadow: LoomMenuPanel.Shadow? = .menu
        var glassHostsContent = true
        var rasterizesVeil = true
    }

    private func borderedLayers(_ panel: LoomMenuPanel) -> [CALayer] {
        (panel.layer?.sublayers ?? []).filter { $0.borderWidth > 0 }
    }

    private func shadowLayers(_ panel: LoomMenuPanel) -> [LoomMenuShadowLayer] {
        (panel.layer?.sublayers ?? []).compactMap { $0 as? LoomMenuShadowLayer }
    }

    func testDefaultsKeepTheMenuChrome() {
        for backdrop in [LoomMenuPanel.Backdrop.veil, .blur] {
            let panel = panel(backdrop)
            XCTAssertEqual(panel.radius, 12)
            XCTAssertEqual(panel.layer?.cornerRadius, 12)
            XCTAssertEqual(panel.content.layer?.cornerRadius, 12)
            XCTAssertEqual(borderedLayers(panel).map(\.borderWidth).sorted(), [0.5, 1])
            XCTAssertEqual(shadowLayers(panel).count, 1)
            XCTAssertEqual(panel.layer?.shouldRasterize, backdrop == .veil)
            XCTAssertEqual(panel.content.frame, panel.bounds)
            XCTAssertEqual(panel.content.layer?.masksToBounds, true)
        }
    }

    func testCornerRadiusAppliesToEveryChromeLayer() {
        let panel = panel(.veil) { $0.cornerRadius = 20 }
        XCTAssertEqual(panel.radius, 20)
        XCTAssertEqual(panel.layer?.cornerRadius, 20)
        XCTAssertEqual(panel.content.layer?.cornerRadius, 20)
        XCTAssertEqual(borderedLayers(panel).map(\.cornerRadius).sorted(), [20, 20.5])
    }

    func testRimAndShadowAreOptional() {
        let panel = panel(.blur) { $0.rim = false; $0.shadow = nil }
        XCTAssertTrue(borderedLayers(panel).isEmpty)
        XCTAssertTrue(shadowLayers(panel).isEmpty)
    }

    func testVeilRasterisationCanBeDisabled() {
        XCTAssertEqual(panel(.veil).layer?.shouldRasterize, true)
        XCTAssertEqual(panel(.veil) { $0.rasterizesVeil = false }.layer?.shouldRasterize, false)
    }

    func testBodyRectCollapsesMaterialFillAndContent() throws {
        let panel = panel(.blur)
        let material = try XCTUnwrap(panel.materialView)
        let bar = NSRect(x: 10, y: 5, width: 180, height: 40)
        panel.bodyRect = bar
        XCTAssertEqual(material.frame, bar)
        XCTAssertEqual(panel.content.frame, bar)
        panel.frame = NSRect(x: 0, y: 0, width: 220, height: 120)
        XCTAssertEqual(material.frame, bar)
        XCTAssertEqual(panel.content.frame, bar)
        panel.bodyRect = nil
        XCTAssertEqual(material.frame, panel.bounds)
        XCTAssertEqual(panel.content.frame, panel.bounds)
    }

    func testGlassHostedContentStaysInPanelCoordinatesWhenTheBackdropMoves() throws {
        try XCTSkipUnless(LoomMenuPanel.supportsGlass)
        let panel = panel(.glass)
        let body = NSRect(x: 20, y: 12, width: 150, height: 60)
        panel.bodyRect = body
        for backdrop in [NSRect(x: 5, y: 7, width: 180, height: 85), body, nil] {
            panel.backdropRect = backdrop
            panel.layoutSubtreeIfNeeded()
            XCTAssertEqual(panel.content.convert(panel.content.bounds, to: panel), body)
            let material = try XCTUnwrap(panel.materialView)
            XCTAssertEqual(material.convert(material.bounds, to: panel), backdrop ?? body)
        }
    }

    func testGlassDismissalRestoresThePreviousMainOrTheEligibleKeyWindow() {
        final class MainWindow: NSWindow {
            var restorations = 0
            override func makeMain() { restorations += 1 }
        }
        let rect = NSRect(x: 200, y: 200, width: 150, height: 90)
        let previous = MainWindow(contentRect: rect, styleMask: .titled, backing: .buffered, defer: false)
        let key = MainWindow(contentRect: rect, styleMask: .titled, backing: .buffered, defer: false)
        let modal = NSPanel(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        modal.orderFront(nil)
        XCTAssertFalse(modal.canBecomeMain)
        func showMenu() -> LoomMenuWindow {
            let menu = LoomMenuWindow(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            menu.show(asMain: true, currentMain: previous)
            return menu
        }
        previous.orderFront(nil)
        key.orderFront(nil)
        defer {
            modal.orderOut(nil)
            previous.orderOut(nil)
            key.orderOut(nil)
        }
        let overModal = showMenu()
        previous.restorations = 0
        key.restorations = 0
        overModal.finishDismissal(active: true, currentMain: overModal, key: modal)
        XCTAssertFalse(overModal.isVisible)
        XCTAssertEqual(previous.restorations, 1)

        let replaced = showMenu()
        replaced.finishDismissal(active: true, currentMain: key, key: key)
        XCTAssertEqual(previous.restorations, 1)
        XCTAssertEqual(key.restorations, 0)

        let overClosingWindow = showMenu()
        previous.orderOut(nil)
        overClosingWindow.finishDismissal(active: true, currentMain: nil, key: key)
        XCTAssertFalse(overClosingWindow.isVisible)
        XCTAssertEqual(key.restorations, 1)
    }

    func testVeilHasNoMaterialView() {
        XCTAssertNil(panel(.veil).materialView)
    }

    func testGlassKeepsContentAsSiblingWhenNotHosted() throws {
        try XCTSkipUnless(LoomMenuPanel.supportsGlass)
        let hosted = panel(.glass)
        XCTAssertEqual(hosted.backdrop, .glass)
        XCTAssertFalse(hosted.content.superview === hosted)
        let sibling = panel(.glass) { $0.glassHostsContent = false }
        XCTAssertEqual(sibling.backdrop, .glass)
        XCTAssertTrue(sibling.content.superview === sibling)
        XCTAssertEqual(sibling.content.layer?.masksToBounds, true)
    }
}
