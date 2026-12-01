import Foundation
import XCTest
@testable import LoomCore

final class DataParsingTests: XCTestCase {
    private func seconds(_ value: Value) -> Double? {
        LoomDate.instant(value)?.timeIntervalSince1970
    }

    func testParseValidDatesOffsetsFractionsAndLeapYears() {
        XCTAssertEqual(seconds(LoomDate.parse("1970-01-01T00:00:00Z")), 0)
        XCTAssertEqual(seconds(LoomDate.parse("1969-12-31T23:59:59Z")), -1)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30Z")), 1_710_498_030)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30.5Z")), 1_710_498_030.5)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30.25Z")), 1_710_498_030.25)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30.125Z")), 1_710_498_030.125)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30.000Z")), 1_710_498_030)

        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T19:20:30+09:00")), 1_710_498_030)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T04:50:30-05:30")), 1_710_498_030)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30+00:00")), 1_710_498_030)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30-00:00")), 1_710_498_030)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30.75+02:15")), 1_710_498_030.75 - 8_100)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30.75-02:15")), 1_710_498_030.75 + 8_100)

        XCTAssertNotNil(seconds(LoomDate.parse("2000-02-29T00:00:00Z")))
        XCTAssertNotNil(seconds(LoomDate.parse("2024-02-29T23:59:59.999Z")))
        XCTAssertNotNil(seconds(LoomDate.parse("1600-02-29T12:00:00Z")))
        XCTAssertNotNil(seconds(LoomDate.parse("2400-02-29T12:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("1900-02-29T00:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("2100-02-29T00:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("2025-02-29T00:00:00Z")))

        XCTAssertNotNil(seconds(LoomDate.parse("2024-04-30T00:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("2024-04-31T00:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("2024-06-31T00:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("2024-09-31T00:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("2024-11-31T00:00:00Z")))
        XCTAssertNotNil(seconds(LoomDate.parse("2024-01-31T00:00:00Z")))
        XCTAssertNotNil(seconds(LoomDate.parse("2024-12-31T23:59:59Z")))

        XCTAssertEqual(seconds(LoomDate.parse("9999-12-31T23:59:59.999Z")), LoomDate.lastSecond)
        XCTAssertTrue(LoomDate.parse("9999-12-31T23:59:59-01:00").isNull)
        XCTAssertTrue(LoomDate.parse("0001-01-01T00:00:00Z").isNull)
        XCTAssertEqual(seconds(LoomDate.parse("0001-01-15T12:34:56.25Z")), -62_134_514_703.75)
        XCTAssertEqual(seconds(LoomDate.parse("1582-10-04T12:00:00Z")), -12_219_336_000)
        XCTAssertEqual(seconds(LoomDate.parse("1582-10-15T12:00:00Z")), -12_219_249_600)
    }

    func testParseRejectsMalformedInputs() {
        let invalid = [
            "",
            "2024-03-15",
            "2024-03-15T10:20:30",
            "2024-03-15t10:20:30Z",
            "2024-03-15T10:20:30z",
            "2024/03/15T10:20:30Z",
            "2024-03-15 10:20:30Z",
            "2024-00-15T10:20:30Z",
            "2024-13-15T10:20:30Z",
            "2024-03-00T10:20:30Z",
            "2024-03-32T10:20:30Z",
            "2024-03-15T24:00:00Z",
            "2024-03-15T10:60:00Z",
            "2024-03-15T10:20:60Z",
            "2024-03-15T10:20:30.Z",
            "2024-03-15T10:20:30.1234Z",
            "2024-03-15T10:20:30+24:00",
            "2024-03-15T10:20:30+01:60",
            "2024-03-15T10:20:30+0100",
            "2024-03-15T10:20:30*01:00",
            "2024-03-15T10:20:30Z ",
            "0000-01-01T00:00:00Z",
            "2024-03-15T10:20:30.123+00:000",
            "2024-03-15T10:20:30é",
        ]
        for text in invalid {
            XCTAssertTrue(LoomDate.parse(text).isNull, text)
        }
    }

    func testInstantValueZoneAndDayRange() throws {
        XCTAssertEqual(LoomDate.instant(.record(["seconds": .int(100)]))?.timeIntervalSince1970, 100)
        XCTAssertEqual(LoomDate.instant(.record(["seconds": .double(100.5)]))?.timeIntervalSince1970, 100.5)
        XCTAssertNil(LoomDate.instant(.record(["seconds": .string("100")])))
        XCTAssertNil(LoomDate.instant(.record(["seconds": .int(100), "extra": .int(1)])))
        XCTAssertNil(LoomDate.instant(.record(["seconds": .double(LoomDate.firstSecond - 1)])))
        XCTAssertNil(LoomDate.instant(.record(["seconds": .double(LoomDate.lastSecond + 1)])))
        XCTAssertTrue(LoomDate.value(Date(timeIntervalSince1970: LoomDate.firstSecond - 1)).isNull)
        XCTAssertTrue(LoomDate.value(Date(timeIntervalSince1970: LoomDate.lastSecond + 1)).isNull)

        XCTAssertEqual(LoomDate.zone(.null)?.secondsFromGMT(), 0)
        XCTAssertEqual(LoomDate.zone(.string("UTC"))?.secondsFromGMT(), 0)
        XCTAssertEqual(LoomDate.zone(.string("Asia/Tokyo"))?.secondsFromGMT(), 9 * 3600)
        XCTAssertNotNil(LoomDate.zone(.string("America/New_York")))
        XCTAssertNotNil(LoomDate.zone(.string("Etc/GMT+5")))
        XCTAssertNotNil(LoomDate.zone(.string("Etc/GMT-5")))
        XCTAssertNotNil(LoomDate.zone(.string("America/Argentina/Buenos_Aires")))
        XCTAssertNil(LoomDate.zone(.int(0)))
        XCTAssertNil(LoomDate.zone(.string("America/New York")))
        XCTAssertNil(LoomDate.zone(.string("No/SuchZone")))
        XCTAssertNil(LoomDate.zone(.string(String(repeating: "A", count: 65))))

        let ny = try XCTUnwrap(LoomDate.zone(.string("America/New_York")))
        let springDate = try XCTUnwrap(LoomDate.instant(LoomDate.parse("2024-03-10T12:00:00Z")))
        let spring = try XCTUnwrap(LoomDate.dayRange(springDate, in: ny).asList)
        let springStart = try XCTUnwrap(LoomDate.instant(spring[0])).timeIntervalSince1970
        let springEnd = try XCTUnwrap(LoomDate.instant(spring[1])).timeIntervalSince1970
        XCTAssertEqual(springEnd - springStart, 23 * 3600)

        let fallDate = try XCTUnwrap(LoomDate.instant(LoomDate.parse("2024-11-03T12:00:00Z")))
        let fall = try XCTUnwrap(LoomDate.dayRange(fallDate, in: ny).asList)
        let fallStart = try XCTUnwrap(LoomDate.instant(fall[0])).timeIntervalSince1970
        let fallEnd = try XCTUnwrap(LoomDate.instant(fall[1])).timeIntervalSince1970
        XCTAssertEqual(fallEnd - fallStart, 25 * 3600)

        let utcDate = try XCTUnwrap(LoomDate.instant(LoomDate.parse("2024-03-15T10:20:30Z")))
        let utcRange = try XCTUnwrap(LoomDate.dayRange(utcDate, in: LoomDate.utc).asList)
        let utcStart = try XCTUnwrap(LoomDate.instant(utcRange[0])).timeIntervalSince1970
        let utcEnd = try XCTUnwrap(LoomDate.instant(utcRange[1])).timeIntervalSince1970
        XCTAssertEqual(utcEnd - utcStart, 86_400)
    }

    func testDateHelpersAreThreadSafeUnderConcurrentCalls() throws {
        let ny = try XCTUnwrap(LoomDate.zone(.string("America/New_York")))
        let tokyo = try XCTUnwrap(LoomDate.zone(.string("Asia/Tokyo")))
        let expected = LoomDate.parse("2024-03-15T10:20:30.25Z")
        let expectedDate = try XCTUnwrap(LoomDate.instant(expected))
        let expectedNYRange = LoomDate.dayRange(expectedDate, in: ny)
        let expectedTokyoRange = LoomDate.dayRange(expectedDate, in: tokyo)
        let group = DispatchGroup()
        let lock = NSLock()
        var failures: [String] = []
        func fail(_ message: String) {
            lock.lock()
            failures.append(message)
            lock.unlock()
        }
        for worker in 0..<6 {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                for _ in 0..<60 {
                    if LoomDate.parse("2024-03-15T10:20:30.25Z") != expected {
                        fail("parse \(worker)")
                    }
                    if LoomDate.parse("1582-10-04T12:00:00Z") != .record(["seconds": .double(-12_219_336_000)]) {
                        fail("julian \(worker)")
                    }
                    if LoomDate.dayRange(expectedDate, in: ny) != expectedNYRange {
                        fail("ny \(worker)")
                    }
                    if LoomDate.dayRange(expectedDate, in: tokyo) != expectedTokyoRange {
                        fail("tokyo \(worker)")
                    }
                }
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(failures, [])
    }

    func testJSONSchemaMatching() {
        XCTAssertTrue(LoomJSON.matches(.int(5), schema: .string("int")))
        XCTAssertTrue(LoomJSON.matches(.int(5), schema: .string("double")))
        XCTAssertTrue(LoomJSON.matches(.double(5.5), schema: .string("number")))
        XCTAssertFalse(LoomJSON.matches(.double(5.5), schema: .string("int")))
        XCTAssertTrue(LoomJSON.matches(LoomDate.parse("2024-03-15T10:20:30Z"), schema: .string("date")))
        XCTAssertFalse(LoomJSON.matches(.record(["seconds": .string("bad")]), schema: .string("date")))

        let optionalInt: Value = .list([.string("optional"), .string("int")])
        XCTAssertTrue(LoomJSON.matches(.null, schema: optionalInt))
        XCTAssertTrue(LoomJSON.matches(.int(1), schema: optionalInt))
        XCTAssertFalse(LoomJSON.matches(.string("x"), schema: optionalInt))

        let recordSchema: Value = .list([.string("record"), .record(["id": .string("int"), "note": optionalInt])])
        XCTAssertTrue(LoomJSON.matches(.record(["id": .int(1)]), schema: recordSchema))
        XCTAssertTrue(LoomJSON.matches(.record(["id": .int(1), "note": .int(2)]), schema: recordSchema))
        XCTAssertFalse(LoomJSON.matches(.record(["id": .int(1), "unknown": .int(2)]), schema: recordSchema))

        let enumSchema: Value = .list([.string("enum"), .record([
            "name": .string("Status"),
            "bare": .list([.string("open")]),
            "payloads": .record(["closed": .string("string")]),
        ])])
        XCTAssertTrue(LoomJSON.matches(.string("open"), schema: enumSchema))
        XCTAssertFalse(LoomJSON.matches(.string("other"), schema: enumSchema))
        XCTAssertTrue(LoomJSON.matches(.record(["$enum": .string("Status"), "$case": .string("closed"), "$payload": .string("done")]), schema: enumSchema))
        XCTAssertFalse(LoomJSON.matches(.record(["$enum": .string("Status"), "$case": .string("closed"), "$payload": .int(1)]), schema: enumSchema))
    }
}
