import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

public protocol LoomConsentSubject: AnyObject {
    var configuration: LoomEditorConfiguration { get }
    var window: NSWindow? { get }
}

extension LoomEditorView: LoomConsentSubject {}

public struct LoomPreviewStateSlot: Equatable {
    public let name: String
    public let value: String
}

public struct LoomPreviewEvent: Equatable {
    public let time: Date
    public let name: String
    public let arguments: String
}

public struct LoomPreviewTreeRow: Equatable {
    public let index: Int
    public let depth: Int
    public let kind: String
    public let identifier: String
    public let frame: CGRect
    public let layers: Int
    public let flags: String
}

public final class LoomPreviewPane: NSView, LoomConsentSubject {
    public private(set) var configuration: LoomEditorConfiguration
    public private(set) var preview: LoomView?
    public private(set) var error: String?
    public private(set) var blocked: (title: String, detail: String)?
    public private(set) var events: [LoomPreviewEvent] = []
    public var onChange: (() -> Void)?
    public var maxEvents = 200
    public var maxTreeRows = 400

    private let canvas = PreviewCanvas()
    private var compilation: EditorCompilation?
    private var blockedCompilation: EditorCompilation?
    private var revision = 0
    private var pendingCompile: DispatchWorkItem?
    private var pendingNotify = false
    private static let compileQueue = DispatchQueue(label: "LoomPreviewPane.compile", qos: .userInitiated)
    private lazy var consentGate: LoomChromeHostView = {
        let host = LoomChromeHostView(source: EditorChromeDocuments.consentGate, frame: bounds)
        host.autoresizingMask = [.width, .height]
        host.onEmit = { [weak self] name, _ in
            if name == "review" { self?.reviewConsent() }
        }
        return host
    }()

    public init(configuration: LoomEditorConfiguration, frame: NSRect = NSRect(x: 0, y: 0, width: 480, height: 600)) {
        self.configuration = configuration
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        canvas.frame = bounds
        canvas.autoresizingMask = [.width, .height]
        canvas.deviceTitle = configuration.title
        addSubview(canvas)
        LoomPreviewPane.livePanes.add(self)
    }

    required init?(coder: NSCoder) { fatalError() }

    static let livePanes = NSHashTable<LoomPreviewPane>.weakObjects()

    public override var isFlipped: Bool { true }

    public var source: String { compilation?.source ?? blockedCompilation?.source ?? configuration.source }

    public func configure(_ configuration: LoomEditorConfiguration) {
        release()
        self.configuration = configuration
        canvas.deviceTitle = configuration.title
        events = []
        update(source: configuration.source, immediately: true)
    }

