import AppKit
import ImageIO
import LoomCore
import LoomUI

public struct LoomGalleryPage {
    public let id: String
    public var section: String
    public let title: String
    public let summary: String
    public let source: String
    public let modules: [String: String]
    public var images: [String: CGImage]
    public var path: String?

    public var isMessageFinder: Bool { id == "game-message-finder" || source.contains("\nimport finder\n") }

    public init(id: String, section: String = "", title: String, summary: String, source: String, modules: [String: String] = [:], images: [String: CGImage] = [:], path: String? = nil) {
        self.id = id
        self.section = section
        self.title = title
        self.summary = summary
        self.source = source
        self.modules = modules
        self.images = images
        self.path = path
    }
}

public enum LoomGallery {
    public static func configuration(_ page: LoomGalleryPage, context: LoomUIContext, prelude: String?, completion: LoomCompletionData, themes: [(name: String, theme: LoomTheme)] = [], initialState: [String: Value] = [:]) -> LoomEditorConfiguration {
        let source = page.isMessageFinder ? messageFinderSource(page.source) : page.source
        var config = LoomEditorConfiguration(title: "Demo · \(page.title)", source: source, context: context, prelude: prelude, completion: completion, initialState: initialState, themes: themes)
        config.trust = .app
        let tool = toolIDs.first { page.id == "tools-" + $0.0 }?.1 ?? .state
        let fallback = context.localize
        config.context.localize = { developerString($0, locale: nil) ?? fallback($0) }
        config.demoTools = LoomDemoTools(initialTool: tool, localized: { developerString($0, locale: $1) })
        if config.themes.isEmpty { config.themes = [("Day", .light), ("Night", .dark)] }
        if page.isMessageFinder {
            config.context.theme = messageFinderTheme(config.context.theme, mask: page.images[messageFinderMaskName])
            config.themes = config.themes.map { ($0.name, messageFinderTheme($0.theme, mask: page.images[messageFinderMaskName])) }
            let finderLibraries = messageFinderLibraries(context.libraries)
            config.context.libraries = finderLibraries
            config.completion.libraries = finderLibraries.libraries.values.sorted { $0.name < $1.name }
        }
        if page.id == "scoped-actions" {
            let scope = LoomDocumentScope()
            config.documentScope = scope
            config.context.libraries = scope.libraries(from: context.libraries, grants: ["time.sleep", "time.cancelAwaits"])
            config.trust = .user
        }
        if !page.modules.isEmpty {
            config.moduleResolver = { path, _ in
                guard let source = page.modules[path] else { throw LoomCompilation.Failure(message: "unknown gallery module \(path)") }
                return LoomModuleSource(id: path, text: source)
            }
        }
        config.revertSource = { source }
        return config
    }

    public static let messageFinderMaskName = "demo.message-finder.mask"

    private static func messageFinderTheme(_ theme: LoomTheme, mask: CGImage?) -> LoomTheme {
        var result = theme
        result.images = { name in name == messageFinderMaskName ? mask : theme.images?(name) }
        return result
    }

    static let messageFinderLibrary = LoomLibrary(name: "finder", summary: "Message Finder presentation and navigation.", functions: [
        LoomFunction("avatarColor", ["peer"], access: .app, summary: "Placeholder color for a sender."),
        LoomFunction("initials", ["title", "kind"], access: .app, summary: "Initials for a sender."),
        LoomFunction("time", ["timestamp"], access: .app, summary: "Time of day in the current locale."),
        LoomFunction("open", ["messageId", "threadId"], kind: .action, access: .app, summary: "Show the message in its chat.")
    ])

    static func messageFinderSource(_ source: String) -> String {
        let engine = LoomHostTooling.engine.galleryMessages.name
        let name = LoomHostProfile.current.tooling.galleryMessages.name
        guard name != engine else { return source }
        return source.replacingOccurrences(of: "import \(engine)\n", with: "import \(name)\n").replacingOccurrences(of: "\(engine).messages.", with: "\(name).messages.")
    }

    public static func messageFinderLibraries(_ base: LoomLibraries) -> LoomLibraries {
        let finder = LoomLibraries([messageFinderLibrary])
        let messages = LoomHostProfile.current.tooling.galleryMessages
        if base.function("\(messages.name).messages.recent", kind: .source) == nil {
            finder.declare(messages)
        }
        finder.implement("finder.avatarColor") { arguments in
            let colors = ["#657fa7", "#a35f52", "#438574"]
            let id = arguments[0].text.split(separator: ":").last.flatMap { Int($0) } ?? 0
            return .string(colors[abs(id % colors.count)])
        }
        finder.implement("finder.initials") { arguments in
            let words = arguments[0].text.split(whereSeparator: { $0.isWhitespace })
            let first = words.first?.first.map(String.init) ?? ""
            let last = ["user", "bot"].contains(arguments[1].text) && words.count > 1 ? words.last?.first.map(String.init) ?? "" : ""
            return .string((first + last).uppercased())
        }
        let clock = DateFormatter()
        clock.timeStyle = .short
        finder.implement("finder.time") { arguments in
            guard let timestamp = arguments[0].asInt else { return .string("") }
            return .string(clock.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp))))
        }
        return base.merged(with: finder)
    }

    public static func browserItems(_ pages: [LoomGalleryPage], context: @escaping () -> LoomUIContext, prelude: String?, completion: LoomCompletionData, themes: [(name: String, theme: LoomTheme)] = [], configure: ((inout LoomEditorConfiguration) -> Void)? = nil) -> [LoomEditorBrowserItem] {
        pages.map { page in
            LoomEditorBrowserItem(title: page.title, subtitle: page.summary, section: page.section) {
                var config = configuration(page, context: context(), prelude: prelude, completion: completion, themes: themes)
                configure?(&config)
                return config
            }
        }
    }
}
