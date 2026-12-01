import Foundation
import XCTest
@testable import LoomCore

final class LibraryStandardHelpersTests: XCTestCase {
    private let libs = LoomLibraries.standard

    func testFormatCurrencyCoversAllCurrenciesAndEdgeCases() {
        func fmt(_ amount: Int, _ code: String) -> Value {
            libs.callPure("format.currency", [.int(amount), .string(code)])
        }

        XCTAssertEqual(fmt(0, "USD"), .string("$0.00"))
        XCTAssertEqual(fmt(1, "USD"), .string("$0.01"))
        XCTAssertEqual(fmt(100, "USD"), .string("$1.00"))
        XCTAssertEqual(fmt(-5, "USD"), .string("-$0.05"))
        XCTAssertEqual(fmt(123_456_789, "USD"), .string("$1,234,567.89"))
        XCTAssertEqual(fmt(-123_456_789, "USD"), .string("-$1,234,567.89"))
        XCTAssertEqual(fmt(Int.min, "USD"), .string("-$92,233,720,368,547,758.08"))

        XCTAssertEqual(fmt(123_456, "EUR"), .string("1\u{00A0}234,56 €"))
        XCTAssertEqual(fmt(123_456, "eur"), .string("1\u{00A0}234,56 €"))
        XCTAssertEqual(fmt(999, "GBP"), .string("£9.99"))
        XCTAssertEqual(fmt(1_000_050, "RUB"), .string("10\u{00A0}000,50 ₽"))
        XCTAssertEqual(fmt(1_000_050, "UAH"), .string("10\u{00A0}000,50₴"))
        XCTAssertEqual(fmt(250_000, "INR"), .string("₹2,500.00"))
        XCTAssertEqual(fmt(10_099, "CNY"), .string("¥100.99"))
        XCTAssertEqual(fmt(12_345, "JPY"), .string("¥12,345"))
        XCTAssertEqual(fmt(-12_345, "KRW"), .string("-₩12,345"))
        XCTAssertEqual(fmt(123_456, "BRL"), .string("R$ 1.234,56"))
        XCTAssertEqual(fmt(123_456, "TRY"), .string("1.234,56 TL"))
        XCTAssertEqual(fmt(123_456, "CHF"), .string("1'234.56 CHF"))
        XCTAssertEqual(fmt(123_456, "IDR"), .string("Rp1.234,56"))
        XCTAssertEqual(fmt(5_000, "XTR"), .string("5,000"))
        XCTAssertEqual(fmt(1_000_000_005, "TON"), .string("1.000000005"))
        XCTAssertEqual(fmt(-5, "ton"), .string("-0.000000005"))
        XCTAssertEqual(fmt(123_456, "ZZZ"), .string("$1,234.56"))
        XCTAssertEqual(fmt(123_456, ""), .string("$1,234.56"))

        XCTAssertEqual(libs.callPure("format.currency", [.int(100)]), .null)
        XCTAssertEqual(libs.callPure("format.currency", [.double(100.5), .string("USD")]), .string("$1.00"))
        XCTAssertEqual(libs.callPure("format.currency", [.string("100"), .string("USD")]), .string("$1.00"))
        XCTAssertEqual(libs.callPure("format.currency", [.string("abc"), .string("USD")]), .null)
        XCTAssertEqual(libs.callPure("format.currency", [.int(100), .string("USD"), .int(1)]), .null)
    }

