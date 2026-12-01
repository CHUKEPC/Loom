import Foundation

struct ScrollGestureVelocityModel {
    struct Phase: OptionSet, Equatable {
        let rawValue: UInt

        static let began = Phase(rawValue: 0x1)
        static let stationary = Phase(rawValue: 0x2)
        static let changed = Phase(rawValue: 0x4)
        static let ended = Phase(rawValue: 0x8)
        static let cancelled = Phase(rawValue: 0x10)
        static let mayBegin = Phase(rawValue: 0x20)
    }

    enum PredominantAxisMode: Int {
        case passthrough = 0
        case horizontalOnly = 1
        case verticalOnly = 2
        case automatic = 3
        case perEvent = 4
    }

    struct Event {
        var acceleratedDeltaX: Double
        var acceleratedDeltaY: Double
        var unacceleratedDeltaX: Double
        var unacceleratedDeltaY: Double
        var timestamp: Double
        var phase: Phase
        var momentumPhase: Phase
        var scrollCount: Int

        init(
            acceleratedDeltaX: Double,
            acceleratedDeltaY: Double,
            unacceleratedDeltaX: Double? = nil,
            unacceleratedDeltaY: Double? = nil,
            timestamp: Double,
            phase: Phase,
            momentumPhase: Phase = [],
            scrollCount: Int = 0
        ) {
            self.acceleratedDeltaX = acceleratedDeltaX
            self.acceleratedDeltaY = acceleratedDeltaY
            self.unacceleratedDeltaX = unacceleratedDeltaX ?? acceleratedDeltaX
            self.unacceleratedDeltaY = unacceleratedDeltaY ?? acceleratedDeltaY
            self.timestamp = timestamp
            self.phase = phase
            self.momentumPhase = momentumPhase
            self.scrollCount = scrollCount
        }
    }

    struct Consumed: Equatable {
        var deltaX: Double
        var deltaY: Double
        var velocityX: Double
        var velocityY: Double
    }

    struct VelocityFilter {
        static let emaWeight = 0.8
        static let staleInterval = 0.2
        static let minimumInterval = 0.002

        private(set) var lastTimestamp = Double.greatestFiniteMagnitude
        private(set) var rawVelocity = Double.nan

        var filteredVelocity: Double {
            return rawVelocity.isNaN ? 0 : rawVelocity
        }

        mutating func reset() {
            lastTimestamp = Double.greatestFiniteMagnitude
            rawVelocity = Double.nan
        }

        func isOutOfDate(at timestamp: Double) -> Bool {
            return timestamp - lastTimestamp > VelocityFilter.staleInterval
        }

        @discardableResult
        mutating func resetIfOutOfDate(at timestamp: Double) -> Bool {
            let outOfDate = isOutOfDate(at: timestamp)
            if outOfDate {
                reset()
            }
            return outOfDate
        }

        mutating func addDelta(_ delta: Double, at timestamp: Double) {
            let interval = timestamp - lastTimestamp
            if interval > VelocityFilter.staleInterval {
                reset()
                lastTimestamp = timestamp
                return
            }
            if !(interval > 0) {
                lastTimestamp = timestamp
                return
            }
            if delta != 0 && delta.sign != rawVelocity.sign {
                reset()
            }
            if interval < VelocityFilter.minimumInterval {
                return
            }
            let instantaneous = delta / interval
            if rawVelocity.isNaN {
                rawVelocity = instantaneous
            } else {
                let keptWeight = 1.0 - VelocityFilter.emaWeight
                rawVelocity = (rawVelocity * keptWeight).addingProduct(VelocityFilter.emaWeight, instantaneous)
            }
            lastTimestamp = timestamp
        }
    }

    struct PredominantAxisFilter {
        var mode: PredominantAxisMode
        private(set) var horizontal = VelocityFilter()
        private(set) var vertical = VelocityFilter()

        init(mode: PredominantAxisMode) {
            self.mode = mode
        }

