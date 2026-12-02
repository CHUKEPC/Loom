import Foundation

struct LoomJSONReader {
    private enum Failure: Error { case invalid }

    private let bytes: String.UTF8View
    private var cursor: String.UTF8View.Index
    private var nodes: Int
    private let uniqueKeys: Bool

    init(_ text: String, nodes: Int, uniqueKeys: Bool = false) {
        bytes = text.utf8
        cursor = text.unicodeScalars.first == "\u{feff}" ? bytes.index(bytes.startIndex, offsetBy: 3) : bytes.startIndex
        self.nodes = nodes
        self.uniqueKeys = uniqueKeys
    }

    mutating func read(depth: Int) -> Value? {
        guard let value = try? value(depth: depth) else { return nil }
        skipWhitespace()
        return cursor == bytes.endIndex ? value : nil
    }

    private var byte: UInt8? {
        cursor == bytes.endIndex ? nil : bytes[cursor]
    }

    private mutating func next() {
        bytes.formIndex(after: &cursor)
    }

    private mutating func take(_ expected: UInt8) -> Bool {
        guard byte == expected else { return false }
        next()
        return true
    }

    private mutating func expect(_ expected: UInt8) throws {
        guard take(expected) else { throw Failure.invalid }
    }

    private mutating func skipWhitespace() {
        while let byte, byte == 32 || byte == 10 || byte == 13 || byte == 9 { next() }
    }

    private mutating func value(depth: Int) throws -> Value {
        guard nodes > 0 else { throw Failure.invalid }
        nodes -= 1
        skipWhitespace()
        guard let byte else { throw Failure.invalid }
        switch byte {
        case 34: return .string(try string())
        case 45, 48...57: return try number()
        case 91: return .list(try array(depth: depth))
        case 123: return .record(try record(depth: depth))
        case 110: try literal("null"); return .null
        case 116: try literal("true"); return .bool(true)
        case 102: try literal("false"); return .bool(false)
        default: throw Failure.invalid
        }
    }

    private mutating func literal(_ text: String) throws {
        for byte in text.utf8 { try expect(byte) }
    }

    private mutating func array(depth: Int) throws -> [Value] {
        guard depth > 0 else { throw Failure.invalid }
        next()
        skipWhitespace()
        var values: [Value] = []
        while !take(93) {
            values.append(try value(depth: depth - 1))
            skipWhitespace()
            if take(93) { break }
            try expect(44)
            skipWhitespace()
        }
        return values
    }

    private mutating func record(depth: Int) throws -> LoomRecord {
        guard depth > 0 else { throw Failure.invalid }
        next()
        skipWhitespace()
        var fields: [String: Value] = [:]
        while !take(125) {
            let key = try string()
            skipWhitespace()
            try expect(58)
            let value = try value(depth: depth - 1)
            if fields[key] == nil { fields[key] = value } else if uniqueKeys { throw Failure.invalid }
            skipWhitespace()
            if take(125) { break }
            try expect(44)
            skipWhitespace()
        }
        return LoomRecord(fields)
    }

    private mutating func string() throws -> String {
        try expect(34)
        var start = cursor
        var output: String?
        while let byte {
            switch byte {
            case 34:
                let fragment = String(decoding: bytes[start..<cursor], as: UTF8.self)
                next()
                guard var result = output else { return fragment }
                result += fragment
                return result
            case 92:
                if output == nil { output = "" }
                output?.append(String(decoding: bytes[start..<cursor], as: UTF8.self))
                next()
                let scalar = try escape()
                output?.unicodeScalars.append(scalar)
                start = cursor
            case 0..<32:
                throw Failure.invalid
            default:
                next()
            }
        }
        throw Failure.invalid
    }

