import Foundation
import LoomCore

public final class LoomUserPrelude {
    public struct Screen {
        public let id: String
        public let servedKey: String
        public let sourceID: String?
        public let modules: LoomModuleResolver?
        public let source: () -> Data?

        public init(id: String, servedKey: String = "", sourceID: String? = nil, modules: LoomModuleResolver? = nil, source: @escaping () -> Data?) {
            self.id = id
            self.servedKey = servedKey
            self.sourceID = sourceID
            self.modules = modules
            self.source = source
        }
    }

    public enum Status: Equatable {
        case inactive
        case waiting(String)
        case applied
        case fallback(String)
    }

    public struct Summary: Equatable {
        public let screens: Int
        public let compiled: Int
        public let cached: Int
        public let failed: Int
        public let skipped: Int
        public let seconds: Double
    }

    public static let waitingReason = "the user prelude hasn't compiled this screen yet"
    public static let changedReason = "the screen changed, so it is compiling again with the user prelude"
    public static let sourcesUnavailableReason = "the screen sources aren't available yet"
    public static let noSourceReason = "this screen has no source to compile"
    public static let missingReason = "the compiled copy is missing or was changed, so it is compiling again"
    public static let cacheExtension = "loomc"
    static let cacheVersion = 1
    static let maxCacheBytes = 16 << 20
    static let maxRetries = 3
    static let decodedCount = 4
    static let decodedBytes = 1 << 20
    static let workerStackSize = 16 << 20

    private enum Compiled: Equatable {
        case memory(Data)
        case file(URL)
        case failure(String)
    }

    private struct Entry: Equatable {
        let servedKey: String
        let key: String
        let compiled: Compiled
    }

    private struct Host {
        let resolver: LoomScreenResolver
        let abi: () -> String
        let cacheDirectory: () -> URL?
        let servedKey: (String) -> String
        let screens: (@escaping ([Screen]?) -> Void) -> Void
    }

    private enum Outcome {
        case compiled
        case cached
        case failed
        case skipped
        case transient(String)
        case stale
    }

    private final class Decoded {
        let document: Document
        init(_ document: Document) { self.document = document }
    }

    private final class ModuleRecorder {
        private let lock = NSLock()
        private var hashes: [String: String] = [:]

        func wrap(_ base: LoomModuleResolver?) -> LoomModuleResolver? {
            guard let base else { return nil }
            return { path, importer in
                let module = try base(path, importer)
                self.record(module)
                return module
            }
        }

        private func record(_ module: LoomModuleSource) {
            let hash = LoomOverrideRecord.sha256(module.text)
            lock.lock()
            hashes[module.id] = hash
            lock.unlock()
        }

        var recorded: [String: String] {
            lock.lock()
            defer { lock.unlock() }
            return hashes
        }
    }

    private final class WorkList {
        private let lock = NSLock()
        private var screens: [Screen]
        private var index = 0

        init(_ screens: [Screen]) {
            self.screens = screens
        }

        func next() -> Screen? {
            lock.lock()
            defer { lock.unlock() }
            guard index < screens.count else { return nil }
            index += 1
            return screens[index - 1]
        }
    }

    private final class Tally {
        private let lock = NSLock()
        private(set) var compiled = 0
        private(set) var cached = 0
        private(set) var failed = 0
        private(set) var skipped = 0
        private(set) var transient: Set<String> = []

        func add(_ outcome: Outcome) {
            lock.lock()
            defer { lock.unlock() }
            switch outcome {
            case .compiled: compiled += 1
            case .cached: cached += 1
            case .failed: failed += 1
            case .skipped: skipped += 1
            case let .transient(id): transient.insert(id)
            case .stale: break
            }
        }
    }