    func testFormatBytesDurationPercentAndNumber() {
        XCTAssertEqual(libs.callPure("format.bytes", [.int(0)]), .string("0 B"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(-50)]), .string("0 B"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(1023.9)]), .string("1023 B"))
        XCTAssertEqual(libs.callPure("format.bytes", [.int(1024)]), .string("1 KB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.int(1536)]), .string("1.5 KB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(1024 * 1.05)]), .string("1.1 KB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(1024 * 1023.99)]), .string("1024 KB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.int(1_048_576)]), .string("1 MB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(2.25 * 1_073_741_824)]), .string("2.3 GB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(3.5 * 1_099_511_627_776)]), .string("3.5 TB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(2048.0 * 1_099_511_627_776)]), .string("2048 TB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(1e16 * 1_099_511_627_776)]), .string("10000000000000000 TB"))
        for huge in [1e31, 1e300, Double.greatestFiniteMagnitude] {
            guard case let .string(text) = libs.callPure("format.bytes", [.double(huge)]) else { return XCTFail("format.bytes(\(huge)) is not a string") }
            XCTAssertTrue(text.hasSuffix(" TB"), text)
        }
        XCTAssertEqual(libs.callPure("format.bytes", [.double(.nan)]), .null)
        XCTAssertEqual(libs.callPure("format.bytes", [.double(.infinity)]), .null)
        XCTAssertEqual(libs.callPure("format.bytes", [.string("x")]), .null)

        XCTAssertEqual(libs.callPure("format.duration", [.int(0)]), .string("0:00"))
        XCTAssertEqual(libs.callPure("format.duration", [.double(-10)]), .string("0:00"))
        XCTAssertEqual(libs.callPure("format.duration", [.int(9)]), .string("0:09"))
        XCTAssertEqual(libs.callPure("format.duration", [.int(59)]), .string("0:59"))
        XCTAssertEqual(libs.callPure("format.duration", [.int(65)]), .string("1:05"))
        XCTAssertEqual(libs.callPure("format.duration", [.int(3599)]), .string("59:59"))
        XCTAssertEqual(libs.callPure("format.duration", [.int(3600)]), .string("1:00:00"))
        XCTAssertEqual(libs.callPure("format.duration", [.int(3723)]), .string("1:02:03"))
        XCTAssertEqual(libs.callPure("format.duration", [.double(2e9)]), .string("277777:46:40"))
        XCTAssertEqual(libs.callPure("format.duration", [.double(.nan)]), .null)
        XCTAssertEqual(libs.callPure("format.duration", [.null]), .null)

        XCTAssertEqual(libs.callPure("format.percent", [.double(0)]), .string("0%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(-0.0)]), .string("-0%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(0.256)]), .string("26%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(0.255)]), .string("26%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(0.245)]), .string("24%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(0.256), .int(1)]), .string("25.6%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(0.256), .int(2)]), .string("25.60%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(-0.12345), .int(3)]), .string("-12.345%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(0.5), .int(9)]), .string("50.0000%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(0.5), .int(-3)]), .string("50%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(.nan)]), .null)
        XCTAssertEqual(libs.callPure("format.percent", [.double(.infinity)]), .null)

        let expectedGrouping = NumberFormatter()
        expectedGrouping.locale = Locale.current
        expectedGrouping.numberStyle = .decimal
        for sample in [0.0, -1_234_567.0, 42.4, 42.5, -42.5, 987_654_321_012.0] {
            let expected = expectedGrouping.string(from: NSNumber(value: Int64(sample.rounded()))) ?? String(Int64(sample.rounded()))
            XCTAssertEqual(libs.callPure("format.number", [.double(sample)]), .string(expected))
        }
        XCTAssertEqual(libs.callPure("format.number", [.double(1e18)]), .null)
        XCTAssertEqual(libs.callPure("format.number", [.double(-1e18)]), .null)
        XCTAssertEqual(libs.callPure("format.number", [.double(.nan)]), .null)
    }

    func testTextHelpersDigitsNumberAndWithoutEmoji() {
        XCTAssertEqual(libs.callPure("text.digits", [.string("")]), .string(""))
        XCTAssertEqual(libs.callPure("text.digits", [.string("1,2a3 4-5")]), .string("12345"))
        XCTAssertEqual(libs.callPure("text.digits", [.string("١٢٣45")]), .string("45"))
        XCTAssertEqual(libs.callPure("text.digits", [.string("5\u{0301}6")]), .string("6"))
        XCTAssertEqual(libs.callPure("text.digits", [.string("1\u{FE0F}\u{20E3}9")]), .string("9"))
        XCTAssertEqual(libs.callPure("text.digits", [.null]), .string(""))

        XCTAssertEqual(libs.callPure("text.number", [.string("abc")]), .null)
        XCTAssertEqual(libs.callPure("text.number", [.string("")]), .null)
        XCTAssertEqual(libs.callPure("text.number", [.string("1,234")]), .int(1234))
        XCTAssertEqual(libs.callPure("text.number", [.string("00042")]), .int(42))
        XCTAssertEqual(libs.callPure("text.number", [.string("12345678901234567899")]), .int(123_456_789_012_345_678))
        XCTAssertEqual(libs.callPure("text.number", [.string("5\u{0301}78")]), .int(78))
        XCTAssertEqual(libs.callPure("text.number", [.string("١٢٣")]), .null)

        XCTAssertEqual(libs.callPure("text.withoutEmoji", [.string("Hello 123 #tag *star*")]), .string("Hello 123 #tag *star*"))
        XCTAssertEqual(libs.callPure("text.withoutEmoji", [.string("Hi 😀🚀 world")]), .string("Hi  world"))
        XCTAssertEqual(libs.callPure("text.withoutEmoji", [.string("A❤️B👨‍👩‍👧‍👦C🇺🇸D")]), .string("ABCD"))
        XCTAssertEqual(libs.callPure("text.withoutEmoji", [.string("1️⃣2#️⃣3©️4©5")]), .string("234©5"))
        XCTAssertEqual(libs.callPure("text.withoutEmoji", [.string("Привет 🌍")]), .string("Привет "))
    }

    func testTimeAndDateFormattingHelpersAndThreadSafety() {
        let ts = 1_700_000_000.0
        let utcParts = libs.callPure("time.dateParts", [.double(ts), .bool(true)])
        XCTAssertEqual(utcParts, .record([
            "year": .int(2023),
            "month": .int(11),
            "day": .int(14),
            "hour": .int(22),
            "minute": .int(13),
            "second": .int(20),
            "weekday": .int(3),
            "tzOffset": .int(0),
        ]))
        XCTAssertEqual(libs.callPure("time.dateParts", [.double(1e12), .bool(true)]), .null)
        XCTAssertEqual(libs.callPure("time.dateParts", [.double(.nan), .bool(true)]), .null)
        XCTAssertEqual(libs.callPure("time.tzOffset", [.double(ts)]), .int(TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: ts))))

        let expectedDateTime = {
            let f = DateFormatter()
            f.locale = .autoupdatingCurrent
            f.timeZone = .autoupdatingCurrent
            f.doesRelativeDateFormatting = true
            f.dateStyle = .medium
            f.timeStyle = .short
            return f.string(from: Date(timeIntervalSince1970: ts))
        }()
        let expectedTime = {
            let f = DateFormatter()
            f.locale = .autoupdatingCurrent
            f.timeZone = .autoupdatingCurrent
            f.dateStyle = .none
            f.timeStyle = .short
            return f.string(from: Date(timeIntervalSince1970: ts))
        }()
        XCTAssertEqual(libs.callPure("format.dateTime", [.double(ts)]), .string(expectedDateTime))
        XCTAssertEqual(libs.callPure("format.time", [.double(ts)]), .string(expectedTime))
        XCTAssertEqual(libs.callPure("format.dateTime", [.double(1e12)]), .null)
        XCTAssertEqual(libs.callPure("format.time", [.null]), .null)

        let group = DispatchGroup()
        let lock = NSLock()
        var mismatches = 0
        for worker in 0..<6 {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                for i in 0..<150 {
                    let dt = self.libs.callPure("format.dateTime", [.double(ts)])
                    let tm = self.libs.callPure("format.time", [.double(ts)])
                    let num = self.libs.callPure("format.number", [.int(1000 + worker * 1000 + i)])
                    let parts = self.libs.callPure("time.dateParts", [.double(ts), .bool(true)])
                    if dt != .string(expectedDateTime) || tm != .string(expectedTime) || num.asString == nil || parts != utcParts {
                        lock.lock()
                        mismatches += 1
                        lock.unlock()
                    }
                }
            }
        }
        group.wait()
        XCTAssertEqual(mismatches, 0)
    }
}
