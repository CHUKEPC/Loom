import AppKit
import Foundation
import ImageIO
import LoomAssetClient
import LoomAssetWire

public final class LoomDemoCatalog {
    public struct Snapshot {
        public let engine: [LoomGalleryPage]
        public let telegram: [LoomGalleryPage]

        public static let empty = Snapshot(engine: [], telegram: [])

        public var isEmpty: Bool { engine.isEmpty && telegram.isEmpty }
        public var counts: (engine: Int, telegram: Int) { (engine.count, telegram.count) }
    }

    public static let repository = "TelegramMessenger/Loom-demo"
    public static let branch = "main"
    public static let shared = LoomDemoCatalog()

    public static var parsesInServices = false
    public static var decodeImage: ((Data) -> CGImage?)?

    struct Manifest: Decodable {
        struct Page: Decodable {
            let id: String
            let section: String
            let title: String
            let summary: String
            let path: String
            let modules: [Module]?
            let images: [String: String]?
        }

        struct Module: Decodable {
            let `import`: String
            let file: String
        }

        let format: Int
        let pages: [Page]
    }

    private static let manifests = ["engine-manifest.json", "telegram-manifest.json"]
    private static let maximumManifestSize = 64 * 1024
    private static let maximumPages = 512
    private static let maximumModules = 64
    private static let maximumImages = 16
    private static let maximumFileSize = 2 * 1024 * 1024
    private static let maximumTotalSize = 64 * 1024 * 1024
    private static let maximumFiles = 512

    private let root: URL
    private let base: URL
    private let session: URLSession
    private let queue = DispatchQueue(label: "LoomDemoCatalog", qos: .utility)
    private let lock = NSLock()
    private var loaded: Snapshot?
    private var refreshing: [(Snapshot?) -> Void] = []
    private var progressHandlers: [(Int, Int) -> Void] = []
    private var cancelled = false

    public init(root: URL? = nil, base: URL? = nil, session: URLSession = .shared) {
        self.root = root ?? LoomDemoCatalog.defaultRoot
        self.base = base ?? URL(string: "https://raw.githubusercontent.com/\(LoomDemoCatalog.repository)/\(LoomDemoCatalog.branch)/")!
        self.session = session
    }

