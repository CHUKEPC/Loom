import Foundation

public struct LoomDocSection: Equatable {
    public var id: String
    public var title: String
    public var kind: String
    public var names: String
    public var keywords: String
    public var text: String
    public var prior: Double

    public init(id: String, title: String, kind: String, names: String = "", keywords: String = "", text: String, prior: Double = 1) {
        self.id = id
        self.title = title
        self.kind = kind
        self.names = names
        self.keywords = keywords
        self.text = text
        self.prior = prior
    }
}

public enum LoomDocText {
    public static let stopWords: Set<String> = [
        "a", "an", "the", "of", "to", "in", "on", "for", "with", "my", "me", "it", "its", "this", "that", "these", "those",
        "and", "or", "is", "are", "be", "was", "please", "can", "could", "would", "should", "from", "by", "at", "about", "into",
        "what", "who", "how", "when", "where", "which", "why", "let", "just", "also", "there", "them", "their", "any", "so",
        "do", "does", "here", "you", "your", "i", "we", "our", "want", "need", "use", "using", "way", "if", "as", "than", "then",
        "show", "make", "give", "has", "have", "had", "some", "someone"
    ]

    public static let related: [String: [String]] = [
        "latest": ["recent"], "last": ["recent"], "newest": ["recent"],
        "picture": ["image", "photo"], "pic": ["image", "photo"], "icon": ["image"], "avatar": ["image", "photo"],
        "statistic": ["stats"], "analytic": ["stats", "analytics"],
        "admin": ["member"], "moderator": ["member"],
        "online": ["presence"], "offline": ["presence"],
        "ping": ["notify"], "alert": ["notify"], "notice": ["notify"], "notification": ["notify"],
        "texted": ["message"], "wrote": ["message"], "write": ["message"],
        "tldr": ["summarize"], "digest": ["summarize"], "recap": ["summarize"],
        "darker": ["dark", "night", "theme"], "dark": ["night", "theme"],
        "delete": ["remove"], "silence": ["mute"], "quiet": ["mute"],
        "remind": ["schedule"], "reminder": ["schedule"], "daily": ["every"], "hourly": ["every"], "morning": ["every"],
        "beside": ["side"], "dock": ["side"], "today": ["day"], "yesterday": ["day"],
        "across": ["everywhere"], "global": ["everywhere"], "smart": ["ranked"], "relevant": ["ranked"], "most": ["top"],
        "size": ["frame", "width", "height"], "colour": ["color"], "color": ["colour"], "grey": ["gray"], "gray": ["grey"],
        "plugin": ["addon"], "addon": ["plugin"], "header": ["title"], "button": ["action"], "more": ["page", "earlier"],
        "first": ["fps", "pointer"], "mouse": ["pointer"], "cursor": ["pointer"], "memory": ["budget", "limit"],
        "animate": ["animation", "transition"], "row": ["list", "cell"], "spacing": ["padding", "gap"],
        "notify": ["notification"], "unread": ["unseen"], "unseen": ["unread"], "fetch": ["get", "network"],
        "website": ["network", "url", "http"], "web": ["network", "http"], "persist": ["store"], "remember": ["store"],
        "popup": ["modal", "sheet"], "dialog": ["modal", "confirmation", "sheet"], "toast": ["notice"], "shortcut": ["key"]
    ]

    public static func words(_ text: String) -> [String] {
        tokens(text).map(\.stem)
    }

    public static func tokens(_ text: String) -> [(raw: String, stem: String)] {
        var out: [(raw: String, stem: String)] = []
        var current: [UInt8] = []
        var chain: [UInt8] = []
        var parts = 0
        var previousLower = false
        func emit(_ bytes: [UInt8]) {
            if bytes.count >= 2, let word = String(bytes: bytes, encoding: .utf8) { out.append((word, stem(word))) }
        }
        func close(_ separator: UInt8) {
            if current.isEmpty {
                chain.removeAll()
                parts = 0
                return
            }
            emit(current)
            if parts > 0 {
                chain.append(contentsOf: current)
                parts += 1
                emit(chain)
            } else {
                chain = current
                parts = 1
            }
            if separator != 45 {
                chain.removeAll()
                parts = 0
            }
            current.removeAll(keepingCapacity: true)
        }
        for byte in text.utf8 {
            let upper = byte >= 65 && byte <= 90
            let lower = byte >= 97 && byte <= 122
            let digit = byte >= 48 && byte <= 57
            if upper || lower || digit || byte >= 0x80 {
                if upper && previousLower {
                    emit(current)
                    current.removeAll(keepingCapacity: true)
                    chain.removeAll()
                    parts = 0
                }
                current.append(upper ? byte + 32 : byte)
                previousLower = lower || digit
            } else {
                close(byte)
                previousLower = false
            }
        }
        close(0)
        return out
    }

