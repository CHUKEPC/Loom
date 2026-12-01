import Foundation
import XCTest
@testable import LoomUI

private struct MomentumFixtureCase {
    let id: String
    let source: String
    let origin: Double
    let velocity: Double
    let documentOrigin: Double
    let documentHeight: Double
    let clipHeight: Double
    let constrainedMinOrigin: Double
    let duration: Double
    let destination: Double
    let milliseconds: [Int]
    let positions: [Double]
    let velocityMilliseconds: [Int]
    let speeds: [Double]
    let vectors: [Double]
    let rubberMilliseconds: Set<Int>
    let edge: [Double]
    let positions120: [Double]

    var model: LoomScrollMomentum {
        LoomScrollMomentum(
            initialOrigin: origin,
            velocity: velocity,
            documentHeight: documentHeight,
            clipHeight: clipHeight,
            constrainedMinOrigin: constrainedMinOrigin,
            documentOrigin: documentOrigin
        )
    }
}

private func decodeDoubles(_ text: String) -> [Double] {
    guard let data = Data(base64Encoded: text) else { return [] }
    return data.withUnsafeBytes { raw in
        (0..<(data.count / 8)).map { index in
            Double(bitPattern: raw.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self).littleEndian)
        }
    }
}

private func loadMomentumFixture() throws -> [MomentumFixtureCase] {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<2 { url.deleteLastPathComponent() }
    let data = try Data(contentsOf: url.appendingPathComponent("Fixtures/appkit-cates-momentum.json"))
    let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
    return cases.map { entry in
        let inputs = decodeDoubles(entry["inputs"] as? String ?? "")
        let scalars = decodeDoubles(entry["scalars"] as? String ?? "")
        return MomentumFixtureCase(
            id: entry["id"] as? String ?? "",
            source: entry["source"] as? String ?? "",
            origin: inputs[0],
            velocity: inputs[1],
            documentOrigin: inputs[2],
            documentHeight: inputs[3],
            clipHeight: inputs[4],
            constrainedMinOrigin: inputs[5],
            duration: scalars[0],
            destination: scalars[1],
            milliseconds: entry["ms"] as? [Int] ?? [],
            positions: decodeDoubles(entry["pos"] as? String ?? ""),
            velocityMilliseconds: entry["velMs"] as? [Int] ?? [],
            speeds: decodeDoubles(entry["speed"] as? String ?? ""),
            vectors: decodeDoubles(entry["vector"] as? String ?? ""),
            rubberMilliseconds: Set(entry["rubberMs"] as? [Int] ?? []),
            edge: decodeDoubles(entry["edge"] as? String ?? ""),
            positions120: decodeDoubles(entry["pos120"] as? String ?? "")
        )
    }
}

private func relativeError(_ value: Double, _ expected: Double) -> Double {
    value == expected ? 0 : abs(value - expected) / max(abs(expected), Double.leastNormalMagnitude)
}

final class ScrollMomentumModelTests: XCTestCase {
    func testFixtureCoversEveryFamily() throws {
        let cases = try loadMomentumFixture()
        let sources = Set(cases.map { $0.source })
        XCTAssertEqual(sources, ["live", "snapback", "pipeline", "probe"])
        XCTAssertGreaterThanOrEqual(cases.count, 800)
        XCTAssertTrue(cases.contains { $0.id.contains("halfPoint") })
        XCTAssertTrue(cases.contains { $0.id.contains("huge") })
        XCTAssertTrue(cases.contains { $0.id.contains("doc600/clip800") })
        XCTAssertTrue(cases.contains { $0.id.contains("overscrolledTop") })
        XCTAssertTrue(cases.contains { $0.id.contains("overscrolledBottom") })
    }

    func testDurationAndDestinationMatchAppKit() throws {
        var worstDuration = 0.0
        for fixture in try loadMomentumFixture() {
            let model = fixture.model
            worstDuration = max(worstDuration, relativeError(model.durationUntilStop, fixture.duration))
            XCTAssertEqual(model.destinationOrigin, fixture.destination, fixture.id)
            XCTAssertEqual(model.durationUntilStop, fixture.duration, fixture.id)
        }
        XCTAssertLessThanOrEqual(worstDuration, 1e-9)
        print("ScrollMomentumModel max relative duration error", worstDuration)
    }

