import Foundation
import simd
import CoreGraphics
import ImageIO

public enum DemoGLTF3D {
    public static let name = "robot.glb"
    public static let clipNames = ["idle", "walk", "run", "wave", "dance", "jump"]

    struct Bone {
        let name: String
        let parent: Int
        let world: F3
    }

    static let bones: [Bone] = [
        Bone(name: "robot", parent: -1, world: F3(0, 0, 0)),
        Bone(name: "hips", parent: 0, world: F3(0, 0.95, 0)),
        Bone(name: "spine", parent: 1, world: F3(0, 1.13, 0)),
        Bone(name: "chest", parent: 2, world: F3(0, 1.35, 0)),
        Bone(name: "neck", parent: 3, world: F3(0, 1.57, 0)),
        Bone(name: "head", parent: 4, world: F3(0, 1.67, 0)),
        Bone(name: "rightUpperArm", parent: 3, world: F3(0.25, 1.50, 0)),
        Bone(name: "rightForearm", parent: 6, world: F3(0.25, 1.20, 0)),
        Bone(name: "rightHand", parent: 7, world: F3(0.25, 0.93, 0)),
        Bone(name: "leftUpperArm", parent: 3, world: F3(-0.25, 1.50, 0)),
        Bone(name: "leftForearm", parent: 9, world: F3(-0.25, 1.20, 0)),
        Bone(name: "leftHand", parent: 10, world: F3(-0.25, 0.93, 0)),
        Bone(name: "rightThigh", parent: 1, world: F3(0.12, 0.90, 0)),
        Bone(name: "rightShin", parent: 12, world: F3(0.12, 0.50, 0)),
        Bone(name: "rightFoot", parent: 13, world: F3(0.12, 0.10, 0)),
        Bone(name: "leftThigh", parent: 1, world: F3(-0.12, 0.90, 0)),
        Bone(name: "leftShin", parent: 15, world: F3(-0.12, 0.50, 0)),
        Bone(name: "leftFoot", parent: 16, world: F3(-0.12, 0.10, 0)),
        Bone(name: "antenna", parent: 5, world: F3(0, 1.95, 0)),
    ]

    static let hips = 1, spine = 2, chest = 3, neck = 4, head = 5
    static let rUpper = 6, rFore = 7, rHand = 8, lUpper = 9, lFore = 10, lHand = 11
    static let rThigh = 12, rShin = 13, rFoot = 14, lThigh = 15, lShin = 16, lFoot = 17, antenna = 18
    static let skinJoints = Array(1 ... 17)

    struct Prim {
        var p: [Float] = []
        var n: [Float] = []
        var uv: [Float] = []
        var j: [UInt16] = []
        var w: [Float] = []
        var idx: [UInt32] = []
    }

    static func tip(_ b: Int) -> F3 {
        if let child = bones.indices.first(where: { bones[$0].parent == b && $0 != antenna }) { return bones[child].world }
        switch b {
        case head: return F3(0, 1.95, 0)
        case rHand, lHand: return bones[b].world + F3(0, -0.1, 0)
        case rFoot, lFoot: return bones[b].world + F3(0, -0.04, 0.12)
        default: return bones[b].world + F3(0, 0.1, 0)
        }
    }

    static func skin(_ p: F3, _ candidates: [Int]) -> (SIMD4<UInt16>, F4) {
        var scored: [(Int, Float)] = []
        for b in candidates {
            let a = bones[b].world, c = tip(b)
            let ab = c - a
            let t = max(0, min(1, simd_dot(p - a, ab) / max(1e-6, simd_length_squared(ab))))
            let d = simd_length(p - (a + ab * t))
            let w = 1 / pow(d * d + 1e-3, 2)
            scored.append((b, w))
        }
        scored.sort { $0.1 > $1.1 }
        var ji = SIMD4<UInt16>(0, 0, 0, 0)
        var jw = F4(0, 0, 0, 0)
        var sum: Float = 0
        for k in 0 ..< min(4, scored.count) { sum += scored[k].1 }
        for k in 0 ..< min(4, scored.count) {
            ji[k] = UInt16(scored[k].0 - 1)
            jw[k] = scored[k].1 / sum
        }
        return (ji, jw)
    }

