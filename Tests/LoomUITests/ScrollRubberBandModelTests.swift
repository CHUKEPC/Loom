import XCTest
@testable import LoomUI

private struct RubberBandFixtureFile: Decodable {
    struct Setup: Decodable {
        let documentFrame: [Double]
        let clippingSize: [Double]
        let constrainedClippingOrigin: [Double]
        let pointsPerPixel: Double
        let hyperbolicCoefficientSetTo: Double
        let scrollPositionSetTo: [Double]
    }

    struct Step: Decodable {
        let delta: [Double]
        let velocity: [Double]
        let filteredDelta: [Double]
        let filteredVelocity: [Double]
        let scrollPosition: [Double]
        let isStretched: Bool
    }

    struct Case: Decodable {
        let id: String
        let setup: Setup
        let steps: [Step]
    }

    let cases: [Case]
}

private struct LiveProbeStep {
    let delta: Double
    let velocity: Double
    let position: Double
    let filteredDelta: Double
    let filteredVelocity: Double
    let overflow: Double
    let isStretched: Bool
}

private struct LiveProbeCase {
    let name: String
    let geometry: ScrollRubberBandModel.Geometry
    let coefficient: Double
    let start: Double
    let steps: [LiveProbeStep]
}

final class ScrollRubberBandModelTests: XCTestCase {
    private func loadFixture() throws -> RubberBandFixtureFile {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/appkit-rubberband.json")
        return try JSONDecoder().decode(RubberBandFixtureFile.self, from: Data(contentsOf: url))
    }

    func testOracleStepsMatchExactly() throws {
        let fixture = try loadFixture()
        XCTAssertFalse(fixture.cases.isEmpty)
        var failures: [String] = []
        var stepCount = 0
        var stretchedSteps = 0
        for fixtureCase in fixture.cases {
            let setup = fixtureCase.setup
            let geometry = ScrollRubberBandModel.Geometry(
                documentOriginY: setup.documentFrame[1],
                documentHeight: setup.documentFrame[3],
                clipHeight: setup.clippingSize[1],
                constrainedClipOriginY: setup.constrainedClippingOrigin[1]
            )
            var model = ScrollRubberBandModel(
                geometry: geometry,
                scrollPosition: 0,
                hyperbolicCoefficient: setup.hyperbolicCoefficientSetTo,
                pointsPerPixel: setup.pointsPerPixel
            )
            model.setScrollPosition(setup.scrollPositionSetTo[1])
            for (index, step) in fixtureCase.steps.enumerated() {
                model.addDelta(step.delta[1], velocity: step.velocity[1])
                stepCount += 1
                if step.isStretched {
                    stretchedSteps += 1
                }
                let label = "\(fixtureCase.id) step \(index)"
                if model.scrollPosition.bitPattern != step.scrollPosition[1].bitPattern {
                    failures.append("\(label) position \(model.scrollPosition) expected \(step.scrollPosition[1])")
                }
                if model.filteredDelta.bitPattern != step.filteredDelta[1].bitPattern {
                    failures.append("\(label) filteredDelta \(model.filteredDelta) expected \(step.filteredDelta[1])")
                }
                if model.filteredVelocity.bitPattern != step.filteredVelocity[1].bitPattern {
                    failures.append("\(label) filteredVelocity \(model.filteredVelocity) expected \(step.filteredVelocity[1])")
                }
                if model.isStretched != step.isStretched {
                    failures.append("\(label) isStretched \(model.isStretched) expected \(step.isStretched)")
                }
            }
        }
        print("ScrollRubberBandModelTests: \(fixture.cases.count) cases, \(stepCount) steps, \(stretchedSteps) stretched")
        XCTAssertTrue(failures.isEmpty, "\(failures.count) mismatches, first: \(failures.prefix(10).joined(separator: "\n"))")
    }

