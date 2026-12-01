import Foundation

public struct LoomCompletionHints: Equatable {
    public struct Choices: Equatable {
        public var values: [String]
        public var detail: String

        public init(_ values: [String], detail: String) {
            self.values = values
            self.detail = detail
        }
    }

    public struct RecordShape: Equatable {
        public var equals: [String]
        public var contains: [String]
        public var shape: String

        public init(equals: [String] = [], contains: [String] = [], shape: String) {
            self.equals = equals.map { $0.lowercased() }
            self.contains = contains.map { $0.lowercased() }
            self.shape = shape
        }

        func matches(_ lowercasedType: String) -> Bool {
            equals.contains(lowercasedType) || contains.contains { lowercasedType.contains($0) }
        }
    }

    public var libraryOrder: [String]
    public var stringChoices: [String: Choices]
    public var recordShapes: [RecordShape]

    public init(libraryOrder: [String] = LoomCompletionHints.engine.libraryOrder, stringChoices: [String: Choices] = [:], recordShapes: [RecordShape] = []) {
        self.libraryOrder = libraryOrder
        self.stringChoices = stringChoices
        self.recordShapes = recordShapes
    }

    private init(engineOrder: [String]) {
        self.libraryOrder = engineOrder
        self.stringChoices = [:]
        self.recordShapes = []
    }

    public static let engine = LoomCompletionHints(engineOrder: ["format", "text", "time", "motion", "p2d", "g3d", "audio"])

    public var libraryRanks: [String: Int] {
        var ranks: [String: Int] = [:]
        for (index, name) in libraryOrder.enumerated() where ranks[name] == nil { ranks[name] = index }
        return ranks
    }

    public static func recordShape(for returnType: String?, in shapes: [RecordShape]) -> String? {
        guard let returnType, !shapes.isEmpty else { return nil }
        let lower = returnType.lowercased()
        return shapes.first { $0.matches(lower) }?.shape
    }
}

public struct LoomSectionIcon {
    public var match: String
    public var symbol: String

    public init(_ match: String, symbol: String) {
        self.match = match.lowercased()
        self.symbol = symbol
    }
}

public struct LoomHostTooling {
    public var sourceDirectories: [String]
    public var localizationDirectory: String?
    public var stringsPath: String?
    public var themeOverridePath: String?
    public var hostSourceDirectories: [String]
    public var assistantTooltip: String
    public var galleryMessages: LoomLibrary
    public var repositoryMarker: String?
    public var themeDirectory: String?
    public var fuzzCorpusDirectory: String?
    public var cliGuidePaths: [String]
    public var docSearchPaths: [String]
    public var exampleScreenID: String
    public var browserSectionIcons: [LoomSectionIcon]
    public var completion: LoomCompletionHints

    public init(sourceDirectories: [String] = ["packages"], localizationDirectory: String? = nil, stringsPath: String? = nil, themeOverridePath: String? = nil,
                hostSourceDirectories: [String] = [], assistantTooltip: String = LoomHostTooling.engine.assistantTooltip, galleryMessages: LoomLibrary = LoomHostTooling.engine.galleryMessages,
                repositoryMarker: String? = nil, themeDirectory: String? = nil, fuzzCorpusDirectory: String? = nil, cliGuidePaths: [String] = LoomHostTooling.engine.cliGuidePaths,
                docSearchPaths: [String] = [], exampleScreenID: String = LoomHostTooling.engine.exampleScreenID, browserSectionIcons: [LoomSectionIcon] = [], completion: LoomCompletionHints = .engine) {
        self.sourceDirectories = sourceDirectories
        self.localizationDirectory = localizationDirectory
        self.stringsPath = stringsPath
        self.themeOverridePath = themeOverridePath
        self.hostSourceDirectories = hostSourceDirectories
        self.assistantTooltip = assistantTooltip
        self.galleryMessages = galleryMessages
        self.repositoryMarker = repositoryMarker
        self.themeDirectory = themeDirectory
        self.fuzzCorpusDirectory = fuzzCorpusDirectory
        self.cliGuidePaths = cliGuidePaths
        self.docSearchPaths = docSearchPaths
        self.exampleScreenID = exampleScreenID
        self.browserSectionIcons = browserSectionIcons
        self.completion = completion
    }

    private init(assistantTooltip: String, galleryMessages: LoomLibrary, cliGuidePaths: [String], exampleScreenID: String) {
        self.sourceDirectories = ["packages"]
        self.localizationDirectory = nil
        self.stringsPath = nil
        self.themeOverridePath = nil
        self.hostSourceDirectories = []
        self.assistantTooltip = assistantTooltip
        self.galleryMessages = galleryMessages
        self.repositoryMarker = nil
        self.themeDirectory = nil
        self.fuzzCorpusDirectory = nil
        self.cliGuidePaths = cliGuidePaths
        self.docSearchPaths = []
        self.exampleScreenID = exampleScreenID
        self.browserSectionIcons = []
        self.completion = .engine
    }

    public static let engine = LoomHostTooling(
        assistantTooltip: "Ask the AI Assistant with Loom context (⌘K)",
        galleryMessages: LoomLibrary(name: "inbox", summary: "Messages the host supplies to the Message Finder demo.", functions: [
            LoomFunction("messages.recent", ["count"], optional: 1, kind: .source, access: .user, summary: "Recent text messages."),
            LoomFunction("messages.search", ["location", "query", "limit"], optional: 1, kind: .async, access: .user, summary: "Search messages.")
        ]),
        cliGuidePaths: ["docs/tools/cli.md"],
        exampleScreenID: "app.settings"
    )

    public func repositoryRoot(from directory: URL, levels: Int = .max) -> URL? {
        guard let repositoryMarker else { return nil }
        var url = directory
        var remaining = levels
        while remaining > 0 {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(repositoryMarker).path) { return url }
            guard url.pathComponents.count > 1 else { return nil }
            url.deleteLastPathComponent()
            remaining -= 1
        }
        return nil
    }
}

public struct LoomHostProfile {
    public let name: String
    public let tooling: LoomHostTooling
    private let loadPrelude: () -> String?
    private let loadPreludeDocs: () -> String?
    private let makeLibraries: () -> LoomLibraries
    public let docs: [String: () -> String?]

    public init(name: String, prelude: @escaping () -> String?, preludeDocs: @escaping () -> String? = { nil }, docs: [String: () -> String?] = [:], libraries: @escaping () -> LoomLibraries, tooling: LoomHostTooling = .engine) {
        self.name = name
        self.tooling = tooling
        self.loadPrelude = prelude
        self.loadPreludeDocs = preludeDocs
        self.docs = docs
        self.makeLibraries = libraries
    }

    public var prelude: String? { loadPrelude() }
    public var preludeDocs: String? { loadPreludeDocs() }
    public var docTopics: [String] { docs.keys.sorted() }
    public func doc(_ topic: String) -> String? { docs[topic]?() }
    public func libraries() -> LoomLibraries { makeLibraries() }

    public func with(tooling: LoomHostTooling) -> LoomHostProfile {
        LoomHostProfile(name: name, prelude: loadPrelude, preludeDocs: loadPreludeDocs, docs: docs, libraries: makeLibraries, tooling: tooling)
    }

    public static let engine = LoomHostProfile(name: "Loom", prelude: { nil }, libraries: { LoomLibraries.standard.merged(with: LoomLibraries()) })

    private static let lock = NSLock()
    private static var installed = engine

    public static var current: LoomHostProfile {
        get {
            lock.lock()
            defer { lock.unlock() }
            return installed
        }
        set {
            lock.lock()
            installed = newValue
            lock.unlock()
        }
    }
}