    public var maxConcurrent = 2
    public var retryDelay: TimeInterval = 10
    public var onWarm: ((Summary) -> Void)?
    var deliver: ((Set<String>) -> Void)?
    var subscribedIDs: (() -> Set<String>)?

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "loom.user-prelude", qos: .utility)
    private var host: Host?
    private var components: URL?
    private var preludeKey: String?
    private var sourcesUnavailable = false
    private var generation = 0
    private var entries: [String: Entry] = [:]
    private var ineligible: Set<String> = []
    private var rewarming: Set<String> = []
    private var retries = 0
    private var compileCount = 0
    private var sourceRequestCount = 0
    private var pending = 0
    private let decoded = NSCache<NSString, Decoded>()
    private let sessionSigner: LoomOverrideSigner
    private var cacheSigner: LoomOverrideSigner?
    private var environment: (abi: String, cacheDirectory: URL?)?

    public init() {
        decoded.countLimit = Self.decodedCount
        decoded.totalCostLimit = Self.decodedBytes
        let key = Data((0..<LoomOverrideSigner.keyLength).map { _ in UInt8.random(in: 0...255) })
        sessionSigner = LoomOverrideSigner { key }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    public var compiles: Int { locked { compileCount } }

    public var sourceRequests: Int { locked { sourceRequestCount } }

    public var isActive: Bool { locked { components != nil } }

    public var isInstalled: Bool { locked { host != nil } }

    var retainedScreens: Int {
        locked { entries.count + ineligible.count + rewarming.count }
    }

    public func install(resolver: LoomScreenResolver, abi: @escaping @autoclosure () -> String, cacheDirectory: @escaping @autoclosure () -> URL?, servedKey: @escaping (String) -> String, screens: @escaping (@escaping ([Screen]?) -> Void) -> Void) {
        locked {
            host = Host(resolver: resolver, abi: abi, cacheDirectory: cacheDirectory, servedKey: servedKey, screens: screens)
            cacheSigner = nil
            environment = nil
        }
        refresh()
    }

    public func refresh(ids: Set<String>? = nil) {
        if let ids {
            guard !ids.isEmpty else { return }
            locked { pending += 1 }
            queue.async { [weak self] in self?.begin(ids, generation: nil) }
            return
        }
        let generation: Int = locked {
            pending += 1
            self.generation += 1
            return self.generation
        }
        queue.async { [weak self] in self?.begin(nil, generation: generation) }
    }

    public func waitUntilIdle(timeout: TimeInterval = 30) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while locked({ pending }) > 0 {
            guard Date() < deadline else { return false }
            if Thread.isMainThread {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            } else {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        return true
    }

    private func finish() {
        locked { pending -= 1 }
    }

    public func status(id: String) -> Status {
        lock.lock()
        guard components != nil, let host, !ineligible.contains(id) else {
            lock.unlock()
            return .inactive
        }
        let entry = entries[id]
        let unavailable = sourcesUnavailable
        lock.unlock()
        if host.resolver.isLocked(id) { return .inactive }
        guard let entry else { return .waiting(unavailable ? Self.sourcesUnavailableReason : Self.waitingReason) }
        guard entry.servedKey == host.servedKey(id) else { return .waiting(Self.changedReason) }
        if case let .failure(reason) = entry.compiled { return .fallback(reason) }
        return .applied
    }

    func lookup(id: String, bundled: Document, resolver: LoomScreenResolver) -> (Document, LoomScreenOrigin)? {
        lock.lock()
        guard let url = components, let host else {
            lock.unlock()
            return nil
        }
        let entry = entries[id]
        let unavailable = sourcesUnavailable
        lock.unlock()
        guard resolver.documentTrust == host.resolver.documentTrust, resolver.refusesSensitive == host.resolver.refusesSensitive else { return nil }
        guard resolver.changeRefusal(id: id, bundled: bundled) == nil else {
            if entry != nil { forget(id) }
            return nil
        }
        guard let entry else {
            return (bundled, .userPreludeFallback(url, unavailable ? Self.sourcesUnavailableReason : Self.waitingReason))
        }
        guard entry.servedKey == host.servedKey(id) else {
            rewarm(id)
            return (bundled, .userPreludeFallback(url, Self.changedReason))
        }
        if case let .failure(reason) = entry.compiled {
            return (bundled, .userPreludeFallback(url, reason))
        }
        guard let document = document(for: entry, id: id, host: host) else {
            rewarm(id)
            return (bundled, .userPreludeFallback(url, Self.missingReason))
        }
        if let problem = resolver.overrideLibraries.violation(document, trust: resolver.documentTrust) ?? LoomScreenResolver.contractViolation(document, against: bundled) {
            return (bundled, .userPreludeFallback(url, problem))
        }
        return (document, .userPrelude(url))
    }

    func componentsChanged() {
        lock.lock()
        guard let host else {
            lock.unlock()
            return
        }
        generation += 1
        entries = [:]
        ineligible = []
        rewarming = []
        retries = 0
        preludeKey = nil
        decoded.removeAllObjects()
        let wasActive = components != nil
        if let url = host.resolver.componentsURL, FileManager.default.fileExists(atPath: url.path) {
            components = url
        } else {
            components = nil
        }
        let released = wasActive && components == nil
        lock.unlock()
        if released { relieveAllocator() }
        refresh()
    }

    private func isCurrent(_ generation: Int) -> Bool {
        locked { self.generation == generation }
    }

    func refuse(_ id: String) {
        lock.lock()
        let known = components != nil && entries[id] != nil
        lock.unlock()
        if known { forget(id) }
    }

    private func forget(_ id: String) {
        locked {
            entries[id] = nil
            rewarming.remove(id)
            ineligible.insert(id)
        }
    }

    private func rewarm(_ id: String) {
        let first: Bool = locked { rewarming.insert(id).inserted }
        if first { refresh(ids: [id]) }
    }

    private func begin(_ requested: Set<String>?, generation requestedGeneration: Int?) {
        guard let host = locked({ self.host }) else { return finish() }
        if let requestedGeneration, !isCurrent(requestedGeneration) { return finish() }
        guard let user = host.resolver.userComponents() else {
            deactivate()
            return finish()
        }
        let key = LoomOverrideRecord.sha256(user.prelude)
        var ids = requested
        let generation: Int = locked {
            if preludeKey != key || components != user.url {
                if requestedGeneration == nil { self.generation += 1 }
                entries = [:]
                ineligible = []
                        rewarming = []
                retries = 0
                decoded.removeAllObjects()
                preludeKey = key
                components = user.url
                ids = nil
            }
            sourceRequestCount += 1
            return self.generation
        }
        let started = Date()
        let prelude = user.prelude
        host.screens { [weak self] list in
            guard let self else { return }
            self.queue.async {
                self.warm(list, ids: ids, prelude: prelude, preludeKey: key, generation: generation, host: host, started: started)
                self.finish()
            }
        }
    }

    private func deactivate() {
        let previous: Set<String> = locked {
            let wasActive = components != nil
            let ids = Set(entries.keys)
            components = nil
            preludeKey = nil
            entries = [:]
            ineligible = []
                rewarming = []
            retries = 0
            generation += 1
            decoded.removeAllObjects()
            return wasActive ? ids : []
        }
        if !previous.isEmpty {
            deliver?(previous)
            relieveAllocator()
        }
    }

    private func relieveAllocator() {
        DispatchQueue.main.async { LoomCaches.relieveAllocatorSoon(after: 1) }
    }

    private func warm(_ list: [Screen]?, ids: Set<String>?, prelude: String, preludeKey: String, generation: Int, host: Host, started: Date) {
        guard isCurrent(generation) else { return }
        guard let list else {
            locked { sourcesUnavailable = true }
            return
        }
        locked { sourcesUnavailable = false }
        let open = subscribedIDs?() ?? []
        let wanted = list.filter { ids?.contains($0.id) ?? true }
        let ordered = wanted.filter { open.contains($0.id) } + wanted.filter { !open.contains($0.id) }
        if let directory = resolved(host).cacheDirectory { try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        let work = WorkList(ordered)
        let tally = Tally()
        let workers = DispatchGroup()
        for _ in 0..<max(1, min(maxConcurrent, ordered.count)) {
            workers.enter()
            let worker = Thread { [weak self] in
                defer { workers.leave() }
                while let screen = work.next() {
                    guard let self else { return }
                    autoreleasepool {
                        tally.add(self.process(screen, prelude: prelude, preludeKey: preludeKey, generation: generation, host: host))
                    }
                }
            }
            worker.name = "loom.user-prelude.compile"
            worker.stackSize = Self.workerStackSize
            worker.qualityOfService = .utility
            worker.start()
        }
        workers.wait()
        guard isCurrent(generation) else { return }
        if ids == nil { prune(host) }
        if !tally.transient.isEmpty {
            let again: Bool = locked {
                guard retries < Self.maxRetries else { return false }
                retries += 1
                return true
            }
            if again {
                let transient = tally.transient
                locked { pending += 1 }
                queue.asyncAfter(deadline: .now() + retryDelay) { [weak self] in self?.begin(transient, generation: nil) }
            }
        }
        onWarm?(Summary(screens: ordered.count, compiled: tally.compiled, cached: tally.cached, failed: tally.failed, skipped: tally.skipped, seconds: Date().timeIntervalSince(started)))
        if tally.compiled > 0 { relieveAllocator() }
    }

    private func process(_ screen: Screen, prelude: String, preludeKey: String, generation: Int, host: Host) -> Outcome {
        guard isCurrent(generation) else { return .stale }
        let resolver = host.resolver
        guard LoomScreenResolver.isValidScreenId(screen.id), !resolver.isLocked(screen.id) else { return skip(screen.id, generation: generation) }
        guard let data = screen.source() else {
            record(screen, key: "", .failure(Self.noSourceReason), generation: generation)
            return .failed
        }
        let key = cacheKey(id: screen.id, source: data, preludeKey: preludeKey, host: host)
        if let cached = loadCached(key: key, id: screen.id, host: host) {
            record(screen, key: key, cached, generation: generation)
            return .cached
        }
        guard isCurrent(generation) else { return .stale }
        let recorder = ModuleRecorder()
        let compiled: Compiled
        do {
            let source = try LoomFile.source(data, fileName: screen.id + ".loom")
            let libraries = resolver.overrideLibraries
            let trust = resolver.documentTrust
            let bytes = try LoomCompilation.encoded(source, prelude: prelude, libraries: libraries, trust: trust, modules: recorder.wrap(screen.modules), sourceID: screen.sourceID)
            let summary = try Document.summary(of: bytes, limits: .bundled)
            if let problem = libraries.violation(functionNames: summary.functions, trust: trust) {
                compiled = .failure(problem)
            } else {
                compiled = .memory(bytes)
            }
        } catch let failure as LoomCompilation.Failure where failure.transient {
            locked { compileCount += 1 }
            return .transient(screen.id)
        } catch {
            compiled = .failure("\(error)")
        }
        locked { compileCount += 1 }
        let stored = store(compiled, key: key, id: screen.id, modules: recorder.recorded, host: host)
        record(screen, key: key, stored, generation: generation)
        if case .failure = stored { return .failed }
        return .compiled
    }

    private func skip(_ id: String, generation: Int) -> Outcome {
        let removed: Bool = locked {
            guard self.generation == generation else { return false }
            ineligible.insert(id)
            rewarming.remove(id)
            return entries.removeValue(forKey: id) != nil
        }
        if removed { deliver?([id]) }
        return .skipped
    }

    private func record(_ screen: Screen, key: String, _ compiled: Compiled, generation: Int) {
        let entry = Entry(servedKey: screen.servedKey, key: key, compiled: compiled)
        let changed: Bool = locked {
            guard self.generation == generation, components != nil else { return false }
            rewarming.remove(screen.id)
            ineligible.remove(screen.id)
            guard entries[screen.id] != entry else { return false }
            entries[screen.id] = entry
            return true
        }
        if changed { deliver?([screen.id]) }
    }

    private func cacheKey(id: String, source: Data, preludeKey: String, host: Host) -> String {
        let resolver = host.resolver
        let parts = ["loom-user-prelude-v\(Self.cacheVersion)", resolved(host).abi, "trust \(resolver.documentTrust.rawValue)", resolver.refusesSensitive ? "refuses sensitive" : "allows sensitive", id, preludeKey, LoomOverrideRecord.sha256(source)]
        return LoomOverrideRecord.sha256(parts.joined(separator: "\n"))
    }

    private func resolved(_ host: Host) -> (abi: String, cacheDirectory: URL?) {
        if let known = locked({ environment }) { return known }
        let made = (abi: host.abi(), cacheDirectory: host.cacheDirectory())
        locked { environment = made }
        return made
    }

    private func signer(_ host: Host) -> LoomOverrideSigner {
        if let chosen = locked({ cacheSigner }) { return chosen }
        let chosen = host.resolver.signer.flatMap { $0.signature(fileName: Self.cacheExtension, data: Data()) == nil ? nil : $0 } ?? sessionSigner
        locked { cacheSigner = chosen }
        return chosen
    }

    private func cacheURL(key: String, host: Host) -> URL? {
        resolved(host).cacheDirectory?.appendingPathComponent(key + "." + Self.cacheExtension)
    }

    private func store(_ compiled: Compiled, key: String, id: String, modules: [String: String], host: Host) -> Compiled {
        guard let url = cacheURL(key: key, host: host) else { return compiled }
        let signer = signer(host)
        var header: [String: Any] = ["v": Self.cacheVersion, "id": id, "key": key, "modules": modules]
        let body: Data
        switch compiled {
        case let .memory(data):
            body = data
        case let .failure(reason):
            header["failure"] = reason
            body = Data()
        case .file:
            return compiled
        }
        guard let json = try? JSONSerialization.data(withJSONObject: header, options: [.sortedKeys]) else { return compiled }
        var payload = Data(capacity: 4 + json.count + body.count)
        payload.append(Self.lengthPrefix(json.count))
        payload.append(json)
        payload.append(body)
        guard payload.count <= Self.maxCacheBytes, let signature = signer.signature(fileName: url.lastPathComponent, data: payload) else { return compiled }
        do {
            try payload.write(to: url, options: .atomic)
            try LoomOverrideSigner.encode(signature).write(to: LoomScreenResolver.signatureURL(url), options: .atomic)
        } catch {
            return compiled
        }
        if case .memory = compiled { return .file(url) }
        return compiled
    }

    private func loadCached(key: String, id: String, host: Host) -> Compiled? {
        guard let url = cacheURL(key: key, host: host),
              let (header, _) = Self.readCache(url, signer: signer(host)),
              header["v"] as? Int == Self.cacheVersion, header["id"] as? String == id, header["key"] as? String == key else { return nil }
        let modules = header["modules"] as? [String: String] ?? [:]
        for (path, hash) in modules {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)), LoomOverrideRecord.sha256(data) == hash else { return nil }
        }
        if let failure = header["failure"] as? String { return .failure(failure) }
        return .file(url)
    }

    private func document(for entry: Entry, id: String, host: Host) -> Document? {
        let name = "\(id)\n\(entry.key)" as NSString
        if let hit = decoded.object(forKey: name) { return hit.document }
        let data: Data
        switch entry.compiled {
        case let .memory(bytes):
            data = bytes
        case let .file(url):
            guard let (_, body) = Self.readCache(url, signer: signer(host)) else { return nil }
            data = body
        case .failure:
            return nil
        }
        guard let document = try? Document(data: data, limits: .bundled) else {
            if case let .file(url) = entry.compiled {
                try? FileManager.default.removeItem(at: url)
                try? FileManager.default.removeItem(at: LoomScreenResolver.signatureURL(url))
            }
            return nil
        }
        let cost = data.count * 16
        if cost <= Self.decodedBytes { decoded.setObject(Decoded(document), forKey: name, cost: cost) }
        return document
    }

    private func prune(_ host: Host) {
        guard let directory = resolved(host).cacheDirectory else { return }
        let keep: Set<String> = locked { Set(entries.values.map { $0.key }) }
        let suffix = "." + Self.cacheExtension
        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] {
            let base = name.hasSuffix(".sig") ? String(name.dropLast(4)) : name
            guard base.hasSuffix(suffix) else { continue }
            if !keep.contains(String(base.dropLast(suffix.count))) {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            }
        }
    }

    static func lengthPrefix(_ length: Int) -> Data {
        Data([UInt8((length >> 24) & 0xff), UInt8((length >> 16) & 0xff), UInt8((length >> 8) & 0xff), UInt8(length & 0xff)])
    }

    static func readCache(_ url: URL, signer: LoomOverrideSigner) -> (header: [String: Any], body: Data)? {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), info.isRegularFile == true,
              let size = info.fileSize, size >= 4, size <= maxCacheBytes,
              let payload = try? Data(contentsOf: url), payload.count == size,
              let sidecar = try? Data(contentsOf: LoomScreenResolver.signatureURL(url)),
              signer.verify(fileName: url.lastPathComponent, data: payload, sidecar: sidecar) == .signed else { return nil }
        let bytes = Array(payload.prefix(4))
        let length = Int(bytes[0]) << 24 | Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
        guard length <= payload.count - 4 else { return nil }
        let start = payload.startIndex + 4
        guard let header = try? JSONSerialization.jsonObject(with: payload.subdata(in: start..<(start + length))) as? [String: Any] else { return nil }
        return (header, payload.subdata(in: (start + length)..<payload.endIndex))
    }
}
