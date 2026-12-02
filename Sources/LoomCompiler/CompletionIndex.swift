import Foundation
import LoomCore

public enum LoomBrowserFilter: String, Equatable, CaseIterable {
    case all
    case libraries
    case prelude
    case stdlib
    case views
    case modifiers
    case timers
}

public struct LoomBrowserSection: Equatable {
    public let title: String
    public let libraryName: String?
    public let imported: Bool
    public let items: [LoomDocEntry]

    public init(title: String, libraryName: String? = nil, imported: Bool = false, items: [LoomDocEntry]) {
        self.title = title
        self.libraryName = libraryName
        self.imported = imported
        self.items = items
    }
}

package final class LoomCompletionSession {
    package init() { LoomCompletionIndex.beginSession() }
    deinit { LoomCompletionIndex.endSession() }
}

final class LoomCompletionIndex {
    struct SearchLabel {
        let name: String
        let lowercase: String
        let initials: String

        init(_ name: String) {
            self.name = name
            self.lowercase = name.lowercased()
            self.initials = Self.initials(of: name)
        }

        private static func initials(of text: String) -> String {
            var out = ""
            var prevLower = false
            var prevSep = true
            for ch in text {
                if ch == "_" || ch == "." || ch == "-" {
                    prevSep = true
                    prevLower = false
                    continue
                }
                if prevSep || (ch.isUppercase && prevLower) {
                    out.append(contentsOf: ch.lowercased())
                }
                prevLower = ch.isLowercase
                prevSep = false
            }
            return out
        }
    }

    struct IndexedItem {
        let item: LoomCompletionItem
        let search: SearchLabel

        init(_ item: LoomCompletionItem) {
            self.item = item
            self.search = SearchLabel(item.label)
        }
    }

    final class IndexedFunction {
        let function: LoomFunction
        let library: LoomLibrary
        let group: String?
        let short: SearchLabel
        let leaf: SearchLabel
        let permission: String?
        let recordShapes: [LoomCompletionHints.RecordShape]

        init(_ function: LoomFunction, library: LoomLibrary, shortName: String, leafName: String, group: String?, recordShapes: [LoomCompletionHints.RecordShape]) {
            self.function = function
            self.library = library
            self.group = group
            self.recordShapes = recordShapes
            let short = SearchLabel(shortName)
            self.short = short
            self.leaf = shortName == leafName ? short : SearchLabel(leafName)
            self.permission = LoomDocCatalog.extractPermission(from: function)
        }

        var entry: LoomDocEntry { LoomDocCatalog.entry(for: function, library: library, recordShapes: recordShapes) }

        func completion(named name: String) -> LoomCompletionItem {
            let doc = entry
            let suffix = doc.insertTemplate.map { $0.dropFirst(function.name.count) } ?? "()"[...]
            return LoomCompletionItem(label: name, insert: name + suffix, detail: doc.summary,
                                      kind: LoomCompletionIndex.completionKind(function.kind), signature: doc.signature,
                                      access: function.access, permission: permission, doc: doc)
        }
    }

    final class IndexedGroup {
        let functions: [IndexedFunction]
        let minAccess: LoomAccess
        let entry: LoomDocEntry
        let item: IndexedItem

        init(functions: [IndexedFunction], minAccess: LoomAccess, entry: LoomDocEntry, item: IndexedItem) {
            self.functions = functions
            self.minAccess = minAccess
            self.entry = entry
            self.item = item
        }
    }

    struct IndexedLibrary {
        let library: LoomLibrary
        let minAccess: LoomAccess
        let entry: LoomDocEntry
        let importItem: IndexedItem
        let bareItem: IndexedItem
        let functions: [IndexedFunction]
        let directFunctions: [IndexedFunction]
        let groups: [String: IndexedGroup]
        let sortedGroupNames: [String]
        let hasAsync: Bool
        let hasSource: Bool
        let hasPure: Bool
        let hasAction: Bool
    }