    static func capsule(_ prim: inout Prim, from a: F3, to b: F3, axis: F3? = nil, radius r: Float, sides: Int = 16, caps: Int = 5, bones candidates: [Int]?, sphereUV: Bool = false, back: F3? = nil) {
        let L = simd_length(b - a)
        let d = axis ?? (L > 1e-6 ? (b - a) / L : F3(0, 1, 0))
        let helper: F3 = abs(d.y) < 0.9 ? F3(0, 1, 0) : F3(0, 0, 1)
        let u = back ?? simd_normalize(simd_cross(helper, d))
        let v = simd_cross(d, u)
        var rings: [(F3, Float)] = []
        for k in 0 ... caps { rings.append((a, -Float.pi / 2 + Float.pi / 2 * Float(k) / Float(caps))) }
        for k in (L > 1e-6 ? 0 : 1) ... caps { rings.append((b, Float.pi / 2 * Float(k) / Float(caps))) }
        let base = UInt32(prim.p.count / 3)
        for (ri, ring) in rings.enumerated() {
            let (center, theta) = ring
            for s in 0 ... sides {
                let phi = Float(s) / Float(sides) * 2 * .pi
                let radial = u * cos(phi) + v * sin(phi)
                let normal = d * sin(theta) + radial * cos(theta)
                let pos = center + normal * r
                prim.p += [pos.x, pos.y, pos.z]
                prim.n += [normal.x, normal.y, normal.z]
                let ringFrac = Float(ri) / Float(rings.count - 1)
                prim.uv += sphereUV ? [Float(s) / Float(sides), 1 - (0.5 + theta / .pi)] : [Float(s) / Float(sides), 1 - ringFrac]
                if let candidates {
                    let (ji, jw) = skin(pos, candidates)
                    prim.j += [ji.x, ji.y, ji.z, ji.w]
                    prim.w += [jw.x, jw.y, jw.z, jw.w]
                }
            }
        }
        let row = UInt32(sides + 1)
        for ri in 0 ..< UInt32(rings.count - 1) {
            for s in 0 ..< UInt32(sides) {
                let i0 = base + ri * row + s
                let i1 = i0 + 1
                let i2 = i0 + row + 1
                let i3 = i0 + row
                prim.idx += [i0, i1, i2, i0, i2, i3]
            }
        }
    }

    static func quat(_ axis: F3, _ degrees: Float) -> F4 {
        simd_quatf(angle: degrees * .pi / 180, axis: simd_normalize(axis)).vector
    }

    static func mul(_ a: F4, _ b: F4) -> F4 {
        (simd_quatf(vector: a) * simd_quatf(vector: b)).vector
    }

    static let X = F3(1, 0, 0), Y = F3(0, 1, 0), Z = F3(0, 0, 1)

    struct ClipSpec {
        let name: String
        let duration: Float
        let keys: Int
        let interpolation: String
        let rotations: [Int: (Float) -> F4]
        let translations: [Int: (Float) -> F3]
    }

    static func local(_ b: Int) -> F3 {
        let p = bones[b].parent
        return p >= 0 ? bones[b].world - bones[p].world : bones[b].world
    }

