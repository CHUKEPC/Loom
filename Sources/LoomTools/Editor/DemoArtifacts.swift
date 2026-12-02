import AppKit
import LoomCore

enum DemoArtifacts {
    struct PixelDifference: Equatable {
        let count: Int
        let total: Int
        let maximum: Int

        var text: String { "\(count) / \(total) pixels differ · max channel delta \(maximum)/255" }
    }

    static func compare(_ current: CGImage, golden: CGImage) throws -> PixelDifference {
        func rgba(_ image: CGImage) -> Data? {
            let width = image.width, height = image.height
            guard (1...8192).contains(width), (1...8192).contains(height), width * height <= 16_777_216,
                  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let bytes = context.makeImage()?.dataProvider?.data, CFDataGetLength(bytes) == width * height * 4 else { return nil }
            return bytes as Data
        }
        guard current.width == golden.width, current.height == golden.height else {
            throw LoomToolError("Different pixel dimensions (\(current.width)×\(current.height) vs \(golden.width)×\(golden.height))")
        }
        guard let actual = rgba(current), let expected = rgba(golden) else { throw LoomToolError("Unable to read snapshot pixels") }
        var changed = 0
        var maximum = 0
        let blockBytes = 16_384
        for start in stride(from: 0, to: actual.count, by: blockBytes) {
            let end = min(start + blockBytes, actual.count)
            let currentBlock = actual[start..<end]
            let goldenBlock = expected[start..<end]
            if currentBlock == goldenBlock { continue }

            let currentPixels = Array(currentBlock)
            let goldenPixels = Array(goldenBlock)
            for pixel in stride(from: 0, to: currentPixels.count, by: 4) {
                let red = abs(Int(currentPixels[pixel]) - Int(goldenPixels[pixel]))
                let green = abs(Int(currentPixels[pixel + 1]) - Int(goldenPixels[pixel + 1]))
                let blue = abs(Int(currentPixels[pixel + 2]) - Int(goldenPixels[pixel + 2]))
                let alpha = abs(Int(currentPixels[pixel + 3]) - Int(goldenPixels[pixel + 3]))
                let delta = max(max(red, green), max(blue, alpha))
                if delta > 0 { changed += 1 }
                maximum = max(maximum, delta)
            }
        }
        return PixelDifference(count: changed, total: actual.count / 4, maximum: maximum)
    }

    static func disassembly(_ document: Document, bytes: Data) -> String {
        let version = bytes.count >= 6 ? UInt16(bytes[4]) | (UInt16(bytes[5]) << 8) : 0
        var lines = ["LOOM v\(version) · \(bytes.count) bytes", "\(document.nodes.count) nodes · \(document.exprs.count) expressions · \(document.actions.count) actions", ""]
        for (index, expression) in document.exprs.prefix(150).enumerated() {
            lines.append("expression #\(index)")
            lines += expression.code.prefix(60).map { "  \($0)" }
        }
        for (index, action) in document.actions.prefix(100).enumerated() {
            lines.append("action #\(index)")
            lines += action.ops.prefix(60).map { "  \($0)" }
        }
        if document.exprs.count > 150 || document.actions.count > 100 { lines.append("Showing the first 150 expressions and 100 actions. Export .loomb for the full document.") }
        return lines.joined(separator: "\n")
    }

    static func value(_ json: String) throws -> Value {
        guard let value = LoomJSON.decodeUTF8(Data(json.utf8), maxBytes: 1 << 20, maxNodes: 32_768) else {
            throw LoomToolError("Invalid fixture JSON")
        }
        return value
    }
}
