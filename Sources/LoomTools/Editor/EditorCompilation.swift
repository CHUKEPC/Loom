import Foundation
import QuartzCore
import LoomCore
@_spi(LoomTools) import LoomUI

struct EditorCompilation {
    let source: String
    let document: Document
    let sourceMap: [Int32: Range<Int>]
    let warnings: [LoomCompilation.Failure]
    let bytes: Data
    let ms: Double

    static func stateValue(_ text: String, trust: LoomTrust) throws -> Value? {
        let source = "state v = \(text)\nText(\"\")"
        let document = try LoomCompilation.document(source, prelude: nil, libraries: nil, trust: trust)
        guard document.state.count == 1, document.state[0].name == "v" else { return nil }
        return document.state[0].initial
    }

    init(_ source: String, compile: (String) throws -> Document) throws {
        let start = CACurrentMediaTime()
        self.source = source
        document = try compile(source)
        sourceMap = [:]
        warnings = []
        bytes = document.encoded()
        ms = (CACurrentMediaTime() - start) * 1000
    }

    init(_ source: String, prelude: String?, libraries: LoomLibraries, trust: LoomTrust, modules: LoomModuleResolver?, sourceID: String?) throws {
        let start = CACurrentMediaTime()
        let (compiled, warnings) = try LoomCompilation.capturingWarnings {
            try LoomCompilation.sourceMap(source, prelude: prelude, libraries: libraries, trust: trust, modules: modules, sourceID: sourceID)
        }
        self.source = source
        document = compiled.document
        sourceMap = compiled.sourceMap
        self.warnings = warnings
        bytes = compiled.document.encoded()
        ms = (CACurrentMediaTime() - start) * 1000
    }
}
