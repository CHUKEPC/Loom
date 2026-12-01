enum SoftStep {
    static let interval: Float = 1 / 240

    static func relaxScale(_ scale: Float, velocity: Float, frequency: Float, damping: Float) -> Float {
        let speed = frequency * interval
        return (velocity + (1 - scale) * (frequency * speed)) / (1 + damping * speed + speed * speed)
    }

    static func gasCompliance(current: Float, rest: Float, floor: Float, compressibility: Float) -> Float {
        current < floor ? 0 : compressibility / max(current / rest, 0.1)
    }
}
