import LoomWireBytes
import CommonCrypto
import Foundation

extension Builtin {
    static let standardNames = Dictionary(uniqueKeysWithValues: allCases
        .filter { $0.rawValue >= Builtin.unique.rawValue }
        .map { (String(describing: $0), $0) })

    public var requiresEnvironment: Bool {
        switch self {
        case .l10n, .l10nPlural, .formatNumber, .formatCurrency, .formatDate, .relativeDate, .formatFileSize, .formatDuration: return true
        default: return false
        }
    }

    var requiresVersion7: Bool { rawValue >= Builtin.unique.rawValue }
    var requiresVersion8: Bool { rawValue >= Builtin.jsonParse.rawValue }
}

extension VM {
    static func standardCall(_ fn: Builtin, _ args: ValueBuffer, _ env: LoomEnvironment?) -> Value {
        let first = args.first ?? .null
        let second = args.count > 1 ? args[1] : .null
        switch fn {
        case .jsonParse:
            return first.asString.flatMap(LoomJSON.parse) ?? .null
        case .jsonEncode:
            return LoomJSON.encode(first).map(Value.string) ?? .null
        case .jsonDecode:
            guard let text = first.asString, let value = LoomJSON.parse(text), LoomJSON.matches(value, schema: second) else { return .null }
            return value
        case .dateParse:
            return first.asString.map(LoomDate.parse) ?? .null
        case .dateFormat, .dateDayRange:
            guard let instant = LoomDate.instant(first), let zone = LoomDate.zone(second) else { return .null }
            return fn == .dateFormat ? LoomDate.format(instant, in: zone) : LoomDate.dayRange(instant, in: zone)
        case .unique:
            guard let items = first.asList, LoomRuntimeLimits.admits(first) else { return .null }
            var seen = Set<Value>()
            return .list(items.filter { seen.insert($0).inserted })
        case .zip:
            guard let left = first.asList, let right = second.asList,
                  left.count <= collectionLimit, right.count <= collectionLimit else { return .null }
            return admitted(.list(Swift.zip(left, right).map { .list([$0, $1]) }))
        case .chunk:
            guard let items = first.asList, items.count <= collectionLimit, let size = second.asInt, size > 0 else { return .null }
            return admitted(.list(stride(from: 0, to: items.count, by: min(size, collectionLimit)).map { start in
                .list(Array(items[start..<(start + min(size, items.count - start))]))
            }))
        case .split:
            guard let text = first.asString, let separator = second.asString, !separator.isEmpty,
                  text.utf8.count <= stringLimit, separator.utf8.count <= stringLimit else { return .null }
            if separator.utf8.count == 1, let delimiter = separator.utf8.first {
                var input = text
                return input.withUTF8 { bytes in
                    var parts: [Value] = []
                    var start = 0
                    for index in bytes.indices where bytes[index] == delimiter {
                        guard parts.count < collectionLimit - 1 else { return .null }
                        parts.append(.string(String(decoding: bytes[start..<index], as: UTF8.self)))
                        start = index + 1
                    }
                    if start == 0 { return .list([first]) }
                    parts.append(.string(String(decoding: bytes[start...], as: UTF8.self)))
                    return .list(parts)
                }
            }
            if separator == "\r\n" {
                let bytes = text.utf8
                var parts: [Value] = []
                var start = bytes.startIndex
                var search = start
                while let newline = bytes[search...].firstIndex(of: 10) {
                    search = bytes.index(after: newline)
                    guard newline > start else { continue }
                    let carriageReturn = bytes.index(before: newline)
                    guard bytes[carriageReturn] == 13 else { continue }
                    guard parts.count < collectionLimit - 1 else { return .null }
                    parts.append(.string(String(decoding: bytes[start..<carriageReturn], as: UTF8.self)))
                    start = search
                }
                if parts.isEmpty { return .list([first]) }
                parts.append(.string(String(decoding: bytes[start...], as: UTF8.self)))
                return .list(parts)
            }
            var parts: [Value] = []
            var start = text.startIndex
            while let match = text.range(of: separator, options: .literal, range: start..<text.endIndex) {
                guard parts.count < collectionLimit - 1 else { return .null }
                parts.append(.string(String(text[start..<match.lowerBound])))
                start = match.upperBound
            }
            parts.append(.string(String(text[start...])))
            return .list(parts)
        case .replace:
            guard let text = first.asString, let needle = second.asString, let replacement = args.count == 3 ? args[2].asString : nil,
                  text.utf8.count <= stringLimit, needle.utf8.count <= stringLimit, replacement.utf8.count <= stringLimit else { return .null }
            guard !needle.isEmpty, let firstMatch = text.range(of: needle, options: .literal) else { return first }
            if text.utf8.count >= 128, needle.utf8.count == 1, let delimiter = needle.utf8.first,
               (32...126).contains(delimiter), let result = replaceASCII(text, delimiter: delimiter, replacement: replacement) {
                return result
            }
            var out = ""
            var size = 0
            var start = text.startIndex
            var next: Range<String.Index>? = firstMatch
            while let match = next {
                let prefix = text[start..<match.lowerBound]
                size += prefix.utf8.count + replacement.utf8.count
                guard size <= stringLimit else { return .null }
                out.append(contentsOf: prefix)
                out.append(replacement)
                start = match.upperBound
                next = text.range(of: needle, options: .literal, range: start..<text.endIndex)
            }
            let tail = text[start...]
            guard size + tail.utf8.count <= stringLimit else { return .null }
            out.append(contentsOf: tail)
            return .string(out)
        case .startsWith, .endsWith:
            guard let text = first.asString, let part = second.asString else { return .null }
            return .bool(fn == .startsWith ? text.hasPrefix(part) : text.hasSuffix(part))
        case .format:
            guard let template = first.asString, let result = fill(template, args.dropFirst().map(\.text)) else { return .null }
            return .string(result)
        case .clamp:
            guard args.count == 3, let low = compare(first, second), let high = compare(first, args[2]),
                  let bounds = compare(second, args[2]), bounds <= 0 else { return .null }
            return low < 0 ? second : high > 0 ? args[2] : first
        case .regexMatches:
            guard let text = first.asString, let pattern = second.asString,
                  let result = LoomRegex.matches(text, pattern: pattern, cache: (env as? HostEnvironment)?.regexPrograms) else { return .null }
            return .bool(result)
        case .regexExtract:
            guard let text = first.asString, let pattern = second.asString else { return .null }
            let group = args.count > 2 ? (args[2].asInt ?? 0) : 0
            return LoomRegex.extract(text, pattern: pattern, group: group, cache: (env as? HostEnvironment)?.regexPrograms).map(Value.string) ?? .null
        case .regexFindAll:
            guard let text = first.asString, let pattern = second.asString else { return .null }
            let limit = args.count > 2 ? (args[2].asInt ?? 32) : 32
            let group = args.count > 3 ? (args[3].asInt ?? 0) : 0
            guard let items = LoomRegex.findAll(text, pattern: pattern, limit: limit, group: group, cache: (env as? HostEnvironment)?.regexPrograms) else { return .null }
            return .list(items.map(Value.string))
        case .parseInt:
            switch first {
            case let .int(n): return .int(n)
            case let .double(d): return d.isFinite && abs(d) < 9.2e18 ? .int(Int(d)) : .null
            case let .string(s):
                guard let text = numericText(s, limit: 32), let n = Int(text) else { return .null }
                return .int(n)
            default: return .null
            }
        case .parseDouble:
            switch first {
            case let .int(n): return .double(Double(n))
            case let .double(d): return d.isFinite ? .double(d) : .null
            case let .string(s):
                guard let text = numericText(s, limit: 64), let d = Double(text), d.isFinite else { return .null }
                return .double(d)
            default: return .null
            }
        case .indexOf:
            let start = args.count > 2 ? Swift.max(0, args[2].asInt ?? 0) : 0
            switch first {
            case let .list(items):
                guard start < items.count else { return .int(-1) }
                for i in start..<items.count where equal(items[i], second) { return .int(i) }
                return .int(-1)
            case let .string(text):
                guard let part = second.asString, text.utf8.count <= stringLimit, part.utf8.count <= stringLimit else { return .null }
                return .int(characterIndex(of: part, in: text, from: start))
            default: return .null
            }
        case .removeAt:
            guard case var .list(items) = first, let i = second.asInt, i >= 0, i < items.count else { return first }
            items.remove(at: i)
            return .list(items)
        case .mergeRecord:
            let fieldLimit = 256
            if args.count == 2, case let .record(base) = first, case let .record(patch) = second,
               base.count <= fieldLimit {
                if base.shape === patch.shape { return admitted(second) }
                if patch.count == 1, let index = base.shape.index(of: patch.shape.keys[0]) {
                    var values = base.values
                    values[index] = patch.values[0]
                    return admitted(.record(LoomRecord(shape: base.shape, values: values)))
                }
            }
            var merged: [String: Value] = [:]
            for arg in args {
                switch arg {
                case .null: continue
                case let .record(r):
                    for (k, v) in r {
                        guard merged[k] != nil || merged.count < fieldLimit else { return .null }
                        merged[k] = v
                    }
                default: return .null
                }
            }
            return admitted(.record(merged))
        case .sha256, .uuid:
            guard let text = first.asString, text.utf8.count <= stringLimit else { return .null }
            var digest = sha256(text)
            if fn == .sha256 { return .string(hexadecimal(digest)) }
            digest[6] = (digest[6] & 0x0f) | 0x80
            digest[8] = (digest[8] & 0x3f) | 0x80
            return .string(formattedUUID(digest))
        case .base64:
            guard let text = first.asString, text.utf8.count <= (stringLimit / 4) * 3 else { return .null }
            return .string(Data(text.utf8).base64EncodedString())
        case .base64Decode:
            guard let text = first.asString, text.utf8.count <= stringLimit, let bytes = LoomBase64.decode(text),
                  let decoded = String(data: bytes, encoding: .utf8) else { return .null }
            return .string(decoded)
        case .l10nPlural:
            guard let key = first.asString, let count = second.asInt else { return .null }
            let pluralKey = key.hasSuffix("_other") ? key : key + "_other"
            let values = [.int(count)] + Array(args.dropFirst(2))
            if let translated = env?.formatted(pluralKey, values) { return string(translated) }
            let singularKey = String(pluralKey.dropLast(6)) + "_one"
            let fallback = count.magnitude == 1 ? singularKey : pluralKey
            var template = env?.localized(fallback) ?? fallback
            if template == fallback, fallback != pluralKey { template = env?.localized(pluralKey) ?? pluralKey }
            return fill(template, values.map(\.text)).map(Value.string) ?? .null
        case .formatNumber, .formatCurrency, .formatDate, .relativeDate, .formatFileSize, .formatDuration:
            return localizedFormat(fn, args, env)
        default: return .null
        }
    }