    public func update(source text: String, immediately: Bool = false) {
        pendingCompile?.cancel()
        revision += 1
        let ticket = revision
        let config = configuration
        let compile = {
            Result {
                if let isolated = config.isolatedCompiler { return try EditorCompilation(text, compile: isolated) }
                return try EditorCompilation(text, prelude: config.prelude, libraries: config.context.libraries, trust: config.trust, modules: config.moduleResolver, sourceID: config.sourceID)
            }
        }
        let work = DispatchWorkItem {
            let done = DispatchSemaphore(value: 0)
            let thread = Thread {
                defer { done.signal() }
                let result = autoreleasepool(invoking: compile)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.revision == ticket else { return }
                    self.pendingCompile = nil
                    self.apply(result)
                }
            }
            thread.stackSize = 64 * 1024 * 1024
            thread.qualityOfService = .userInitiated
            thread.start()
            done.wait()
        }
        pendingCompile = work
        if immediately {
            Self.compileQueue.async(execute: work)
        } else {
            Self.compileQueue.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

    func apply(_ result: Result<EditorCompilation, Error>) {
        do {
            let compiled = try result.get()
            if configuration.validatesBeforePreview, let problem = configuration.validate?(compiled.document) {
                throw LoomCompilation.Failure(message: problem)
            }
            if case let .blocked(title, detail) = LoomEditorView.consent?.check(self, compiled.document, compiled.source) ?? .allowed {
                block(compiled, title: title, detail: detail)
                return
            }
            unblock()
            show(compiled.document)
            compilation = compiled
            error = configuration.validatesBeforePreview ? nil : configuration.validate?(compiled.document)
        } catch {
            self.error = (error as? LoomCompilation.Failure).map { $0.line > 0 ? "\($0.line):\($0.column): \($0.message)" : $0.message } ?? "\(error)"
        }
        notify(now: true)
    }

    private func show(_ document: Document) {
        if let preview {
            preview.update(context: configuration.context, document: document)
            return
        }
        let view = LoomView(document: document, context: configuration.context, initialState: configuration.initialState, frame: canvas.bounds,
                            images: configuration.images, media: configuration.media, trust: configuration.trust, startsSources: true, rendersInitially: false)
        view.routesKeys = true
        view.onEmit = { [weak self] name, args in self?.record(name, args) }
        view.onUpdate = { [weak self] _ in self?.notify(now: false) }
        _ = configuration.documentScope?.attach(view.runtime)
        canvas.preview = view
        preview = view
        canvas.layoutSubtreeIfNeeded()
        view.updateNow()
    }

    private func block(_ compiled: EditorCompilation, title: String, detail: String) {
        blockedCompilation = compiled
        blocked = (title, detail)
        stopPreview()
        consentGate.frame = bounds
        consentGate.set("title", .string(title))
        consentGate.set("detail", .string(detail))
        consentGate.flush()
        if consentGate.superview !== self { addSubview(consentGate) }
        error = nil
        notify(now: true)
    }

    private func unblock() {
        blockedCompilation = nil
        blocked = nil
        if consentGate.superview != nil { consentGate.removeFromSuperview() }
    }

    public func reviewConsent() {
        guard let pending = blockedCompilation, let consent = LoomEditorView.consent else { return }
        consent.review(self, pending.document, pending.source) { [weak self] in
            guard let self else { return }
            if self.blockedCompilation?.source == pending.source {
                self.unblock()
                self.show(pending.document)
                self.compilation = pending
                self.notify(now: true)
            } else {
                self.update(source: self.source, immediately: true)
            }
        }
    }

    func recheckConsent() {
        if let pending = blockedCompilation ?? compilation { apply(.success(pending)) }
    }

    private func record(_ name: String, _ args: [Value]) {
        let redactor = preview?.runtime.redactor()
        events.append(LoomPreviewEvent(time: Date(), name: name, arguments: args.map { (redactor?.value($0) ?? $0).literal }.joined(separator: ", ")))
        if events.count > maxEvents { events.removeFirst(events.count - maxEvents) }
        notify(now: false)
    }

    public func clearEvents() {
        events = []
        notify(now: true)
    }

    private func notify(now: Bool) {
        if now {
            onChange?()
            return
        }
        guard !pendingNotify else { return }
        pendingNotify = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.pendingNotify = false
            self.onChange?()
        }
    }

    public var stateSlots: [LoomPreviewStateSlot] {
        guard let preview, let compilation else { return [] }
        let redactor = preview.runtime.redactor()
        return compilation.document.state.map { slot in
            LoomPreviewStateSlot(name: slot.name, value: redactor.value(preview.runtime.value(of: slot.name) ?? .null).literal)
        }
    }

    public func setState(_ name: String, literal: String) throws {
        guard let preview, compilation?.document.state.contains(where: { $0.name == name }) == true else { return }
        guard let value = try EditorCompilation.stateValue(literal, trust: configuration.trust) else { return }
        preview.runtime.set(name, value)
        preview.updateNow()
        notify(now: true)
    }

    public var treeRows: [LoomPreviewTreeRow] {
        guard let preview, let root = preview.runtime.root else { return [] }
        var rows: [LoomPreviewTreeRow] = []
        func visit(_ element: Element, depth: Int) {
            guard rows.count < maxTreeRows else { return }
            var flags: [String] = []
            if element.style.hidden { flags.append("hidden") } else if !element.rendered { flags.append("culled") }
            if element.isLazy { flags.append("lazy \(element.rowCount)") }
            rows.append(LoomPreviewTreeRow(index: rows.count, depth: depth, kind: "\(element.kind)", identifier: element.style.id,
                                           frame: preview.renderedFrame(element), layers: EditorTree.layerCount(element), flags: flags.joined(separator: " ")))
            for child in element.children { visit(child, depth: depth + 1) }
        }
        visit(root, depth: 0)
        return rows
    }

    private func stopPreview() {
        if let preview {
            configuration.documentScope?.detach(preview.runtime)
            preview.runtime.stopSources()
            preview.runtime.cancelScheduledActions()
            preview.cancelPendingAwaits()
            preview.onEmit = nil
            preview.onUpdate = nil
        }
        canvas.preview = nil
        preview = nil
        compilation = nil
    }

    public func release() {
        pendingCompile?.cancel()
        pendingCompile = nil
        revision += 1
        unblock()
        stopPreview()
        error = nil
    }
}

extension LoomEditorView {
    static func recheckPreviewPanes() {
        for pane in LoomPreviewPane.livePanes.allObjects { pane.recheckConsent() }
    }
}
