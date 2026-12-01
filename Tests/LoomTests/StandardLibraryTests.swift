import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class StandardLibraryTests: XCTestCase {
    private final class FixedEnvironment: LoomEnvironment {
        let loomLocale: Locale
        let loomTimeZone: TimeZone

        init(locale: String, timeZoneSeconds: Int) {
            loomLocale = Locale(identifier: locale)
            loomTimeZone = TimeZone(secondsFromGMT: timeZoneSeconds) ?? .current
        }

        func localized(_ key: String) -> String { key }
    }

    private func eval(_ expression: String, env: LoomEnvironment? = nil) throws -> Value {
        let doc = try LoomCompiler.compile("state out = nil\non run { out = \(expression) }\nText(\"\")")
        let runtime = LoomRuntime(document: doc, environment: env)
        _ = runtime.handle("run")
        return runtime.value(of: "out") ?? .null
    }

    func testFormatNumberAndFormatCurrency() throws {
        let en = FixedEnvironment(locale: "en_US", timeZoneSeconds: 0)
        let de = FixedEnvironment(locale: "de_DE", timeZoneSeconds: 0)

        XCTAssertEqual(try eval("formatNumber(1234567)", env: en), .string("1,234,567"))
        XCTAssertEqual(try eval("formatNumber(1234.5678)", env: en), .string("1,234.568"))
        XCTAssertEqual(try eval("formatNumber(1234.5678, 0)", env: en), .string("1,235"))
        XCTAssertEqual(try eval("formatNumber(1234.5678, 2)", env: en), .string("1,234.57"))
        XCTAssertEqual(try eval("formatNumber(1234.5678, -5)", env: en), .string("1,235"))
        XCTAssertEqual(try eval("formatNumber(0.12345678901234, 20)", env: en), .string("0.123456789012"))
        XCTAssertEqual(try eval("formatNumber(-42.5, 1)", env: de), .string("-42,5"))
        XCTAssertEqual(try eval("formatNumber(0 / 0)", env: en), .null)
        XCTAssertEqual(try eval("formatNumber(1 / 0)", env: en), .null)
        XCTAssertEqual(try eval("formatNumber(\"123\")", env: en), .string("123"))
        XCTAssertEqual(try eval("formatNumber(\"abc\")", env: en), .null)

        let expectedUSD = {
            let f = NumberFormatter()
            f.locale = en.loomLocale
            f.numberStyle = .currency
            f.currencyCode = "USD"
            return f.string(from: NSNumber(value: 19.5))!
        }()
        let expectedEUR = {
            let f = NumberFormatter()
            f.locale = de.loomLocale
            f.numberStyle = .currency
            f.currencyCode = "EUR"
            return f.string(from: NSNumber(value: 1000))!
        }()
        XCTAssertEqual(try eval("formatCurrency(19.5, \"USD\")", env: en), .string(expectedUSD))
        XCTAssertEqual(try eval("formatCurrency(1000, \"EUR\")", env: de), .string(expectedEUR))
        XCTAssertEqual(try eval("formatCurrency(10, \"usd\")", env: en), .null)
        XCTAssertEqual(try eval("formatCurrency(10, \"US\")", env: en), .null)
        XCTAssertEqual(try eval("formatCurrency(10, \"USDD\")", env: en), .null)
        XCTAssertEqual(try eval("formatCurrency(10, \"123\")", env: en), .null)
        XCTAssertEqual(try eval("formatCurrency(10)", env: en), .null)
    }

    func testFormatDateAndRelativeDate() throws {
        let enUTC = FixedEnvironment(locale: "en_US", timeZoneSeconds: 0)
        let enPlus3 = FixedEnvironment(locale: "en_US", timeZoneSeconds: 10_800)
        let timestamp = 1_700_000_000.0

        func expectedDate(_ ts: Double, style: String, env: FixedEnvironment) -> String {
            let f = DateFormatter()
            f.locale = env.loomLocale
            f.timeZone = env.loomTimeZone
            switch style {
            case "short": f.dateStyle = .short
            case "medium": f.dateStyle = .medium
            case "long": f.dateStyle = .long
            case "time": f.timeStyle = .short
            case "dateTime": f.dateStyle = .medium; f.timeStyle = .short
            default: break
            }
            return f.string(from: Date(timeIntervalSince1970: ts))
        }

        XCTAssertEqual(try eval("formatDate(1700000000)", env: enUTC), .string(expectedDate(timestamp, style: "medium", env: enUTC)))
        for style in ["short", "medium", "long", "time", "dateTime"] {
            XCTAssertEqual(try eval("formatDate(1700000000, \"\(style)\")", env: enUTC), .string(expectedDate(timestamp, style: style, env: enUTC)), style)
            XCTAssertEqual(try eval("formatDate(1700000000, \"\(style)\")", env: enPlus3), .string(expectedDate(timestamp, style: style, env: enPlus3)), style)
        }
        XCTAssertEqual(try eval("formatDate(1700000000, \"invalid\")", env: enUTC), .null)
        XCTAssertEqual(try eval("formatDate(253402300800, \"short\")", env: enUTC), .null)
        XCTAssertEqual(try eval("formatDate(-253402300800, \"short\")", env: enUTC), .null)

        if #available(macOS 10.15, *) {
            let rel = RelativeDateTimeFormatter()
            rel.locale = enUTC.loomLocale
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = enUTC.loomTimeZone
            rel.calendar = cal
            let past = rel.localizedString(for: Date(timeIntervalSince1970: 1_700_000_000), relativeTo: Date(timeIntervalSince1970: 1_700_003_600))
            let future = rel.localizedString(for: Date(timeIntervalSince1970: 1_700_086_400), relativeTo: Date(timeIntervalSince1970: 1_700_000_000))
            XCTAssertEqual(try eval("relativeDate(1700000000, 1700003600)", env: enUTC), .string(past))
            XCTAssertEqual(try eval("relativeDate(1700086400, 1700000000)", env: enUTC), .string(future))
        }
        XCTAssertEqual(try eval("relativeDate(1700000000)", env: enUTC), .null)
        XCTAssertEqual(try eval("relativeDate(253402300800, 0)", env: enUTC), .null)
        XCTAssertEqual(try eval("relativeDate(0, 253402300800)", env: enUTC), .null)
    }

    func testFormatFileSizeAndFormatDuration() throws {
        let en = FixedEnvironment(locale: "en_US", timeZoneSeconds: 0)
        let de = FixedEnvironment(locale: "de_DE", timeZoneSeconds: 0)

        if #available(macOS 10.15, *) {
            func expectedSize(_ value: Double, env: FixedEnvironment) -> String {
                let units: [UnitInformationStorage] = [.bytes, .kilobytes, .megabytes, .gigabytes, .terabytes, .petabytes]
                let exponent = value >= 1 ? min(units.count - 1, Int(log10(value) / 3)) : 0
                let f = MeasurementFormatter()
                f.locale = env.loomLocale
                f.unitOptions = .providedUnit
                f.numberFormatter.maximumFractionDigits = 1
                return f.string(from: Measurement(value: value / pow(1000, Double(exponent)), unit: units[exponent]))
            }
            for size in [0.0, 512.0, 1_500.0, 2_500_000.0, 3_400_000_000.0, 1_200_000_000_000.0, 5_000_000_000_000_000.0] {
                XCTAssertEqual(try eval("formatFileSize(\(size))", env: en), .string(expectedSize(size, env: en)))
                XCTAssertEqual(try eval("formatFileSize(\(size))", env: de), .string(expectedSize(size, env: de)))
            }
        }
        XCTAssertEqual(try eval("formatFileSize(-1)", env: en), .null)

        func expectedDuration(_ seconds: Double, env: FixedEnvironment) -> String {
            let f = DateComponentsFormatter()
            var cal = Calendar(identifier: .gregorian)
            cal.locale = env.loomLocale
            f.calendar = cal
            f.allowedUnits = [.day, .hour, .minute, .second]
            f.unitsStyle = .abbreviated
            f.maximumUnitCount = 2
            return f.string(from: seconds)!
        }
        for secs in [0.0, 45.0, 90.0, 3661.0, 90_061.0] {
            XCTAssertEqual(try eval("formatDuration(\(secs))", env: en), .string(expectedDuration(secs, env: en)))
            XCTAssertEqual(try eval("formatDuration(\(secs))", env: de), .string(expectedDuration(secs, env: de)))
        }
        XCTAssertEqual(try eval("formatDuration(-1)", env: en), .null)
        XCTAssertEqual(try eval("formatDuration(253402300800)", env: en), .null)
    }

    func testSHA256AndUUIDExactValues() throws {
        XCTAssertEqual(try eval("sha256(\"\")"), .string("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"))
        XCTAssertEqual(try eval("sha256(\"abc\")"), .string("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
        XCTAssertEqual(try eval("uuid(\"abc\")"), .string("ba7816bf-8f01-8fea-8141-40de5dae2223"))
        XCTAssertEqual(try eval("uuid(\"inbox:42\")"), try eval("uuid(\"inbox:42\")"))
        XCTAssertEqual(try eval("sha256(123)"), .null)
        XCTAssertEqual(try eval("uuid(123)"), .null)
    }

    func testDateParseFormatAndDayRange() throws {
        XCTAssertEqual(try eval("dateFormat(dateParse(\"2024-03-15T10:20:30Z\"))"), .string("2024-03-15T10:20:30Z"))
        XCTAssertEqual(try eval("dateFormat(dateParse(\"2024-03-15T10:20:30.25Z\"))"), .string("2024-03-15T10:20:30.250Z"))
        XCTAssertEqual(try eval("dateFormat(dateParse(\"2024-03-15T10:20:30Z\"), \"Asia/Tokyo\")"), .string("2024-03-15T19:20:30+09:00"))
        XCTAssertEqual(try eval("dateFormat(dateParse(\"2024-03-15T10:20:30.5Z\"), \"America/New_York\")"), .string("2024-03-15T06:20:30.500-04:00"))
        XCTAssertEqual(try eval("dateFormat(dateParse(\"2024-03-15T10:20:30Z\"), \"No/SuchZone\")"), .null)
        XCTAssertEqual(try eval("dateParse(\"2024-02-30T00:00:00Z\")"), .null)
        let range = try eval("dateDayRange(dateParse(\"2024-03-15T10:20:30Z\"), \"UTC\")")
        XCTAssertEqual(range, .list([.record(["seconds": .double(1_710_460_800)]), .record(["seconds": .double(1_710_547_200)])]))
    }

    func testLocalizedFormattingIsThreadSafeUnderConcurrentCalls() throws {
        let envs = [
            FixedEnvironment(locale: "en_US", timeZoneSeconds: 0),
            FixedEnvironment(locale: "de_DE", timeZoneSeconds: 3_600),
            FixedEnvironment(locale: "ja_JP", timeZoneSeconds: 32_400),
        ]
        let doc = try LoomCompiler.compile("""
        state out = []
        on run {
            out = [
                formatNumber(1234.5, 1),
                formatCurrency(99.5, "USD"),
                formatDate(1700000000, "dateTime"),
                relativeDate(1700000000, 1700003600),
                formatFileSize(2500000),
                formatDuration(3661),
                dateFormat(dateParse("2024-03-15T10:20:30.25Z"), "UTC"),
                uuid("thread-test")
            ]
        }
        Text("")
        """)
        let expected: [Value] = envs.map { env in
            let rt = LoomRuntime(document: doc, environment: env)
            _ = rt.handle("run")
            return rt.value(of: "out") ?? .null
        }
        let group = DispatchGroup()
        let lock = NSLock()
        var mismatches = 0
        for worker in 0 ..< 6 {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                for iteration in 0 ..< 40 {
                    let index = (worker + iteration) % envs.count
                    let rt = LoomRuntime(document: doc, environment: envs[index])
                    _ = rt.handle("run")
                    let actual = rt.value(of: "out") ?? .null
                    if actual != expected[index] {
                        lock.lock()
                        mismatches += 1
                        lock.unlock()
                    }
                }
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 30), .success)
        XCTAssertEqual(mismatches, 0)
    }
}
