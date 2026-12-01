import AppKit
import LoomCore

enum LoomMultilineField {
    static let minimumHeight: CGFloat = 28
    static let horizontalInset: CGFloat = 8
    static let verticalInset: CGFloat = 6
    static let textPadding: CGFloat = 2

    static func applies(_ e: Element) -> Bool {
        e.kind == .textField && e.style.lineLimit >= 2 && !e.style.secure
    }

    static func lineHeight(_ font: NSFont) -> CGFloat {
        NSLayoutManager().defaultLineHeight(for: font)
    }

    static func lines(_ text: String, font: NSFont, width: CGFloat, limit: Int) -> Int {
        guard !text.isEmpty else { return 1 }
        let line = lineHeight(font)
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: max(1, width), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        var used = manager.usedRect(for: container).height
        if manager.extraLineFragmentTextContainer != nil { used = max(used, manager.extraLineFragmentRect.maxY) }
        let count = Int((used / max(1, line)).rounded())
        return min(max(1, count), max(1, limit))
    }

    static func size(_ e: Element, font: NSFont, maxWidth: CGFloat) -> CGSize {
        let width = maxWidth.isFinite ? maxWidth : 200
        let textWidth = width - 2 * horizontalInset - 2 * textPadding
        let count = lines(e.style.text, font: font, width: textWidth, limit: e.style.lineLimit)
        let height = max(minimumHeight, ceil(CGFloat(count) * lineHeight(font)) + 2 * verticalInset)
        return CGSize(width: width, height: height)
    }

    static func configure(_ field: NSTextField, multiline: Bool) {
        field.cell?.usesSingleLineMode = !multiline
        field.cell?.isScrollable = !multiline
        field.cell?.wraps = multiline
        field.lineBreakMode = multiline ? .byWordWrapping : .byClipping
    }

    static func frame(in rect: CGRect) -> CGRect {
        CGRect(x: rect.minX + horizontalInset, y: rect.minY + verticalInset - 1, width: max(0, rect.width - 2 * horizontalInset), height: max(0, rect.height - 2 * verticalInset + 2))
    }

    static func insertsNewline(_ selector: Selector, modifiers: NSEvent.ModifierFlags) -> Bool {
        if selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) || selector == #selector(NSResponder.insertLineBreak(_:)) { return true }
        return selector == #selector(NSResponder.insertNewline(_:)) && !modifiers.intersection([.shift, .option]).isEmpty
    }
}
