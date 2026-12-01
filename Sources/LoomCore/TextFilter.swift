import Foundation

public enum LoomTextFilter {
    private static let lock = NSLock()
    private static var compiled: [String: LoomRegex.Program?] = [:]
    private static let capacity = 32

    public static func allows(_ pattern: String, _ replacement: String) -> Bool {
        guard !pattern.isEmpty, !replacement.isEmpty else { return true }
        guard let program = expression(pattern) else { return true }
        guard replacement.utf8.count <= LoomRegex.inputLimit,
              (replacement.utf8.count + 1) * (pattern.utf8.count + 1) <= LoomRegex.workLimit else { return false }
        if LoomRegex.matches(replacement, program: program) { return true }
        guard let last = replacement.last, ["\n", "\r", "\r\n", "\u{85}", "\u{2028}", "\u{2029}"].contains(last) else { return false }
        return LoomRegex.matches(String(replacement.dropLast()), program: program)
    }

    private static func expression(_ pattern: String) -> LoomRegex.Program? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = compiled[pattern] { return cached }
        if compiled.count >= capacity { compiled.removeAll(keepingCapacity: true) }
        let program = LoomRegex.filter(pattern)
        compiled[pattern] = program
        return program
    }
}