    public static func stem(_ word: String) -> String {
        guard word.utf8.count > 3, word.utf8.allSatisfy({ $0 < 0x80 }) else { return word }
        var result = word
        if result.count > 4, result.hasSuffix("ies") {
            result = String(result.dropLast(3)) + "y"
        } else if result.count > 5, result.hasSuffix("ing") {
            result = String(result.dropLast(3))
        } else if result.count > 5, result.hasSuffix("ed") {
            result = String(result.dropLast(2))
        } else if result.count > 4, ["ches", "shes", "sses", "xes"].contains(where: { result.hasSuffix($0) }) {
            result = String(result.dropLast(2))
        } else if result.count > 3, result.hasSuffix("s"), !result.hasSuffix("ss"), !result.hasSuffix("us") {
            result = String(result.dropLast())
        }
        if result.count > 3, let last = result.last, result.dropLast().last == last, !"aeiouls".contains(last) {
            result = String(result.dropLast())
        }
        return result
    }

    public struct QueryTerm: Equatable {
        public let text: String
        public let weight: Double
        public let phrase: Bool
    }

    public static func queryTerms(_ query: String) -> [QueryTerm] {
        var terms: [QueryTerm] = []
        func add(_ text: String, _ weight: Double, _ phrase: Bool) {
            if let index = terms.firstIndex(where: { $0.text == text }) {
                if terms[index].weight < weight { terms[index] = QueryTerm(text: text, weight: weight, phrase: phrase) }
                return
            }
            terms.append(QueryTerm(text: text, weight: weight, phrase: phrase))
        }
        for token in query.split(whereSeparator: { !($0.isLetter || $0.isNumber) }) {
            let lowered = token.lowercased()
            guard lowered.count >= 2, lowered.first?.isNumber != true else { continue }
            for word in words(String(token)) {
                if stopWords.contains(word) || stopWords.contains(lowered) {
                    add(word, 0.2, false)
                } else {
                    add(word, 1, true)
                }
            }
        }
        for term in terms where term.phrase {
            for word in related[term.text] ?? [] { add(stem(word), 0.6, false) }
        }
        return terms
    }

    public static func symbols(_ query: String) -> [String] {
        query.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\n" }).compactMap { piece in
            var name = piece.trimmingCharacters(in: CharacterSet(charactersIn: "`'\"()[]{}:;?!"))
            if name.hasPrefix(".") { name.removeFirst() }
            if let paren = name.firstIndex(of: "(") { name = String(name[..<paren]) }
            return name.count >= 2 ? name.lowercased() : nil
        }
    }

    static func distance(_ a: [UInt8], _ b: [UInt8], limit: Int) -> Int {
        if abs(a.count - b.count) > limit { return limit + 1 }
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            var rowBest = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                rowBest = min(rowBest, current[j])
            }
            if rowBest > limit { return limit + 1 }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    public static func excerpt(_ text: String, matching terms: Set<String>, width: Int = 180) -> String {
        var best = ""
        var bestScore = -1
        var fence = false
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("```") { fence.toggle(); continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), !trimmed.hasPrefix("|---") else { continue }
            let found = Set(words(trimmed)).intersection(terms).count * 2 - (fence ? 1 : 0)
            if found > bestScore {
                bestScore = found
                best = trimmed
            }
        }
        guard best.count > width else { return best }
        let lowered = best.lowercased()
        var anchor = 0
        for term in terms.sorted() {
            if let range = lowered.range(of: term) {
                anchor = lowered.distance(from: lowered.startIndex, to: range.lowerBound)
                break
            }
        }
        let start = max(0, min(anchor - width / 3, best.count - width))
        let from = best.index(best.startIndex, offsetBy: start)
        let to = best.index(from, offsetBy: width)
        return (start > 0 ? "…" : "") + best[from..<to] + "…"
    }
}