    private struct CacheKey: Equatable {
        let libraries: [LoomLibrary]
        let prelude: String?
        let preludeByteCount: Int?
        let colors: [String]
        let fonts: [String]
        let images: [String]
        let localizationKeys: [String]
        let hints: LoomCompletionHints

        init(_ data: LoomCompletionData) {
            libraries = data.libraries
            prelude = data.prelude
            preludeByteCount = data.prelude?.utf8.count
            colors = data.colorTokens
            fonts = data.fontStyles
            images = data.images
            localizationKeys = data.localizationKeys
            hints = data.hints
        }

        func hasSamePrelude(as other: CacheKey) -> Bool {
            preludeByteCount == other.preludeByteCount && prelude == other.prelude
        }
    }

    private static let cacheLock = NSLock()
    private static var cache: (key: CacheKey, index: LoomCompletionIndex)?
    private static var sessionCount = 0
    private static let pressure: DispatchSourceMemoryPressure = {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { purge() }
        source.resume()
        return source
    }()

    let views: [IndexedItem]
    let views3D: [IndexedItem]
    let modifiers: [IndexedItem]
    let modifiers3D: [IndexedItem]
    let spanModifiers: [IndexedItem]
    let stdlib: [IndexedItem]
    let stdlibMethods: [IndexedItem]
    let timers: [IndexedItem]
    let keywords: [IndexedItem]
    let actionKeywords: [IndexedItem]
    let topLevelKeywords: [IndexedItem]
    let builtinTypes: [IndexedItem]
    let preludeComponents: [IndexedItem]
    let preludeEntries: [LoomDocEntry]
    let colorTokens: [IndexedItem]
    let fontStyles: [IndexedItem]
    let images: [SearchLabel]
    let localizationKeys: [SearchLabel]
    let librariesByName: [String: IndexedLibrary]
    let sortedLibraries: [IndexedLibrary]
    let hints: LoomCompletionHints
    private let docByName: [String: LoomDocEntry]
    private let functionDocs: [String: IndexedFunction]
    private let browserEntriesLock = NSLock()
    private var browserEntriesByFunction: [ObjectIdentifier: LoomDocEntry] = [:]
    let modifierDocs: [String: LoomDocEntry]

