import Foundation
import XCTest

struct ListTrace: Decodable {
    struct Row: Decodable, Equatable {
        let key: String
        let height: Double
    }

    struct List: Decodable {
        let anchor: String
        let width: Double
        let viewport_height: Double
        let initial_scroll: String
    }

    struct Event: Decodable {
        let t_ms: Int
        let op: String
        let key: String?
        let height: Double?
        let anim: Bool?
        let at: String?
        let after: String?
        let before: String?
        let rows: [Row]?
        let style: String?
        let path: String?
        let dy: Double?
        let duration_ms: Int?
        let kind: String?
        let width: Double?
        let viewport_height: Double?
        let heights: [String: Double]?
        let note: String?
    }

    struct Expectation: Decodable {
        let mode: String
        let from_ms: Int
        let to_ms: Int
        let key: String?
    }

    let format: String
    let name: String
    let description: String
    let glitches: [String]
    let list: List
    let initial: [Row]
    let events: [Event]
    let expect: [Expectation]

    static let ops: Set<String> = ["insert", "insert_many", "remove", "resize", "reload", "scroll", "scroll_to_bottom", "viewport"]
    static let modes: Set<String> = ["pinned_bottom", "stable", "reading_anchor"]

    static var directory: URL {
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")
    }

    static func load(_ name: String) throws -> ListTrace {
        let data = try Data(contentsOf: directory.appendingPathComponent(name + ".json"))
        return try JSONDecoder().decode(ListTrace.self, from: data)
    }

    static func all(prefix: String) throws -> [ListTrace] {
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }.sorted()
        return try names.map { try load(String($0.dropLast(5))) }
    }

    var updates: [(t_ms: Int, events: [Event])] {
        var result: [(t_ms: Int, events: [Event])] = []
        for event in events {
            if let last = result.last, last.t_ms == event.t_ms {
                result[result.count - 1].events.append(event)
            } else {
                result.append((event.t_ms, [event]))
            }
        }
        return result
    }

    func replay(_ step: (_ t_ms: Int, _ rows: [Row], _ viewport: (width: Double, height: Double)) -> Void) throws {
        var rows = initial
        var viewport = (width: list.width, height: list.viewport_height)
        func index(_ key: String) throws -> Int {
            guard let index = rows.firstIndex(where: { $0.key == key }) else {
                throw TraceError.unknownKey(name, key)
            }
            return index
        }
        for update in updates {
            for event in update.events {
                switch event.op {
                case "insert":
                    let key = try XCTUnwrap(event.key)
                    guard !rows.contains(where: { $0.key == key }) else {
                        throw TraceError.duplicateKey(name, key)
                    }
                    let row = Row(key: key, height: try XCTUnwrap(event.height))
                    if let after = event.after {
                        rows.insert(row, at: try index(after) + 1)
                    } else if let before = event.before {
                        rows.insert(row, at: try index(before))
                    } else if event.at == "top" {
                        rows.insert(row, at: 0)
                    } else {
                        rows.append(row)
                    }
                case "insert_many":
                    let added = try XCTUnwrap(event.rows)
                    rows.insert(contentsOf: added, at: event.at == "top" ? 0 : rows.count)
                case "remove":
                    rows.remove(at: try index(try XCTUnwrap(event.key)))
                case "resize", "reload":
                    let at = try index(try XCTUnwrap(event.key))
                    rows[at] = Row(key: rows[at].key, height: try XCTUnwrap(event.height))
                case "viewport":
                    viewport = (event.width ?? viewport.width, event.viewport_height ?? viewport.height)
                    for (key, height) in event.heights ?? [:] {
                        let at = try index(key)
                        rows[at] = Row(key: key, height: height)
                    }
                case "scroll", "scroll_to_bottom":
                    break
                default:
                    throw TraceError.unknownOp(name, event.op)
                }
            }
            step(update.t_ms, rows, viewport)
        }
    }

    enum TraceError: Error {
        case unknownKey(String, String)
        case duplicateKey(String, String)
        case unknownOp(String, String)
    }
}

final class ListTraceFixtureTests: XCTestCase {
    func testAIChatTracesReplay() throws {
        let traces = try ListTrace.all(prefix: "ai-chat-")
        XCTAssertGreaterThanOrEqual(traces.count, 16)
        var glitches = Set<String>()
        for trace in traces {
            XCTAssertEqual(trace.format, "loom-list-trace/1", trace.name)
            XCTAssertEqual(trace.list.anchor, "bottom", trace.name)
            XCTAssertFalse(trace.initial.isEmpty, trace.name)
            XCTAssertFalse(trace.expect.isEmpty, trace.name)
            glitches.formUnion(trace.glitches)
            var previous = -1
            for event in trace.events {
                XCTAssertGreaterThanOrEqual(event.t_ms, previous, "\(trace.name) events out of order")
                previous = event.t_ms
                XCTAssertTrue(ListTrace.ops.contains(event.op), "\(trace.name) \(event.op)")
                if let height = event.height {
                    XCTAssertGreaterThanOrEqual(height, 0, trace.name)
                }
            }
            for expectation in trace.expect {
                XCTAssertTrue(ListTrace.modes.contains(expectation.mode), "\(trace.name) \(expectation.mode)")
                XCTAssertLessThan(expectation.from_ms, expectation.to_ms, trace.name)
            }
            var updates = 0
            try trace.replay { _, rows, _ in
                updates += 1
                XCTAssertEqual(Set(rows.map(\.key)).count, rows.count, "\(trace.name) duplicate keys")
            }
            XCTAssertEqual(updates, trace.updates.count, trace.name)
        }
        XCTAssertEqual(glitches.count, 18)
    }
}