    func testPositionMatchesAppKitAtEverySample() throws {
        var worst = 0.0
        var compared = 0
        for fixture in try loadMomentumFixture() {
            let model = fixture.model
            XCTAssertEqual(fixture.milliseconds.count, fixture.positions.count, fixture.id)
            for (index, millisecond) in fixture.milliseconds.enumerated() {
                let value = model.calculatedPosition(at: Double(millisecond) / 1000)
                worst = max(worst, abs(value - fixture.positions[index]))
                compared += 1
                if value != fixture.positions[index] {
                    XCTFail("\(fixture.id) at \(millisecond) ms: \(value) vs \(fixture.positions[index])")
                    break
                }
            }
        }
        print("ScrollMomentumModel max position error", worst, "over", compared, "samples")
    }

    func testPositionAtOneOver120MatchesAppKit() throws {
        var worst = 0.0
        for fixture in try loadMomentumFixture() where !fixture.positions120.isEmpty {
            let model = fixture.model
            for (index, expected) in fixture.positions120.enumerated() {
                let value = model.calculatedPosition(at: Double(index) / 120)
                worst = max(worst, abs(value - expected))
                if value != expected {
                    XCTFail("\(fixture.id) at \(index)/120 s: \(value) vs \(expected)")
                    break
                }
            }
        }
        print("ScrollMomentumModel max position error at k/120", worst)
    }

    func testEdgeTimesMatchAppKit() throws {
        var worstSpeed = 0.0
        for fixture in try loadMomentumFixture() where !fixture.edge.isEmpty {
            let model = fixture.model
            for index in 0..<(fixture.edge.count / 3) {
                let time = fixture.edge[index * 3]
                XCTAssertEqual(model.calculatedPosition(at: time), fixture.edge[index * 3 + 1], fixture.id)
                let speed = model.speed(at: time)
                worstSpeed = max(worstSpeed, relativeError(speed, fixture.edge[index * 3 + 2]))
                XCTAssertEqual(speed, fixture.edge[index * 3 + 2], fixture.id)
            }
        }
        print("ScrollMomentumModel max relative edge speed error", worstSpeed)
    }

    func testSpeedAndVelocityMatchAppKit() throws {
        var worstSpeed = 0.0
        var worstVector = 0.0
        for fixture in try loadMomentumFixture() where !fixture.velocityMilliseconds.isEmpty {
            let model = fixture.model
            for (index, millisecond) in fixture.velocityMilliseconds.enumerated() {
                let time = Double(millisecond) / 1000
                let speed = model.speed(at: time)
                let vector = model.velocity(at: time)
                worstSpeed = max(worstSpeed, relativeError(speed, fixture.speeds[index]))
                worstVector = max(worstVector, relativeError(vector, fixture.vectors[index]))
                if speed != fixture.speeds[index] || vector != fixture.vectors[index] {
                    XCTFail("\(fixture.id) at \(millisecond) ms: \(speed) \(vector) vs \(fixture.speeds[index]) \(fixture.vectors[index])")
                    break
                }
            }
        }
        XCTAssertLessThanOrEqual(worstSpeed, 1e-9)
        XCTAssertLessThanOrEqual(worstVector, 1e-9)
        print("ScrollMomentumModel max relative speed error", worstSpeed, "vector", worstVector)
    }

    func testRubberBandingRunsMatchAppKit() throws {
        for fixture in try loadMomentumFixture() where fixture.source != "probe" {
            let model = fixture.model
            for millisecond in fixture.milliseconds {
                XCTAssertEqual(
                    model.isRubberBanding(at: Double(millisecond) / 1000),
                    fixture.rubberMilliseconds.contains(millisecond),
                    "\(fixture.id) at \(millisecond) ms"
                )
            }
        }
    }

    func testAtOrAfterDurationShowsDestinationOrigin() throws {
        for fixture in try loadMomentumFixture() {
            let model = fixture.model
            let duration = model.durationUntilStop
            XCTAssertEqual(model.position(at: duration), model.destinationOrigin, fixture.id)
            XCTAssertEqual(model.position(at: duration + 0.001), model.destinationOrigin, fixture.id)
            XCTAssertEqual(model.position(at: duration + 10), model.destinationOrigin, fixture.id)
            for (index, millisecond) in fixture.milliseconds.enumerated() {
                let time = Double(millisecond) / 1000
                let expected = time < duration ? fixture.positions[index] : model.destinationOrigin
                XCTAssertEqual(model.position(at: time), expected, "\(fixture.id) at \(millisecond) ms")
            }
        }
    }

