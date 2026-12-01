import AppKit
import LoomCore

extension LoomView {
    public static func keyName(_ event: NSEvent) -> String? {
        switch event.keyCode {
        case 123: return "left"
        case 124: return "right"
        case 125: return "down"
        case 126: return "up"
        case 53: return "escape"
        case 116: return "pageUp"
        case 121: return "pageDown"
        case 115: return "home"
        case 119: return "end"
        case 36, 76: return "return"
        case 51: return "delete"
        case 117: return "forwardDelete"
        case 49: return "space"
        default: return nil
        }
    }

    public static func keyModifiers(_ flags: NSEvent.ModifierFlags) -> Value {
        var list: [Value] = []
        if flags.contains(.shift) { list.append("shift") }
        if flags.contains(.command) { list.append("cmd") }
        if flags.contains(.option) { list.append("option") }
        if flags.contains(.control) { list.append("ctrl") }
        return .list(list)
    }

    func focusTakesKey(_ name: String) -> Bool {
        guard let e = focused else { return false }
        switch name {
        case "space", "return", "escape": return true
        case "left", "right": return e.kind == .slider
        default: return false
        }
    }
}