        var velocityX: Double {
            return horizontal.filteredVelocity
        }

        var velocityY: Double {
            return vertical.filteredVelocity
        }

        mutating func reset() {
            horizontal.reset()
            vertical.reset()
        }

        @discardableResult
        mutating func resetIfOutOfDate(at timestamp: Double) -> Bool {
            let horizontalReset = horizontal.resetIfOutOfDate(at: timestamp)
            let verticalReset = vertical.resetIfOutOfDate(at: timestamp)
            return horizontalReset || verticalReset
        }

        mutating func filter(deltaX: Double, deltaY: Double, at timestamp: Double) -> (deltaX: Double, deltaY: Double) {
            var outputX = deltaX
            var outputY = deltaY
            switch mode {
            case .passthrough:
                break
            case .horizontalOnly:
                outputY = 0
            case .verticalOnly:
                outputX = 0
            case .automatic, .perEvent:
                if abs(deltaY) < abs(deltaX) {
                    outputY = 0
                } else {
                    outputX = 0
                }
            }
            horizontal.addDelta(outputX, at: timestamp)
            vertical.addDelta(outputY, at: timestamp)
            return (outputX, outputY)
        }
    }

    static let unacceleratedScrollCountLimit = 2
    static let acceleratedMomentumEndMinimumSpeed = 70.0

    private(set) var axisFilter: PredominantAxisFilter
    private(set) var pendingDeltaX: Double
    private(set) var pendingDeltaY: Double
    private(set) var velocityX: Double
    private(set) var velocityY: Double
    private(set) var deltaIsAccelerated = false
    var shouldUseUnacceleratedDelta = false
    var shouldCoalesceDeltas = true

    init(initialDeltaX: Double, initialDeltaY: Double, timestamp: Double, predominantAxisMode: PredominantAxisMode = .perEvent) {
        axisFilter = PredominantAxisFilter(mode: predominantAxisMode)
        let output = axisFilter.filter(deltaX: initialDeltaX, deltaY: initialDeltaY, at: timestamp)
        pendingDeltaX = output.deltaX
        pendingDeltaY = output.deltaY
        velocityX = axisFilter.velocityX
        velocityY = axisFilter.velocityY
    }

    mutating func monitor(_ event: Event) {
        let phase = event.phase
        let momentumPhase = event.momentumPhase
        if phase.isEmpty && momentumPhase.isEmpty {
            return
        }
        let inputX = shouldUseUnacceleratedDelta ? event.unacceleratedDeltaX : event.acceleratedDeltaX
        let inputY = shouldUseUnacceleratedDelta ? event.unacceleratedDeltaY : event.acceleratedDeltaY
        var outputX = inputX
        var outputY = inputY
        if !shouldUseUnacceleratedDelta && momentumPhase.isEmpty {
            deltaIsAccelerated = event.scrollCount > ScrollGestureVelocityModel.unacceleratedScrollCountLimit
        }
        if phase == .mayBegin {
            axisFilter.reset()
            velocityX = 0
            velocityY = 0
        } else if phase == .ended || momentumPhase == .ended {
            if axisFilter.resetIfOutOfDate(at: event.timestamp) {
                velocityX = 0
                velocityY = 0
            }
        } else {
            if phase == .began {
                axisFilter.reset()
                velocityX = 0
                velocityY = 0
            }
            let output = axisFilter.filter(deltaX: inputX, deltaY: inputY, at: event.timestamp)
            outputX = output.deltaX
            outputY = output.deltaY
            velocityX = axisFilter.velocityX
            velocityY = axisFilter.velocityY
        }
        if shouldCoalesceDeltas {
            pendingDeltaX += outputX
            pendingDeltaY += outputY
        } else {
            pendingDeltaX = outputX
            pendingDeltaY = outputY
        }
    }