    private mutating func escape() throws -> Unicode.Scalar {
        guard let byte else { throw Failure.invalid }
        next()
        switch byte {
        case 34, 47, 92: return Unicode.Scalar(byte)
        case 98: return "\u{8}"
        case 102: return "\u{c}"
        case 110: return "\n"
        case 114: return "\r"
        case 116: return "\t"
        case 117:
            let first = try hexUnit()
            if (0xd800...0xdbff).contains(first) {
                try expect(92)
                try expect(117)
                let second = try hexUnit()
                guard (0xdc00...0xdfff).contains(second),
                      let scalar = Unicode.Scalar(0x10000 + ((first - 0xd800) << 10) + second - 0xdc00) else {
                    throw Failure.invalid
                }
                return scalar
            }
            guard let scalar = Unicode.Scalar(first) else { throw Failure.invalid }
            return scalar
        default:
            throw Failure.invalid
        }
    }

    private mutating func hexUnit() throws -> UInt32 {
        var result: UInt32 = 0
        for _ in 0..<4 {
            guard let byte else { throw Failure.invalid }
            let digit: UInt8
            switch byte {
            case 48...57: digit = byte - 48
            case 65...70: digit = byte - 55
            case 97...102: digit = byte - 87
            default: throw Failure.invalid
            }
            result = (result << 4) | UInt32(digit)
            next()
        }
        return result
    }

    private mutating func digits() -> Int {
        var count = 0
        while let byte, (48...57).contains(byte) {
            next()
            count += 1
        }
        return count
    }

    private mutating func number() throws -> Value {
        let start = cursor
        let negative = take(45)
        let significandStart = cursor
        var whole = 0
        var magnitude: UInt64 = 0
        if take(48) {
            whole = 1
        } else {
            while let byte, (48...57).contains(byte) {
                if whole < 19 { magnitude = magnitude * 10 + UInt64(byte - 48) }
                whole += 1
                next()
            }
        }
        guard whole > 0 else { throw Failure.invalid }
        var fraction = 0
        if take(46) {
            fraction = digits()
            guard fraction > 0 else { throw Failure.invalid }
        }
        let significandEnd = cursor
        var exponent = 0
        let hasExponent = take(101) || take(69)
        if hasExponent {
            let negExponent = take(45)
            if !negExponent { _ = take(43) }
            let exponentStart = cursor
            guard digits() > 0 else { throw Failure.invalid }
            exponent = Int(String(decoding: bytes[exponentStart..<cursor], as: UTF8.self)) ?? 100_000
            exponent = min(exponent, 100_000) * (negExponent ? -1 : 1)
        }
        if fraction == 0, !hasExponent, whole <= 19 {
            if negative, magnitude == UInt64(Int.max) + 1 { return .int(Int.min) }
            if let integer = Int(exactly: magnitude) { return .int(negative ? -integer : integer) }
        }
        let token = String(decoding: bytes[start..<cursor], as: UTF8.self)
        guard let scalar = Double(token), scalar.isFinite else { throw Failure.invalid }
        if scalar == 0 { return .int(0) }
        if scalar.rounded(.towardZero) == scalar,
           let integer = exactInteger(bytes[significandStart..<significandEnd], negative: negative,
                                      digits: whole + fraction, shift: exponent - fraction) {
            return .int(integer)
        }
        return .double(scalar)
    }

    private func exactInteger(_ significand: String.UTF8View.SubSequence, negative: Bool, digits: Int, shift: Int) -> Int? {
        guard (-digits...19).contains(shift) else { return nil }
        let kept = digits + min(shift, 0)
        var count = 0
        var magnitude: UInt64 = 0
        for byte in significand where byte != 46 {
            if count >= kept {
                guard byte == 48 else { return nil }
            } else {
                let (scaled, overflow) = magnitude.multipliedReportingOverflow(by: 10)
                let (sum, sumOverflow) = scaled.addingReportingOverflow(UInt64(byte - 48))
                guard !overflow, !sumOverflow else { return nil }
                magnitude = sum
            }
            count += 1
        }
        for _ in 0..<max(shift, 0) {
            let (scaled, overflow) = magnitude.multipliedReportingOverflow(by: 10)
            guard !overflow else { return nil }
            magnitude = scaled
        }
        if negative, magnitude == UInt64(Int.max) + 1 { return Int.min }
        guard let value = Int(exactly: magnitude) else { return nil }
        return negative ? -value : value
    }
}