    static var cachedIndex: LoomCompletionIndex? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return cache?.index
    }

    static func beginSession() {
        _ = pressure
        cacheLock.lock()
        sessionCount += 1
        cacheLock.unlock()
    }

    static func endSession() {
        cacheLock.lock()
        sessionCount -= 1
        if sessionCount == 0 { cache = nil }
        cacheLock.unlock()
    }

    static func purge() {
        cacheLock.lock()
        cache = nil
        cacheLock.unlock()
    }

    static func shared(for data: LoomCompletionData) -> LoomCompletionIndex {
        let key = CacheKey(data)
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let cache, cache.key == key { return cache.index }
        let preludeEntries = cache.flatMap { key.hasSamePrelude(as: $0.key) ? $0.index.preludeEntries : nil }
        cache = nil
        let index = LoomCompletionIndex(data: data, preludeEntries: preludeEntries)
        if sessionCount > 0 { cache = (key, index) }
        return index
    }

    private init(data: LoomCompletionData, preludeEntries: [LoomDocEntry]?) {
        var docs: [String: LoomDocEntry] = [:]
        var modDocs: [String: LoomDocEntry] = [:]

        let viewItems = LoomDocCatalog.viewEntries.map { entry -> IndexedItem in
            docs[entry.name] = entry
            let item = LoomCompletionItem(
                label: entry.name,
                insert: entry.insertTemplate ?? entry.name,
                detail: entry.summary,
                kind: .view,
                signature: entry.signature,
                summary: entry.summary,
                doc: entry
            )
            return IndexedItem(item)
        }
        self.views = viewItems
        let names3D: Set<String> = ["Mesh", "Light", "Voxels", "Terrain", "Model", "Group", "Panel3D"]
        self.views3D = viewItems.filter { names3D.contains($0.item.label) } + viewItems.filter { !names3D.contains($0.item.label) }

        let modItems = LoomDocCatalog.modifierEntries.map { entry -> IndexedItem in
            modDocs[entry.name] = entry
            if docs[entry.name] == nil { docs[entry.name] = entry }
            let item = LoomCompletionItem(
                label: entry.name,
                insert: entry.insertTemplate ?? (entry.name + "()"),
                detail: entry.summary,
                kind: .modifier,
                signature: entry.signature,
                summary: entry.summary,
                doc: entry
            )
            return IndexedItem(item)
        }
        self.modifiers = modItems
        let mod3DNames: Set<String> = ["position", "rotation", "scale", "size", "color", "material", "castShadow", "receiveShadow", "visible", "move", "spin", "tag", "body3d", "joint3d", "play", "stop", "speed", "time", "attach", "events", "mix", "animation", "id"]
        self.modifiers3D = modItems.filter { mod3DNames.contains($0.item.label) } + modItems.filter { !mod3DNames.contains($0.item.label) }
        let spanModNames: Set<String> = ["bold", "italic", "fontWeight", "weight", "font", "fontSize", "monospaced", "rounded", "code", "color", "background", "strikethrough", "underline", "spoiler", "emoji", "image", "link"]
        var spanList = modItems.filter { spanModNames.contains($0.item.label) }
        let extraSpanMods: [(String, String, String)] = [
            ("italic", ".italic()", "Applies italic styling to a Span."),
            ("rounded", ".rounded()", "Uses SF Rounded font design inside a Span."),
            ("code", ".code()", "Styles a Span as inline monospaced code on a rounded fill."),
            ("spoiler", ".spoiler()", "Hides a Span under interactive animated spoiler dust."),
            ("emoji", ".emoji(fileId: string)", "Replaces a Span with an inline custom emoji or animated sticker."),
            ("link", ".link(target: string)", "Makes a Span a clickable link routed to onLink."),
        ]
        for (name, sig, summary) in extraSpanMods {
            let entry = LoomDocEntry(name: name, qualifiedName: ".\(name)", category: "Modifiers · Span", kind: .modifier, signature: sig, summary: summary, example: "Span(\"text\").\(name)()", insertTemplate: "\(name)()", sourceLocation: .languageDoc(topic: "text", section: "Spans"))
            if modDocs[name] == nil { modDocs[name] = entry }
            if docs[name] == nil { docs[name] = entry }
            spanList.append(IndexedItem(LoomCompletionItem(label: name, insert: "\(name)()", detail: summary, kind: .modifier, signature: sig, summary: summary, doc: entry)))
        }
        self.spanModifiers = spanList.sorted { $0.search.lowercase < $1.search.lowercase }

        let stdlibItems = LoomDocCatalog.stdlibEntries.map { entry -> IndexedItem in
            docs[entry.name] = entry
            let item = LoomCompletionItem(
                label: entry.name,
                insert: entry.insertTemplate ?? (entry.name + "()"),
                detail: entry.summary,
                kind: .function,
                signature: entry.signature,
                summary: entry.summary,
                access: .public,
                doc: entry
            )
            return IndexedItem(item)
        }
        self.stdlib = stdlibItems
        let methodNames: Set<String> = ["map", "filter", "sort", "sortBy", "groupBy", "reduce", "any", "all", "count", "first", "find", "findIndex", "last", "minBy", "maxBy", "sum", "unique", "zip", "chunk", "slice", "reverse", "contains", "join", "split", "replace", "trim", "upper", "lower", "startsWith", "endsWith", "substring", "padStart", "padEnd", "isEmpty", "keys", "clamp", "removeAt", "indexOf"]
        self.stdlibMethods = stdlibItems.filter { methodNames.contains($0.item.label) }

        self.timers = LoomDocCatalog.timerEntries.map { entry in
            docs[entry.name] = entry
            let item = LoomCompletionItem(
                label: entry.name,
                insert: entry.insertTemplate ?? (entry.name + "()"),
                detail: entry.summary,
                kind: .timer,
                signature: entry.signature,
                summary: entry.summary,
                access: .public,
                doc: entry
            )
            return IndexedItem(item)
        }
        docs["cancel"] = LoomDocCatalog.cancelTimerEntry

        self.builtinTypes = LoomDocCatalog.builtinTypeEntries.map { entry in
            if docs[entry.name] == nil { docs[entry.name] = entry }
            let item = LoomCompletionItem(
                label: entry.name,
                insert: entry.name,
                detail: entry.summary,
                kind: .type,
                signature: entry.signature,
                summary: entry.summary,
                doc: entry
            )
            return IndexedItem(item)
        }

        let kwItems = LoomDocCatalog.keywordEntries.map { entry -> IndexedItem in
            if docs[entry.name] == nil { docs[entry.name] = entry }
            let item = LoomCompletionItem(
                label: entry.name,
                insert: entry.insertTemplate ?? entry.name,
                detail: entry.summary,
                kind: .keyword,
                signature: entry.signature,
                summary: entry.summary,
                doc: entry
            )
            return IndexedItem(item)
        }
        self.keywords = kwItems
        let actionKwSet: Set<String> = ["let", "var", "if", "else", "emit", "withAnimation", "await", "try", "catch", "return", "true", "false", "nil"]
        self.actionKeywords = kwItems.filter { actionKwSet.contains($0.item.label) }
        let topKwSet: Set<String> = ["import", "state", "let", "var", "component", "func", "async", "exclusive", "on", "meta", "title", "type", "enum", "voxels", "pixels", "tilemap", "spritesheet", "shader", "if", "else", "for", "in", "key", "slot", "content", "true", "false", "nil"]
        self.topLevelKeywords = kwItems.filter { topKwSet.contains($0.item.label) }

        let pEntries = preludeEntries ?? data.prelude.map { LoomDocCatalog.preludeEntries(from: $0) } ?? []
        self.preludeEntries = pEntries
        self.preludeComponents = pEntries.map { entry in
            docs[entry.name] = entry
            let item = LoomCompletionItem(
                label: entry.name,
                insert: entry.insertTemplate ?? (entry.name + "()"),
                detail: entry.summary,
                kind: .component,
                signature: entry.signature,
                summary: entry.summary,
                doc: entry
            )
            return IndexedItem(item)
        }

        self.colorTokens = data.colorTokens.map { token in
            let entry = LoomDocEntry(name: token, qualifiedName: ".\(token)", category: "Theme Colours", kind: .token, signature: ".\(token)", summary: "Theme colour token .\(token).", example: ".color(.\(token))", insertTemplate: token)
            return IndexedItem(LoomCompletionItem(label: token, insert: token, detail: "theme color", kind: .token, signature: ".\(token)", summary: entry.summary, doc: entry))
        }
        self.fontStyles = data.fontStyles.map { style in
            let entry = LoomDocEntry(name: style, qualifiedName: ".\(style)", category: "Font Styles", kind: .token, signature: ".\(style)", summary: "Theme font style .\(style).", example: ".font(.\(style))", insertTemplate: style)
            return IndexedItem(LoomCompletionItem(label: style, insert: style, detail: "font style", kind: .token, signature: ".\(style)", summary: entry.summary, doc: entry))
        }
        self.images = data.images.map(SearchLabel.init)
        self.localizationKeys = data.localizationKeys.map(SearchLabel.init)

        var libMap: [String: IndexedLibrary] = [:]
        var libList: [IndexedLibrary] = []
        var functionDocs: [String: IndexedFunction] = [:]
        for lib in data.libraries.sorted(by: { $0.name < $1.name }) {
            let libEntry = LoomDocCatalog.libraryEntry(lib)
            functionDocs[lib.name] = nil
            docs[lib.name] = libEntry
            let minAccess = lib.functions.map(\.access).min() ?? .public
            var indexedFunctions: [IndexedFunction] = []
            var direct: [IndexedFunction] = []
            var grouped: [String: [IndexedFunction]] = [:]
            var hasAsync = false
            var hasSource = false
            var hasPure = false
            var hasAction = false

            for fn in lib.functions {
                switch fn.kind {
                case .async: hasAsync = true
                case .source: hasSource = true
                case .pure: hasPure = true
                case .action: hasAction = true
                }
                let short = fn.name.hasPrefix(lib.name + ".") ? String(fn.name.dropFirst(lib.name.count + 1)) : fn.name
                let parts = short.split(separator: ".")
                let leaf = parts.last.map(String.init) ?? short
                let group = parts.count > 1 ? parts.dropLast().joined(separator: ".") : nil
                let idxFn = IndexedFunction(fn, library: lib, shortName: short, leafName: leaf, group: group, recordShapes: data.hints.recordShapes)
                docs[fn.name] = nil
                functionDocs[fn.name] = idxFn
                indexedFunctions.append(idxFn)
                if let group {
                    grouped[group, default: []].append(idxFn)
                } else {
                    direct.append(idxFn)
                }
            }

            var groupMap: [String: IndexedGroup] = [:]
            for (groupName, members) in grouped {
                let fullName = "\(lib.name).\(groupName)"
                let gMinAccess = members.map { $0.function.access }.min() ?? .public
                let perms = Set(members.compactMap(\.permission))
                let permLabel = perms.count == 1 ? perms.first : (perms.isEmpty ? nil : perms.sorted().joined(separator: ", "))
                let sampleNames = members.prefix(5).map { $0.leaf.name }.joined(separator: ", ")
                let gSummary = "\(members.count) functions (\(sampleNames)\(members.count > 5 ? ", …" : ""))"
                let gEntry = LoomDocEntry(
                    name: groupName,
                    qualifiedName: fullName,
                    category: "\(lib.name) · \(groupName)",
                    kind: .library,
                    signature: "\(fullName).*",
                    access: gMinAccess,
                    permission: permLabel,
                    summary: gSummary,
                    detail: "\(lib.name) group \(groupName) with \(members.count) functions: \(members.map { $0.leaf.name }.joined(separator: ", ")).",
                    example: members.first?.entry.example,
                    insertTemplate: groupName + ".",
                    sourceLocation: .library(name: lib.name, function: members.first?.function.name)
                )
                functionDocs[fullName] = nil
                docs[fullName] = gEntry
                let gItem = IndexedItem(LoomCompletionItem(
                    label: groupName,
                    insert: groupName + ".",
                    detail: gSummary,
                    kind: .library,
                    signature: "\(fullName).*",
                    summary: gSummary,
                    access: gMinAccess,
                    permission: permLabel,
                    doc: gEntry,
                    retriggerCompletion: true
                ))
                groupMap[groupName] = IndexedGroup(functions: members, minAccess: gMinAccess, entry: gEntry, item: gItem)
            }

            let importItem = IndexedItem(LoomCompletionItem(
                label: lib.name,
                insert: lib.name,
                detail: libEntry.summary,
                kind: .library,
                signature: "import \(lib.name)",
                summary: libEntry.summary,
                access: minAccess,
                doc: libEntry
            ))
            let bareItem = IndexedItem(LoomCompletionItem(
                label: lib.name,
                insert: lib.name + ".",
                detail: libEntry.summary,
                kind: .library,
                signature: lib.name,
                summary: libEntry.summary,
                access: minAccess,
                doc: libEntry,
                retriggerCompletion: true
            ))

            let idxLib = IndexedLibrary(
                library: lib,
                minAccess: minAccess,
                entry: libEntry,
                importItem: importItem,
                bareItem: bareItem,
                functions: indexedFunctions,
                directFunctions: direct,
                groups: groupMap,
                sortedGroupNames: groupMap.keys.sorted(),
                hasAsync: hasAsync,
                hasSource: hasSource,
                hasPure: hasPure,
                hasAction: hasAction
            )
            libMap[lib.name] = idxLib
            libList.append(idxLib)
        }

        self.librariesByName = libMap
        self.sortedLibraries = libList
        self.hints = data.hints
        self.docByName = docs
        self.functionDocs = functionDocs
        self.modifierDocs = modDocs
    }

    static func completionKind(_ kind: LoomFunction.Kind) -> LoomCompletionItem.Kind {
        switch kind {
        case .pure: return .pure
        case .action: return .action
        case .source: return .source
        case .async: return .async
        }
    }

    func doc(named name: String) -> LoomDocEntry? {
        docByName[name] ?? functionDocs[name]?.entry
    }

    func stringCompletions(partial: String, localization: Bool) -> [LoomCompletionItem] {
        let category = localization ? "Localization" : "Images"
        let summary = localization ? "Localized string key." : "Registered theme or app image."
        let detail = localization ? "l10n key" : "image"
        let call = localization ? "l10n" : "Image"
        return Self.rank(localization ? localizationKeys : images, partial: partial, label: { $0 }) { label in
            let name = label.name
            let signature = "\"\(name)\""
            let example = "\(call)(\(signature))"
            let entry = LoomDocEntry(name: name, qualifiedName: name, category: category, kind: .string,
                                     signature: example, summary: summary, example: example, insertTemplate: name)
            return LoomCompletionItem(label: name, insert: name, detail: detail, kind: .string,
                                      signature: signature, summary: summary, doc: entry)
        }
    }

    static func rank(_ pool: [IndexedItem], partial: String, limit: Int = 300) -> [LoomCompletionItem] {
        rank(pool, partial: partial, limit: limit, label: \.search, make: \.item)
    }

    static func rank<Candidate, Result>(_ pool: [Candidate], partial: String, limit: Int = 300, label: (Candidate) -> SearchLabel, make: (Candidate) -> Result) -> [Result] {
        guard limit > 0 else { return [] }
        guard !partial.isEmpty else { return pool.prefix(limit).map(make) }
        let lower = partial.lowercased()
        let matchInitials = lower.count >= 2
        var exact: [Int] = []
        var prefixExactCase: [Int] = []
        var prefixLower: [Int] = []
        var camel: [Int] = []
        var contains: [Int] = []

        for (index, candidate) in pool.enumerated() {
            let entry = label(candidate)
            if entry.lowercase == lower {
                if exact.count < limit { exact.append(index) }
            } else if entry.name.hasPrefix(partial) {
                if prefixExactCase.count < limit { prefixExactCase.append(index) }
            } else if entry.lowercase.hasPrefix(lower) {
                if prefixLower.count < limit { prefixLower.append(index) }
            } else if matchInitials && entry.initials.hasPrefix(lower) {
                if camel.count < limit { camel.append(index) }
            } else if entry.lowercase.contains(lower) {
                if contains.count < limit { contains.append(index) }
            }
        }
        var out: [Result] = []
        out.reserveCapacity(min(limit, exact.count + prefixExactCase.count + prefixLower.count + camel.count + contains.count))
        for bucket in [exact, prefixExactCase, prefixLower, camel, contains] {
            for index in bucket {
                out.append(make(pool[index]))
                if out.count >= limit { return out }
            }
        }
        return out
    }

    private func browserEntries(for functions: [IndexedFunction], trust: LoomTrust) -> [LoomDocEntry] {
        browserEntriesLock.lock()
        defer { browserEntriesLock.unlock() }
        return functions.compactMap { function in
            guard trust.allows(function.function.access) else { return nil }
            let id = ObjectIdentifier(function)
            if let cached = browserEntriesByFunction[id] { return cached }
            let entry = function.entry
            browserEntriesByFunction[id] = entry
            return entry
        }
    }

    func browserSections(trust: LoomTrust, importedLibraries: Set<String>, documentEntries: [LoomDocEntry], moduleEntries: [LoomDocEntry], pluginExtensionPoints: [LoomDocEntry], query: String, filter: LoomBrowserFilter) -> [LoomBrowserSection] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func matches(_ entry: LoomDocEntry) -> Bool {
            guard !q.isEmpty else { return true }
            return entry.name.lowercased().contains(q)
                || entry.qualifiedName.lowercased().contains(q)
                || entry.category.lowercased().contains(q)
                || entry.summary.lowercased().contains(q)
                || (entry.permission?.lowercased().contains(q) ?? false)
        }

        var sections: [LoomBrowserSection] = []

        if filter == .all, !documentEntries.isEmpty {
            let matching = documentEntries.filter(matches)
            if !matching.isEmpty {
                sections.append(LoomBrowserSection(title: "This Document", items: matching))
            }
        }

        if filter == .all {
            for (title, entries) in [
                ("Imported Modules", moduleEntries),
                ("Language", LoomDocCatalog.keywordEntries + LoomDocCatalog.builtinTypeEntries)
            ] {
                let items = entries.filter(matches)
                if !items.isEmpty { sections.append(LoomBrowserSection(title: title, items: items)) }
            }
        }

        if filter == .all || filter == .libraries {
            let points = pluginExtensionPoints.filter { entry in
                entry.access.map(trust.allows) != false && matches(entry)
            }
            if !points.isEmpty { sections.append(LoomBrowserSection(title: "Plugin Extension Points", items: points)) }
            let priority = hints.libraryRanks
            let orderedLibs = sortedLibraries.sorted { a, b in
                let ai = importedLibraries.contains(a.library.name)
                let bi = importedLibraries.contains(b.library.name)
                if ai != bi { return ai }
                let pa = priority[a.library.name] ?? 100
                let pb = priority[b.library.name] ?? 100
                if pa != pb { return pa < pb }
                return a.library.name < b.library.name
            }
            for lib in orderedLibs {
                guard trust.allows(lib.minAccess) else { continue }
                let isImported = importedLibraries.contains(lib.library.name)
                if !lib.sortedGroupNames.isEmpty {
                    for gName in lib.sortedGroupNames {
                        guard let group = lib.groups[gName], trust.allows(group.minAccess) else { continue }
                        let items = browserEntries(for: group.functions, trust: trust).filter(matches)
                        if !items.isEmpty {
                            sections.append(LoomBrowserSection(title: "\(lib.library.name) · \(gName)", libraryName: lib.library.name, imported: isImported, items: items))
                        }
                    }
                    let directItems = browserEntries(for: lib.directFunctions, trust: trust).filter(matches)
                    if !directItems.isEmpty {
                        sections.append(LoomBrowserSection(title: lib.library.name, libraryName: lib.library.name, imported: isImported, items: directItems))
                    }
                } else {
                    let items = browserEntries(for: lib.functions, trust: trust).filter(matches)
                    if !items.isEmpty {
                        sections.append(LoomBrowserSection(title: lib.library.name, libraryName: lib.library.name, imported: isImported, items: items))
                    }
                }
            }
        }

        if filter == .all || filter == .prelude {
            let items = preludeEntries.filter(matches)
            if !items.isEmpty {
                sections.append(LoomBrowserSection(title: "Prelude Components", items: items))
            }
        }

        if filter == .all || filter == .stdlib {
            let items = LoomDocCatalog.stdlibEntries.filter(matches)
            if !items.isEmpty {
                sections.append(LoomBrowserSection(title: "Standard Library", items: items))
            }
        }

        if filter == .all || filter == .timers {
            let items = (LoomDocCatalog.timerEntries + [LoomDocCatalog.cancelTimerEntry]).filter(matches)
            if !items.isEmpty {
                sections.append(LoomBrowserSection(title: "Timers", items: items))
            }
        }

        if filter == .all || filter == .views {
            let items = LoomDocCatalog.viewEntries.filter(matches)
            if !items.isEmpty {
                sections.append(LoomBrowserSection(title: "Views", items: items))
            }
        }

        if filter == .all || filter == .modifiers {
            let items = LoomDocCatalog.modifierEntries.filter(matches)
            if !items.isEmpty {
                sections.append(LoomBrowserSection(title: "Modifiers", items: items))
            }
        }

        return sections
    }
}