    private static let liveProbeCases: [LiveProbeCase] = [
        LiveProbeCase(
            name: "crossingBoundary",
            geometry: ScrollRubberBandModel.Geometry(documentOriginY: 0, documentHeight: 2000, clipHeight: 400, constrainedClipOriginY: 0),
            coefficient: 0.075,
            start: 0.5,
            steps: [
                LiveProbeStep(delta: 5, velocity: 600, position: 0x0p+0, filteredDelta: -0x1p-1, filteredVelocity: -0x1.2cp+9, overflow: 0x1.2p+2, isStretched: false),
                LiveProbeStep(delta: 5, velocity: 600, position: 0x0p+0, filteredDelta: -0x1p-1, filteredVelocity: -0x0p+0, overflow: 0x1.3p+3, isStretched: false),
            ]
        ),
        LiveProbeCase(
            name: "zeroDeltaKeepsVelocity",
            geometry: ScrollRubberBandModel.Geometry(documentOriginY: 0, documentHeight: 2000, clipHeight: 400, constrainedClipOriginY: 0),
            coefficient: 0.075,
            start: 800,
            steps: [
                LiveProbeStep(delta: 0, velocity: 600, position: 0x1.9p+9, filteredDelta: 0x0p+0, filteredVelocity: -0x1.2cp+9, overflow: 0x0p+0, isStretched: false),
                LiveProbeStep(delta: -0.0, velocity: -0.0, position: 0x1.9p+9, filteredDelta: 0x0p+0, filteredVelocity: -0x0p+0, overflow: 0x0p+0, isStretched: false),
                LiveProbeStep(delta: 0, velocity: -600, position: 0x1.9p+9, filteredDelta: 0x0p+0, filteredVelocity: 0x1.2cp+9, overflow: 0x0p+0, isStretched: false),
            ]
        ),
        LiveProbeCase(
            name: "zeroDeltaWhileStretched",
            geometry: ScrollRubberBandModel.Geometry(documentOriginY: 0, documentHeight: 2000, clipHeight: 400, constrainedClipOriginY: 0),
            coefficient: 0.075,
            start: -20,
            steps: [
                LiveProbeStep(delta: 0, velocity: 600, position: -0x1.4p+4, filteredDelta: 0x0p+0, filteredVelocity: -0x1.2cp+9, overflow: 0x0p+0, isStretched: true),
                LiveProbeStep(delta: 0, velocity: -600, position: -0x1.4p+4, filteredDelta: 0x0p+0, filteredVelocity: 0x1.2cp+9, overflow: 0x0p+0, isStretched: true),
            ]
        ),
        LiveProbeCase(
            name: "beyondClipHeight",
            geometry: ScrollRubberBandModel.Geometry(documentOriginY: 0, documentHeight: 2000, clipHeight: 400, constrainedClipOriginY: 0),
            coefficient: 0.075,
            start: -500,
            steps: [
                LiveProbeStep(delta: 5, velocity: 600, position: -0x1.8fp+8, filteredDelta: 0x1.94p+6, filteredVelocity: -0x1.2cp+9, overflow: 0x1.86a027fffff94p+21, isStretched: true),
                LiveProbeStep(delta: -5, velocity: -600, position: -0x1.8fp+8, filteredDelta: 0x1.94p+6, filteredVelocity: -0x0p+0, overflow: 0x1.869ffffffff94p+21, isStretched: true),
                LiveProbeStep(delta: 30, velocity: 0, position: -0x1.8fp+8, filteredDelta: 0x1.94p+6, filteredVelocity: -0x0p+0, overflow: 0x1.86a0effffff94p+21, isStretched: true),
            ]
        ),
        LiveProbeCase(
            name: "documentWithinTolerance",
            geometry: ScrollRubberBandModel.Geometry(documentOriginY: 0, documentHeight: 400.00005, clipHeight: 400, constrainedClipOriginY: 7),
            coefficient: 0.075,
            start: 7,
            steps: [
                LiveProbeStep(delta: 5, velocity: 600, position: 0x1.cp+2, filteredDelta: 0x0p+0, filteredVelocity: -0x0p+0, overflow: 0x1.4p+2, isStretched: false),
                LiveProbeStep(delta: 5, velocity: 600, position: 0x1.cp+2, filteredDelta: 0x0p+0, filteredVelocity: -0x0p+0, overflow: 0x1.4p+3, isStretched: false),
                LiveProbeStep(delta: 5, velocity: 600, position: 0x1.8p+2, filteredDelta: -0x1p+0, filteredVelocity: -0x1.2cp+9, overflow: 0x1.a21ca8872a75p+0, isStretched: true),
                LiveProbeStep(delta: -20, velocity: -2400, position: 0x1.cp+2, filteredDelta: 0x0p+0, filteredVelocity: 0x1.2cp+11, overflow: -0x1.4p+2, isStretched: true),
            ]
        ),
        LiveProbeCase(
            name: "documentPastTolerance",
            geometry: ScrollRubberBandModel.Geometry(documentOriginY: 0, documentHeight: 400.0002, clipHeight: 400, constrainedClipOriginY: 7),
            coefficient: 0.075,
            start: 0,
            steps: [
                LiveProbeStep(delta: 5, velocity: 600, position: 0x0p+0, filteredDelta: 0x0p+0, filteredVelocity: -0x0p+0, overflow: 0x1.4p+2, isStretched: false),
                LiveProbeStep(delta: 5, velocity: 600, position: 0x0p+0, filteredDelta: 0x0p+0, filteredVelocity: -0x0p+0, overflow: 0x1.4p+3, isStretched: false),
                LiveProbeStep(delta: 5, velocity: 600, position: -0x1p+0, filteredDelta: -0x1p+0, filteredVelocity: -0x1.2cp+9, overflow: 0x1.a21ca8872a75p+0, isStretched: true),
                LiveProbeStep(delta: -20, velocity: -2400, position: 0x0p+0, filteredDelta: 0x0p+0, filteredVelocity: 0x1.2cp+11, overflow: -0x1.4p+2, isStretched: true),
            ]
        ),
        LiveProbeCase(
            name: "zeroCoefficient",
            geometry: ScrollRubberBandModel.Geometry(documentOriginY: 0, documentHeight: 2000, clipHeight: 400, constrainedClipOriginY: 0),
            coefficient: 0,
            start: 0,
            steps: [
                LiveProbeStep(delta: 5, velocity: 600, position: 0x0p+0, filteredDelta: 0x0p+0, filteredVelocity: -0x0p+0, overflow: 0x1.4p+2, isStretched: false),
                LiveProbeStep(delta: 5, velocity: 600, position: 0x0p+0, filteredDelta: 0x0p+0, filteredVelocity: -0x0p+0, overflow: 0x1.4p+3, isStretched: false),
                LiveProbeStep(delta: 5, velocity: 600, position: 0x0p+0, filteredDelta: 0x0p+0, filteredVelocity: -0x0p+0, overflow: 0x1.ep+3, isStretched: false),
                LiveProbeStep(delta: 5, velocity: 600, position: 0x0p+0, filteredDelta: 0x0p+0, filteredVelocity: -0x0p+0, overflow: 0x1.4p+4, isStretched: false),
                LiveProbeStep(delta: -30, velocity: 0, position: 0x1.4p+3, filteredDelta: 0x1.4p+3, filteredVelocity: -0x0p+0, overflow: 0x0p+0, isStretched: false),
            ]
        ),
        LiveProbeCase(
            name: "shortDocumentDistinctOrigins",
            geometry: ScrollRubberBandModel.Geometry(documentOriginY: 17.25, documentHeight: 300, clipHeight: 400, constrainedClipOriginY: 12.5),
            coefficient: 0.075,
            start: 12.5,
            steps: [
                LiveProbeStep(delta: 5, velocity: 600, position: 0x1.9p+3, filteredDelta: 0x0p+0, filteredVelocity: -0x0p+0, overflow: 0x1.4p+2, isStretched: false),
                LiveProbeStep(delta: 5, velocity: 600, position: 0x1.9p+3, filteredDelta: 0x0p+0, filteredVelocity: -0x0p+0, overflow: 0x1.4p+3, isStretched: false),
                LiveProbeStep(delta: 5, velocity: 600, position: 0x1.7p+3, filteredDelta: -0x1p+0, filteredVelocity: -0x1.2cp+9, overflow: 0x1.a21ca8872a75p+0, isStretched: true),
                LiveProbeStep(delta: -5, velocity: -600, position: 0x1.7p+3, filteredDelta: -0x1p+0, filteredVelocity: -0x0p+0, overflow: -0x1.aef1abbc6ac58p+1, isStretched: true),
                LiveProbeStep(delta: -5, velocity: -600, position: 0x1.7p+3, filteredDelta: -0x1p+0, filteredVelocity: -0x0p+0, overflow: -0x1.0bbc6aef1ab16p+3, isStretched: true),
                LiveProbeStep(delta: -5, velocity: -600, position: 0x1.9p+3, filteredDelta: 0x0p+0, filteredVelocity: 0x1.2cp+9, overflow: 0x0p+0, isStretched: true),
                LiveProbeStep(delta: -5, velocity: -600, position: 0x1.18p+4, filteredDelta: 0x1.4p+2, filteredVelocity: 0x1.2cp+9, overflow: 0x0p+0, isStretched: false),
                LiveProbeStep(delta: -5, velocity: -600, position: 0x1.18p+4, filteredDelta: 0x1.4p+2, filteredVelocity: -0x0p+0, overflow: -0x1.4p+2, isStretched: true),
                LiveProbeStep(delta: -5, velocity: -600, position: 0x1.18p+4, filteredDelta: 0x1.4p+2, filteredVelocity: -0x0p+0, overflow: -0x1.4p+3, isStretched: true),
            ]
        ),
        LiveProbeCase(
            name: "fractionalClipAndOrigin",
            geometry: ScrollRubberBandModel.Geometry(documentOriginY: 3.5, documentHeight: 1234.5, clipHeight: 333.25, constrainedClipOriginY: 0),
            coefficient: 0.075,
            start: -2.75,
            steps: [
                LiveProbeStep(delta: 0.6, velocity: 72, position: -0x1.4p+1, filteredDelta: 0x1p-2, filteredVelocity: -0x1.2p+6, overflow: 0x1.03cc04b5f1f7p+2, isStretched: true),
                LiveProbeStep(delta: 1.3, velocity: 156, position: -0x1.4p+1, filteredDelta: 0x1p-2, filteredVelocity: -0x0p+0, overflow: 0x1.56ff37e9252ap+2, isStretched: true),
                LiveProbeStep(delta: -4.1, velocity: -492, position: -0x1.4p+1, filteredDelta: 0x1p-2, filteredVelocity: -0x0p+0, overflow: 0x1.4263460afb1p+0, isStretched: true),
                LiveProbeStep(delta: 17.9, velocity: 2148, position: -0x1.cp+1, filteredDelta: -0x1.8p-1, filteredVelocity: -0x1.0c8p+11, overflow: 0x1.5292c5738055p+2, isStretched: true),
                LiveProbeStep(delta: -60.2, velocity: -7224, position: -0x1p-1, filteredDelta: 0x1.2p+1, filteredVelocity: 0x1.c38p+12, overflow: -0x1.b1c3fdd3092p+3, isStretched: true),
            ]
        ),
        LiveProbeCase(
            name: "zeroCoefficientPreStretched",
            geometry: ScrollRubberBandModel.Geometry(documentOriginY: 0, documentHeight: 2000, clipHeight: 400, constrainedClipOriginY: 0),
            coefficient: 0,
            start: -20,
            steps: [
                LiveProbeStep(delta: 5, velocity: 600, position: 0x0p+0, filteredDelta: 0x1.4p+4, filteredVelocity: -0x1.2cp+9, overflow: 0x1.95p+8, isStretched: true),
                LiveProbeStep(delta: -5, velocity: -600, position: 0x0p+0, filteredDelta: 0x1.4p+4, filteredVelocity: -0x0p+0, overflow: 0x1.9p+8, isStretched: false),
            ]
        ),
    ]

