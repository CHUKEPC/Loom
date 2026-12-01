#if DEBUG
import CoreGraphics
import CoreServices
import Foundation
import LoomCore
import LoomUI

public final class LoomLiveRegistry {
    public static var shared: LoomLiveRegistry?

    public let revisions = LoomLiveRevisions()
    public let root: URL
    private let bundledPrelude: String
    private let readPrelude: () -> String?
    private var currentPrelude: String
    private let readStrings: () -> [String: [String: String]]?
    private var strings: [String: [String: String]] = [:]
    private var appearance = Appearance()
    private let appearanceId = ".appearance"
    private let preludeId = ".prelude"
    private let sourcePrefix = ".source:"

    private struct Appearance: Decodable, Equatable {
        var colors: [String: String]?
        var fonts: [String: Font]?

        struct Font: Decodable, Equatable {
            let size: CGFloat
            let weight: String
        }
    }

    private let tooling: LoomHostTooling
    private var themeURL: URL? { tooling.themeOverridePath.map { root.appendingPathComponent($0) } }
    private let preludePath: String?
    private var preludeURL: URL? { preludePath.map { root.appendingPathComponent($0) } }

    public var prelude: String {
        lock.lock()
        defer { lock.unlock() }
        return currentPrelude
    }
    private let libraries: LoomLibraries
    private let queue = DispatchQueue(label: "loom.checkout", qos: .userInitiated)
    private let lock = NSLock()
    private var registered: [String: URL] = [:]
    private var paths: [String: URL] = [:]
    private var previousInputs: [String: Input] = [:]
    private var stream: FSEventStreamRef?
    private var polling: DispatchSourceTimer?
    private var polledFiles: [String: FileStamp] = [:]

    private struct FileStamp: Equatable {
        let inode: UInt64
        let size: Int64
        let seconds: Int
        let nanoseconds: Int

        init?(_ path: String) {
            var info = stat()
            guard stat(path, &info) == 0 else { return nil }
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanoseconds = info.st_mtimespec.tv_nsec
        }
    }
    private let eventContext = EventContext()

    private final class EventContext {
        weak var registry: LoomLiveRegistry?
    }

    private struct Input: Equatable {
        let source: Data
        let prelude: String
    }

