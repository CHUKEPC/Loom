import AppKit
import LoomCore

struct LoomCubeState {
    var progress: CGFloat
    var direction: CGFloat
    var settle: Bool

    init?(_ v: Value) {
        guard case let .record(r) = v else { return nil }
        progress = CGFloat(max(0, min(1, r["progress"]?.asDouble ?? 0)))
        direction = r["direction"]?.text == "left" ? -1 : 1
        settle = r["settle"]?.isTruthy ?? false
    }
}

extension Renderer {
    static let cubeSettleCurve = CAMediaTimingFunction(name: .easeInEaseOut)
    static let cubeFadeCurve = CAMediaTimingFunction(name: .easeOut)
    static let cubePerspective: CATransform3D = {
        var t = CATransform3DIdentity
        t.m34 = 1.0 / -3500
        return t
    }()

    static func cubeFaceTransform(index: Int, width: CGFloat, direction: CGFloat) -> CATransform3D {
        guard index == 1 else { return CATransform3DIdentity }
        var t = CATransform3DMakeTranslation(0, 0, 0)
        if direction > 0 {
            t = CATransform3DTranslate(t, -width, 0, 0)
            t = CATransform3DRotate(t, -.pi / 2, 0, 1, 0)
        } else {
            t = CATransform3DRotate(t, .pi / 2, 0, 1, 0)
            t = CATransform3DTranslate(t, width, 0, 0)
        }
        let d = width / 2
        return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-d, 0, 0), t), CATransform3DMakeTranslation(d, 0, 0))
    }

    func applyCube(_ e: Element, _ l: LoomLayer) {
        let id = ObjectIdentifier(l)
        let previous = cubes[id]
        guard let state = LoomCubeState(e.style.cube) else {
            if previous != nil {
                endCube(l)
                for c in e.children.prefix(2) {
                    guard let face = c.renderObject as? LoomLayer else { continue }
                    face.transform = CATransform3DIdentity
                    face.opacity = Float(c.style.opacity)
                    face.isDoubleSided = !c.style.hidesBackface
                }
            }
            return
        }
        let half = l.bounds.width / 2
        let tx = state.direction * half * state.progress
        let ry = state.direction * (.pi / 2) * state.progress
        let tz = -half * state.progress
        let settling = state.settle && previous != nil && previous != state.progress && (state.progress == 0 || state.progress == 1)
        let sublayer = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeRotation(ry, 0, 1, 0), CATransform3DMakeTranslation(tx, 0, tz)), Renderer.cubePerspective)
        if !CATransform3DEqualToTransform(l.sublayerTransform, sublayer) { l.sublayerTransform = sublayer }
        if settling {
            let from = previous ?? 0
            let start = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeRotation(state.direction * (.pi / 2) * from, 0, 1, 0), CATransform3DMakeTranslation(state.direction * half * from, 0, -half * from)), Renderer.cubePerspective)
            let settle = CABasicAnimation(keyPath: "sublayerTransform")
            settle.fromValue = NSValue(caTransform3D: start)
            settle.toValue = NSValue(caTransform3D: sublayer)
            settle.duration = 0.25
            settle.timingFunction = Renderer.cubeSettleCurve
            l.add(settle, forKey: "cube")
        } else if !state.settle {
            l.removeAnimation(forKey: "cube")
        }
        cubes[id] = state.progress
        for (i, c) in e.children.prefix(2).enumerated() {
            if let face = c.renderObject as? LoomLayer { applyCubeFace(index: i, face, state, animated: settling, from: previous) }
        }
    }

    func endCube(_ l: LoomLayer) {
        cubes[ObjectIdentifier(l)] = nil
        l.removeAnimation(forKey: "cube")
        l.sublayerTransform = CATransform3DIdentity
    }

    func applyCubeFace(_ e: Element, _ l: LoomLayer) {
        guard let p = e.parent, let state = LoomCubeState(p.style.cube), let i = p.children.prefix(2).firstIndex(where: { $0 === e }) else { return }
        applyCubeFace(index: i, l, state, animated: false, from: nil)
    }

    private func applyCubeFace(index: Int, _ l: LoomLayer, _ state: LoomCubeState, animated: Bool, from previous: CGFloat?) {
        if l.isDoubleSided { l.isDoubleSided = false }
        let t = Renderer.cubeFaceTransform(index: index, width: l.bounds.width, direction: state.direction)
        let opacity = Float(index == 0 ? 1 - state.progress : state.progress)
        if !CATransform3DEqualToTransform(l.transform, t) { l.transform = t }
        let from = previous.map { Float(index == 0 ? 1 - $0 : $0) } ?? opacity
        if l.modelOpacity != opacity { l.opacity = opacity }
        if animated, from != opacity {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = opacity
            fade.duration = 0.25
            fade.timingFunction = Renderer.cubeFadeCurve
            l.add(fade, forKey: "cubeFade")
        }
    }
}