    func testFarEdgeTeleportIsReproduced() {
        let model = LoomScrollMomentum(initialOrigin: -10, velocity: 900, documentHeight: 500, clipHeight: 400, constrainedMinOrigin: 0)
        XCTAssertEqual(model.calculatedPosition(at: 0), 90)
        XCTAssertEqual(model.destinationOrigin, 100)
        XCTAssertEqual(model.durationUntilStop, 0.4453125)
    }

    func testTwoSecondCapRefitsTheCurve() {
        let model = LoomScrollMomentum(initialOrigin: 0, velocity: 40000, documentHeight: 200000, clipHeight: 400, constrainedMinOrigin: 0)
        XCTAssertEqual(model.destinationOrigin, 21543)
        XCTAssertEqual(model.durationUntilStop, 2.1542999999999997)
        XCTAssertGreaterThan(model.decelerationRate, 1000)
    }

    func testTwoSecondCapRaisesVelocityWhenRoundingAddsAPoint() {
        let model = LoomScrollMomentum(initialOrigin: 10704.125, velocity: 32039.571439637606, documentHeight: 200000, clipHeight: 400, constrainedMinOrigin: 0)
        XCTAssertEqual(model.destinationOrigin, 26731.125)
        XCTAssertEqual(model.durationUntilStop, 2.0008432165894368)
        XCTAssertEqual(model.initialVelocity, 32040.30404186785)
        XCTAssertEqual(model.decelerationRate, 0)
    }

    func testZeroHeightClipMatchesAppKit() {
        let atDocumentStart = LoomScrollMomentum(initialOrigin: 0, velocity: 0, documentHeight: 50, clipHeight: 0, constrainedMinOrigin: 0)
        XCTAssertEqual(atDocumentStart.durationUntilStop, 0)
        XCTAssertEqual(atDocumentStart.destinationOrigin, 0)
        XCTAssertFalse(atDocumentStart.isRubberBanding(at: 0))

        let insideDocument = LoomScrollMomentum(initialOrigin: 400, velocity: 1, documentHeight: 2000, clipHeight: 0, constrainedMinOrigin: 0)
        XCTAssertEqual(insideDocument.durationUntilStop, 0.64453125)
        XCTAssertEqual(insideDocument.destinationOrigin, 2000)
        XCTAssertEqual(insideDocument.elasticOffset, -1600)

        let emptyBounds = LoomScrollMomentum(initialOrigin: 0, velocity: 0, documentHeight: 0, clipHeight: 0, constrainedMinOrigin: 30)
        XCTAssertEqual(emptyBounds.durationUntilStop, 0.322265625)
        XCTAssertEqual(emptyBounds.destinationOrigin, 30)
        XCTAssertEqual(emptyBounds.elasticOffset, -30)
    }

    func testDocumentWithinBoundsEpsilonUsesClipBounds() {
        let model = LoomScrollMomentum(initialOrigin: 0, velocity: 900, documentHeight: 300.00005, clipHeight: 300, constrainedMinOrigin: 0)
        XCTAssertEqual(model.durationUntilStop, 0.439453125)
        XCTAssertEqual(model.destinationOrigin.bitPattern, (0.0).bitPattern)
        XCTAssertEqual(model.durationUntilRubberBand, 0)
    }

    func testSnapDistanceDecidesTheSignOfZero() {
        let snapped = LoomScrollMomentum(initialOrigin: 0, velocity: 4.728, documentHeight: 2000, clipHeight: 400, constrainedMinOrigin: 0)
        let unsnapped = LoomScrollMomentum(initialOrigin: 0, velocity: 4.729, documentHeight: 2000, clipHeight: 400, constrainedMinOrigin: 0)
        XCTAssertEqual(snapped.destinationOrigin.bitPattern, (0.0).bitPattern)
        XCTAssertEqual(unsnapped.destinationOrigin.bitPattern, (-0.0).bitPattern)
    }

    func testRestingModelStopsImmediately() {
        let model = LoomScrollMomentum(initialOrigin: 300, velocity: 0, documentHeight: 2000, clipHeight: 400, constrainedMinOrigin: 0)
        XCTAssertEqual(model.durationUntilStop, 0)
        XCTAssertEqual(model.destinationOrigin, 300)
        XCTAssertEqual(model.position(at: 0), 300)
        XCTAssertFalse(model.isRubberBanding(at: 0))
    }
}
