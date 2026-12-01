import Foundation
import simd

public struct LoomCastHit: Equatable {
    public var fraction: Float
    public var normal: SIMD2<Float>
    public var body: Int32
    public var velocity: SIMD2<Float>
    public var oneWay: Bool

    public init(fraction: Float, normal: SIMD2<Float>, body: Int32 = -1, velocity: SIMD2<Float> = .zero, oneWay: Bool = false) {
        self.fraction = fraction
        self.normal = normal
        self.body = body
        self.velocity = velocity
        self.oneWay = oneWay
    }
}

public protocol LoomPlatformerWorld {
    func cast(halfSize: SIMD2<Float>, from: SIMD2<Float>, by: SIMD2<Float>, oneWay: Bool) -> LoomCastHit?
}

public struct LoomPlatformerTuning: Equatable {
    public var speed: Float = 6
    public var acceleration: Float = 60
    public var deceleration: Float = 70
    public var airAcceleration: Float = 35
    public var jumpSpeed: Float = 13
    public var lowJumpGravity: Float = 2.6
    public var fallGravity: Float = 1.7
    public var maxFallSpeed: Float = 22
    public var coyoteTime: Float = 0.1
    public var jumpBuffer: Float = 0.12
    public var slopeCos: Float = cos(50 * .pi / 180)
    public var snap: Float = 0.25
    public var airJumps = 0
    public var skin: Float = 0.01
    public var dropTime: Float = 0.25

    public init() {}

    public var slopeDegrees: Float {
        get { acos(max(-1, min(1, slopeCos))) * 180 / .pi }
        set { slopeCos = cos(max(0, min(89, newValue)) * .pi / 180) }
    }
}

public struct LoomPlatformerInput: Equatable {
    public var move: Float
    public var jump: Bool
    public var down: Bool

    public init(move: Float = 0, jump: Bool = false, down: Bool = false) {
        self.move = move
        self.jump = jump
        self.down = down
    }
}

public enum LoomPlatformerMode: UInt8, Equatable {
    case idle, run, jump, fall

    public var name: String {
        switch self {
        case .idle: return "idle"
        case .run: return "run"
        case .jump: return "jump"
        case .fall: return "fall"
        }
    }
}

public struct LoomPlatformerState: Equatable {
    public var position: SIMD2<Float>
    public var velocity = SIMD2<Float>(0, 0)
    public var grounded = false
    public var groundNormal = SIMD2<Float>(0, -1)
    public var groundBody: Int32 = -1
    public var groundVelocity = SIMD2<Float>(0, 0)
    public var groundOneWay = false
    public var coyote: Float = 0
    public var buffer: Float = 0
    public var jumpHeld = false
    public var rising = false
    public var airJumps = 0
    public var drop: Float = 0
    public var facing: Float = 1
    public var wall: Float = 0
    public var landed = false
    public var landingSpeed: Float = 0
    public var jumped = false
    public var mode = LoomPlatformerMode.fall

    public init(position: SIMD2<Float>) {
        self.position = position
    }
}

public enum LoomPlatformer {
    @inline(__always) static func walkable(_ n: SIMD2<Float>, _ t: LoomPlatformerTuning) -> Bool {
        -n.y >= t.slopeCos
    }

    @inline(__always) static func tangent(_ n: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2(-n.y, n.x)
    }

    @inline(__always) static func approach(_ v: Float, _ target: Float, _ delta: Float) -> Float {
        v < target ? min(v + delta, target) : max(v - delta, target)
    }

    @inline(__always) static func advance(_ p: inout SIMD2<Float>, _ d: SIMD2<Float>, _ hit: LoomCastHit, _ skin: Float) {
        let length = simd_length(d)
        guard length > 1e-9 else { return }
        p += d * max(0, hit.fraction - skin / length)
    }