    func testLiveProbeVectorsMatchBitForBit() {
        var failures: [String] = []
        for probe in ScrollRubberBandModelTests.liveProbeCases {
            var model = ScrollRubberBandModel(geometry: probe.geometry, hyperbolicCoefficient: probe.coefficient, pointsPerPixel: 0.5)
            model.setScrollPosition(probe.start)
            for (index, step) in probe.steps.enumerated() {
                model.addDelta(step.delta, velocity: step.velocity)
                let label = "\(probe.name) step \(index)"
                let actual = [model.scrollPosition, model.filteredDelta, model.filteredVelocity, model.overflow]
                let expected = [step.position, step.filteredDelta, step.filteredVelocity, step.overflow]
                if actual.map(\.bitPattern) != expected.map(\.bitPattern) {
                    failures.append("\(label) \(actual) expected \(expected)")
                }
                if model.isStretched != step.isStretched {
                    failures.append("\(label) isStretched \(model.isStretched) expected \(step.isStretched)")
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }

    private func makeModel(position: Double, documentHeight: Double = 2000, clipHeight: Double = 400) -> ScrollRubberBandModel {
        var model = ScrollRubberBandModel(geometry: ScrollRubberBandModel.Geometry(documentHeight: documentHeight, clipHeight: clipHeight))
        model.setScrollPosition(position)
        return model
    }

    func testTopEdgeFollowsHyperbolicClosedFormWithCarriedRemainder() {
        var model = makeModel(position: 0)
        var accumulatedPull = 0.0
        for _ in 0..<120 {
            model.addDelta(4, velocity: 480)
            accumulatedPull += 4
            let expected = -floor(400 * (1 - 1 / (1 + 0.075 * accumulatedPull / 400)) + 1e-9)
            XCTAssertEqual(model.scrollPosition, expected)
        }
    }

    func testFirstTickPastMaximumEdgeIsUnresistedAndCarriesOverflow() {
        var model = makeModel(position: 1600)
        model.addDelta(-20, velocity: -2400)
        XCTAssertEqual(model.scrollPosition, 1620)
        XCTAssertFalse(model.isStretched)
        model.addDelta(-20, velocity: -2400)
        XCTAssertLessThan(model.scrollPosition, 1640)
        XCTAssertTrue(model.isStretched)

        var crossing = makeModel(position: 1590)
        crossing.addDelta(-30, velocity: -3600)
        XCTAssertEqual(crossing.scrollPosition, 1600)
        XCTAssertEqual(crossing.overflow, -20)
        XCTAssertFalse(crossing.isStretched)
        crossing.addDelta(-4, velocity: -480)
        XCTAssertEqual(crossing.scrollPosition, 1624)
    }

    func testFirstWholePointAtTopAppearsAfterAbout13Points() {
        var model = makeModel(position: 0)
        var firstVisibleTick = -1
        for tick in 0..<10 {
            model.addDelta(4, velocity: 480)
            if model.scrollPosition != 0 && firstVisibleTick < 0 {
                firstVisibleTick = tick
            }
        }
        XCTAssertEqual(firstVisibleTick, 3)
    }

    func testZeroDeltaFilterVelocityIsZeroWhenNoWholePointMoved() {
        var model = makeModel(position: 0)
        var sawZeroVelocityWhileStretched = false
        var sawFullVelocityWhileStretched = false
        for _ in 0..<40 {
            model.addDelta(4, velocity: 480)
            if model.isStretched {
                if model.filteredVelocity == 0 {
                    sawZeroVelocityWhileStretched = true
                } else {
                    XCTAssertEqual(model.filteredVelocity, -480)
                    sawFullVelocityWhileStretched = true
                }
            }
        }
        XCTAssertTrue(sawZeroVelocityWhileStretched)
        XCTAssertTrue(sawFullVelocityWhileStretched)
    }

    func testReversalIntoContentStopsAtBoundAndCarriesTheRemainder() {
        var model = makeModel(position: 0)
        model.addDelta(5, velocity: 0)
        model.addDelta(10, velocity: 0)
        model.addDelta(10, velocity: 0)
        XCTAssertEqual(model.scrollPosition, -1)
        model.addDelta(-30, velocity: 0)
        XCTAssertEqual(model.scrollPosition, 0)
        XCTAssertEqual(model.overflow, -5, accuracy: 1e-9)
        model.addDelta(-30, velocity: 0)
        XCTAssertEqual(model.scrollPosition, 35)
        XCTAssertEqual(model.overflow, 0)
        XCTAssertFalse(model.isStretched)
    }

    func testSynchronizeSetsPositionBeforeDeltaAndSkipsZeroDelta() {
        var model = makeModel(position: 1590)
        model.addDelta(-30, velocity: -3600)
        XCTAssertEqual(model.overflow, -20)
        let applied = model.synchronize(
            canonicalOrigin: 500,
            geometry: model.geometry,
            consumedDeltaX: 0,
            consumedDeltaY: 0,
            velocityY: 0
        )
        XCTAssertFalse(applied)
        XCTAssertEqual(model.scrollPosition, 500)
        XCTAssertEqual(model.filteredDelta, 0)
        XCTAssertEqual(model.filteredVelocity, 0)
        XCTAssertEqual(model.overflow, -20)
        let appliedWithDelta = model.synchronize(
            canonicalOrigin: 500,
            geometry: model.geometry,
            consumedDeltaX: 0,
            consumedDeltaY: 10,
            velocityY: 1200
        )
        XCTAssertTrue(appliedWithDelta)
        XCTAssertEqual(model.scrollPosition, 510)
        XCTAssertEqual(model.filteredDelta, 10)
        XCTAssertEqual(model.filteredVelocity, -1200)
        XCTAssertEqual(model.overflow, 0)
    }

    func testResetClearsOverflowAndSetScrollPositionKeepsIt() {
        var model = makeModel(position: 0)
        model.addDelta(30, velocity: 0)
        let carried = model.overflow
        XCTAssertNotEqual(carried, 0)
        model.setScrollPosition(100)
        XCTAssertEqual(model.overflow, carried)
        model.reset()
        XCTAssertEqual(model.overflow, 0)
    }

    func testGeometryStretchSign() {
        let geometry = ScrollRubberBandModel.Geometry(documentHeight: 2000, clipHeight: 400)
        XCTAssertEqual(geometry.stretch(atScrollPosition: 800), 0)
        XCTAssertEqual(geometry.stretch(atScrollPosition: -7), -7)
        XCTAssertEqual(geometry.stretch(atScrollPosition: 1612), 12)
        XCTAssertEqual(geometry.stretch(atScrollPosition: 1600), 0)
    }
}
