import Foundation

package enum LoomRegex {
    static let patternLimit = 128
    static let inputLimit = 4_096
    static let workLimit = 65_536
    static let maxGroups = 8
    static let maxMatches = 64

    enum Predicate {
        case scalar(UInt32)
        case anyExceptNewline
        case digit(inverted: Bool)
        case word(inverted: Bool)
        case space(inverted: Bool)
        case range(UInt32, UInt32, inverted: Bool)
        case ranges([ClosedRange<UInt32>], inverted: Bool)

        @inline(__always)
        func accepts(_ scalar: UInt32) -> Bool {
            switch self {
            case let .scalar(value):
                return scalar == value
            case .anyExceptNewline:
                return scalar != 10 && scalar != 13
            case let .digit(inverted):
                return (scalar >= 48 && scalar <= 57) != inverted
            case let .word(inverted):
                let isWord = (scalar >= 48 && scalar <= 57) || (scalar >= 65 && scalar <= 90) || scalar == 95 || (scalar >= 97 && scalar <= 122)
                return isWord != inverted
            case let .space(inverted):
                let isSpace = scalar == 32 || (scalar >= 9 && scalar <= 13)
                return isSpace != inverted
            case let .range(lower, upper, inverted):
                return (scalar >= lower && scalar <= upper) != inverted
            case let .ranges(ranges, inverted):
                for range in ranges where range.contains(scalar) { return !inverted }
                return inverted
            }
        }
    }

    indirect enum PatternNode {
        case character(Predicate)
        case start, end
        case sequence([PatternNode])
        case alternatives([PatternNode])
        case repeatNode(PatternNode, Repetition)
        case group(Int, PatternNode)
    }

    enum Repetition {
        case optional, zeroOrMore, oneOrMore
    }

    enum Instruction {
        case accept
        case character(Predicate, Int)
        case split(Int, Int)
        case start(Int)
        case end(Int)
        case save(Int, Int)
    }

    private struct Thread {
        var pc: Int
        var slots: [Int]
    }

    private struct SearchScratch {
        var current: [Thread] = []
        var next: [Thread] = []
        var stack: [Thread] = []
        var visited: [Int]
        var generation = 0
        let emptySlots: [Int]

        init(programCount: Int, slotCount: Int) {
            visited = [Int](repeating: -1, count: programCount)
            emptySlots = [Int](repeating: -1, count: slotCount)
            let capacity = min(programCount, 32)
            current.reserveCapacity(capacity)
            next.reserveCapacity(capacity)
            stack.reserveCapacity(capacity)
        }
    }

    package static func matches(_ input: String, pattern: String, cache: ProgramCache? = nil) -> Bool? {
        guard let program = program(for: pattern, input: input, captures: false, cache: cache) else { return nil }
        return matches(input, program: program)
    }

    struct Program {
        let instructions: [Instruction]
        let start: Int
        let slotCount: Int

        init(_ tree: PatternNode, capturedGroups: Int? = nil) {
            var program: [Instruction] = [.accept]
            if let capturedGroups {
                program.append(.save(1, 0))
                let body = LoomRegex.compile(tree, next: 1, program: &program, captures: true)
                start = program.count
                program.append(.save(0, body))
                slotCount = (min(capturedGroups, maxGroups) + 1) * 2
            } else {
                start = LoomRegex.compile(tree, next: 0, program: &program, captures: false)
                slotCount = 0
            }
            instructions = program
        }
    }

    static func filter(_ pattern: String) -> Program? {
        guard pattern.utf8.count <= patternLimit else { return nil }
        var parser = Pattern(pattern)
        guard let tree = parser.expression(), parser.current == nil else { return nil }
        return Program(.sequence([.start, .repeatNode(tree, .zeroOrMore), .end]))
    }

    static func matches(_ input: String, program: Program) -> Bool {
        let start = program.start
        let instructions = program.instructions
        var visited = [Int](repeating: -1, count: instructions.count)
        var pending: [Int] = []
        var next: [Int] = []
        pending.reserveCapacity(min(instructions.count, 32))
        next.reserveCapacity(min(instructions.count, 32))
        let view = input.unicodeScalars
        var index = view.startIndex
        let endIndex = view.endIndex
        var position = 0
        while true {
            let atEnd = index == endIndex
            let scalarValue: UInt32 = atEnd ? 0 : view[index].value
            pending.append(start)
            while let pc = pending.popLast() {
                guard visited[pc] != position else { continue }
                visited[pc] = position
                switch instructions[pc] {
                case .accept:
                    return true
                case let .split(first, second):
                    pending.append(first)
                    pending.append(second)
                case let .start(continuation):
                    if position == 0 { pending.append(continuation) }
                case let .end(continuation):
                    if atEnd { pending.append(continuation) }
                case let .save(_, continuation):
                    pending.append(continuation)
                case let .character(predicate, continuation):
                    if !atEnd, predicate.accepts(scalarValue) { next.append(continuation) }
                }
            }
            if atEnd { break }
            swap(&pending, &next)
            view.formIndex(after: &index)
            position += 1
        }
        return false
    }

    package static func extract(_ input: String, pattern: String, group: Int = 0, cache: ProgramCache? = nil) -> String? {
        guard let list = findAll(input, pattern: pattern, limit: 1, group: group, cache: cache) else { return nil }
        return list.first
    }

    package static func findAll(_ input: String, pattern: String, limit: Int = 32, group: Int = 0, cache: ProgramCache? = nil) -> [String]? {
        guard group >= 0, group <= maxGroups,
              let compiled = program(for: pattern, input: input, captures: true, cache: cache) else { return nil }
        guard group * 2 + 1 < compiled.slotCount else { return [] }
        let program = compiled.instructions
        let scalars = Array(input.unicodeScalars)
        let cap = max(1, min(limit, maxMatches))
        var results: [String] = []
        var workRemaining = workLimit
        var searchFrom = 0
        var scratch = SearchScratch(programCount: program.count, slotCount: compiled.slotCount)
        while searchFrom <= scalars.count && results.count < cap && workRemaining > 0 {
            guard let matched = searchNext(scalars: scalars, from: searchFrom, program: program, start: compiled.start, scratch: &scratch, workRemaining: &workRemaining) else {
                break
            }
            let fullStart = matched[0]
            let fullEnd = matched[1]
            let gStart = matched[group * 2]
            let gEnd = matched[group * 2 + 1]
            if gStart >= 0, gEnd >= gStart, gEnd <= scalars.count {
                results.append(String(String.UnicodeScalarView(scalars[gStart..<gEnd])))
            } else if group == 0, fullStart >= 0, fullEnd >= fullStart, fullEnd <= scalars.count {
                results.append(String(String.UnicodeScalarView(scalars[fullStart..<fullEnd])))
            }
            if fullEnd > searchFrom {
                searchFrom = fullEnd
            } else {
                searchFrom = max(searchFrom, fullStart) + 1
            }
        }
        return results
    }

    private struct ProgramEntry {
        let pattern: [UInt8]
        let captures: Bool
        let value: Program
    }

    package final class ProgramCache {
        static let capacity = 64
        private let lock = NSLock()
        private var entries: [ProgramEntry?] = []

        fileprivate func lookup(_ pattern: String, captures: Bool, index: Int) -> Program? {
            lock.lock()
            let entry = entries.isEmpty ? nil : entries[index]
            lock.unlock()
            guard let entry, entry.captures == captures, entry.pattern.elementsEqual(pattern.utf8) else { return nil }
            return entry.value
        }

        fileprivate func store(_ program: Program, for pattern: String, captures: Bool, index: Int) {
            let entry = ProgramEntry(pattern: Array(pattern.utf8), captures: captures, value: program)
            lock.lock()
            if entries.isEmpty { entries = [ProgramEntry?](repeating: nil, count: Self.capacity) }
            entries[index] = entry
            lock.unlock()
        }
    }

    private static func program(for pattern: String, input: String, captures: Bool, cache: ProgramCache?) -> Program? {
        let inputBytes = input.utf8.count
        let patternBytes = pattern.utf8.count
        guard patternBytes <= patternLimit, inputBytes <= inputLimit,
              (inputBytes + 1) * (patternBytes + 1) <= workLimit else { return nil }
        let index = cache.map { _ in (pattern.hashValue ^ (captures ? 1 : 0)) & (ProgramCache.capacity - 1) }
        if let cache, let index, let cached = cache.lookup(pattern, captures: captures, index: index) { return cached }
        var parser = Pattern(pattern)
        guard let tree = parser.expression(), parser.current == nil else { return nil }
        let compiled = Program(tree, capturedGroups: captures ? parser.groupCount : nil)
        if let cache, let index { cache.store(compiled, for: pattern, captures: captures, index: index) }
        return compiled
    }

    private static func addThread(
        _ thread: Thread,
        position: Int,
        scalarCount: Int,
        program: [Instruction],
        into list: inout [Thread],
        stack: inout [Thread],
        visited: inout [Int],
        generation: Int,
        workRemaining: inout Int
    ) {
        stack.removeAll(keepingCapacity: true)
        stack.append(thread)
        while var t = stack.popLast() {
            workRemaining -= 1
            if workRemaining <= 0 { return }
            if visited[t.pc] == generation { continue }
            visited[t.pc] = generation
            switch program[t.pc] {
            case let .split(first, second):
                stack.append(Thread(pc: second, slots: t.slots))
                stack.append(Thread(pc: first, slots: t.slots))
            case let .start(continuation):
                if position == 0 {
                    t.pc = continuation
                    stack.append(t)
                }
            case let .end(continuation):
                if position == scalarCount {
                    t.pc = continuation
                    stack.append(t)
                }
            case let .save(slot, continuation):
                if slot < t.slots.count { t.slots[slot] = position }
                t.pc = continuation
                stack.append(t)
            case .accept, .character:
                list.append(t)
            }
        }
    }

    private static func searchNext(
        scalars: [Unicode.Scalar],
        from origin: Int,
        program: [Instruction],
        start: Int,
        scratch: inout SearchScratch,
        workRemaining: inout Int
    ) -> [Int]? {
        scratch.current.removeAll(keepingCapacity: true)
        var best: [Int]?
        let scalarCount = scalars.count

        for position in origin...scalarCount {
            if workRemaining <= 0 { break }
            let startGen = scratch.generation
            scratch.generation += 1
            for thread in scratch.current { scratch.visited[thread.pc] = startGen }
            if best == nil {
                addThread(
                    Thread(pc: start, slots: scratch.emptySlots),
                    position: position,
                    scalarCount: scalarCount,
                    program: program,
                    into: &scratch.current,
                    stack: &scratch.stack,
                    visited: &scratch.visited,
                    generation: startGen,
                    workRemaining: &workRemaining
                )
            }
            if scratch.current.isEmpty { break }
            scratch.next.removeAll(keepingCapacity: true)
            let nextGen = scratch.generation
            scratch.generation += 1
            let scalarValue: UInt32 = position < scalarCount ? scalars[position].value : 0
            threadLoop: for thread in scratch.current {
                if workRemaining <= 0 { break }
                switch program[thread.pc] {
                case .accept:
                    best = thread.slots
                    break threadLoop
                case let .character(predicate, continuation):
                    if position < scalarCount, predicate.accepts(scalarValue) {
                        addThread(
                            Thread(pc: continuation, slots: thread.slots),
                            position: position + 1,
                            scalarCount: scalarCount,
                            program: program,
                            into: &scratch.next,
                            stack: &scratch.stack,
                            visited: &scratch.visited,
                            generation: nextGen,
                            workRemaining: &workRemaining
                        )
                    }
                default:
                    break
                }
            }
            swap(&scratch.current, &scratch.next)
            if scratch.current.isEmpty && best != nil { break }
        }
        return best
    }

    private static func compile(_ node: PatternNode, next: Int, program: inout [Instruction], captures: Bool) -> Int {
        let instruction: Instruction
        switch node {
        case let .character(predicate): instruction = .character(predicate, next)
        case .start: instruction = .start(next)
        case .end: instruction = .end(next)
        case let .sequence(nodes):
            return nodes.reversed().reduce(next) { compile($1, next: $0, program: &program, captures: captures) }
        case let .alternatives(nodes):
            guard let last = nodes.last else { return next }
            var tail = compile(last, next: next, program: &program, captures: captures)
            for node in nodes.dropLast().reversed() {
                let branch = compile(node, next: next, program: &program, captures: captures)
                program.append(.split(branch, tail))
                tail = program.count - 1
            }
            return tail
        case let .repeatNode(body, repetition):
            if repetition == .optional {
                let branch = compile(body, next: next, program: &program, captures: captures)
                instruction = .split(branch, next)
            } else {
                let loop = program.count
                program.append(.accept)
                let branch = compile(body, next: loop, program: &program, captures: captures)
                program[loop] = .split(branch, next)
                return repetition == .oneOrMore ? branch : loop
            }
        case let .group(index, body):
            if captures && index <= maxGroups {
                program.append(.save(index * 2 + 1, next))
                let endSave = program.count - 1
                let inner = compile(body, next: endSave, program: &program, captures: captures)
                program.append(.save(index * 2, inner))
                return program.count - 1
            }
            return compile(body, next: next, program: &program, captures: captures)
        }
        program.append(instruction)
        return program.count - 1
    }

    struct Pattern {
        private enum ClassAtom {
            case single(UInt32)
            case digit
            case word
            case space

            func append(to ranges: inout [ClosedRange<UInt32>]) {
                switch self {
                case let .single(value): ranges.append(value...value)
                case .digit: ranges.append(48...57)
                case .word: ranges.append(contentsOf: [48...57, 65...90, 95...95, 97...122])
                case .space: ranges.append(contentsOf: [9...13, 32...32])
                }
            }
        }

        let scalars: String.UnicodeScalarView
        var index: String.UnicodeScalarView.Index
        var groupCount = 0

        init(_ pattern: String) {
            scalars = pattern.unicodeScalars
            index = scalars.startIndex
        }

        var current: Unicode.Scalar? { index < scalars.endIndex ? scalars[index] : nil }

        private mutating func advance() {
            scalars.formIndex(after: &index)
        }

        mutating func expression(depth: Int = 0) -> PatternNode? {
            guard depth <= 16 else { return nil }
            var alternatives: [PatternNode] = []
            while true {
                var elements: [PatternNode] = []
                while let scalar = current, scalar != ")", scalar != "|" {
                    guard let node = atom(depth: depth) else { return nil }
                    elements.append(node)
                }
                alternatives.append(.sequence(elements))
                guard current == "|" else { break }
                advance()
            }
            return alternatives.count == 1 ? alternatives[0] : .alternatives(alternatives)
        }

        mutating func atom(depth: Int) -> PatternNode? {
            guard let scalar = current else { return nil }
            advance()
            let node: PatternNode
            switch scalar {
            case "^": return .start
            case "$": return .end
            case "(":
                groupCount += 1
                let g = groupCount
                guard let group = expression(depth: depth + 1), current == ")" else { return nil }
                advance()
                node = .group(g, group)
            case ".":
                node = .character(.anyExceptNewline)
            case "\\":
                guard let pred = escapePredicate() else { return nil }
                node = .character(pred)
            case "[":
                let inverted = current == "^"
                if inverted { advance() }
                guard let pred = characterClass(inverted: inverted) else { return nil }
                node = .character(pred)
            case "]", "{", "}", "*", "+", "?":
                return nil
            default:
                node = .character(.scalar(scalar.value))
            }
            switch current {
            case "?": advance(); return .repeatNode(node, .optional)
            case "*": advance(); return .repeatNode(node, .zeroOrMore)
            case "+": advance(); return .repeatNode(node, .oneOrMore)
            default: return node
            }
        }

        private mutating func characterClass(inverted: Bool) -> Predicate? {
            var ranges: [ClosedRange<UInt32>] = []
            while let item = current, item != "]" {
                guard let start = classItem() else { return nil }
                if current == "-" {
                    let afterDash = scalars.index(after: index)
                    if afterDash < scalars.endIndex, scalars[afterDash] != "]" {
                        index = afterDash
                        guard case let .single(low) = start, let end = classItem(),
                              case let .single(high) = end, low <= high else { return nil }
                        ranges.append(low...high)
                        continue
                    }
                }
                start.append(to: &ranges)
            }
            guard current == "]", !ranges.isEmpty else { return nil }
            advance()
            if ranges.count == 1 {
                let only = ranges[0]
                if !inverted, only.lowerBound == only.upperBound {
                    return .scalar(only.lowerBound)
                }
                return .range(only.lowerBound, only.upperBound, inverted: inverted)
            }
            return .ranges(ranges, inverted: inverted)
        }

        private mutating func classItem() -> ClassAtom? {
            guard let scalar = current else { return nil }
            advance()
            return scalar == "\\" ? escapeAtom() : .single(scalar.value)
        }

        private mutating func escapePredicate() -> Predicate? {
            guard let scalar = current else { return nil }
            switch scalar {
            case "D": advance(); return .digit(inverted: true)
            case "W": advance(); return .word(inverted: true)
            case "S": advance(); return .space(inverted: true)
            default:
                guard let atom = escapeAtom() else { return nil }
                switch atom {
                case let .single(value): return .scalar(value)
                case .digit: return .digit(inverted: false)
                case .word: return .word(inverted: false)
                case .space: return .space(inverted: false)
                }
            }
        }

        private mutating func escapeAtom() -> ClassAtom? {
            guard let scalar = current else { return nil }
            advance()
            switch scalar {
            case "d": return .digit
            case "w": return .word
            case "s": return .space
            case "n": return .single(10)
            case "r": return .single(13)
            case "t": return .single(9)
            case "\\", ".", "[", "]", "(", ")", "{", "}", "|", "?", "*", "+", "^", "$", "-":
                return .single(scalar.value)
            default: return nil
            }
        }
    }
}