    public static func step<W: LoomPlatformerWorld>(_ s: inout LoomPlatformerState, input: LoomPlatformerInput, tuning t: LoomPlatformerTuning, gravity: Float, halfSize: SIMD2<Float>, dt: Float, world: W) {
        guard dt > 0, dt.isFinite else { return }
        let wasGrounded = s.grounded
        s.landed = false
        s.jumped = false
        s.wall = 0
        let move = input.move.isFinite ? max(-1, min(1, input.move)) : 0
        if input.jump && !s.jumpHeld { s.buffer = t.jumpBuffer } else { s.buffer = max(0, s.buffer - dt) }
        s.jumpHeld = input.jump
        if s.grounded {
            s.coyote = t.coyoteTime
            s.airJumps = t.airJumps
        } else {
            s.coyote = max(0, s.coyote - dt)
        }
        s.drop = max(0, s.drop - dt)

        let target = move * t.speed
        var vx = s.velocity.x
        let rate: Float
        if s.grounded {
            rate = abs(target) < 1e-4 ? t.deceleration : (vx * target < 0 ? t.acceleration + t.deceleration : t.acceleration)
        } else {
            rate = t.airAcceleration
        }
        vx = approach(vx, target, rate * dt)
        if abs(move) > 0.01 { s.facing = move < 0 ? -1 : 1 }

        var vy = s.velocity.y
        if s.buffer > 0 {
            if s.grounded && input.down && s.groundOneWay {
                s.drop = t.dropTime
                s.buffer = 0
                s.coyote = 0
                s.grounded = false
            } else if s.coyote > 0 || (s.airJumps > 0 && !s.grounded) {
                if s.coyote <= 0 { s.airJumps -= 1 }
                vy = -t.jumpSpeed
                s.grounded = false
                s.coyote = 0
                s.buffer = 0
                s.rising = true
                s.jumped = true
            }
        }
        if s.grounded {
            vy = 0
        } else {
            var g = gravity
            if vy < 0 {
                if s.rising && !input.jump { g *= t.lowJumpGravity }
            } else {
                g *= t.fallGravity
                s.rising = false
            }
            vy = min(vy + g * dt, t.maxFallSpeed)
        }

        let carry = s.grounded ? s.groundVelocity : SIMD2<Float>(0, 0)
        var p = s.position
        var d: SIMD2<Float> = s.grounded ? tangent(s.groundNormal) * (vx * dt) : SIMD2(vx * dt, 0)
        d.x += carry.x * dt
        for _ in 0..<3 {
            guard simd_length_squared(d) > 1e-14 else { break }
            guard let hit = world.cast(halfSize: halfSize, from: p, by: d, oneWay: false) else {
                p += d
                break
            }
            advance(&p, d, hit, t.skin)
            var rest = d * (1 - hit.fraction)
            let n = hit.normal
            if walkable(n, t) {
                if s.grounded {
                    rest = tangent(n) * rest.x
                    s.groundNormal = n
                } else {
                    rest -= n * simd_dot(rest, n)
                }
            } else {
                let into = simd_dot(rest, n)
                if into < 0 { rest -= n * into }
                if abs(n.x) > 0.5 {
                    s.wall = n.x > 0 ? -1 : 1
                    if vx * n.x < 0 { vx = 0 }
                }
                if s.grounded && rest.y < 0 { rest.y = 0 }
            }
            d = rest
        }

        let rise = vy * dt + carry.y * dt
        if rise < 0 {
            let up = SIMD2<Float>(0, rise)
            if let hit = world.cast(halfSize: halfSize, from: p, by: up, oneWay: false) {
                advance(&p, up, hit, t.skin)
                if vy < 0 && hit.normal.y > 0.5 {
                    vy = 0
                    s.rising = false
                }
            } else {
                p += up
            }
        }
        if vy >= 0 {
            let fall = max(0, rise)
            let snap: Float = wasGrounded && !s.jumped && s.drop <= 0 ? t.snap : 0
            let probe = SIMD2<Float>(0, fall + snap + t.skin)
            let hit = world.cast(halfSize: halfSize, from: p, by: probe, oneWay: s.drop <= 0)
            if let hit, walkable(hit.normal, t) {
                advance(&p, probe, hit, t.skin)
                if !wasGrounded {
                    s.landed = true
                    s.landingSpeed = vy
                }
                s.grounded = true
                s.groundNormal = hit.normal
                s.groundBody = hit.body
                s.groundVelocity = hit.velocity
                s.groundOneWay = hit.oneWay
                s.rising = false
                vy = 0
            } else {
                s.grounded = false
                s.groundBody = -1
                s.groundVelocity = .zero
                s.groundOneWay = false
                if fall > 0 {
                    let down = SIMD2<Float>(0, fall)
                    if let steep = world.cast(halfSize: halfSize, from: p, by: down, oneWay: s.drop <= 0) {
                        advance(&p, down, steep, t.skin)
                        var rest = down * (1 - steep.fraction)
                        rest -= steep.normal * min(0, simd_dot(rest, steep.normal))
                        if simd_length_squared(rest) > 1e-14 {
                            if let again = world.cast(halfSize: halfSize, from: p, by: rest, oneWay: false) {
                                advance(&p, rest, again, t.skin)
                            } else {
                                p += rest
                            }
                        }
                        let n = steep.normal
                        let slide = SIMD2<Float>(vx, vy)
                        let into = simd_dot(slide, n)
                        if into < 0 {
                            vx -= n.x * into
                            vy -= n.y * into
                        }
                    } else {
                        p += down
                    }
                }
            }
        } else {
            s.grounded = false
            s.groundBody = -1
            s.groundVelocity = .zero
            s.groundOneWay = false
        }

        s.position = p
        s.velocity = SIMD2(vx, vy)
        if s.grounded {
            s.mode = abs(vx) > t.speed * 0.08 ? .run : .idle
        } else {
            s.mode = vy < 0 ? .jump : .fall
        }
    }
}