    static func clips() -> [ClipSpec] {
        let tau = 2 * Float.pi
        let hipsY = local(hips).y
        let antennaY = local(antenna).y
        let spinAntenna: (Float) -> F4 = { t in quat(Y, t * 360) }
        return [
            ClipSpec(name: "idle", duration: 2.4, keys: 24, interpolation: "LINEAR", rotations: [
                chest: { t in quat(X, 3 * sin(tau * t / 2.4)) },
                head: { t in quat(Y, 14 * sin(tau * t / 2.4)) },
                rUpper: { t in quat(Z, 7 + 2 * sin(tau * t / 2.4)) },
                lUpper: { t in quat(Z, -7 - 2 * sin(tau * t / 2.4)) },
                antenna: { t in spinAntenna(t / 2.4) },
            ], translations: [
                antenna: { t in F3(0, antennaY + 0.02 * sin(2 * tau * t / 2.4), 0) },
            ]),
            ClipSpec(name: "walk", duration: 1.0, keys: 16, interpolation: "LINEAR", rotations: [
                rThigh: { t in quat(X, 28 * sin(tau * t)) },
                lThigh: { t in quat(X, -28 * sin(tau * t)) },
                rShin: { t in quat(X, 8 + 34 * max(0, sin(tau * t + 1.2))) },
                lShin: { t in quat(X, 8 + 34 * max(0, sin(tau * t + 1.2 + .pi))) },
                rUpper: { t in mul(quat(Z, 6), quat(X, -22 * sin(tau * t))) },
                lUpper: { t in mul(quat(Z, -6), quat(X, 22 * sin(tau * t))) },
                rFore: { _ in quat(X, -16) },
                lFore: { _ in quat(X, -16) },
                chest: { t in quat(Y, 6 * sin(tau * t)) },
                antenna: { t in spinAntenna(t) },
            ], translations: [
                hips: { t in F3(0, hipsY + 0.025 * cos(2 * tau * t), 0) },
            ]),
            ClipSpec(name: "run", duration: 0.64, keys: 16, interpolation: "LINEAR", rotations: [
                rThigh: { t in quat(X, 46 * sin(tau * t / 0.64)) },
                lThigh: { t in quat(X, -46 * sin(tau * t / 0.64)) },
                rShin: { t in quat(X, 12 + 70 * max(0, sin(tau * t / 0.64 + 1.3))) },
                lShin: { t in quat(X, 12 + 70 * max(0, sin(tau * t / 0.64 + 1.3 + .pi))) },
                rUpper: { t in mul(quat(Z, 8), quat(X, -42 * sin(tau * t / 0.64))) },
                lUpper: { t in mul(quat(Z, -8), quat(X, 42 * sin(tau * t / 0.64))) },
                rFore: { _ in quat(X, -70) },
                lFore: { _ in quat(X, -70) },
                spine: { _ in quat(X, 12) },
                chest: { t in mul(quat(X, 4), quat(Y, 10 * sin(tau * t / 0.64))) },
                antenna: { t in spinAntenna(2 * t / 0.64) },
            ], translations: [
                hips: { t in F3(0, hipsY - 0.03 + 0.05 * abs(cos(tau * t / 0.64)), 0) },
            ]),
            ClipSpec(name: "wave", duration: 1.6, keys: 4, interpolation: "CUBICSPLINE", rotations: [
                rUpper: { t in quat(Z, 145 + 8 * cos(tau * t / 0.8)) },
                rFore: { t in quat(Z, 28 * cos(tau * t / 0.8)) },
                rHand: { t in quat(Z, 12 * cos(tau * t / 0.8)) },
                head: { _ in quat(Z, -8) },
            ], translations: [:]),
            ClipSpec(name: "dance", duration: 2.0, keys: 8, interpolation: "STEP", rotations: [
                hips: { t in quat(Y, Int(t * 4) % 2 == 0 ? 22 : -22) },
                rUpper: { t in quat(Z, Int(t * 4) % 2 == 0 ? 150 : 40) },
                lUpper: { t in quat(Z, Int(t * 4) % 2 == 0 ? -40 : -150) },
                head: { t in quat(Z, Int(t * 4) % 2 == 0 ? 10 : -10) },
            ], translations: [
                hips: { t in F3(0, hipsY - (Int(t * 4) % 2 == 0 ? 0 : 0.06), 0) },
            ]),
            ClipSpec(name: "jump", duration: 0.9, keys: 18, interpolation: "LINEAR", rotations: [
                rThigh: { t in quat(X, -jumpCurve(t, crouch: 42, air: 12)) },
                lThigh: { t in quat(X, -jumpCurve(t, crouch: 42, air: 12)) },
                rShin: { t in quat(X, jumpCurve(t, crouch: 74, air: 22)) },
                lShin: { t in quat(X, jumpCurve(t, crouch: 74, air: 22)) },
                rUpper: { t in quat(Z, 8 + jumpAir(t) * 140) },
                lUpper: { t in quat(Z, -8 - jumpAir(t) * 140) },
            ], translations: [
                hips: { t in F3(0, hipsY - 0.16 * jumpCrouch(t) + 0.4 * jumpAir(t), 0) },
            ]),
        ]
    }

