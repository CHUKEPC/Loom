import Foundation
import LoomCore

public enum LoomScreenOrigin: Equatable {
    case bundled
    case override(URL)
    case rejectedOverride(URL, String)
    case userPrelude(URL)
    case userPreludeFallback(URL, String)

    public var isUserChange: Bool { userChangeURL != nil }

    public var userChangeURL: URL? {
        switch self {
        case let .override(url), let .userPrelude(url): return url
        case .bundled, .rejectedOverride, .userPreludeFallback: return nil
        }
    }
}

public enum LoomModules {
    public static func fileResolver(root: URL, validate: ((URL, Data) throws -> Void)? = nil) -> LoomModuleResolver {
        let root = root.standardizedFileURL.resolvingSymlinksInPath()
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        return { path, importer in
            let base: URL
            if let importer {
                guard importer.hasPrefix(prefix) else { throw LoomOverrideError("module importer leaves the source directory") }
                base = root.appendingPathComponent(String(importer.dropFirst(prefix.count))).deletingLastPathComponent()
            } else {
                base = root
            }
            let file = base.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
            guard file.path.hasPrefix(prefix) else { throw LoomOverrideError("module path leaves the source directory") }
            let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard info.isRegularFile == true, let size = info.fileSize, size <= 1_048_576 else {
                throw LoomOverrideError("module must be a regular file of at most 1 MiB")
            }
            let bytes = try Data(contentsOf: file)
            guard bytes.count <= 1_048_576, let text = String(data: bytes, encoding: .utf8) else {
                throw LoomOverrideError("module must be UTF-8 and at most 1 MiB")
            }
            try validate?(file, bytes)
            return LoomModuleSource(id: file.path, text: text)
        }
    }
}

public struct LoomScreenResolver {
    #if DEBUG
    public static var developmentPrelude: (() -> String?)?
    #endif
    public static var lockedScreen: ((String) -> Bool)?
    public static var versioning: LoomOverrideVersioning?

    public var directory: URL?
    public var prelude: String?
    public var libraries: LoomLibraries = .standard
    public var signer: LoomOverrideSigner?
    public var requireSignatures = false
    public var overrideTrust: LoomTrust = .user
    public var grantsAppAccess = false
    public var cache: LoomOverrideCompileCache?
    public var userPrelude: LoomUserPrelude?

    public var documentTrust: LoomTrust { grantsAppAccess ? .app : overrideTrust }

    public var refusesSensitive: Bool { overrideTrust != .app }

    public var overrideLibraries: LoomLibraries { refusesSensitive ? libraries.refusingSensitive() : libraries }

    public init(directory: URL?, prelude: String?, signer: LoomOverrideSigner? = nil, requireSignatures: Bool = false) {
        self.directory = directory
        self.prelude = prelude
        self.signer = signer
        self.requireSignatures = requireSignatures
    }

    public static func isValidScreenId(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 96 && !id.contains("..") && !id.hasPrefix(".") && id != "components" && !id.hasSuffix(".default") && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-") }
    }

    public func isLocked(_ id: String) -> Bool {
        overrideTrust != .app && LoomScreenResolver.lockedScreen?(id) == true
    }

