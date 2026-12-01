import Foundation
import LoomCore

public enum LoomShaderBuild {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    public static func embedLibrary(_ doc: inout Document, file: String) throws {
        let shaders = LoomShaderCode.shaders(in: doc.meta)
        guard !shaders.isEmpty else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("loomc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("shaders.metal")
        let air = dir.appendingPathComponent("shaders.air")
        let lib = dir.appendingPathComponent("shaders.metallib")
        try LoomShaderCode.program(shaders, file: file).write(to: source, atomically: true, encoding: .utf8)
        do {
            try run(["xcrun", "-sdk", "macosx", "metal", "-ffast-math", "-c", source.path, "-o", air.path])
        } catch let f as Failure {
            if let e = LoomShaderCode.firstError(f.description, file: file) { throw Failure(description: "\(e.line):\(e.column): Metal: \(e.message)") }
            throw f
        }
        try run(["xcrun", "-sdk", "macosx", "metallib", air.path, "-o", lib.path])
        doc.meta["shaderLibrary"] = .string(try Data(contentsOf: lib).base64EncodedString())
    }

    private static func run(_ arguments: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = arguments
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        let output = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw Failure(description: String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