    private static func replaceASCII(_ text: String, delimiter: UInt8, replacement: String) -> Value? {
        let input = text.utf8
        var matches = 0
        for byte in input {
            guard byte < 128 else { return nil }
            if byte == delimiter { matches += 1 }
        }
        let kept = input.count - matches
        let inserted = replacement.utf8.count
        guard inserted == 0 || matches <= (stringLimit - kept) / inserted else { return .null }
        let replacementBytes = Array(replacement.utf8)
        var output: [UInt8] = []
        output.reserveCapacity(kept + matches * inserted)
        for byte in input {
            if byte == delimiter { output.append(contentsOf: replacementBytes) }
            else { output.append(byte) }
        }
        return .string(String(decoding: output, as: UTF8.self))
    }

    private static func numericText(_ text: String, limit: Int) -> String? {
        let bytes = text.utf8
        if let first = bytes.first, (33...126).contains(first),
           let last = bytes.last, (33...126).contains(last) {
            return bytes.count <= limit ? text : nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.utf8.count <= limit ? trimmed : nil
    }

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    static func characterIndex(of part: String, in text: String, from start: Int) -> Int {
        let isIndependentASCII: (UInt8) -> Bool = { $0 < 128 && $0 != UInt8(ascii: "\r") }
        let bytes = text.utf8
        let pattern = part.utf8
        if pattern.allSatisfy(isIndependentASCII), bytes.allSatisfy(isIndependentASCII) {
            guard start <= bytes.count else { return -1 }
            return patternIndex(of: Array(pattern), in: bytes.dropFirst(start), from: start)
        }
        guard let startIndex = text.index(text.startIndex, offsetBy: start, limitedBy: text.endIndex) else { return -1 }
        return patternIndex(of: Array(part), in: text[startIndex...], from: start)
    }

    private static func patternIndex<Text: Sequence>(of needle: [Text.Element], in text: Text, from start: Int) -> Int where Text.Element: Equatable {
        guard !needle.isEmpty else { return start }
        var failure = [Int](repeating: 0, count: needle.count)
        var k = 0
        for i in 1..<needle.count {
            while k > 0 && needle[i] != needle[k] { k = failure[k - 1] }
            if needle[i] == needle[k] { k += 1 }
            failure[i] = k
        }
        var matched = 0
        var index = start
        for element in text {
            while matched > 0 && element != needle[matched] { matched = failure[matched - 1] }
            if element == needle[matched] { matched += 1 }
            if matched == needle.count { return index - needle.count + 1 }
            index += 1
        }
        return -1
    }

    private static func sha256(_ text: String) -> [UInt8] {
        var copy = text
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        copy.withUTF8 { input in
            digest.withUnsafeMutableBufferPointer { output in
                _ = CC_SHA256(input.baseAddress, CC_LONG(input.count), output.baseAddress)
            }
        }
        return digest
    }

    private static func hexadecimal(_ bytes: [UInt8]) -> String {
        var out = [UInt8](repeating: 0, count: bytes.count * 2)
        for index in bytes.indices {
            let byte = bytes[index]
            out[index * 2] = hexDigits[Int(byte >> 4)]
            out[index * 2 + 1] = hexDigits[Int(byte & 0x0f)]
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func formattedUUID(_ digest: [UInt8]) -> String {
        var out = [UInt8](repeating: 45, count: 36)
        var cursor = 0
        for index in 0 ..< 16 {
            if index == 4 || index == 6 || index == 8 || index == 10 { cursor += 1 }
            let byte = digest[index]
            out[cursor] = hexDigits[Int(byte >> 4)]
            out[cursor + 1] = hexDigits[Int(byte & 0x0f)]
            cursor += 2
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func localizedFormat(_ fn: Builtin, _ args: ValueBuffer, _ env: LoomEnvironment?) -> Value {
        guard let input = args.first, let value = input.asDouble, value.isFinite else { return .null }
        let option = args.count > 1 ? args[1] : .null
        let locale = env?.loomLocale ?? .current
        let timeZone = env?.loomTimeZone ?? .current
        switch fn {
        case .formatNumber, .formatCurrency:
            let currencyCode: String?
            let maxFractionDigits: Int?
            if fn == .formatCurrency {
                guard let code = option.asString, code.utf8.count == 3,
                      code.utf8.allSatisfy({ (65...90).contains($0) }) else { return .null }
                currencyCode = code
                maxFractionDigits = nil
            } else {
                currencyCode = nil
                maxFractionDigits = option.asInt.map { max(0, min($0, 12)) }
            }
            let number: NSNumber
            if case let .int(integer) = input { number = NSNumber(value: integer) } else { number = NSNumber(value: value) }
            return LoomFormatters.formatNumber(number, locale: locale, currencyCode: currencyCode, maxFractionDigits: maxFractionDigits).map(string) ?? .null
        case .formatDate:
            guard value.magnitude <= 253_402_300_799,
                  let style = LoomFormatters.DateStyle(option.asString ?? "medium") else { return .null }
            return string(LoomFormatters.formatDate(Date(timeIntervalSince1970: value), locale: locale, timeZone: timeZone, style: style))
        case .relativeDate:
            guard let reference = option.asDouble, reference.isFinite,
                  reference.magnitude <= 253_402_300_799, value.magnitude <= 253_402_300_799 else { return .null }
            if #available(macOS 10.15, *) {
                return string(LoomFormatters.formatRelativeDate(Date(timeIntervalSince1970: value), relativeTo: Date(timeIntervalSince1970: reference), locale: locale, timeZone: timeZone))
            }
            return duration(abs(value - reference), locale: locale)
        case .formatFileSize:
            guard value >= 0 else { return .null }
            if #available(macOS 10.15, *) {
                return string(LoomFormatters.formatFileSize(value, locale: locale))
            }
            return string(ByteCountFormatter.string(fromByteCount: input.asInt.map(Int64.init) ?? Int64.max, countStyle: .file))
        case .formatDuration:
            return duration(value, locale: locale)
        default: return .null
        }
    }

    private static func duration(_ seconds: Double, locale: Locale) -> Value {
        guard seconds >= 0, seconds <= 253_402_300_799 else { return .null }
        return LoomFormatters.formatDuration(seconds, locale: locale).map(string) ?? .null
    }
}

enum LoomFormatters {
    enum DateStyle: Hashable {
        case short, medium, long, time, dateTime

        init?(_ raw: String) {
            switch raw {
            case "short": self = .short
            case "medium": self = .medium
            case "long": self = .long
            case "time": self = .time
            case "dateTime": self = .dateTime
            default: return nil
            }
        }
    }

    private struct BoundedCache<Key: Hashable, Entry> {
        private var entries: [Key: Entry] = [:]
        private let limit: Int

        init(limit: Int = 64) {
            self.limit = limit
        }

        mutating func value(for key: Key, make: () -> Entry) -> Entry {
            if let existing = entries[key] { return existing }
            if entries.count >= limit { entries.removeAll(keepingCapacity: true) }
            let created = make()
            entries[key] = created
            return created
        }
    }

    private struct NumberKey: Hashable {
        let locale: Locale
        let currencyCode: String?
        let maxFractionDigits: Int?
    }

    private struct DateKey: Hashable {
        let locale: Locale
        let timeZone: TimeZone
        let style: DateStyle
    }

    private struct LocaleZoneKey: Hashable {
        let locale: Locale
        let timeZone: TimeZone
    }

    private struct ISOKey: Hashable {
        let timeZone: TimeZone
        let fractionalSeconds: Bool
    }

    private static let lock = NSLock()
    private static var numberCache = BoundedCache<NumberKey, NumberFormatter>()
    private static var dateCache = BoundedCache<DateKey, DateFormatter>()
    private static var durationCache = BoundedCache<Locale, DateComponentsFormatter>()
    private static var isoCache = BoundedCache<ISOKey, ISO8601DateFormatter>()

    @available(macOS 10.15, *)
    private enum Modern {
        static let units: [UnitInformationStorage] = [.bytes, .kilobytes, .megabytes, .gigabytes, .terabytes, .petabytes]
        static let powers: [Double] = [1, 1_000, 1_000_000, 1_000_000_000, 1_000_000_000_000, 1_000_000_000_000_000]
        static var relativeCache = BoundedCache<LocaleZoneKey, RelativeDateTimeFormatter>()
        static var fileSizeCache = BoundedCache<Locale, MeasurementFormatter>()
    }

    static func formatNumber(_ number: NSNumber, locale: Locale, currencyCode: String?, maxFractionDigits: Int?) -> String? {
        let key = NumberKey(locale: locale, currencyCode: currencyCode, maxFractionDigits: maxFractionDigits)
        lock.lock()
        defer { lock.unlock() }
        let formatter = numberCache.value(for: key) {
            let f = NumberFormatter()
            f.locale = locale
            if let currencyCode {
                f.numberStyle = .currency
                f.currencyCode = currencyCode
            } else {
                f.numberStyle = .decimal
                if let maxFractionDigits { f.maximumFractionDigits = maxFractionDigits }
            }
            return f
        }
        return formatter.string(from: number)
    }

    static func formatDate(_ date: Date, locale: Locale, timeZone: TimeZone, style: DateStyle) -> String {
        let key = DateKey(locale: locale, timeZone: timeZone, style: style)
        lock.lock()
        defer { lock.unlock() }
        let formatter = dateCache.value(for: key) {
            let f = DateFormatter()
            f.locale = locale
            f.timeZone = timeZone
            switch style {
            case .short: f.dateStyle = .short
            case .medium: f.dateStyle = .medium
            case .long: f.dateStyle = .long
            case .time: f.timeStyle = .short
            case .dateTime: f.dateStyle = .medium; f.timeStyle = .short
            }
            return f
        }
        return formatter.string(from: date)
    }

    @available(macOS 10.15, *)
    static func formatRelativeDate(_ date: Date, relativeTo reference: Date, locale: Locale, timeZone: TimeZone) -> String {
        let key = LocaleZoneKey(locale: locale, timeZone: timeZone)
        lock.lock()
        defer { lock.unlock() }
        let formatter = Modern.relativeCache.value(for: key) {
            let f = RelativeDateTimeFormatter()
            f.locale = locale
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            f.calendar = calendar
            return f
        }
        return formatter.localizedString(for: date, relativeTo: reference)
    }

    @available(macOS 10.15, *)
    static func formatFileSize(_ value: Double, locale: Locale) -> String {
        let exponent = value >= 1 ? min(Modern.units.count - 1, Int(log10(value) / 3)) : 0
        let measurement = Measurement(value: value / Modern.powers[exponent], unit: Modern.units[exponent])
        lock.lock()
        defer { lock.unlock() }
        let formatter = Modern.fileSizeCache.value(for: locale) {
            let f = MeasurementFormatter()
            f.locale = locale
            f.unitOptions = .providedUnit
            f.numberFormatter.maximumFractionDigits = 1
            return f
        }
        return formatter.string(from: measurement)
    }

    static func formatDuration(_ seconds: Double, locale: Locale) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let formatter = durationCache.value(for: locale) {
            let f = DateComponentsFormatter()
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = locale
            f.calendar = calendar
            f.allowedUnits = [.day, .hour, .minute, .second]
            f.unitsStyle = .abbreviated
            f.maximumUnitCount = 2
            return f
        }
        return formatter.string(from: seconds)
    }

    static func formatISO8601(_ date: Date, in zone: TimeZone, fractionalSeconds: Bool) -> String {
        let key = ISOKey(timeZone: zone, fractionalSeconds: fractionalSeconds)
        lock.lock()
        defer { lock.unlock() }
        let formatter = isoCache.value(for: key) {
            let f = ISO8601DateFormatter()
            f.timeZone = zone
            f.formatOptions = fractionalSeconds ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
            return f
        }
        return formatter.string(from: date)
    }
}