    func systemMomentumEndFreezesGlide(isStretched: Bool) -> Bool {
        if isStretched {
            return false
        }
        let minimumSpeed = deltaIsAccelerated ? ScrollGestureVelocityModel.acceleratedMomentumEndMinimumSpeed : 0
        return abs(velocityX) >= minimumSpeed || abs(velocityY) >= minimumSpeed
    }

    mutating func consume() -> Consumed {
        let consumed = Consumed(deltaX: pendingDeltaX, deltaY: pendingDeltaY, velocityX: velocityX, velocityY: velocityY)
        pendingDeltaX = 0
        pendingDeltaY = 0
        return consumed
    }
}

struct ScrollTrackpadGestureModel {
    struct Tick: Equatable {
        var consumed: ScrollGestureVelocityModel.Consumed
        var filteredDeltaY: Double
        var filteredVelocityY: Double
        var canonicalOrigin: Double
        var releaseVelocity: Double
        var isStretched: Bool
        var appliedDelta: Bool
    }

    private(set) var monitor: ScrollGestureVelocityModel
    private(set) var rubberBand: ScrollRubberBandModel
    var geometry: ScrollRubberBandModel.Geometry
    private(set) var canonicalOrigin: Double
    private(set) var releaseVelocity: Double
    private(set) var isStretched: Bool

    init(
        origin: Double,
        geometry: ScrollRubberBandModel.Geometry,
        initialDeltaX: Double,
        initialDeltaY: Double,
        timestamp: Double,
        predominantAxisMode: ScrollGestureVelocityModel.PredominantAxisMode = .perEvent,
        hyperbolicCoefficient: Double = ScrollRubberBandModel.trackpadHyperbolicCoefficient,
        pointsPerPixel: Double = ScrollRubberBandModel.defaultPointsPerPixel
    ) {
        monitor = ScrollGestureVelocityModel(initialDeltaX: initialDeltaX, initialDeltaY: initialDeltaY, timestamp: timestamp, predominantAxisMode: predominantAxisMode)
        rubberBand = ScrollRubberBandModel(geometry: geometry, scrollPosition: origin, hyperbolicCoefficient: hyperbolicCoefficient, pointsPerPixel: pointsPerPixel)
        self.geometry = geometry
        canonicalOrigin = origin
        releaseVelocity = 0
        isStretched = false
    }

    mutating func receive(_ event: ScrollGestureVelocityModel.Event) {
        monitor.monitor(event)
    }

    func systemMomentumEndFreezesGlide(atShownOrigin shownOrigin: Double) -> Bool {
        let shownStretch = geometry.stretch(atScrollPosition: shownOrigin)
        return monitor.systemMomentumEndFreezesGlide(isStretched: abs(shownStretch) >= rubberBand.pointsPerPixel)
    }

    mutating func moveCanonicalOrigin(to origin: Double) {
        canonicalOrigin = origin
    }

    @discardableResult
    mutating func synchronize() -> Tick {
        let consumed = monitor.consume()
        let applied = rubberBand.synchronize(
            canonicalOrigin: canonicalOrigin,
            geometry: geometry,
            consumedDeltaX: consumed.deltaX,
            consumedDeltaY: consumed.deltaY,
            velocityY: consumed.velocityY
        )
        if applied {
            isStretched = rubberBand.isStretched
            canonicalOrigin = rubberBand.scrollPosition
            releaseVelocity = rubberBand.filteredVelocity
        } else if consumed.velocityY == 0 {
            releaseVelocity = consumed.velocityY
        }
        monitor.shouldUseUnacceleratedDelta = isStretched
        return Tick(
            consumed: consumed,
            filteredDeltaY: rubberBand.filteredDelta,
            filteredVelocityY: rubberBand.filteredVelocity,
            canonicalOrigin: canonicalOrigin,
            releaseVelocity: releaseVelocity,
            isStretched: isStretched,
            appliedDelta: applied
        )
    }

    mutating func lift() -> (origin: Double, velocity: Double) {
        synchronize()
        return (canonicalOrigin, releaseVelocity)
    }
}