    private static var defaultRoot: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Loom Demos", isDirectory: true)
    }

    private var current: URL {
        if let override = ProcessInfo.processInfo.environment["LOOM_DEMOS_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return root.appendingPathComponent("current", isDirectory: true)
    }

    public func load(_ completion: @escaping (Snapshot) -> Void) {
        queue.async { [self] in
            lock.lock()
            let cached = loaded
            lock.unlock()
            let snapshot = cached ?? LoomDemoCatalog.read(current)
            lock.lock()
            loaded = snapshot
            lock.unlock()
            DispatchQueue.main.async { completion(snapshot) }
        }
    }

    public var updatedAt: Date? {
        let manifest = current.appendingPathComponent(LoomDemoCatalog.manifests[0])
        return (try? FileManager.default.attributesOfItem(atPath: manifest.path))?[.modificationDate] as? Date
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public func refresh(progress: ((Int, Int) -> Void)? = nil, completion: @escaping (Snapshot?) -> Void) {
        lock.lock()
        refreshing.append(completion)
        if let progress { progressHandlers.append(progress) }
        let first = refreshing.count == 1
        if first { cancelled = false }
        lock.unlock()
        guard first else { return }
        queue.async { [self] in
            let snapshot = download() ? LoomDemoCatalog.read(current) : nil
            lock.lock()
            if let snapshot {
                loaded = snapshot
            }
            let waiting = refreshing
            refreshing = []
            progressHandlers = []
            lock.unlock()
            DispatchQueue.main.async {
                waiting.forEach { $0(snapshot) }
            }
        }
    }

    private func download() -> Bool {
        let staging = root.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        var files: Set<String> = []
        var total = 0
        for name in LoomDemoCatalog.manifests {
            guard let data = fetch(name, limit: LoomDemoCatalog.maximumManifestSize), let manifest = try? LoomDemoCatalog.manifest(data) else {
                return false
            }
            total += data.count
            guard store(data, at: name, in: staging) else { return false }
            for page in manifest.pages {
                files.insert(page.path)
                let folder = (page.path as NSString).deletingLastPathComponent
                for module in page.modules ?? [] {
                    files.insert(folder.isEmpty ? module.file : folder + "/" + module.file)
                }
                for path in (page.images ?? [:]).values {
                    files.insert(path)
                }
            }
        }
        guard files.count <= LoomDemoCatalog.maximumFiles, files.allSatisfy(LoomDemoCatalog.isSafe) else { return false }
        let ordered = files.sorted()
        report(0, ordered.count)
        for (index, path) in ordered.enumerated() {
            guard !isCancelled, let data = fetch(path, limit: LoomDemoCatalog.maximumFileSize) else { return false }
            total += data.count
            guard total <= LoomDemoCatalog.maximumTotalSize, store(data, at: path, in: staging) else { return false }
            report(index + 1, ordered.count)
        }
        let target = root.appendingPathComponent("current", isDirectory: true)
        let previous = root.appendingPathComponent("previous-\(UUID().uuidString)", isDirectory: true)
        let manager = FileManager.default
        if manager.fileExists(atPath: target.path) {
            guard (try? manager.moveItem(at: target, to: previous)) != nil else { return false }
        }
        guard (try? manager.moveItem(at: staging, to: target)) != nil else {
            try? manager.moveItem(at: previous, to: target)
            return false
        }
        try? manager.removeItem(at: previous)
        return true
    }

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    private func report(_ done: Int, _ total: Int) {
        lock.lock()
        let handlers = progressHandlers
        lock.unlock()
        guard !handlers.isEmpty else { return }
        DispatchQueue.main.async {
            handlers.forEach { $0(done, total) }
        }
    }

    private func fetch(_ path: String, limit: Int) -> Data? {
        guard LoomDemoCatalog.isSafe(path), let url = URL(string: path, relativeTo: base)?.absoluteURL,
              url.scheme == base.scheme, url.host == base.host, url.path.hasPrefix(base.path) else { return nil }
        let semaphore = DispatchSemaphore(value: 0)
        var result: Data?
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = "GET"
        session.downloadTask(with: request) { file, response, _ in
            defer { semaphore.signal() }
            guard let file, (response as? HTTPURLResponse)?.statusCode == 200,
                  let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber,
                  size.intValue > 0, size.intValue <= limit else { return }
            result = try? Data(contentsOf: file)
        }.resume()
        semaphore.wait()
        return result.flatMap { $0.count <= limit ? $0 : nil }
    }

    private func store(_ data: Data, at path: String, in folder: URL) -> Bool {
        guard LoomDemoCatalog.isSafe(path) else { return false }
        let url = folder.appendingPathComponent(path)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func isSafe(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf8.count <= 240 else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { part in
            !part.isEmpty && part != "." && part != ".." && !part.hasPrefix(".")
                && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-" || $0 == "+") }
        }
    }

    static func manifest(_ data: Data) throws -> Manifest {
        guard !data.isEmpty, data.count <= maximumManifestSize else { throw LoomToolError("the demo manifest is over \(maximumManifestSize) bytes") }
        let manifest: Manifest
        if parsesInServices {
            manifest = try LoomAssetMetadataDecoder.decode(Manifest.self, from: try LoomAssetClient.shared.value(data, operation: .json))
        } else {
            manifest = try JSONDecoder().decode(Manifest.self, from: data)
        }
        guard manifest.format == 1, manifest.pages.count <= maximumPages,
              manifest.pages.allSatisfy({ ($0.modules?.count ?? 0) <= maximumModules && ($0.images?.count ?? 0) <= maximumImages }) else {
            throw LoomToolError("unsupported demo manifest")
        }
        return manifest
    }

    static func read(_ folder: URL) -> Snapshot {
        Snapshot(engine: pages(folder, manifest: "engine-manifest.json"), telegram: pages(folder, manifest: "telegram-manifest.json"))
    }

    private static func pages(_ folder: URL, manifest name: String) -> [LoomGalleryPage] {
        guard let data = bytes(folder, name, limit: maximumManifestSize), let manifest = try? manifest(data) else {
            return []
        }
        return manifest.pages.compactMap { entry in
            guard isSafe(entry.path), let source = text(folder, entry.path) else { return nil }
            let directory = (entry.path as NSString).deletingLastPathComponent
            var modules: [String: String] = [:]
            for module in entry.modules ?? [] {
                let path = directory.isEmpty ? module.file : directory + "/" + module.file
                guard isSafe(path), let text = text(folder, path) else { return nil }
                modules[module.import] = text
            }
            var images: [String: CGImage] = [:]
            for (key, path) in entry.images ?? [:] {
                guard isSafe(path), let data = bytes(folder, path, limit: maximumFileSize), let image = image(data) else { continue }
                images[key] = image
            }
            return LoomGalleryPage(id: entry.id, section: entry.section, title: entry.title, summary: entry.summary, source: source, modules: modules, images: images, path: entry.path)
        }
    }

    private static func image(_ data: Data) -> CGImage? {
        if parsesInServices {
            return decodeImage?(data)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func bytes(_ folder: URL, _ path: String, limit: Int) -> Data? {
        let url = folder.appendingPathComponent(path)
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber, size.intValue <= limit else { return nil }
        return try? Data(contentsOf: url)
    }

    private static func text(_ folder: URL, _ path: String) -> String? {
        bytes(folder, path, limit: maximumFileSize).flatMap { String(data: $0, encoding: .utf8) }
    }
}
