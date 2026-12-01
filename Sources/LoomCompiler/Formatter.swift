import Foundation

public enum LoomFormatter {
    public static func format(_ source: String, indent: String = "    ") -> String {
        let ns = source as NSString
        var depthAt = [Int](repeating: 0, count: ns.length + 1)
        var openers: [Int] = []
        var depth = 0
        var cursor = 0
        let all = LoomSyntax.tokens(source)
        let verbatim = all.filter { $0.kind == .string && ns.substring(with: $0.range).hasPrefix("\"\"\"") }.map { $0.range }
        let tokens = all.filter { $0.kind == .symbol }
        for t in tokens {
            let sym = ns.substring(with: t.range)
            while cursor <= t.range.location && cursor <= ns.length { depthAt[cursor] = depth; cursor += 1 }
            if sym == "{" || sym == "(" || sym == "[" {
                depth += 1
                openers.append(t.range.location)
            } else if sym == "}" || sym == ")" || sym == "]" {
                depth = max(0, depth - 1)
                if !openers.isEmpty { openers.removeLast() }
            }
        }
        while cursor <= ns.length { depthAt[cursor] = depth; cursor += 1 }

        var out: [String] = []
        var location = 0
        let lines = source.components(separatedBy: "\n")
        var blank = 0
        for raw in lines {
            let length = (raw as NSString).length
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            let leading = (raw as NSString).length - (raw.drop { $0 == " " || $0 == "\t" } as Substring).utf16.count
            if verbatim.contains(where: { location > $0.location && location < $0.location + $0.length }) {
                blank = 0
                out.append(raw)
                location += length + 1
                continue
            }
            let firstChar = min(ns.length, location + leading)
            var level = depthAt[firstChar]
            if let c = trimmed.first, c == "}" || c == ")" || c == "]" { level = max(0, level - 1) }
            if trimmed.hasPrefix(".") { level += 1 }
            if trimmed.isEmpty {
                blank += 1
                if blank <= 1 { out.append("") }
            } else {
                blank = 0
                out.append(String(repeating: indent, count: level) + trimmed)
            }
            location += length + 1
        }
        while out.last == "" && out.count > 1 { out.removeLast() }
        return out.joined(separator: "\n") + (source.hasSuffix("\n") ? "\n" : "")
    }
}