    public init(root: URL, prelude: String, preludePath: String? = nil, libraries: LoomLibraries, readPrelude: @escaping () -> String? = { nil },
                readStrings: @escaping () -> [String: [String: String]]? = { nil }, tooling: LoomHostTooling = LoomHostProfile.current.tooling) {
        self.root = Self.canonicalURL(root)
        self.tooling = tooling
        self.bundledPrelude = prelude
        self.currentPrelude = prelude
        self.readPrelude = readPrelude
        self.preludePath = preludePath
        self.readStrings = readStrings
        self.libraries = libraries

        eventContext.registry = self
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info, let paths = unsafeBitCast(paths, to: CFArray.self) as? [String] else { return }
            let rescan = UnsafeBufferPointer(start: flags, count: count).contains {
                $0 & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0
            }
            Unmanaged<EventContext>.fromOpaque(info).takeUnretainedValue().registry?.changed(paths, rescan: rescan)
        }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(eventContext).toOpaque(),
                                          retain: { pointer in
                                              if let pointer { _ = Unmanaged<EventContext>.fromOpaque(pointer).retain() }
                                              return pointer
                                          }, release: { pointer in
                                              if let pointer { Unmanaged<EventContext>.fromOpaque(pointer).release() }
                                          }, copyDescription: nil)
        let directories = tooling.sourceDirectories.map { self.root.appendingPathComponent($0).path }
            .filter { FileManager.default.fileExists(atPath: $0) }
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer
        if !directories.isEmpty,
           let stream = FSEventStreamCreate(nil, callback, &context, directories as CFArray, UInt64(kFSEventStreamEventIdSinceNow), 0.04, FSEventStreamCreateFlags(flags)) {
            FSEventStreamSetDispatchQueue(stream, queue)
            if FSEventStreamStart(stream) {
                self.stream = stream
            } else {
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
            }
        }
        queue.async { [weak self] in
            guard let self else { return }
            self.indexSources()
            self.reloadPrelude()
            for id in self.revisions.observedIDs where id.hasPrefix(self.sourcePrefix) {
                self.revisions.notify(id: id)
            }
            self.reloadAppearance()
            if self.stream == nil { self.startPolling() }
        }
    }

    deinit {
        polling?.cancel()
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    public func sourceURL(for id: String) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return paths[id]
    }

    public func checkoutSource(for id: String) -> String? {
        sourceURL(for: id).flatMap(readSource).map { String(decoding: $0, as: UTF8.self) }
    }

    func observeCompilationInputs(sourceIDs: [String], _ handler: @escaping () -> Void) -> [LoomLiveRevisions.Subscription] {
        ([preludeId] + sourceIDs.map { sourcePrefix + $0 }).map { revisions.subscribe(id: $0, handler) }
    }

    public func register(id: String, bundledSource: URL) {
        lock.lock()
        let wasRegistered = registered[id] != nil
        if !wasRegistered { registered[id] = bundledSource }
        lock.unlock()
        if !wasRegistered {
            queue.async { [weak self] in self?.reload([id]) }
        }
    }

    public var liveAppearance: LoomUIContext.LiveAppearance {
        .init(theme: theme, observe: observeAppearance)
    }

    private func observeAppearance(_ handler: @escaping () -> Void) -> LoomLiveRevisions.Subscription {
        revisions.subscribe(id: appearanceId, handler)
    }

    public func localizationKeys(language: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return strings[language].map { Array($0.keys) } ?? []
    }

    public func localized(_ key: String, language: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return strings[language]?[key]
    }

    public func theme(_ base: LoomTheme) -> LoomTheme {
        lock.lock()
        let appearance = appearance
        lock.unlock()
        var theme = base
        if let colors = appearance.colors {
            let overrides = colors.compactMapValues { value -> CGColor? in
                let hex = value.dropFirst()
                guard value.hasPrefix("#"), hex.count == 6 || hex.count == 8, let rgba = UInt32(hex, radix: 16) else { return nil }
                return hex.count == 6 ? LoomTheme.rgb(rgba) : LoomTheme.rgb(rgba >> 8, CGFloat(rgba & 255) / 255)
            }
            theme.colors.merge(overrides) { _, edited in edited }
        }
        if let fonts = appearance.fonts {
            theme.fontSizes.merge(fonts.mapValues { ($0.size, $0.weight) }) { _, edited in edited }
        }
        return theme
    }

    private func reloadAppearance() {
        let next: Appearance?
        if let themeURL, FileManager.default.fileExists(atPath: themeURL.path) {
            next = try? LoomToolJSON.decode(Appearance.self, file: themeURL)
        } else {
            next = Appearance()
        }
        let nextStrings = readStrings()
        lock.lock()
        let changed = (next.map { appearance != $0 } ?? false) || (nextStrings.map { strings != $0 } ?? false)
        if let next { appearance = next }
        if let nextStrings { strings = nextStrings }
        lock.unlock()
        if changed { revisions.notify(id: appearanceId) }
    }

    private static func canonicalURL(_ url: URL) -> URL {
        guard let path = realpath(url.path, nil) else { return url.standardizedFileURL }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path))
    }

    private func indexSources() {
        let manager = FileManager.default
        let packages = root.appendingPathComponent("packages")
        let entries = (try? manager.contentsOfDirectory(at: packages, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var indexed: [String: URL] = [:]
        var ambiguous = Set<String>()
        for package in entries {
            let sources = package.appendingPathComponent("Sources")
            guard let files = manager.enumerator(at: sources, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
            for case let file as URL in files where file.pathExtension == "loom" && !file.lastPathComponent.hasSuffix(".test.loom") && !file.lastPathComponent.hasSuffix(".mock.loom") {
                let id = file.deletingPathExtension().lastPathComponent
                if indexed.updateValue(file, forKey: id) != nil { ambiguous.insert(id) }
            }
        }
        for id in ambiguous { indexed[id] = nil }
        lock.lock()
        paths = indexed
        lock.unlock()
    }

    private func startPolling() {
        let directory = tooling.localizationDirectory.map { root.appendingPathComponent($0) }
        let localizations = directory.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        let sharedPaths = (themeURL.map { [$0.path] } ?? []) + (preludeURL.map { [$0.path] } ?? []) + localizations.filter { $0.pathExtension == "lproj" }
            .map { $0.appendingPathComponent("Localizable.strings").path }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(80), leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in self?.poll(sharedPaths: sharedPaths) }
        polling = timer
        timer.resume()
    }

    private func poll(sharedPaths: [String]) {
        let watched = revisions.observedIDs.filter { $0.hasPrefix(sourcePrefix) }.map { String($0.dropFirst(sourcePrefix.count)) }
        lock.lock()
        let sources = Set(registered.keys).union(watched).compactMap { paths[$0] }
        lock.unlock()
        let sourcePaths = sources.flatMap { path -> [String] in
            let id = path.deletingPathExtension().lastPathComponent
            guard let input = previousInputs[id],
                  LoomCompilation.mayImportModules(String(decoding: input.source, as: UTF8.self)) else { return [path.path] }
            let directory = path.deletingLastPathComponent()
            let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            return files?.compactMap { ($0 as? URL).flatMap { $0.pathExtension == "loom" ? $0.path : nil } } ?? [path.path]
        }
        var next: [String: FileStamp] = [:]
        for path in sharedPaths + sourcePaths { next[path] = FileStamp(path) }
        let changes = Set(next.keys).union(polledFiles.keys).filter { next[$0] != polledFiles[$0] }
        polledFiles = next
        if !changes.isEmpty { changed(Array(changes), rescan: false) }
    }

    private func reloadPrelude() {
        let next = readPrelude() ?? bundledPrelude
        lock.lock()
        let changed = currentPrelude != next
        currentPrelude = next
        lock.unlock()
        if changed { revisions.notify(id: preludeId) }
    }

    private func changed(_ changedPaths: [String], rescan: Bool) {
        let changes = Set(changedPaths.filter { !$0.contains("/.build/") })
        let sources = changes.filter { $0.hasSuffix(".loom") && !$0.hasSuffix(".test.loom") && !$0.hasSuffix(".mock.loom") }
        let preludeChanged = rescan || preludeURL.map { changes.contains($0.path) } == true
        let resourcesChanged = changes.contains { $0.hasSuffix("/Localizable.strings") || $0 == themeURL?.path }
        if preludeChanged { reloadPrelude() }
        if rescan || resourcesChanged { reloadAppearance() }

        lock.lock()
        let registeredIDs = Set(registered.keys)
        let indexed = paths
        lock.unlock()
        let ids = registeredIDs.union(revisions.snapshotIDs)
        if rescan || sources.contains(where: { path in !indexed.values.contains { $0.path == path } }) { indexSources() }
        let sourceIds = sources.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
            .filter { id in
                guard let path = sourceURL(for: id) ?? indexed[id] else { return false }
                return sources.contains(path.path)
            }
        let dependents = ids.filter { id in
            guard let input = previousInputs[id], LoomCompilation.mayImportModules(String(decoding: input.source, as: UTF8.self)),
                  let source = sourceURL(for: id) ?? indexed[id] else { return false }
            let directory = source.deletingLastPathComponent().path + "/"
            return sources.contains { $0.hasPrefix(directory) }
        }
        for id in revisions.observedIDs where id.hasPrefix(sourcePrefix) {
            if rescan || sourceIds.contains(String(id.dropFirst(sourcePrefix.count))) {
                revisions.notify(id: id)
            }
        }
        reload(preludeChanged ? ids.union(sourceIds) : Set(sourceIds).union(dependents), force: rescan ? ids : Set(dependents))
    }

    private func readSource(_ path: URL) -> Data? {
        let file = Self.canonicalURL(path)
        guard file.path.hasPrefix(root.path + "/"),
              let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let bytes = info.fileSize, bytes <= 1_048_576,
              let data = try? Data(contentsOf: file), data.count <= 1_048_576 else { return nil }
        return data
    }

    private func reload(_ ids: Set<String>, force: Set<String> = []) {
        guard !ids.isEmpty else { return }
        let prelude = self.prelude
        let observed = revisions.observedIDs
        for id in ids.intersection(observed).sorted() + ids.subtracting(observed).sorted() {
            let path = sourceURL(for: id)
            lock.lock()
            let bundled = registered[id]
            lock.unlock()
            let hasSnapshot = revisions.snapshot(for: id)?.hasDocument == true
            guard let path, FileManager.default.fileExists(atPath: path.path) else {
                previousInputs[id] = nil
                if hasSnapshot { revisions.publish(id: id, document: nil) }
                continue
            }
            guard let data = readSource(path) else { continue }
            let input = Input(source: data, prelude: prelude)
            guard force.contains(id) || previousInputs[id] != input else { continue }
            previousInputs[id] = input
            let source = String(decoding: data, as: UTF8.self)
            let importsModules = LoomCompilation.mayImportModules(source)
            if !importsModules, prelude == bundledPrelude, let bundled, data == (try? Data(contentsOf: bundled)) {
                if hasSnapshot { revisions.publish(id: id, document: nil) }
                continue
            }
            do {
                let document = try LoomCompilation.document(source, prelude: prelude, libraries: libraries, trust: .app,
                                                            modules: LoomModules.fileResolver(root: path.deletingLastPathComponent()),
                                                            sourceID: Self.canonicalURL(path).path)
                if let bundled,
                   let baseline = try? Document(data: Data(contentsOf: bundled.deletingPathExtension().appendingPathExtension("loomb")), limits: .bundled) {
                    if let problem = LoomScreenResolver.contractViolation(document, against: baseline) { throw LoomOverrideError(problem) }
                    if baseline.meta["sensitive"]?.isTruthy == true, document.meta["sensitive"]?.isTruthy != true {
                        throw LoomOverrideError("the bundled document requires sensitive metadata")
                    }
                }
                let compiled = document.encoded()
                revisions.publish(id: id, compiled: compiled)
            } catch {
                NSLog("Loom checkout %@: %@", id, String(describing: error))
                if let failure = error as? LoomCompilation.Failure, failure.transient {
                    previousInputs[id] = nil
                }
            }
        }
    }
}
#endif
