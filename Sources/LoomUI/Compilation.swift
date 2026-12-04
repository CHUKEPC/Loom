import Foundation
import LoomCore

public enum LoomCompilation {
    public struct Failure: Error, CustomStringConvertible {
        public let message: String
        public let line: Int
        public let column: Int
        public let transient: Bool

        public init(message: String, line: Int = 0, column: Int = 0, transient: Bool = false) {
            self.message = message
            self.line = line
            self.column = column
            self.transient = transient
        }

        public var description: String { line > 0 ? "\(line):\(column): \(message)" : message }
    }

    public static var compile: (String, String?, LoomLibraries?, LoomTrust) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) = { _, _, _, _ in
        throw Failure(message: "no Loom compiler is installed in this process", transient: true)
    }

    public static var compileWithModules: ((String, String?, LoomLibraries?, LoomTrust, LoomModuleResolver?, String?) throws -> (document: Document, sourceMap: [Int32: Range<Int>]))?

    public static var compileEncoded: ((String, String?, LoomLibraries?, LoomTrust, LoomModuleResolver?, String?) throws -> Data)?

    public static func encoded(_ source: String, prelude: String?, libraries: LoomLibraries?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil) throws -> Data {
        if let compileEncoded { return try compileEncoded(source, prelude, libraries, trust, mayImportModules(source) ? modules : nil, sourceID) }
        return try document(source, prelude: prelude, libraries: libraries, trust: trust, modules: modules, sourceID: sourceID).encoded()
    }

    public static func sourceMap(_ source: String, prelude: String?, libraries: LoomLibraries?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) {
        guard mayImportModules(source), let modules, let compileWithModules else { return try compile(source, prelude, libraries, trust) }
        return try compileWithModules(source, prelude, libraries, trust, modules, sourceID)
    }

    package static func mayImportModules(_ source: String) -> Bool {
        source.contains(".loom") && source.contains("import")
    }

    private final class WarningCapture {
        var warnings: [Failure] = []
    }

    private static let warningKey = "LoomCompilation.warningCapture"

    @_spi(LoomTools) public static func capturingWarnings<T>(_ body: () throws -> T) rethrows -> (T, [Failure]) {
        let dictionary = Thread.current.threadDictionary
        let previous = dictionary[warningKey]
        let capture = WarningCapture()
        dictionary[warningKey] = capture
        defer { dictionary[warningKey] = previous }
        return (try body(), capture.warnings)
    }

    private static let warningsLock = NSLock()
    private static var storedWarnings: [Failure] = []

    public static var lastWarnings: [Failure] {
        get {
            warningsLock.lock()
            defer { warningsLock.unlock() }
            return storedWarnings
        }
        set {
            if let capture = Thread.current.threadDictionary[warningKey] as? WarningCapture {
                capture.warnings = newValue
                return
            }
            warningsLock.lock()
            storedWarnings = newValue
            warningsLock.unlock()
        }
    }

    public static func document(_ source: String, prelude: String?, libraries: LoomLibraries?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil) throws -> Document {
        try sourceMap(source, prelude: prelude, libraries: libraries, trust: trust, modules: modules, sourceID: sourceID).document
    }
}
