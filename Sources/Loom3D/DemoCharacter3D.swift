import Foundation
import simd
import LoomModelPayload

public enum DemoCharacter3D {
    private static func quatAxisAngle(_ ax: Float, _ ay: Float, _ az: Float, _ deg: Float) -> SIMD4<Float> {
        let rad = deg * (.pi / 180) * 0.5
        let s = sin(rad)
        let c = cos(rad)
        let l = max(1e-6, sqrt(ax * ax + ay * ay + az * az))
        return SIMD4<Float>(ax / l * s, ay / l * s, az / l * s, c)
    }

    private static func addBox(
        positions: inout [Float],
        normals: inout [Float],
        texcoords: inout [Float],
        indices: inout [UInt32],
        jointIndices: inout [UInt16],
        jointWeights: inout [Float],
        center: SIMD3<Float>,
        size: SIMD3<Float>,
        uv: SIMD4<Float>,
        bone: (Float, Float, Float) -> (SIMD4<UInt16>, SIMD4<Float>)
    ) {
        let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
        let faces: [(SIMD3<Float>, [SIMD3<Float>])] = [
            (SIMD3(0, 0, 1), [SIMD3(-hx, -hy, hz), SIMD3(hx, -hy, hz), SIMD3(hx, hy, hz), SIMD3(-hx, hy, hz)]),
            (SIMD3(0, 0, -1), [SIMD3(hx, -hy, -hz), SIMD3(-hx, -hy, -hz), SIMD3(-hx, hy, -hz), SIMD3(hx, hy, -hz)]),
            (SIMD3(1, 0, 0), [SIMD3(hx, -hy, hz), SIMD3(hx, -hy, -hz), SIMD3(hx, hy, -hz), SIMD3(hx, hy, hz)]),
            (SIMD3(-1, 0, 0), [SIMD3(-hx, -hy, -hz), SIMD3(-hx, -hy, hz), SIMD3(-hx, hy, hz), SIMD3(-hx, hy, -hz)]),
            (SIMD3(0, 1, 0), [SIMD3(-hx, hy, hz), SIMD3(hx, hy, hz), SIMD3(hx, hy, -hz), SIMD3(-hx, hy, -hz)]),
            (SIMD3(0, -1, 0), [SIMD3(-hx, -hy, -hz), SIMD3(hx, -hy, -hz), SIMD3(hx, -hy, hz), SIMD3(-hx, -hy, hz)]),
        ]
        let fuv: [SIMD2<Float>] = [
            SIMD2(uv.x, uv.y), SIMD2(uv.z, uv.y), SIMD2(uv.z, uv.w), SIMD2(uv.x, uv.w),
        ]
        for (n, corners) in faces {
            let base = UInt32(positions.count / 3)
            for (ci, o) in corners.enumerated() {
                let p = center + o
                positions.append(contentsOf: [p.x, p.y, p.z])
                normals.append(contentsOf: [n.x, n.y, n.z])
                texcoords.append(contentsOf: [fuv[ci].x, fuv[ci].y])
                let (ji, jw) = bone(p.x, p.y, p.z)
                jointIndices.append(contentsOf: [ji.x, ji.y, ji.z, ji.w])
                jointWeights.append(contentsOf: [jw.x, jw.y, jw.z, jw.w])
            }
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }
    }

