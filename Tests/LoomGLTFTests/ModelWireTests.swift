import Foundation
import LoomModelPayload
import XCTest
import simd

final class ModelWireTests: XCTestCase {
    private func payload(skinned: Bool) -> ModelPreviewPayload {
        let mesh = ModelPreviewPayload.Mesh(
            positions: [-0.0, 0, 0, 1, 0, 0, 0, 1, 0],
            normals: [], texcoords: [], indices: [0, 1, 2], material: -1,
            jointIndices: skinned ? Array(repeating: 0, count: 12) : [],
            jointWeights: skinned ? [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0] : []
        )
        let joint = ModelPreviewPayload.Joint(
            name: "根", parentIndex: -1, bindTranslation: .zero,
            bindRotation: SIMD4(0, 0, 0, 1), bindScale: SIMD3(repeating: 1),
            inverseBindMatrix: matrix_identity_float4x4
        )
        let track = ModelPreviewPayload.AnimationTrack(
            jointIndex: 0, times: [0, 1], translations: [0, 0, 0, 1, 0, 0],
            rotations: [0, 0, 0, 1, 0, 0, 0, 1], scales: [1, 1, 1, 1, 1, 1]
        )
        let clip = ModelPreviewPayload.AnimationClip(name: "走", duration: 1, tracks: [track], events: [.init(time: 0.5, name: "step")])
        return .init(meshes: [mesh], materials: [], textures: [],
                     skeleton: skinned ? .init(joints: [joint]) : nil, animations: skinned ? [clip] : [])
    }

    func testVersionOneGolden() throws {
        let words: [UInt32] = [
            0x334d4754, 1, 0, 0, 1,
            3, 1, 0, .max,
            0x80000000, 0, 0, 0x3f800000, 0, 0, 0, 0x3f800000, 0,
            0, 1, 2
        ]
        let bytes = Data(words.flatMap { word in
            (0..<4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) }
        })
        let model = payload(skinned: false)
        XCTAssertEqual(model.encoded(), bytes)
        let slice = (Data([7, 8, 9]) + bytes + Data([10])).dropFirst(3).dropLast()
        let decoded = try ModelPreviewPayload.decode(slice, limits: .plugin)
        XCTAssertEqual(decoded, model)
        XCTAssertEqual(decoded.meshes[0].positions[0].bitPattern, 0x80000000)
    }

    func testVersionTwoUnalignedNamesTruncationAndExactEOF() throws {
        let model = payload(skinned: true)
        let bytes = model.encoded()
        XCTAssertEqual(Array(bytes.prefix(8)), [0x54, 0x47, 0x4d, 0x33, 2, 0, 0, 0])
        let framed = Data([7, 8, 9]) + bytes + Data([10])
        let slice = framed[3..<(3 + bytes.count)]
        XCTAssertEqual(try ModelPreviewPayload.decode(slice, limits: .plugin), model)
        for length in 0..<slice.count {
            XCTAssertThrowsError(try ModelPreviewPayload.decode(slice.prefix(length), limits: .plugin), "length \(length)")
        }
        XCTAssertThrowsError(try ModelPreviewPayload.decode(framed.dropFirst(3), limits: .plugin)) {
            XCTAssertEqual($0 as? ModelPreviewPayloadError, .malformed)
        }
    }

    func testBulkVertexValidationRejectsNonFiniteAndOutOfRangeBits() throws {
        let bytes = payload(skinned: false).encoded()
        for bits: UInt32 in [0x7f80_0000, 0xff80_0000, 0x7f80_0001, 0xffc0_abcd] {
            var invalid = bytes
            invalid.replaceSubrange(36..<40, with: (0..<4).map { UInt8(truncatingIfNeeded: bits >> (8 * $0)) })
            XCTAssertThrowsError(try ModelPreviewPayload.decode(invalid, limits: .plugin)) {
                XCTAssertEqual($0 as? ModelPreviewPayloadError, .malformed)
            }
        }
        var invalidIndex = bytes
        invalidIndex[bytes.count - 4] = 3
        XCTAssertThrowsError(try ModelPreviewPayload.decode(invalidIndex, limits: .plugin)) {
            XCTAssertEqual($0 as? ModelPreviewPayloadError, .malformed)
        }
    }

    func testWireMutationFuzzWithSlicedData() throws {
        let models = [payload(skinned: false).encoded(), payload(skinned: true).encoded()]
        var random: UInt64 = 0x1012_4aed_ba91_3323
        var accepted = 0
        for i in 0..<4096 {
            random ^= random << 13
            random ^= random >> 7
            random ^= random << 17
            var bytes = Data([7, 8, 9]) + models[i % models.count]
            let position = 3 + Int(random % UInt64(bytes.count - 3))
            bytes[position] ^= UInt8(truncatingIfNeeded: random >> 32)
            let slice = bytes.dropFirst(3)
            if let decoded = try? ModelPreviewPayload.decode(slice, limits: .plugin) {
                accepted += 1
                XCTAssertNoThrow(try decoded.validate(limits: .plugin))
                XCTAssertEqual(decoded.encoded(), slice)
            }
        }
        XCTAssertGreaterThan(accepted, 0)
    }
}
