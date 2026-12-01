import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

public struct EditorPaletteEntry: Equatable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let icon: String
    public let shortcut: String
    public let keywords: String

    public init(id: String, title: String, subtitle: String = "", icon: String = "command", shortcut: String = "", keywords: String = "") {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.shortcut = shortcut
        self.keywords = keywords
    }
}

final class EditorPalettePanel: NSObject, NSTextFieldDelegate {
    private let panel: NSPanel
    private let effect = NSVisualEffectView()
    private let searchIcon = NSImageView()
    private let searchField = NSTextField()
    private let hintBadge = NSTextField(labelWithString: "ESC")
    private let divider = NSView()
    private let listHost: LoomChromeHostView
    private var allEntries: [EditorPaletteEntry] = []
    private(set) var filtered: [EditorPaletteEntry] = []
    private(set) var selectedIndex = 0
    private var onPick: ((EditorPaletteEntry) -> Void)?
    private var clickMonitor: Any?

    var isVisible: Bool { panel.isVisible }
    var query: String { searchField.stringValue }

    override init() {
        panel = PaletteWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 390), styleMask: [.borderless], backing: .buffered, defer: true)
        listHost = LoomChromeHostView(source: EditorChromeDocuments.paletteList, frame: NSRect(x: 0, y: 0, width: 540, height: 340))
        super.init()
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = true

        if #available(macOS 10.14, *) {
            effect.material = .hudWindow
        } else {
            effect.material = .dark
        }
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.loomSeparator.withAlphaComponent(0.75).cgColor

        if let sym = EditorDesign.symbolImage("magnifyingglass", pointSize: 14, weight: .medium) {
            searchIcon.image = sym
            if #available(macOS 10.14, *) { searchIcon.contentTintColor = .secondaryLabelColor }
        }
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = NSFont.systemFont(ofSize: 14, weight: .regular)
        searchField.textColor = .labelColor
        searchField.delegate = self
        searchField.setAccessibilityIdentifier("palette.search")

        hintBadge.font = NSFont.loomMonospaced(ofSize: 9.5, weight: .semibold)
        hintBadge.textColor = .tertiaryLabelColor

        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.loomSeparator.cgColor

        listHost.onEmit = { [weak self] name, args in
            guard let self, name == "pick", let first = args.first else { return }
            let idx: Int?
            if case let .int(v) = first { idx = v }
            else if case let .double(v) = first { idx = Int(v) }
            else { idx = nil }
            if let idx, self.filtered.indices.contains(idx) {
                self.selectedIndex = idx
                self.confirmSelection()
            }
        }

        for v in [searchIcon, searchField, hintBadge, divider, listHost] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(v)
        }
        NSLayoutConstraint.activate([
            searchIcon.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 14),
            searchIcon.topAnchor.constraint(equalTo: effect.topAnchor, constant: 14),
            searchIcon.widthAnchor.constraint(equalToConstant: 16),
            searchIcon.heightAnchor.constraint(equalToConstant: 16),
            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 8),
            searchField.centerYAnchor.constraint(equalTo: searchIcon.centerYAnchor),
            hintBadge.leadingAnchor.constraint(equalTo: searchField.trailingAnchor, constant: 8),
            hintBadge.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -14),
            hintBadge.centerYAnchor.constraint(equalTo: searchIcon.centerYAnchor),
            divider.topAnchor.constraint(equalTo: effect.topAnchor, constant: 44),
            divider.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),
            listHost.topAnchor.constraint(equalTo: divider.bottomAnchor),
            listHost.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            listHost.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            listHost.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        panel.contentView = effect
    }

    deinit {
        hide()
    }

    func show(placeholder: String, emptyTitle: String, entries: [EditorPaletteEntry], parent: NSWindow, onPick: @escaping (EditorPaletteEntry) -> Void) {
        self.allEntries = entries
        self.onPick = onPick
        searchField.placeholderString = placeholder
        searchField.stringValue = ""
        listHost.set("emptyTitle", .string(emptyTitle))
        listHost.set("emptyHint", .string("Type to filter by name, section, or shortcut."))
        panel.appearance = parent.effectiveAppearance
        listHost.appearance = parent.effectiveAppearance
        listHost.updateAppearance()
        applyFilter("")

        let width: CGFloat = min(560, max(420, parent.frame.width * 0.44))
        let height: CGFloat = min(400, max(240, parent.frame.height * 0.52))
        let x = parent.frame.midX - width / 2
        let y = parent.frame.maxY - height - 76
        panel.hidesOnDeactivate = parent.canBecomeKey
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        if panel.parent == nil { parent.addChildWindow(panel, ordered: .above) }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && parent.canBecomeKey {
            panel.alphaValue = 0
            panel.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.orderFront(nil)
        }
        if parent.canBecomeKey { panel.makeFirstResponder(searchField) }
        installDismissMonitor()
    }

    func hide() {
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
        guard panel.isVisible || panel.parent != nil else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    func setQuery(_ text: String) {
        searchField.stringValue = text
        applyFilter(text)
    }

    func move(_ delta: Int) {
        guard !filtered.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + filtered.count) % filtered.count
        syncList()
    }

    @discardableResult
    func confirmSelection() -> EditorPaletteEntry? {
        guard filtered.indices.contains(selectedIndex) else { return nil }
        let entry = filtered[selectedIndex]
        let callback = onPick
        hide()
        callback?(entry)
        return entry
    }

    func controlTextDidChange(_ obj: Notification) {
        applyFilter(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)):
            move(-1)
            return true
        case #selector(NSResponder.moveDown(_:)):
            move(1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            _ = confirmSelection()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            hide()
            return true
        default:
            return false
        }
    }

    private func applyFilter(_ raw: String) {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            filtered = Array(allEntries.prefix(80))
        } else {
            let scored: [(Int, EditorPaletteEntry)] = allEntries.compactMap { entry in
                let score = Self.matchScore(query: q, entry: entry)
                return score > 0 ? (score, entry) : nil
            }
            filtered = scored.sorted { lhs, rhs in
                if lhs.0 != rhs.0 { return lhs.0 > rhs.0 }
                return lhs.1.title.localizedCaseInsensitiveCompare(rhs.1.title) == .orderedAscending
            }.prefix(80).map(\.1)
        }
        selectedIndex = 0
        syncList()
    }

    private static func matchScore(query: String, entry: EditorPaletteEntry) -> Int {
        let title = entry.title.lowercased()
        let subtitle = entry.subtitle.lowercased()
        let keywords = entry.keywords.lowercased()
        if title == query { return 1000 }
        if title.hasPrefix(query) { return 700 }
        if title.contains(query) { return 500 }
        if subtitle.contains(query) || keywords.contains(query) { return 300 }
        if fuzzyContains(haystack: title + " " + subtitle + " " + keywords, needle: query) { return 120 }
        return 0
    }

    private static func fuzzyContains(haystack: String, needle: String) -> Bool {
        var idx = haystack.startIndex
        for ch in needle {
            guard let found = haystack[idx...].firstIndex(of: ch) else { return false }
            idx = haystack.index(after: found)
        }
        return true
    }

    private func syncList() {
        let items: [Value] = filtered.map { entry in
            .record(LoomRecord([
                "id": .string(entry.id),
                "title": .string(entry.title),
                "subtitle": .string(entry.subtitle),
                "icon": .string(entry.icon),
                "shortcut": .string(entry.shortcut),
            ]))
        }
        listHost.set("items", .list(items))
        listHost.set("selectedIndex", .int(selectedIndex))
        listHost.flush()
    }

    private func installDismissMonitor() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            if event.window !== self.panel {
                self.hide()
            }
            return event
        }
    }
}

private final class PaletteWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