    public static func payload() -> ModelPreviewPayload {
        let defs: [(String, Int32, SIMD3<Float>, SIMD3<Float>)] = [
            ("root", -1, SIMD3(0, 0, 0), SIMD3(0, 0, 0)),
            ("hips", 0, SIMD3(0, 0.85, 0), SIMD3(0, 0.85, 0)),
            ("torso", 1, SIMD3(0, 1.10, 0), SIMD3(0, 0.25, 0)),
            ("head", 2, SIMD3(0, 1.52, 0), SIMD3(0, 0.42, 0)),
            ("leftArm", 2, SIMD3(-0.28, 1.40, 0), SIMD3(-0.28, 0.30, 0)),
            ("leftForearm", 4, SIMD3(-0.28, 1.12, 0), SIMD3(0, -0.28, 0)),
            ("rightArm", 2, SIMD3(0.28, 1.40, 0), SIMD3(0.28, 0.30, 0)),
            ("rightForearm", 6, SIMD3(0.28, 1.12, 0), SIMD3(0, -0.28, 0)),
            ("rightHand", 7, SIMD3(0.28, 0.86, 0), SIMD3(0, -0.26, 0)),
            ("leftLeg", 1, SIMD3(-0.12, 0.80, 0), SIMD3(-0.12, -0.05, 0)),
            ("leftShin", 9, SIMD3(-0.12, 0.42, 0), SIMD3(0, -0.38, 0)),
            ("rightLeg", 1, SIMD3(0.12, 0.80, 0), SIMD3(0.12, -0.05, 0)),
            ("rightShin", 11, SIMD3(0.12, 0.42, 0), SIMD3(0, -0.38, 0)),
        ]
        var joints: [ModelPreviewPayload.Joint] = []
        joints.reserveCapacity(defs.count)
        for (name, parent, worldPos, localPos) in defs {
            var inv = matrix_identity_float4x4
            inv.columns.3 = SIMD4<Float>(-worldPos.x, -worldPos.y, -worldPos.z, 1)
            joints.append(ModelPreviewPayload.Joint(
                name: name,
                parentIndex: parent,
                bindTranslation: localPos,
                bindRotation: SIMD4<Float>(0, 0, 0, 1),
                bindScale: SIMD3<Float>(1, 1, 1),
                inverseBindMatrix: inv
            ))
        }

        var positions: [Float] = []
        var normals: [Float] = []
        var texcoords: [Float] = []
        var indices: [UInt32] = []
        var jointIndices: [UInt16] = []
        var jointWeights: [Float] = []

        func rigid(_ b: UInt16) -> (Float, Float, Float) -> (SIMD4<UInt16>, SIMD4<Float>) {
            { _, _, _ in (SIMD4<UInt16>(b, 0, 0, 0), SIMD4<Float>(1, 0, 0, 0)) }
        }
        func blendY(_ b0: UInt16, _ b1: UInt16, _ y0: Float, _ y1: Float) -> (Float, Float, Float) -> (SIMD4<UInt16>, SIMD4<Float>) {
            { _, y, _ in
                let t = max(0, min(1, (y - y0) / (y1 - y0)))
                return (SIMD4<UInt16>(b0, b1, 0, 0), SIMD4<Float>(1 - t, t, 0, 0))
            }
        }

        let navy = SIMD4<Float>(0.05, 0.05, 0.45, 0.45)
        let blue = SIMD4<Float>(0.55, 0.05, 0.95, 0.45)
        let skin = SIMD4<Float>(0.05, 0.55, 0.45, 0.95)
        let gold = SIMD4<Float>(0.55, 0.55, 0.95, 0.95)

        addBox(positions: &positions, normals: &normals, texcoords: &texcoords, indices: &indices, jointIndices: &jointIndices, jointWeights: &jointWeights, center: SIMD3(0, 0.88, 0), size: SIMD3(0.36, 0.20, 0.22), uv: navy, bone: rigid(1))
        addBox(positions: &positions, normals: &normals, texcoords: &texcoords, indices: &indices, jointIndices: &jointIndices, jointWeights: &jointWeights, center: SIMD3(0, 1.24, 0), size: SIMD3(0.40, 0.50, 0.24), uv: blue, bone: blendY(1, 2, 0.96, 1.20))
        addBox(positions: &positions, normals: &normals, texcoords: &texcoords, indices: &indices, jointIndices: &jointIndices, jointWeights: &jointWeights, center: SIMD3(0, 1.50, 0.02), size: SIMD3(0.34, 0.08, 0.26), uv: gold, bone: rigid(2))
        addBox(positions: &positions, normals: &normals, texcoords: &texcoords, indices: &indices, jointIndices: &jointIndices, jointWeights: &jointWeights, center: SIMD3(0, 1.72, 0), size: SIMD3(0.34, 0.34, 0.32), uv: skin, bone: rigid(3))
        addBox(positions: &positions, normals: &normals, texcoords: &texcoords, indices: &indices, jointIndices: &jointIndices, jointWeights: &jointWeights, center: SIMD3(0, 1.74, 0.16), size: SIMD3(0.26, 0.09, 0.04), uv: gold, bone: rigid(3))
        addBox(positions: &positions, normals: &normals, texcoords: &texcoords, indices: &indices, jointIndices: &jointIndices, jointWeights: &jointWeights, center: SIMD3(-0.28, 1.26, 0), size: SIMD3(0.13, 0.28, 0.13), uv: blue, bone: rigid(4))
        addBox(positions: &positions, normals: &normals, texcoords: &texcoords, indices: &indices, jointIndices: &jointIndices, jointWeights: &jointWeights, center: SIMD3(-0.28, 0.99, 0), size: SIMD3(0.12, 0.26, 0.12), uv: gold, bone: blendY(5, 4, 1.00, 1.14))
        addBox(positions: &positions, normals: &normals, texcoords: &texcoords, indices: &indices, jointIndices: &jointIndices, jointWeights: &jointWeights, center: SIMD3(0.28, 1.26, 0), size: SIMD3(0.13, 0.28, 0.13), uv: blue, bone: rigid(6))
        addBox(positions: &positions, normals: &normals, texcoords: &texcoords, indices: &indices, jointIndices: &jointIndices, jointWeights: &jointWeights, center: SIMD3(0.28, 0.99, 0), size: SIMD3(0.12, 0.26, 0.12), uv: gold, bone: blendY(7, 6, 1.00, 1.14))
        addBox(positions: &positions, normals: &normals, texcoords: &texcoords, indices: &indices, jointIndices: &jointIndices, jointWeights: &jointWeights, center: SIMD3(0.28, 0.84, 0), size: SIMD3(0.11, 0.11, 0.11), uv: skin, bone: rigid(8))
        addBox(positions: &positions, normals: &normals, texcoords: &texcoords, indices: &indices, jointIndices: &jointIndices, jointWeights: &jointWeights, center: SIMD3(-0.12, 0.61, 0), size: SIMD3(0.15, 0.38, 0.16), uv: navy, bone: rigid(9))
        addBox(positions: &positions, normals: &normals, texcoords: &texcoords, indices: &indices, jointIndices: &jointIndices, jointWeights: &jointWeights, center: SIMD3(-0.12, 0.22, 0.02), size: SIMD3(0.14, 0.42, 0.18), uv: gold, bone: blendY(10, 9, 0.36, 0.46))
        addBox(positions: &positions, normals: &normals, texcoords: &texcoords, indices: &indices, jointIndices: &jointIndices, jointWeights: &jointWeights, center: SIMD3(0.12, 0.61, 0), size: SIMD3(0.15, 0.38, 0.16), uv: navy, bone: rigid(11))
        addBox(positions: &positions, normals: &normals, texcoords: &texcoords, indices: &indices, jointIndices: &jointIndices, jointWeights: &jointWeights, center: SIMD3(0.12, 0.22, 0.02), size: SIMD3(0.14, 0.42, 0.18), uv: gold, bone: blendY(12, 11, 0.36, 0.46))

        let texSize = 64
        var pixels = Data(count: texSize * texSize * 4)
        pixels.withUnsafeMutableBytes { raw in
            let ptr = raw.bindMemory(to: UInt8.self)
            for y in 0 ..< texSize {
                let v = 1.0 - Float(y) / Float(texSize)
                for x in 0 ..< texSize {
                    let u = Float(x) / Float(texSize)
                    let o = (y * texSize + x) * 4
                    if u < 0.5 && v < 0.5 {
                        ptr[o] = 46; ptr[o + 1] = 62; ptr[o + 2] = 94; ptr[o + 3] = 255
                    } else if u >= 0.5 && v < 0.5 {
                        ptr[o] = 54; ptr[o + 1] = 134; ptr[o + 2] = 245; ptr[o + 3] = 255
                    } else if u < 0.5 && v >= 0.5 {
                        ptr[o] = 245; ptr[o + 1] = 206; ptr[o + 2] = 172; ptr[o + 3] = 255
                    } else {
                        ptr[o] = 248; ptr[o + 1] = 168; ptr[o + 2] = 52; ptr[o + 3] = 255
                    }
                }
            }
        }

        let baseT = defs.map(\.3)
        let identQ = SIMD4<Float>(0, 0, 0, 1)

        func buildClip(
            name: String,
            duration: Float,
            steps: Int,
            events: [ModelPreviewPayload.AnimationEvent],
            pose: (Float) -> ([SIMD3<Float>], [SIMD4<Float>])
        ) -> ModelPreviewPayload.AnimationClip {
            var times: [Float] = []
            times.reserveCapacity(steps + 1)
            var tSamples: [[SIMD3<Float>]] = []
            var rSamples: [[SIMD4<Float>]] = []
            for s in 0 ... steps {
                let frac = Float(s) / Float(steps)
                times.append(frac * duration)
                let (ts, rs) = pose(frac)
                tSamples.append(ts)
                rSamples.append(rs)
            }
            var tracks: [ModelPreviewPayload.AnimationTrack] = []
            for j in 0 ..< defs.count {
                var outT: [Float] = []
                var outR: [Float] = []
                outT.reserveCapacity((steps + 1) * 3)
                outR.reserveCapacity((steps + 1) * 4)
                for s in 0 ... steps {
                    let v = tSamples[s][j]
                    let q = rSamples[s][j]
                    outT.append(contentsOf: [v.x, v.y, v.z])
                    outR.append(contentsOf: [q.x, q.y, q.z, q.w])
                }
                tracks.append(ModelPreviewPayload.AnimationTrack(jointIndex: UInt32(j), times: times, translations: outT, rotations: outR))
            }
            return ModelPreviewPayload.AnimationClip(name: name, duration: duration, tracks: tracks, events: events)
        }

        let idle = buildClip(name: "idle", duration: 1.5, steps: 8, events: []) { frac in
            let u = frac * .pi * 2
            var t = baseT
            var r = [SIMD4<Float>](repeating: identQ, count: defs.count)
            t[1] = SIMD3(0, 0.85 + 0.03 * sin(u), 0)
            r[2] = quatAxisAngle(1, 0, 0, 2.5 * sin(u))
            r[3] = quatAxisAngle(0, 1, 0, 10.0 * sin(u * 0.5))
            r[4] = quatAxisAngle(0, 0, 1, -6.0 - 3.0 * sin(u))
            r[6] = quatAxisAngle(0, 0, 1, 6.0 + 3.0 * sin(u))
            return (t, r)
        }

        let walk = buildClip(
            name: "walk",
            duration: 1.0,
            steps: 12,
            events: [
                ModelPreviewPayload.AnimationEvent(time: 0.25, name: "footstep_left"),
                ModelPreviewPayload.AnimationEvent(time: 0.75, name: "footstep_right"),
            ]
        ) { frac in
            let u = frac * .pi * 2
            let s = sin(u), c = cos(u)
            var t = baseT
            var r = [SIMD4<Float>](repeating: identQ, count: defs.count)
            t[1] = SIMD3(0, 0.85 + 0.05 * abs(s), 0)
            r[1] = quatAxisAngle(0, 1, 0, 6 * s)
            r[2] = quatAxisAngle(1, 0, 0, 5)
            r[4] = quatAxisAngle(1, 0, 0, -32 * s)
            r[5] = quatAxisAngle(1, 0, 0, -18 - 12 * max(0, s))
            r[6] = quatAxisAngle(1, 0, 0, 32 * s)
            r[7] = quatAxisAngle(1, 0, 0, -18 - 12 * max(0, -s))
            r[9] = quatAxisAngle(1, 0, 0, 36 * s)
            r[10] = quatAxisAngle(1, 0, 0, 28 * max(0, -c))
            r[11] = quatAxisAngle(1, 0, 0, -36 * s)
            r[12] = quatAxisAngle(1, 0, 0, 28 * max(0, c))
            return (t, r)
        }

        let run = buildClip(
            name: "run",
            duration: 0.5,
            steps: 12,
            events: [
                ModelPreviewPayload.AnimationEvent(time: 0.125, name: "footstep_left"),
                ModelPreviewPayload.AnimationEvent(time: 0.375, name: "footstep_right"),
            ]
        ) { frac in
            let u = frac * .pi * 2
            let s = sin(u), c = cos(u)
            var t = baseT
            var r = [SIMD4<Float>](repeating: identQ, count: defs.count)
            t[1] = SIMD3(0, 0.82 + 0.11 * abs(s), 0)
            r[1] = quatAxisAngle(0, 1, 0, 10 * s)
            r[2] = quatAxisAngle(1, 0, 0, 16)
            r[3] = quatAxisAngle(1, 0, 0, -10)
            r[4] = quatAxisAngle(1, 0, 0, -58 * s)
            r[5] = quatAxisAngle(1, 0, 0, -55)
            r[6] = quatAxisAngle(1, 0, 0, 58 * s)
            r[7] = quatAxisAngle(1, 0, 0, -55)
            r[9] = quatAxisAngle(1, 0, 0, 62 * s)
            r[10] = quatAxisAngle(1, 0, 0, 65 * max(0, -c))
            r[11] = quatAxisAngle(1, 0, 0, -62 * s)
            r[12] = quatAxisAngle(1, 0, 0, 65 * max(0, c))
            return (t, r)
        }

        let jump = buildClip(
            name: "jump",
            duration: 0.75,
            steps: 12,
            events: [
                ModelPreviewPayload.AnimationEvent(time: 0.125, name: "takeoff"),
                ModelPreviewPayload.AnimationEvent(time: 0.625, name: "land"),
            ]
        ) { frac in
            var t = baseT
            var r = [SIMD4<Float>](repeating: identQ, count: defs.count)
            if frac <= 1.0 / 6.0 {
                let k = frac * 6.0
                t[1] = SIMD3(0, 0.85 - 0.18 * k, 0)
                r[2] = quatAxisAngle(1, 0, 0, 18 * k)
                r[4] = quatAxisAngle(1, 0, 0, 35 * k)
                r[6] = quatAxisAngle(1, 0, 0, 35 * k)
                r[9] = quatAxisAngle(1, 0, 0, -40 * k)
                r[10] = quatAxisAngle(1, 0, 0, 75 * k)
                r[11] = quatAxisAngle(1, 0, 0, -40 * k)
                r[12] = quatAxisAngle(1, 0, 0, 75 * k)
            } else if frac <= 5.0 / 6.0 {
                let u = (frac - 1.0 / 6.0) / (4.0 / 6.0)
                let arc = 4 * u * (1 - u)
                t[1] = SIMD3(0, 0.85 + 0.95 * arc, 0)
                r[2] = quatAxisAngle(1, 0, 0, -8 * arc)
                r[4] = quatAxisAngle(1, 0, 0, -130 * arc)
                r[6] = quatAxisAngle(1, 0, 0, -130 * arc)
                r[9] = quatAxisAngle(1, 0, 0, -48 * arc)
                r[10] = quatAxisAngle(1, 0, 0, 82 * arc)
                r[11] = quatAxisAngle(1, 0, 0, -28 * arc)
                r[12] = quatAxisAngle(1, 0, 0, 52 * arc)
            } else {
                let k = 1 - (frac - 5.0 / 6.0) * 6.0
                t[1] = SIMD3(0, 0.85 - 0.14 * k, 0)
                r[2] = quatAxisAngle(1, 0, 0, 14 * k)
                r[9] = quatAxisAngle(1, 0, 0, -30 * k)
                r[10] = quatAxisAngle(1, 0, 0, 55 * k)
                r[11] = quatAxisAngle(1, 0, 0, -30 * k)
                r[12] = quatAxisAngle(1, 0, 0, 55 * k)
            }
            return (t, r)
        }

        let mesh = ModelPreviewPayload.Mesh(
            positions: positions,
            normals: normals,
            texcoords: texcoords,
            indices: indices,
            material: 0,
            jointIndices: jointIndices,
            jointWeights: jointWeights
        )
        let material = ModelPreviewPayload.Material(
            color: SIMD4(1, 1, 1, 1),
            metalness: 0.08,
            roughness: 0.45,
            texture: 0,
            lighting: .physicallyBased,
            isDoubleSided: false
        )
        let texture = ModelPreviewPayload.Texture(width: texSize, height: texSize, pixels: pixels)
        return ModelPreviewPayload(
            meshes: [mesh],
            materials: [material],
            textures: [texture],
            skeleton: ModelPreviewPayload.Skeleton(joints: joints),
            animations: [idle, walk, run, jump]
        )
    }

    public static func register(named name: String = "hero.usdz") {
        ModelLibrary.register(name: name, payload: payload())
    }
}