public final class LoomDocIndex {
    public struct Hit {
        public let section: LoomDocSection
        public let score: Double
        public let parts: [Double]
        public let matched: Set<String>
    }

    struct Posting {
        let section: Int32
        let weight: Float
    }

    public let sections: [LoomDocSection]
    let positions: [String: Int]
    let postings: [String: [Posting]]
    let inverse: [String: Double]
    let vocabulary: [String: [[UInt8]]]
    let surface: [String: [([UInt8], String)]]
    let heads: [[String]]
    let symbols: [Set<String>]

    public init(_ input: [LoomDocSection]) {
        var unique: [LoomDocSection] = []
        var positions: [String: Int] = [:]
        for section in input where positions[section.id] == nil {
            positions[section.id] = unique.count
            unique.append(section)
        }
        var bodies: [[String: Int]] = []
        var lengths: [Double] = []
        var heads: [[String]] = []
        var symbols: [Set<String>] = []
        var fields: [(names: Set<String>, title: Set<String>, keywords: Set<String>)] = []
        var forms: [String: String] = [:]
        for section in unique {
            var counts: [String: Int] = [:]
            let tokens = LoomDocText.tokens(section.text)
            let body = tokens.map(\.stem)
            for word in body { counts[word, default: 0] += 1 }
            for token in tokens where token.raw.utf8.count >= 5 && token.raw != token.stem { forms[token.raw] = token.stem }
            bodies.append(counts)
            lengths.append(Double(max(8, body.count)))
            let names = LoomDocText.words(section.names + " " + section.id)
            let title = LoomDocText.words(section.title)
            heads.append(names + title)
            fields.append((Set(names), Set(title), Set(LoomDocText.words(section.keywords))))
            var exact = Set(LoomDocText.symbols(section.names))
            exact.insert(section.id.lowercased())
            if let leaf = section.id.split(separator: "/").last { exact.insert(leaf.lowercased()) }
            symbols.append(exact)
        }
        let average = lengths.reduce(0, +) / Double(max(1, lengths.count))
        var postings: [String: [Posting]] = [:]
        for index in unique.indices {
            let norm = 1.2 * (0.25 + 0.75 * lengths[index] / max(1, average))
            var terms = Set(bodies[index].keys)
            terms.formUnion(fields[index].names)
            terms.formUnion(fields[index].title)
            terms.formUnion(fields[index].keywords)
            for term in terms {
                let tf = Double(bodies[index][term] ?? 0)
                var weight = tf * 2.2 / (tf + norm)
                if fields[index].names.contains(term) { weight += 2.4 }
                if fields[index].title.contains(term) { weight += 1.6 }
                if fields[index].keywords.contains(term) { weight += 1.3 }
                postings[term, default: []].append(Posting(section: Int32(index), weight: Float(weight)))
            }
        }
        let total = Double(unique.count)
        var inverse: [String: Double] = [:]
        var vocabulary: [String: [[UInt8]]] = [:]
        for (term, list) in postings {
            let count = Double(list.count)
            inverse[term] = log(1 + (total - count + 0.5) / (count + 0.5))
            if let first = term.first { vocabulary[String(first), default: []].append(Array(term.utf8)) }
        }
        self.sections = unique
        self.positions = positions
        self.postings = postings
        self.inverse = inverse
        var surface: [String: [([UInt8], String)]] = [:]
        for (raw, stem) in forms where postings[stem] != nil {
            if let first = raw.first { surface[String(first), default: []].append((Array(raw.utf8), stem)) }
        }
        self.vocabulary = vocabulary
        self.surface = surface
        self.heads = heads
        self.symbols = symbols
    }

    public func section(_ id: String) -> LoomDocSection? {
        if let position = positions[id] { return sections[position] }
        guard let match = positions.first(where: { $0.key.caseInsensitiveCompare(id) == .orderedSame }) else { return nil }
        return sections[match.value]
    }

