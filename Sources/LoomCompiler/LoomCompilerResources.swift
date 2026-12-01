import Foundation

enum LoomCompilerResources {
    static let bundle: Bundle = Bundle.main.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent("Loom_LoomCompiler.bundle")) } ?? Bundle.module
}
