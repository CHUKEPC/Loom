import Foundation
import simd
import LoomCore
import LoomGame

struct P3NavAgent {
    var path: [F3]
    var index: Int
    var speed: Float
    var id: String
}

final class Scene3DGame {
    var rig = LoomCameraRig()
    var rigged = false
    var lastTarget: F3?
    var nav: LoomNavMesh?
    var navSignature = 0
    var navPolygons: [[F3]] = []
    var path: [F3] = []
    var fixedTicking = false
    var budget = LoomTickBudget()
}

extension Scene3DModel {
    static func vecOrNil(_ v: Value?) -> F3? {
        guard let l = v?.asList, l.count == 3 else { return nil }
        let f = F3(float(l[0], .nan), float(l[1], .nan), float(l[2], .nan))
        return f.x.isFinite && f.y.isFinite && f.z.isFinite ? f : nil
    }
}

extension ScenePhysics {
    static let maxNavAgents = 32

    func stepNavAgents(_ h: Float) {
        for body in navAgents.keys.sorted() {
            guard var a = navAgents[body], world.isValid(body), characters[body] != nil else {
                navAgents[body] = nil
                continue
            }
            let p = world.transform(body).p
            var walk = F3.zero
            while a.index < a.path.count {
                let d = a.path[a.index] - p
                let flat = F3(d.x, 0, d.z)
                let dist = simd_length(flat)
                if dist <= max(0.05, a.speed * h) {
                    a.index += 1
                    continue
                }
                walk = flat / dist * min(a.speed, dist / h)
                break
            }
            if a.index >= a.path.count {
                navAgents[body] = nil
                walkCharacter(body, .zero)
                note("arrive3d", [.string(a.id)])
            } else {
                navAgents[body] = a
                walkCharacter(body, walk)
            }
        }
    }
}

extension LoomScenePlugin {
    func applyGameConfig(_ r: LoomRecord?) {
        var rig = game.rig
        rig.smoothing = config.camera.smoothing
        rig.deadZone = .zero
        rig.lookAhead = .zero
        rig.lookAheadSmoothing = 0.3
        rig.boundsMin = nil
        rig.boundsMax = nil
        rig.viewHalf = .zero
        rig.shakeAmplitude = F3(repeating: 0.25)
        rig.shakeDecay = 1.6
        var rigged = false
        if case let .record(cr)? = r?["camera"], cr["case"]?.asString == "follow" {
            if let d = Scene3DModel.vecOrNil(cr["deadZone"]) { rig.deadZone = simd_abs(d); rigged = true }
            if let d = Scene3DModel.vecOrNil(cr["lookAhead"]) {
                rig.lookAhead = d
                rigged = true
            } else if let n = cr["lookAhead"]?.asDouble, n.isFinite {
                rig.lookAhead = F3(repeating: Float(max(0, min(n, 10))))
                rigged = true
            }
            rig.lookAheadSmoothing = max(0, min(5, Scene3DModel.float(cr["lookAheadSmoothing"], 0.3)))
            if let b = cr["bounds"]?.asList, b.count == 2, let lo = Scene3DModel.vecOrNil(b[0]), let hi = Scene3DModel.vecOrNil(b[1]) {
                rig.boundsMin = simd_min(lo, hi)
                rig.boundsMax = simd_max(lo, hi)
                rigged = true
            }
            if let s = cr["shake"]?.asDouble, s.isFinite { rig.shakeAmplitude = F3(repeating: Float(max(0, min(s, 100)))) }
            rig.shakeDecay = max(0.01, min(20, Scene3DModel.float(cr["shakeDecay"], 1.6)))
        }
        rig.seed(config.seed)
        let trustBudget = LoomTickBudget.defaultMs(view?.trust ?? .untrusted)
        let asked = r?["tickBudget"]?.asDouble ?? trustBudget
        game.budget.budgetMs = max(0.0001, min(trustBudget, asked.isFinite ? asked : trustBudget))
        game.rig = rig
        game.rigged = rigged
        if let ph = physics { applyTiming(ph, r) }
    }