    func expansions(_ term: String) -> [(String, Double)] {
        var out: [(String, Double)] = []
        if postings[term] != nil { out.append((term, 1)) }
        guard let first = term.first, let candidates = vocabulary[String(first)] else { return out }
        let bytes = Array(term.utf8)
        let typoLimit = bytes.count >= 8 ? 2 : 1
        for candidate in candidates where candidate != bytes {
            if bytes.count >= 4, candidate.count > bytes.count, candidate.starts(with: bytes) {
                out.append((String(decoding: candidate, as: UTF8.self), candidate.count - bytes.count <= 3 ? 0.85 : 0.55))
            } else if candidate.count >= 4, bytes.count > candidate.count, bytes.count - candidate.count <= 3, bytes.starts(with: candidate) {
                out.append((String(decoding: candidate, as: UTF8.self), 0.7))
            } else if out.isEmpty || out.count < 3, bytes.count >= 5, abs(candidate.count - bytes.count) <= typoLimit,
                      LoomDocText.distance(bytes, candidate, limit: typoLimit) <= typoLimit {
                out.append((String(decoding: candidate, as: UTF8.self), 0.6))
            }
        }
        if postings[term] == nil, bytes.count >= 5, let forms = surface[String(first)] {
            var seen = Set(out.map(\.0))
            for (raw, stem) in forms where abs(raw.count - bytes.count) <= typoLimit && !seen.contains(stem) {
                if LoomDocText.distance(bytes, raw, limit: typoLimit) <= typoLimit {
                    out.append((stem, 0.6))
                    seen.insert(stem)
                }
            }
        }
        if out.count > 24 { out = Array(out.sorted { $0.1 > $1.1 }.prefix(24)) }
        return out
    }

    public func rank(_ query: String, kinds: Set<String>? = nil, limit: Int = 10) -> [Hit] {
        let terms = LoomDocText.queryTerms(query)
        let wanted = Set(LoomDocText.symbols(query))
        var parts: [Int: [Double]] = [:]
        var matched: [Int: Set<String>] = [:]
        for (termIndex, term) in terms.enumerated() {
            for (word, closeness) in expansions(term.text) {
                guard let list = postings[word] else { continue }
                let factor = closeness * term.weight * (inverse[word] ?? 1)
                for posting in list {
                    let index = Int(posting.section)
                    if let kinds, !kinds.contains(sections[index].kind) { continue }
                    let value = factor * Double(posting.weight)
                    var row = parts[index] ?? [Double](repeating: 0, count: terms.count)
                    if value > row[termIndex] {
                        row[termIndex] = value
                        parts[index] = row
                    }
                    matched[index, default: []].insert(word)
                }
            }
        }
        let phraseCount = max(1, terms.filter(\.phrase).count)
        var hits: [Hit] = []
        hits.reserveCapacity(parts.count)
        for (index, row) in parts {
            let sum = row.reduce(0, +)
            guard sum > 0 else { continue }
            var covered = 0
            for (termIndex, term) in terms.enumerated() where term.phrase && row[termIndex] > 0 { covered += 1 }
            var score = sum * (0.35 + 0.65 * Double(covered) / Double(phraseCount))
            score += phraseBonus(index, terms, row)
            if !wanted.isDisjoint(with: symbols[index]) { score = score * 1.6 + 4 }
            hits.append(Hit(section: sections[index], score: score * sections[index].prior, parts: row, matched: matched[index] ?? []))
        }
        hits.sort { $0.score == $1.score ? $0.section.id < $1.section.id : $0.score > $1.score }
        return Array(hits.prefix(limit))
    }

    func phraseBonus(_ index: Int, _ terms: [LoomDocText.QueryTerm], _ row: [Double]) -> Double {
        let used = terms.indices.filter { terms[$0].phrase && row[$0] > 0 }
        guard used.count >= 2 else { return 0 }
        let head = heads[index]
        guard head.count >= 2 else { return 0 }
        var bonus = 0.0
        for (first, second) in zip(used, used.dropFirst()) {
            let a = terms[first].text
            let b = terms[second].text
            for (x, y) in zip(head, head.dropFirst()) where (x.hasPrefix(a) && y.hasPrefix(b)) || (x.hasPrefix(b) && y.hasPrefix(a)) {
                bonus += 0.5 * (row[first] + row[second])
                break
            }
        }
        return bonus
    }

    public static func size(_ bytes: Int) -> String {
        bytes < 1024 ? "\(bytes) B" : String(format: "%.1f KB", Double(bytes) / 1024)
    }