    static func smooth(_ x: Float) -> Float {
        let c = max(0, min(1, x))
        return c * c * (3 - 2 * c)
    }

    static func jumpCrouch(_ t: Float) -> Float {
        if t < 0.2 { return smooth(t / 0.2) }
        if t < 0.35 { return 1 - smooth((t - 0.2) / 0.15) }
        if t < 0.62 { return 0 }
        if t < 0.72 { return smooth((t - 0.62) / 0.1) }
        return 1 - smooth((t - 0.72) / 0.18)
    }

    static func jumpAir(_ t: Float) -> Float {
        guard t > 0.25, t < 0.68 else { return 0 }
        return sin((t - 0.25) / 0.43 * .pi)
    }

    static func jumpCurve(_ t: Float, crouch: Float, air: Float) -> Float {
        crouch * jumpCrouch(t) + air * jumpAir(t)
    }

    static func lin(_ hex: UInt32) -> [Double] {
        func c(_ v: UInt32) -> Double {
            let s = Double(v) / 255
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return [c((hex >> 16) & 255), c((hex >> 8) & 255), c(hex & 255), 1]
    }

    static func faceTexture() -> Data {
        let w = 256, h = 128
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return Data() }
        func rgb(_ hex: UInt32) -> CGColor {
            let r = CGFloat((hex >> 16) & 255) / 255
            let g = CGFloat((hex >> 8) & 255) / 255
            let b = CGFloat(hex & 255) / 255
            return CGColor(colorSpace: space, components: [r, g, b, 1]) ?? CGColor(red: r, green: g, blue: b, alpha: 1)
        }
        func rect(_ u0: CGFloat, _ v0: CGFloat, _ u1: CGFloat, _ v1: CGFloat) -> CGRect {
            CGRect(x: u0 * CGFloat(w), y: (1 - v1) * CGFloat(h), width: (u1 - u0) * CGFloat(w), height: (v1 - v0) * CGFloat(h))
        }
        ctx.setFillColor(rgb(0xDDE4EE))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(rgb(0xC5CEDB))
        ctx.fill(rect(0, 0.0, 1, 0.12))
        ctx.setFillColor(rgb(0xFF8A3D))
        ctx.fill(rect(0, 0.80, 1, 0.86))
        ctx.setFillColor(rgb(0x1A2333))
        ctx.addPath(CGPath(roundedRect: rect(0.35, 0.30, 0.65, 0.64), cornerWidth: 14, cornerHeight: 14, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(rgb(0x4DE8FF))
        for cu in [0.445, 0.555] as [CGFloat] {
            ctx.addPath(CGPath(roundedRect: rect(cu - 0.028, 0.39, cu + 0.028, 0.50), cornerWidth: 4, cornerHeight: 4, transform: nil))
            ctx.fillPath()
        }
        ctx.setFillColor(rgb(0x2C9DB5))
        ctx.fill(rect(0.47, 0.555, 0.53, 0.575))
        guard let image = ctx.makeImage() else { return Data() }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, "public.png" as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return Data() }
        return out as Data
    }

    public static func writer() -> GLTFWriter {
        var w = GLTFWriter()
        w.extensionsUsed = ["KHR_materials_unlit"]
        w.materials = [
            ["name": "body", "pbrMetallicRoughness": ["baseColorFactor": lin(0xE9EEF5), "metallicFactor": 0.55, "roughnessFactor": 0.35]],
            ["name": "accent", "pbrMetallicRoughness": ["baseColorFactor": lin(0xFF8A3D), "metallicFactor": 0.15, "roughnessFactor": 0.45]],
            ["name": "face", "pbrMetallicRoughness": ["baseColorTexture": ["index": 0], "metallicFactor": 0.1, "roughnessFactor": 0.4]],
            ["name": "glow", "pbrMetallicRoughness": ["baseColorFactor": lin(0x59F0FF), "metallicFactor": 0.0, "roughnessFactor": 1.0], "extensions": ["KHR_materials_unlit": [String: Any]()]],
        ]
        _ = w.image(png: faceTexture())

        var body = Prim(), accent = Prim(), face = Prim()
        capsule(&body, from: F3(0, 1.02, 0), to: F3(0, 1.40, 0), radius: 0.19, bones: [hips, spine, chest])
        capsule(&accent, from: F3(-0.09, 0.93, 0), to: F3(0.09, 0.93, 0), radius: 0.12, bones: [hips])
        capsule(&body, from: F3(0, 1.50, 0), to: F3(0, 1.64, 0), radius: 0.06, sides: 12, caps: 3, bones: [chest, neck, head])
        for side: Float in [1, -1] {
            let r = side > 0
            let x = 0.25 * side
            capsule(&accent, from: F3(x, 1.50, 0), to: F3(x, 1.50, 0), axis: Y, radius: 0.085, sides: 14, caps: 5, bones: [chest, r ? rUpper : lUpper])
            capsule(&body, from: F3(x, 1.47, 0), to: F3(x, 1.24, 0), radius: 0.065, bones: [chest, r ? rUpper : lUpper, r ? rFore : lFore])
            capsule(&body, from: F3(x, 1.17, 0), to: F3(x, 0.99, 0), radius: 0.056, bones: [r ? rUpper : lUpper, r ? rFore : lFore, r ? rHand : lHand])
            capsule(&accent, from: F3(x, 0.88, 0), to: F3(x, 0.88, 0), axis: Y, radius: 0.07, sides: 12, caps: 4, bones: [r ? rHand : lHand])
            let lx = 0.12 * side
            capsule(&body, from: F3(lx, 0.85, 0), to: F3(lx, 0.55, 0), radius: 0.088, bones: [hips, r ? rThigh : lThigh, r ? rShin : lShin])
            capsule(&accent, from: F3(lx, 0.50, 0), to: F3(lx, 0.50, 0), axis: Y, radius: 0.075, sides: 12, caps: 4, bones: [r ? rThigh : lThigh, r ? rShin : lShin])
            capsule(&body, from: F3(lx, 0.46, 0), to: F3(lx, 0.16, 0), radius: 0.075, bones: [r ? rThigh : lThigh, r ? rShin : lShin, r ? rFoot : lFoot])
            capsule(&accent, from: F3(lx, 0.06, -0.04), to: F3(lx, 0.06, 0.12), radius: 0.06, sides: 12, caps: 3, bones: [r ? rFoot : lFoot])
        }
        let headCenter = F3(0, 1.80, 0)
        capsule(&face, from: headCenter, to: headCenter, axis: Y, radius: 0.17, sides: 28, caps: 9, bones: [head], sphereUV: true, back: F3(0, 0, -1))

        var squash: [Float] = []
        squash.reserveCapacity(face.p.count)
        var i = 0
        while i < face.p.count {
            let dx = face.p[i] - headCenter.x, dy = face.p[i + 1] - headCenter.y, dz = face.p[i + 2] - headCenter.z
            squash += [dx * 0.18, -dy * 0.22, dz * 0.12]
            i += 3
        }

        var primitives: [[String: Any]] = []
        for (prim, material, target) in [(body, 0, nil), (accent, 1, nil), (face, 2, squash)] as [(Prim, Int, [Float]?)] {
            var attributes: [String: Any] = [
                "POSITION": w.floats(prim.p, type: "VEC3", minMax: true),
                "NORMAL": w.floats(prim.n, type: "VEC3"),
                "TEXCOORD_0": w.floats(prim.uv, type: "VEC2"),
                "JOINTS_0": w.uint16(prim.j, type: "VEC4"),
                "WEIGHTS_0": w.floats(prim.w, type: "VEC4"),
            ]
            if material == 1 { attributes["JOINTS_0"] = w.uint8(prim.j.map { UInt8($0) }, type: "VEC4") }
            var p: [String: Any] = ["attributes": attributes, "indices": w.uint16(prim.idx.map { UInt16($0) }, type: "SCALAR", target: 34963), "material": material]
            if let target { p["targets"] = [["POSITION": w.floats(target, type: "VEC3", minMax: true)]] }
            primitives.append(p)
        }
        w.meshes.append(["name": "robotBody", "primitives": primitives, "weights": [0.35]])

        var stalk = Prim(), ball = Prim()
        capsule(&stalk, from: F3(0, -0.03, 0), to: F3(0, 0.12, 0), radius: 0.014, sides: 8, caps: 2, bones: nil)
        capsule(&ball, from: F3(0, 0.16, 0), to: F3(0, 0.16, 0), axis: Y, radius: 0.04, sides: 12, caps: 4, bones: nil)
        capsule(&stalk, from: F3(-0.05, 0.05, 0), to: F3(0.05, 0.05, 0), radius: 0.012, sides: 8, caps: 2, bones: nil)
        var antennaPrims: [[String: Any]] = []
        for (prim, material) in [(stalk, 1), (ball, 3)] {
            antennaPrims.append([
                "attributes": ["POSITION": w.floats(prim.p, type: "VEC3", minMax: true), "NORMAL": w.floats(prim.n, type: "VEC3")],
                "indices": w.uint32(prim.idx, type: "SCALAR", target: 34963),
                "material": material,
                "mode": 4,
            ])
        }
        w.meshes.append(["name": "antenna", "primitives": antennaPrims])

        for (bi, b) in bones.enumerated() {
            var node: [String: Any] = ["name": b.name]
            let t = local(bi)
            if t != F3(0, 0, 0) { node["translation"] = [Double(t.x), Double(t.y), Double(t.z)] }
            let children = bones.indices.filter { bones[$0].parent == bi }
            var kids = children
            if bi == 0 { kids.append(bones.count) }
            if !kids.isEmpty { node["children"] = kids }
            if bi == antenna { node["mesh"] = 1 }
            w.nodes.append(node)
        }
        w.nodes.append(["name": "robotBody", "mesh": 0, "skin": 0])
        w.sceneNodes = [0]

        var ibm: [Float] = []
        for j in skinJoints {
            let p = bones[j].world
            ibm += [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -p.x, -p.y, -p.z, 1]
        }
        w.skins.append(["name": "robotSkin", "joints": skinJoints, "inverseBindMatrices": w.floats(ibm, type: "MAT4"), "skeleton": 0])

        for clip in clips() {
            var samplers: [[String: Any]] = []
            var channels: [[String: Any]] = []
            let times = (0 ... clip.keys).map { Float($0) * clip.duration / Float(clip.keys) }
            let input = w.floats(times, type: "SCALAR", minMax: true)
            let cubic = clip.interpolation == "CUBICSPLINE"
            func add(_ node: Int, _ path: String, _ values: [Float], comps: Int) {
                var out: [Float] = []
                if cubic {
                    for k in 0 ..< times.count {
                        out += [Float](repeating: 0, count: comps)
                        out += values[k * comps ..< (k + 1) * comps]
                        out += [Float](repeating: 0, count: comps)
                    }
                } else {
                    out = values
                }
                samplers.append(["input": input, "output": w.floats(out, type: comps == 4 ? "VEC4" : "VEC3"), "interpolation": clip.interpolation])
                channels.append(["sampler": samplers.count - 1, "target": ["node": node, "path": path]])
            }
            for (node, f) in clip.rotations.sorted(by: { $0.key < $1.key }) {
                var values: [Float] = []
                var prev = F4(0, 0, 0, 1)
                for t in times {
                    var q = f(clip.interpolation == "STEP" && t >= clip.duration ? 0 : t)
                    if simd_dot(q, prev) < 0 { q = -q }
                    prev = q
                    values += [q.x, q.y, q.z, q.w]
                }
                add(node, "rotation", values, comps: 4)
            }
            for (node, f) in clip.translations.sorted(by: { $0.key < $1.key }) {
                var values: [Float] = []
                for t in times {
                    let v = f(clip.interpolation == "STEP" && t >= clip.duration ? 0 : t)
                    values += [v.x, v.y, v.z]
                }
                add(node, "translation", values, comps: 3)
            }
            w.animations.append(["name": clip.name, "samplers": samplers, "channels": channels])
        }
        return w
    }

    public static func glb() -> Data {
        writer().glb()
    }

    public static func gltf() -> Data {
        writer().gltf()
    }
}