    func applyTiming(_ ph: ScenePhysics, _ r: LoomRecord?) {
        if let names = r?["layers"]?.asList, ph.layerNames.isEmpty {
            ph.layerNames = names.prefix(27).compactMap { $0.asString }
        }
        let timeScale = r?["timeScale"]?.asDouble ?? 1
        ph.setTiming(timeScale: view?.trust == .untrusted ? min(1, timeScale) : timeScale, tickHz: r?["tickHz"]?.asDouble, ticking: game.fixedTicking, cap: scene.limits.ticksPerSecond)
        if game.fixedTicking, ph.fixedTick == nil {
            ph.fixedTick = { [weak self, weak ph] in
                guard let self, let ph, let view = self.view else { return }
                guard !self.game.budget.frozen else { return }
                self.needsDraw = false
                let t0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                _ = view.handle("fixedTick", [.double(Double(min(ph.tickEvery, ph.clock.hz)) / Double(ph.clock.hz))])
                if self.game.budget.record(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - t0) / 1e6) {
                    NSLog("Loom3D: %@", self.game.budget.diagnostic)
                    if self.handlers.contains("budget3d") { ph.notes.append(("budget3d", [.string(self.game.budget.diagnostic)])) }
                }
                if self.needsDraw { self.scene.update() }
            }
        }
    }

    func followRig(_ want: F3, node n: Node3D, dt: Double) -> F3 {
        var velocity = F3.zero
        if let ph = physics, n.body >= 0, ph.world.isValid(n.body) {
            velocity = ph.world.linearVelocity(n.body)
        } else if let last = game.lastTarget, dt > 0 {
            velocity = (want - last) / Float(dt)
        }
        game.lastTarget = want
        if !game.rig.started { game.rig.reset(to: want) }
        if dt > 0 { game.rig.step(target: want, velocity: velocity, dt: Float(dt)) }
        followSettled = game.rig.settled
        return game.rig.position + game.rig.shakeOffset
    }

    func shakeOnly(dt: Double) -> F3 {
        guard game.rig.trauma > 0 || game.rig.shakeOffset != .zero else { return .zero }
        if dt > 0 { game.rig.stepShake(Float(dt)) }
        if game.rig.trauma > 0 { followSettled = false }
        return game.rig.shakeOffset
    }

    func navMesh() -> LoomNavMesh? {
        let nodes = scene.navigationNodes()
        var hasher = Hasher()
        var count = 0
        let box = MeshLibrary.primitive("box"), plane = MeshLibrary.primitive("plane")
        for n in nodes where n.hasBounds {
            count += 1
            withUnsafeBytes(of: n.instance) { hasher.combine(bytes: $0) }
        }
        hasher.combine(count)
        let signature = hasher.finalize()
        if count == 0 {
            game.nav = nil
            game.navSignature = 0
            return nil
        }
        if let nav = game.nav, signature == game.navSignature { return nav }
        game.navPolygons.removeAll(keepingCapacity: true)
        for n in nodes where n.hasBounds && game.navPolygons.count < LoomNavMesh.maxPolygons {
            let corners: [F3]
            if n.mesh === box || n.mesh === plane {
                let y: Float = n.mesh === box ? 0.5 : 0
                corners = [F3(-0.5, y, 0.5), F3(0.5, y, 0.5), F3(0.5, y, -0.5), F3(-0.5, y, -0.5)].map { c in
                    let w = n.instance * F4(c, 1)
                    return F3(w.x, w.y, w.z)
                }
            } else {
                corners = [F3(n.lo.x, n.hi.y, n.hi.z), F3(n.hi.x, n.hi.y, n.hi.z), F3(n.hi.x, n.hi.y, n.lo.z), F3(n.lo.x, n.hi.y, n.lo.z)]
            }
            game.navPolygons.append(corners)
        }
        let nav = LoomNavMesh(polygons: game.navPolygons, climb: 0.35, weld: 0.05)
        game.nav = nav
        game.navSignature = signature
        return nav
    }

    func navPath(_ a: F3, _ b: F3) -> [F3]? {
        guard let nav = navMesh(), nav.findPath(from: a, to: b, into: &game.path) else { return nil }
        return game.path
    }

    func layerMask(_ ph: ScenePhysics, _ args: [Value], _ i: Int) -> UInt32 {
        guard i < args.count, args[i] != .null else { return .max }
        return ph.layerBits(args[i]) ?? .max
    }

    func queryGame(_ name: String, _ args: [Value]) -> Value? {
        func num(_ i: Int) -> Float? { args.clampedFloat(at: i, limit: 1e6) }
        switch name {
        case "g3d.fixedTime":
            guard let ph = physics else { return .double(0) }
            return .double((ph.clock.time * 10_000).rounded() / 10_000)
        case "g3d.navPath":
            guard let x1 = num(0), let y1 = num(1), let z1 = num(2), let x2 = num(3), let y2 = num(4), let z2 = num(5),
                  let path = navPath(F3(x1, y1, z1), F3(x2, y2, z2)) else { return .null }
            return .list(path.map { .list([r3($0.x), r3($0.y), r3($0.z)]) })
        case "g3d.navNearest":
            guard let x = num(0), let y = num(1), let z = num(2), let hit = navMesh()?.nearest(F3(x, y, z)) else { return .null }
            return .list([r3(hit.point.x), r3(hit.point.y), r3(hit.point.z)])
        default:
            return nil
        }
    }

    func performGame(_ name: String, _ args: [Value]) -> Bool {
        func num(_ i: Int) -> Float? { args.clampedFloat(at: i, limit: 1e6) }
        switch name {
        case "g3d.cameraShake":
            game.rig.shake(max(0, min(1, num(0) ?? 0.5)))
            followSettled = false
            needsDraw = true
            schedule()
        case "g3d.navigate":
            guard let id = args.first?.asString, let x = num(1), let y = num(2), let z = num(3),
                  let ph = physics, let n = scene.node(id), n.body >= 0, ph.characters[n.body] != nil else { return true }
            let from = ph.world.transform(n.body).p
            guard let path = navPath(from, F3(x, y, z)) else {
                ph.navAgents[n.body] = nil
                return true
            }
            guard ph.navAgents[n.body] != nil || ph.navAgents.count < ScenePhysics.maxNavAgents else { return true }
            ph.navAgents[n.body] = P3NavAgent(path: path, index: 0, speed: max(0.01, min(50, num(4) ?? 3)), id: id)
            ph.world.wake(n.body)
            ph.kicked = true
            physicsAwake = true
            schedule()
        default:
            return false
        }
        return true
    }
}