    public func search(_ query: String, kinds: Set<String>? = nil, budget: Int = 6000, maxHits: Int = 8, read: (String) -> String) -> String? {
        let hits = rank(query, kinds: kinds, limit: maxHits)
        guard let best = hits.first else { return nil }
        let strong = hits.filter { $0.score >= best.score * 0.2 }
        var lines = ["\(strong.count) section\(strong.count == 1 ? "" : "s") for \"\(query)\", best first. Read one with \(read("<id>")); a long one continues with part 2, 3, …", ""]
        for (offset, hit) in strong.enumerated() {
            let bytes = hit.section.text.utf8.count
            lines.append("\(offset + 1). \(hit.section.id) · \(hit.section.title) · \(Self.size(bytes))")
            let excerpt = LoomDocText.excerpt(hit.section.text, matching: hit.matched)
            if !excerpt.isEmpty { lines.append("   " + excerpt) }
        }
        var out = lines.joined(separator: "\n")
        var shown = 0
        for hit in strong.prefix(2) {
            let remaining = budget - out.utf8.count - 80
            let text = hit.section.text
            if text.utf8.count <= remaining {
                out += "\n\n--- \(hit.section.id)\n" + text
                shown += 1
            } else if shown == 0, remaining > 1200 {
                out += "\n\n--- \(hit.section.id) (first part)\n" + LoomDocIndex.clip(text, remaining) + "\n… continues: \(read(hit.section.id))"
                shown += 1
            }
        }
        return out
    }

    public static func clip(_ text: String, _ limit: Int) -> String {
        guard text.utf8.count > limit else { return text }
        var used = 0
        var lines: [Substring] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            used += line.utf8.count + 1
            if used > limit { break }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    public static func pages(_ text: String, limit: Int) -> [String] {
        var pages: [String] = []
        var current: [Substring] = []
        var used = 0
        var fence = false
        var fenceOpener = ""
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let size = line.utf8.count + 1
            if used + size > limit, !current.isEmpty {
                if fence { current.append("```") }
                pages.append(current.joined(separator: "\n"))
                current = fence ? [Substring(fenceOpener)] : []
                used = current.first.map { $0.utf8.count + 1 } ?? 0
            }
            if line.hasPrefix("```") {
                fence.toggle()
                fenceOpener = String(line)
            }
            current.append(line.utf8.count > limit ? Substring(String(line.prefix(limit / 2)) + "…") : line)
            used += min(size, limit / 2)
        }
        if !current.isEmpty { pages.append(current.joined(separator: "\n")) }
        return pages.isEmpty ? [""] : pages
    }

    public func read(_ id: String, part: Int = 1, limit: Int = 8000, read: (String, Int) -> String) -> String? {
        guard let section = section(id) else { return nil }
        return Self.page(section.text, id: section.id, title: section.title, part: part, limit: limit, read: read)
    }

    public static func page(_ text: String, id: String, title: String, part: Int, limit: Int, read: (String, Int) -> String) -> String {
        let all = pages(text, limit: max(1000, limit - 300))
        let index = min(max(1, part), all.count)
        var header = "\(id) · \(title)"
        if all.count > 1 { header += " · part \(index) of \(all.count)" }
        var out = header + "\n\n" + all[index - 1]
        if index < all.count { out += "\n\n… next: \(read(id, index + 1))" }
        return out
    }

    public static func contents(_ markdown: String, title: String, part: Int, limit: Int, read: (Int) -> String) -> String {
        guard markdown.utf8.count > limit else { return markdown }
        var toc: [String] = []
        var fence = false
        for line in markdown.components(separatedBy: "\n") {
            if line.hasPrefix("```") { fence.toggle() }
            guard !fence, let level = LoomDocs.headingLevel(line), level >= 2, level <= 3 else { continue }
            toc.append(String(repeating: "  ", count: level - 2) + "- " + line.dropFirst(level + 1))
        }
        var tocText = toc.joined(separator: "\n")
        if tocText.utf8.count > limit / 4 { tocText = clip(tocText, limit / 4) + "\n  …" }
        let all = pages(markdown, limit: max(1000, limit - tocText.utf8.count - 400))
        let index = min(max(1, part), all.count)
        var out = "\(title): part \(index) of \(all.count) (\(size(markdown.utf8.count)) in all)"
        if !tocText.isEmpty { out += "\n\nContents:\n" + tocText }
        out += "\n\n" + all[index - 1]
        if index < all.count { out += "\n\n… next part: \(read(index + 1))" }
        return out
    }
}
