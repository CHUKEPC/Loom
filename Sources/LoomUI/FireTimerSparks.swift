import AppKit
import LoomCore

final class FireTimerSparks {
    struct Particle {
        var position: CGPoint
        let velocity: CGVector
        let birth: CFTimeInterval
        let lifetime: CFTimeInterval

        func opacity(at time: CFTimeInterval) -> CGFloat {
            let remaining = max(0, 1 - (time - birth) / lifetime)
            return remaining * remaining
        }
    }

    let layer = CALayer()
    private(set) var particles: [Particle] = []
    private var previousTime: CFTimeInterval?
    private var birthRemainder: Double = 0
    private var atStartupClamp = false

    init() {
        layer.actions = FireTimerLayer.noActions
    }

    func advance(time: CFTimeInterval, head: CGPoint, angle: CGFloat, random: (UInt32) -> UInt32 = arc4random_uniform, speedRandom: () -> UInt32 = arc4random) {
        let elapsed = previousTime.map { time - $0 } ?? 1 / 60
        let step = min(1 / 20, max(0, elapsed))
        previousTime = time
        particles.removeAll { time - $0.birth > $0.lifetime }
        for index in particles.indices {
            let velocity = particles[index].velocity
            particles[index].position.x += velocity.dx * step
            particles[index].position.y += velocity.dy * step
        }

        birthRemainder += step * 60
        let births = Int(birthRemainder)
        birthRemainder -= Double(births)
        for _ in 0..<births {
            let offset = (CGFloat(random(140)) - 40) * .pi / 180
            let direction = angle - .pi / 2 + offset
            let speed = (20 + CGFloat(speedRandom()) / CGFloat(UInt32.max) * 4) * 0.3
            let lifetime = 0.4 + Double(random(100)) * 0.01
            particles.append(Particle(position: head, velocity: CGVector(dx: cos(direction) * speed, dy: sin(direction) * speed), birth: time, lifetime: lifetime))
        }
    }

    func draw(time: CFTimeInterval, head: CGPoint, angle: CGFloat, lineWidth: CGFloat, color: CGColor, space: CGColorSpace, atStartupClamp: Bool) {
        guard !atStartupClamp || !self.atStartupClamp || layer.contents == nil else { return }
        self.atStartupClamp = atStartupClamp
        advance(time: time, head: head, angle: angle)
        let size = layer.bounds.size
        let scale = layer.contentsScale
        guard let (width, height) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale),
              let context = LoomRasterSpace.context(width: width, height: height, space: space) else { return }

        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: 0, y: -size.height)
        context.setFillColor(color)
        let diameter = lineWidth / 2 + 0.15
        let radius = diameter / 2
        for particle in particles {
            context.setAlpha(particle.opacity(at: time))
            context.fillEllipse(in: CGRect(x: particle.position.x - radius, y: particle.position.y - radius, width: diameter, height: diameter))
        }
        layer.contents = context.makeImage()
    }
}