    public func overrideURL(id: String) -> URL? {
        guard let dir = directory, LoomScreenResolver.isValidScreenId(id), !isLocked(id) else { return nil }
        for ext in ["loom", "loomb"] {
            let url = dir.appendingPathComponent("\(id).\(ext)")
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    public var componentsURL: URL? { directory?.appendingPathComponent("components.loom") }

    public var basePrelude: String? {
        #if DEBUG
        return overrideTrust == .app ? Self.developmentPrelude?() ?? prelude : prelude
        #else
        return prelude
        #endif
    }

    public var effectivePrelude: String? {
        userComponents()?.prelude ?? basePrelude
    }

    public func userComponents() -> (url: URL, source: String, prelude: String)? {
        guard let url = componentsURL, let data = try? readSource(url), rejection(of: url, data: data) == nil,
              let source = try? LoomFile.source(data, fileName: url.lastPathComponent) else { return nil }
        return (url, source, [basePrelude, source].compactMap { $0 }.joined(separator: "\n"))
    }

    public static func signatureURL(_ url: URL) -> URL { url.appendingPathExtension("sig") }

    public func signature(of url: URL, data: Data) -> LoomOverrideSignature {
        guard let sidecar = try? Data(contentsOf: LoomScreenResolver.signatureURL(url)) else { return .unsigned }
        guard let signer = signer else { return .noKey }
        return signer.verify(fileName: url.lastPathComponent, data: data, sidecar: sidecar)
    }

    public func signature(of url: URL) -> LoomOverrideSignature {
        guard let data = try? Data(contentsOf: url) else { return .unsigned }
        return signature(of: url, data: data)
    }

    public func rejection(of url: URL, data: Data) -> String? {
        guard LoomFile.canOpen(fileName: url.lastPathComponent) else { return "only .loom source files are accepted" }
        guard requireSignatures else { return nil }
        switch signature(of: url, data: data) {
        case .signed: return nil
        case .unsigned: return "not signed"
        case .mismatch: return "signature does not match"
        case .noKey: return "no signing key"
        }
    }

    public func writeOverride(id: String, source: String, request: String = "", baseSource: String? = nil, state: LoomOverrideRecord.State = .current) throws {
        guard let dir = directory, LoomScreenResolver.isValidScreenId(id) else { throw LoomOverrideError("bad screen id") }
        guard !isLocked(id) else { throw LoomOverrideError("\(id) is a locked screen and can't be changed") }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        remove(dir.appendingPathComponent("\(id).loomb"))
        let data = Data(source.utf8)
        let record = tracksVersions ? makeRecord(id: id, source: source, data: data, request: request, baseSource: baseSource, state: state) : nil
        try write(data, to: dir.appendingPathComponent("\(id).loom"))
        if let record {
            try writeRecord(record)
        } else {
            remove(recordURL(id: id))
        }
    }

    public var tracksVersions: Bool {
        overrideTrust != .app && LoomScreenResolver.versioning != nil
    }

    public func currentBase(id: String) -> LoomOverrideBase? {
        guard overrideTrust != .app else { return nil }
        return LoomScreenResolver.versioning?.base(id: id)
    }

    private func makeRecord(id: String, source: String, data: Data, request: String, baseSource: String?, state: LoomOverrideRecord.State = .current) -> LoomOverrideRecord {
        let now = Date()
        let previous = record(id: id)
        let diff = baseSource.flatMap { LoomTextMerge.unifiedDiff(from: $0, to: source, name: id + ".loom") } ?? ""
        return LoomOverrideRecord(id: id, base: currentBase(id: id), baseSource: baseSource.map { LoomOverrideRecord.sha256($0) } ?? "",
                                  source: LoomOverrideRecord.sha256(data), request: LoomOverrideRecord.joinRequests(previous?.request ?? "", request),
                                  diff: diff, created: previous?.created ?? now, updated: now, state: state)
    }

    public func recordURL(id: String) -> URL {
        (directory ?? URL(fileURLWithPath: "/nonexistent")).appendingPathComponent("\(id).loom.\(LoomOverrideRecord.fileExtension)")
    }

    public func record(id: String) -> LoomOverrideRecord? {
        guard directory != nil, LoomScreenResolver.isValidScreenId(id) else { return nil }
        let url = recordURL(id: id)
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), info.isRegularFile == true,
              let size = info.fileSize, size <= LoomOverrideRecord.maxBytes, let data = try? Data(contentsOf: url) else { return nil }
        if requireSignatures, signature(of: url, data: data) != .signed { return nil }
        guard let record = try? LoomOverrideRecord(data: data), record.id == id else { return nil }
        return record
    }

    public func writeRecord(_ record: LoomOverrideRecord) throws {
        guard let dir = directory, LoomScreenResolver.isValidScreenId(record.id) else { throw LoomOverrideError("bad screen id") }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try write(try record.encoded(), to: recordURL(id: record.id))
    }

    public static let outdatedPrefix = "outdated: "

    public static func isOutdated(_ origin: LoomScreenOrigin) -> Bool {
        guard case let .rejectedOverride(_, reason) = origin else { return false }
        return reason.hasPrefix(outdatedPrefix)
    }

    public func versionProblem(id: String, data: Data) -> String? {
        guard let current = currentBase(id: id) else { return nil }
        let prefix = LoomScreenResolver.outdatedPrefix
        guard let record = record(id: id) else { return prefix + "the change has no version record, so its base is unknown" }
        guard record.source == LoomOverrideRecord.sha256(data) else { return prefix + "the change record belongs to another copy of the screen" }
        guard record.state.isActive else { return prefix + "the change is waiting to be redone (\(record.state.rawValue))" }
        guard let base = record.base else { return prefix + "the change was made against an unknown base" }
        guard base.isSameScreen(as: current) else { return prefix + "the change was made for \(base.summary); the screen is now \(current.summary)" }
        return nil
    }

    public func activeOverrideSource(id: String) -> String? {
        guard let url = overrideURL(id: id), url.pathExtension == "loom", let data = try? readSource(url),
              rejection(of: url, data: data) == nil, versionProblem(id: id, data: data) == nil else { return nil }
        return try? LoomFile.source(data, fileName: url.lastPathComponent)
    }

    public func validate(id: String, source: String, bundled: Document) -> String? {
        if let problem = changeRefusal(id: id, bundled: bundled) { return problem }
        do {
            let libraries = overrideLibraries
            let candidate = try LoomCompilation.document(source, prelude: effectivePrelude, libraries: libraries, trust: documentTrust,
                                                         modules: overrideModuleResolver, sourceID: directory?.appendingPathComponent(id + ".loom").standardizedFileURL.resolvingSymlinksInPath().path)
            if let problem = libraries.violation(candidate, trust: documentTrust) { return problem }
            return LoomScreenResolver.contractViolation(candidate, against: bundled)
        } catch {
            return "\(error)"
        }
    }

    public func changeRefusal(id: String, bundled: Document?) -> String? {
        if isLocked(id) { return "\(id) is a locked screen and can't be changed" }
        if overrideTrust != .app, bundled?.meta["sensitive"]?.isTruthy == true { return "\(id) is a sensitive screen and can't be changed" }
        return nil
    }

    public func writeOverride(id: String, binary: Data) throws {
        throw LoomOverrideError("only .loom source files are accepted")
    }

    public func removeOverride(id: String) throws {
        guard let dir = directory, LoomScreenResolver.isValidScreenId(id) else { throw LoomOverrideError("bad screen id") }
        for ext in ["loom", "loomb"] { remove(dir.appendingPathComponent("\(id).\(ext)")) }
        remove(recordURL(id: id))
    }

    public func writeComponents(_ source: String) throws {
        guard let dir = directory, let url = componentsURL else { throw LoomOverrideError("no override folder") }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try write(Data(source.utf8), to: url)
    }

    public func removeComponents() throws {
        guard let url = componentsURL else { throw LoomOverrideError("no override folder") }
        remove(url)
    }

    private func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: LoomScreenResolver.signatureURL(url))
    }

    private func write(_ data: Data, to url: URL) throws {
        let signature = signer?.signature(fileName: url.lastPathComponent, data: data)
        if signature == nil && requireSignatures { throw LoomOverrideError("no signing key") }
        try data.write(to: url, options: .atomic)
        let sidecar = LoomScreenResolver.signatureURL(url)
        if let signature = signature {
            try LoomOverrideSigner.encode(signature).write(to: sidecar, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: sidecar)
        }
    }

    public func compile(_ source: String) throws -> Document {
        try LoomCompilation.document(source, prelude: effectivePrelude, libraries: overrideLibraries, trust: documentTrust)
    }

    public var overrideModuleResolver: LoomModuleResolver? {
        directory.map { root in
            LoomModules.fileResolver(root: root) { url, data in
                if let problem = rejection(of: url, data: data) { throw LoomOverrideError(problem) }
            }
        }
    }

    public func compileOverride(id: String, data: Data) throws -> Document {
        let source = try LoomFile.source(data, fileName: id + ".loom")
        let prelude = effectivePrelude
        let libraries = overrideLibraries
        let trust = documentTrust
        let compile = {
            try LoomCompilation.document(source, prelude: prelude, libraries: libraries, trust: trust,
                                         modules: overrideModuleResolver, sourceID: directory?.appendingPathComponent(id + ".loom").standardizedFileURL.resolvingSymlinksInPath().path)
        }
        guard let cache, !LoomCompilation.mayImportModules(source) else { return try compile() }
        return try cache.document(id: id, source: data, prelude: prelude, trust: trust, refusesSensitive: refusesSensitive, compile: compile)
    }

    public func warm(id: String) {
        guard let url = overrideURL(id: id), url.pathExtension == "loom", let data = try? readSource(url), rejection(of: url, data: data) == nil,
              versionProblem(id: id, data: data) == nil else { return }
        _ = try? compileOverride(id: id, data: data)
    }

    func readSource(_ url: URL) throws -> Data {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, size <= LoomRuntimeLimits.sourceBytes else {
            throw LoomOverrideError("expected a regular Loom source file of at most 1 MiB")
        }
        if #available(macOS 10.15.4, *) {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            return try file.read(upToCount: LoomRuntimeLimits.sourceBytes + 1) ?? Data()
        }
        return try Data(contentsOf: url)
    }

    public static func contractViolation(_ candidate: Document, against bundled: Document) -> String? {
        let names = Set(candidate.state.map { $0.name })
        let missing = bundled.state.map { $0.name }.filter { !names.contains($0) }
        return missing.isEmpty ? nil : "missing state: " + missing.joined(separator: ", ")
    }

    public func resolve(id: String, bundled source: String) throws -> (Document, LoomScreenOrigin) {
        resolve(id: id, bundled: try compile(source))
    }

    public func resolve(id: String, bundled: Document) -> (Document, LoomScreenOrigin) {
        if overrideTrust != .app, bundled.meta["sensitive"]?.isTruthy == true {
            userPrelude?.refuse(id)
            return (bundled, .bundled)
        }
        guard let url = overrideURL(id: id) else { return userPrelude?.lookup(id: id, bundled: bundled, resolver: self) ?? (bundled, .bundled) }
        guard LoomFile.canOpen(fileName: url.lastPathComponent) else {
            return (bundled, .rejectedOverride(url, "only .loom source files are accepted"))
        }
        do {
            let data = try readSource(url)
            if let problem = rejection(of: url, data: data) {
                return (bundled, .rejectedOverride(url, problem))
            }
            if let problem = versionProblem(id: id, data: data) {
                return (bundled, .rejectedOverride(url, problem))
            }
            let candidate = try compileOverride(id: id, data: data)
            if let problem = overrideLibraries.violation(candidate, trust: documentTrust) {
                return (bundled, .rejectedOverride(url, problem))
            }
            if let problem = LoomScreenResolver.contractViolation(candidate, against: bundled) {
                return (bundled, .rejectedOverride(url, problem))
            }
            return (candidate, .override(url))
        } catch {
            return (bundled, .rejectedOverride(url, "\(error)"))
        }
    }

    public func exportDefault(id: String, source: String) {
        guard let dir = directory else { return }
        let url = dir.appendingPathComponent("\(id).default.loom")
        let data = Data(source.utf8)
        guard FileManager.default.contents(atPath: url.path) != data else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
