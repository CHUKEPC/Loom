import Foundation

public enum LoomFormatter {
    public static func format(_ source: String, indent: String = "    ") -> String {
        let ns = source as NSString
        let all = LoomSyntax.tokens(source)
        let verbatim = all.compactMap { token -> NSRange? in
            token.kind == .string && ns.substring(with: token.range).hasPrefix("\"\"\"") ? token.range : nil
        }
        var verbatimIndex = 0
        var tokenIndex = 0
        var depth = 0

        var out: [String] = []
        var location = 0
        let lines = source.components(separatedBy: "\n")
        var blank = 0
        for raw in lines {
            let length = (raw as NSString).length
            while verbatimIndex < verbatim.count, NSMaxRange(verbatim[verbatimIndex]) <= location {
                verbatimIndex += 1
            }
            if verbatimIndex < verbatim.count, location > verbatim[verbatimIndex].location {
                blank = 0
                out.append(raw)
                location += length + 1
                continue
            }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            let leading = length - raw.drop { $0 == " " || $0 == "\t" }.utf16.count
            let firstChar = min(ns.length, location + leading)
            while tokenIndex < all.count, all[tokenIndex].range.location < firstChar {
                let token = all[tokenIndex]
                tokenIndex += 1
                guard token.kind == .symbol else { continue }
                switch ns.substring(with: token.range) {
                case "{", "(", "[": depth += 1
                case "}", ")", "]": depth = max(0, depth - 1)
                default: break
                }
            }
            var level = depth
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
