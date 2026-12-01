import Foundation

public struct LoomFuzzGrammar {
    var rng: LoomFuzzRng
    let slots = ["a", "b", "s", "l", "r", "on"]
    let locals = ["item", "i"]
    var inLoop = 0

    public init(rng: LoomFuzzRng) {
        self.rng = rng
    }

    public mutating func program() -> String {
        var out = ""
        if rng.chance(30) { out += "import format\n" }
        if rng.chance(40) { out += "title \"Fuzz\"\n" }
        out += "state a = \(number())\n"
        out += "state b = \(rng.chance(50) ? "true" : number())\n"
        out += "state s = \(stringLiteral())\n"
        out += "state l = [\((0..<rng.below(5)).map { _ in "[\"id\": \(rng.below(9)), \"title\": \(stringLiteral())]" }.joined(separator: ", "))]\n"
        out += "state r = [\"x\": \(number()), \"title\": \(stringLiteral())]\n"
        out += "state on = false\n"
        if rng.chance(50) {
            out += "component Cell(t, v = 0) { HStack { Text(t); Spacer(); Text(\"\\(v)\")\(modifiers(1)) }\(modifiers(2)) }\n"
        }
        for _ in 0..<rng.below(3) {
            out += "on \(rng.pick(["tap", "done", "picked"]))(p) { \(actions(2)) }\n"
        }
        out += view(4)
        return out
    }

    mutating func number() -> String {
        rng.pick(["0", "1", "-1", "2.5", "1000000", "0.0001", "999999999999", "-999999999999", "\(rng.below(500))", "12", "0.5"])
    }

    mutating func stringLiteral() -> String {
        rng.pick(["\"\"", "\"x\"", "\"Hello\"", "\"#ff0000\"", "\"**b** [l](x)\"", "\"%@ {0}\"", "\"\u{1F600}\"", "\"\\(a)\"", "\"a\\nb\"", "\"\(String(repeating: "w", count: rng.below(80)))\""])
    }

    mutating func atom() -> String {
        var options = slots + [number(), stringLiteral(), "true", "false", "nil", "[1, 2, 3]", "[\"k\": 1]", "range(\(rng.below(40)))", "l[0].title", "r.x", "s.count"]
        if inLoop > 0 { options += locals + ["item.title", "item.id"] }
        return rng.pick(options)
    }

    mutating func expr(_ depth: Int) -> String {
        guard depth > 0, rng.chance(70) else { return atom() }
        switch rng.below(9) {
        case 0, 1: return "(\(expr(depth - 1)) \(rng.pick(["+", "-", "*", "/", "%", "==", "!=", "<", ">=", "&&", "||", "??"])) \(expr(depth - 1)))"
        case 2: return "\(rng.pick(["!", "-"]))\(expr(depth - 1))"
        case 3: return "(\(expr(depth - 1)) ? \(expr(depth - 1)) : \(expr(depth - 1)))"
        case 4: return "\(rng.pick(["count", "str", "upper", "lower", "abs", "round", "floor", "ceil", "first", "last", "sum", "sort", "reverse", "keys", "trim", "isEmpty", "hex", "compact", "utf16", "range"]))(\(expr(depth - 1)))"
        case 5: return "\(rng.pick(["min", "max", "fixed", "contains", "join", "plural", "l10n", "slice"]))(\(expr(depth - 1)), \(expr(depth - 1)))"
        case 6: return "[\(expr(depth - 1)), \(expr(depth - 1))]"
        case 7: return "\(expr(depth - 1))[\(expr(depth - 1))]"
        default: return "\"\\(\(expr(depth - 1))) and \\(\(expr(depth - 1)))\""
        }
    }

    mutating func action(_ depth: Int) -> String {
        switch rng.below(depth > 0 ? 11 : 8) {
        case 0: return "a = \(expr(2))"
        case 1: return "a += \(expr(1))"
        case 2: return "on.toggle()"
        case 3: return "l.append([\"id\": \(expr(1)), \"title\": \(expr(1))])"
        case 4: return "l.remove(at: \(expr(1)))"
        case 5: return "l[\(expr(1))].title = \(expr(1))"
        case 6: return "s = \(expr(2))"
        case 7: return "emit(\"e\", \(expr(1)))"
        case 8: return "withAnimation { \(actions(depth - 1)) }"
        case 9: return "if \(expr(1)) { \(actions(depth - 1)) } else { \(actions(depth - 1)) }"
        default: return "r = [\"x\": \(expr(1)), \"title\": \(expr(1))]"
        }
    }

    mutating func actions(_ depth: Int) -> String {
        (0..<(1 + rng.below(3))).map { _ in action(depth) }.joined(separator: "; ")
    }

    mutating func modifier() -> String {
        let e = expr(1)
        switch rng.below(34) {
        case 0: return ".padding(\(e))"
        case 1: return ".padding(h: \(e), v: \(expr(1)))"
        case 2: return ".frame(width: \(e), height: \(expr(1)))"
        case 3: return ".frame(maxWidth: \"infinity\", minHeight: \(e))"
        case 4: return ".opacity(\(e))"
        case 5: return ".background(\(rng.pick([".accent", ".card", "\"#ff0000\"", "\"#zz\"", ".nope"])))"
        case 6: return ".color(\(rng.pick([".secondary", ".red", "\"#00ff0080\""])))"
        case 7: return ".cornerRadius(\(e))"
        case 8: return ".offset(x: \(e), y: \(expr(1)))"
        case 9: return ".scale(\(e))"
        case 10: return ".rotation(\(e))"
        case 11: return ".animation(\(rng.pick(["\(e)", ".spring", ".bouncy", "spring: \(e), bounce: 0.3"])))"
        case 12: return ".keyframes(opacity: [0, 1], scale: [1, \(e)], duration: \(expr(1)), repeat: \(rng.pick(["true", "3", "\(e)"])), autoreverse: true)"
        case 13: return ".blur(\(e))"
        case 14: return ".shadow(\(e))"
        case 15: return ".rotation3D(\(e), axis: \(rng.pick(["\"x\"", "\"y\"", "\"q\""])), perspective: \(expr(1)))"
        case 16: return ".mask(\(rng.pick(["\"circle\"", "\"capsule\"", "image: \"checkmark\"", "\"\""])))"
        case 17: return ".hidden(\(e))"
        case 18: return ".disabled(\(e))"
        case 19: return ".lineLimit(\(e))"
        case 20: return ".font(size: \(e), weight: .medium)"
        case 21: return ".markdown()"
        case 22: return ".selectable()"
        case 23: return ".transition(\(rng.pick([".fade", ".pop", ".slide"])))"
        case 24: return ".grow(\(e))"
        case 25: return ".aspect(\(e))"
        case 26: return ".gradient(colors: [\"accent\", \"purple\"], angle: \(e), stops: [0, \(expr(1))])"
        case 27: return ".border(.separator, \(e))"
        case 28: return ".onTap { \(actions(1)) }"
        case 29: return ".onDrag { a = dx }"
        case 30: return ".matchedGeometry(\"m\")"
        case 31: return ".justify(.spaceBetween)"
        case 32: return ".accessibility(\(stringLiteral()), role: \"button\")"
        default: return ".id(\"v\")"
        }
    }

    mutating func modifiers(_ max: Int) -> String {
        (0..<rng.below(max + 1)).map { _ in modifier() }.joined()
    }

    mutating func children(_ depth: Int) -> String {
        (0..<(1 + rng.below(4))).map { _ in view(depth - 1) }.joined(separator: "\n")
    }

    mutating func view(_ depth: Int) -> String {
        guard depth > 0 else { return leaf() + modifiers(2) }
        switch rng.below(12) {
        case 0, 1: return "\(rng.pick(["VStack", "HStack", "ZStack"]))(spacing: \(expr(1))) {\n\(children(depth))\n}" + modifiers(3)
        case 2: return "ScrollView {\n\(rng.chance(50) ? "List" : "VStack") {\n\(loop(depth))\n}\n}" + modifiers(1)
        case 3: return "Grid(columns: \(expr(1))) {\n\(children(depth))\n}"
        case 4: return "Wrap(spacing: \(expr(1))) {\n\(children(depth))\n}"
        case 5: return "Group {\n\(children(depth))\n}"
        case 6: return "if \(expr(2)) {\n\(view(depth - 1))\n} else {\n\(view(depth - 1))\n}"
        case 7: return loop(depth)
        case 8: return "Button(\(stringLiteral())) { \(actions(2)) }" + modifiers(2)
        default: return leaf() + modifiers(3)
        }
    }

    mutating func loop(_ depth: Int) -> String {
        inLoop += 1
        defer { inLoop -= 1 }
        let source = rng.pick(["l", "range(\(expr(1)))", "range(\(rng.below(60)))", "[1, 2, 3]", "s", "r"])
        return "for item, i in \(source)\(rng.chance(50) ? " key item" : "") {\n\(view(depth - 1))\n}"
    }

    mutating func leaf() -> String {
        switch rng.below(16) {
        case 0, 1, 2: return "Text(\(rng.chance(50) ? stringLiteral() : "\"\\(\(expr(2)))\""))"
        case 3: return "Image(\(rng.pick(["\"checkmark\"", "\"chevron.right\"", "\"../x\"", "\"\"", "\"nope\""])))"
        case 4: return "Spacer()"
        case 5: return "Divider()"
        case 6: return "Rect()"
        case 7: return "Circle()"
        case 8: return "Path(\(rng.pick(["\"M0 0 L10 0 L5 8 Z\"", "\"M0 0 C 1e9 1e9 3 3 4 4\"", "\"Q\"", "\"\""])))"
        case 9: return "Toggle(isOn: $on)"
        case 10: return "Slider(value: $a, min: \(expr(1)), max: \(expr(1)))"
        case 11: return "StepSlider(value: \(expr(1)), steps: [\"a\", \"b\"], markers: [\(expr(1)), \(expr(1))])"
        case 12: return "Progress(\(expr(1)))"
        case 13: return "Spinner()"
        case 14: return "TextField(\(stringLiteral()), text: $s)"
        default: return rng.chance(50) ? "Cell(t: \(expr(1)), v: \(expr(1)))" : "Media(\"lottie:x\")"
        }
    }
}
