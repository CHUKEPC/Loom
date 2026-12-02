import AppKit
import LoomBenchSupport
import LoomCompiler
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI
import UniformTypeIdentifiers

extension LoomEditorView {
    public func showTool(_ selected: LoomDemoTool) {
        guard config.demoTools != nil else { return }
        if tool != selected {
            tool = selected
            switch selected {
            case .state, .events, .tree, .journal, .profile, .bytecode, .diagnostics:
                selectBottomTab(selected.rawValue, revealPanel: false)
            default:
                selectBottomTab("tools", revealPanel: false)
                installToolControls(selected)
            }
        }
        refreshDemoTool()
        scheduleToolRefresh()
        syncChromeBars()
    }

    public var demoToolText: String {
        switch tool {
        case .state: return slots.map { $0.name }.joined(separator: "\n")
        case .events: return eventsView.string
        case .tree: return tree.rows.joined(separator: "\n")
        case .journal: return journalView.string
        case .profile: return profileView.string
        case .bytecode: return disassemblyText() ?? ""
        case .diagnostics:
            return diagnostics.isEmpty ? "No compiler diagnostics" : diagnostics.enumerated().map { index, failure in
                "\(index + 1). \(failure)\(quickFix(for: failure) == nil ? "" : "\n   Quick fix available")"
            }.joined(separator: "\n\n")
        case nil: return ""
        default: return toolPane.text
        }
    }

    func scheduleToolRefresh() {
        toolTimer?.invalidate()
        toolTimer = nil
        guard browserActive, window != nil,
              tool == .store || tool == .sources || tool == .tasks || tool == .accessibility else { return }
        let timer = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in self?.refreshDemoTool() }
        RunLoop.main.add(timer, forMode: .common)
        toolTimer = timer
    }

    private func installToolControls(_ selected: LoomDemoTool) {
        let pane = toolPane
        pane.prepare(selected)
        switch selected {
        case .properties:
            pane.addButton("Pick", checked: inspecting) { [weak self] in
                guard let self else { return }
                self.setInspecting(!self.inspecting)
            }
        case .presentation:
            pane.addMenu(["Display", "1×", "2×", "3×"], selected: rasterScale.map { Int($0) } ?? 0, description: "Raster scale") { [weak self] in
                self?.setDemoRasterScale($0 > 0 ? CGFloat($0) : nil)
            }
            pane.addMenu(["System locale", "English", "Deutsch", "العربية"], selected: localeIndex, description: "Locale") { [weak self] in
                self?.setDemoLocale($0)
            }
            pane.addButton("RTL", checked: rtl) { [weak self] in self?.toggleDemoDirection() }
            pane.addButton("Keys", checked: localizationOverlay) { [weak self] in
                guard let self else { return }
                self.localizationOverlay.toggle()
                self.updatePresentation()
            }
            pane.addButton("Bounds", checked: boundsOverlay) { [weak self] in
                guard let self else { return }
                self.setDemoBoundsOverlay(!self.boundsOverlay)
            }
            pane.addButton("Perf", checked: performanceOverlay) { [weak self] in
                guard let self else { return }
                self.setDemoPerformanceOverlay(!self.performanceOverlay)
            }
        case .store:
            let key = pane.addField("Key")
            let value = pane.addField("JSON value")
            pane.addButton("Set") { [weak self, weak key, weak value] in
                guard let self, let key = key?.stringValue, let value = value?.stringValue else { return }
                do { try self.writeDemoStore(key, json: value) }
                catch { self.toolPane.text = String(describing: error) }
            }
            pane.addButton("Delete") { [weak self, weak key] in
                guard let self, let key = key?.stringValue else { return }
                do { try self.writeDemoStore(key, json: nil) }
                catch { self.toolPane.text = String(describing: error) }
            }
        case .tasks:
            pane.addButton("Cancel timers") { [weak self] in self?.preview?.runtime.cancelScheduledActions(); self?.refreshDemoTool() }
            pane.addButton("Cancel awaits") { [weak self] in self?.preview?.cancelPendingAwaits(); self?.refreshDemoTool() }
        case .snapshots:
            pane.addButton("Capture") { [weak self] in self?.captureDemoSnapshot() }
            pane.addButton("Use as golden") { [weak self] in self?.setDemoGolden() }
            pane.addButton("Load golden…") { [weak self] in self?.openGolden() }
            pane.addButton("Compare") { [weak self] in self?.compareDemoSnapshot() }
            pane.addButton("Save PNG…") { [weak self] in
                guard let self, let snapshot = self.snapshot,
                      let png = NSBitmapImageRep(cgImage: snapshot).representation(using: .png, properties: [:]) else { return }
                self.export(png, name: "preview.png")
            }
        case .replay:
            pane.addButton("Record") { [weak self] in self?.startDemoRecording() }
            pane.addButton("Stop") { [weak self] in self?.stopDemoRecording() }
            pane.addButton("Replay") { [weak self] in self?.playDemoRecording() }
            pane.addButton("Export test…") { [weak self] in
                guard let self, let test = self.demoRecordedTest else { return }
                self.export(Data(test.utf8), name: "preview.test.loom")
            }
        case .agent:
            let menu = pane.addMenu(LoomAgentTools.specs.map(\.name), description: "Agent tool") { [weak self] index in
                guard let self, LoomAgentTools.specs.indices.contains(index) else { return }
                self.toolPane.text = Self.agentHelp(LoomAgentTools.specs[index])
            }
            let arguments = pane.addField("JSON arguments", value: "{}")
            pane.addButton("Use source") { [weak self, weak arguments] in
                guard let self, let data = try? JSONSerialization.data(withJSONObject: ["source": self.source]) else { return }
                arguments?.stringValue = String(decoding: data, as: UTF8.self)
            }
            pane.addButton("Run") { [weak self, weak menu, weak arguments] in
                guard let self, let name = menu?.titleOfSelectedItem, let arguments = arguments?.stringValue else { return }
                self.runDemoAgent(name, arguments: arguments)
            }
            pane.text = Self.agentHelp(LoomAgentTools.specs[0])
        default:
            break
        }
    }

    func refreshDemoTool() {
        guard let tool else { return }
        if tool == .bytecode {
            refreshBytecodeView()
            return
        }
        if tool == .diagnostics {
            refreshDiagnosticsView()
            return
        }
        let view = preview
        let content: String
        switch tool {
        case .properties:
            if let view, let selected = tree.selected, selected.parent != nil || selected === view.runtime.root {
                let frame = view.absoluteFrame(selected)
                let style = selected.style
                let redactor = view.runtime.redactor()
                let layout = String(format: "%.1f, %.1f · %.1f × %.1f", frame.minX, frame.minY, frame.width, frame.height)
                let text = style.secure ? LoomRuntime.redacted : redactor.text(style.text)
                content = [
                    tree.label(selected) + "  ·  node #\(selected.node)",
                    "frame         " + layout,
                    "text          " + String(text.prefix(300)),
                    "visibility    " + (style.hidden ? "hidden" : selected.rendered ? "rendered" : "culled"),
                    "opacity       \(style.opacity)    disabled \(style.disabled)",
                    "layers        \(EditorTree.layerCount(selected))",
                    "AX label      " + redactor.text(style.accessibilityLabel),
                ].joined(separator: "\n")
            } else {
                content = "No element selected — toggle Inspect or ⌥-click any element in the preview."
            }
        case .presentation:
            let scale = rasterScale.map { "\(Int($0))×" } ?? "display"
            content = "Locale  \(context.locale?.identifier ?? "system")   ·   Direction  \(rtl ? "RTL" : "LTR")   ·   Raster  \(scale)\n"
                + "Localization keys  \(localizationOverlay ? "on" : "off")   ·   Bounds  \(boundsOverlay ? "on" : "off")   ·   Performance  \(performanceOverlay ? "on" : "off")"
        case .accessibility:
            content = view.map(Self.accessibilityTree) ?? "Preview is compiling"
        case .store:
            if let store = config.demoTools?.store {
                let entries = store.read()
                content = entries.isEmpty ? "No stored keys" : entries.keys.sorted().prefix(200).map { "\($0)  =  \(String(entries[$0]!.literal.prefix(280)))" }.joined(separator: "\n")
            } else {
                content = "This host has no Demo store"
            }
        case .sources:
            guard let view else { return }
            let sources = view.runtime.developerSources()
            content = sources.isEmpty ? "No source subscriptions in this document" : sources.map { source in
                let signature = config.context.libraries.function(source.name)?.signature ?? source.name
                let limit = sourceLimit(source.name, arguments: source.arguments)
                let args = source.arguments.map { String($0.literal.prefix(90)) }.joined(separator: ", ")
                let value = String(source.value.literal.prefix(400))
                return "\(signature) → \(source.slot)  [\(source.connected ? "connected" : "inactive")]\n  \(limit)\n  args (\(args)) · last \(value)"
            }.joined(separator: "\n\n")
        case .tasks:
            guard let runtime = view?.runtime else { return }
            let awaits = runtime.developerAwaits
            let timers = runtime.developerTimers
            var rows = ["\(timers.count) scheduled timers · \(awaits.count) pending awaits"]
            for timer in timers {
                let kind = timer.kind.map { String(describing: $0) } ?? "scheduled"
                rows.append("timer  \(kind)  \(timer.key ?? "")  \(timer.id)")
            }
            for task in awaits {
                let policy = task.exclusive ? "exclusive" : "shared"
                let timeout = task.timed ? "with timeout" : ""
                rows.append("await #\(task.id)  \(policy)  \(timeout)")
            }
            content = rows.joined(separator: "\n")
        case .snapshots:
            content = snapshotStatus.isEmpty ? "No snapshot captured" : snapshotStatus
        case .replay:
            content = (replay.recording ? "Recording  ·  " : "") + "\(replay.steps.count) steps\n" + replay.steps.map(\.code).joined(separator: "\n")
        default:
            return
        }
        toolPane.text = content
    }

    private func sourceLimit(_ name: String, arguments: [Value]) -> String {
        if let advertised = config.demoTools?.sourceLimits?(name) { return advertised }
        if name == "time.tick" || name == "time.now" {
            let interval = arguments.first?.asDouble ?? 1000
            return String(format: "Effective interval %.0f ms · 33 ms floor", max(33, interval))
        }
        if name == "time.frame" { return "Maximum \(arguments.first?.text ?? "display") fps (0 uses display rate)" }
        return "Rate limit is defined by the host"
    }

    private static func accessibilityTree(_ preview: LoomView) -> String {
        var rows: [String] = []
        let redactor = preview.runtime.redactor()
        var seen = Set<ObjectIdentifier>()
        func visit(_ nodes: [Any], depth: Int) {
            guard depth < 12 else { return }
            for case let element as DemoAccessibilityNode in nodes {
                guard rows.count < 250 else { return }
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                let role = element.accessibilityRole()?.rawValue ?? "AXUnknown"
                let label = redactor.text(element.accessibilityLabel() ?? "")
                let value = element.accessibilityValue().map { redactor.text(String(describing: $0)) } ?? ""
                let frame = element.accessibilityFrame()
                let help = redactor.text(element.accessibilityHelp() ?? "")
                let description = String(format: "%.0f,%.0f %.0f×%.0f", frame.minX, frame.minY, frame.width, frame.height)
                rows.append(String(repeating: "  ", count: depth) + "\(role)  \(label)  \(value)  [\(description)]" + (help.isEmpty ? "" : "  " + help))
                visit(element.accessibilityChildren() ?? [], depth: depth + 1)
            }
        }
        visit(preview.accessibilityChildren() ?? [], depth: 0)
        return rows.isEmpty ? "No accessible elements" : rows.joined(separator: "\n")
    }

    public func setDemoRasterScale(_ scale: CGFloat?) {
        rasterScale = scale.flatMap { $0.isFinite ? min(3, max(1, $0)) : nil }
        preview?.setDeveloperRasterScale(rasterScale)
        refreshDemoTool()
        syncChromeBars()
    }

    public func setDemoLocale(_ index: Int) {
        guard locales.indices.contains(index) else { return }
        localeIndex = index
        updatePresentation()
        syncChromeBars()
    }

    public func toggleDemoDirection() {
        rtl.toggle()
        preview?.userInterfaceLayoutDirection = rtl ? .rightToLeft : .leftToRight
        preview?.runtime.set("loomDemoRTL", .bool(rtl))
        updatePresentation()
        syncChromeBars()
    }

    public func setDemoLocalizationKeys(_ enabled: Bool) {
        localizationOverlay = enabled
        updatePresentation()
        syncChromeBars()
    }

    private func updatePresentation() {
        let locale = locales[localeIndex].map(Locale.init(identifier:)) ?? config.context.locale
        let localized = config.demoTools?.localized
        let fallback = config.context.localize
        context.locale = locale
        context.localize = { [localizationOverlay] key in
            if localizationOverlay { return "⟦" + key + "⟧" }
            if let locale, let value = localized?(key, locale) { return value }
            return fallback(key)
        }
        context.format = !localizationOverlay && localeIndex == 0 ? config.context.format : nil
        if editedScenario != nil { rebuildScenario() }
        else { preview?.update(context: context) }
        refreshDemoTool()
    }

    public func setDemoBoundsOverlay(_ enabled: Bool) {
        boundsOverlay = enabled
        refreshOutlines()
        refreshDemoTool()
        syncChromeBars()
    }

    public func setDemoPerformanceOverlay(_ enabled: Bool) {
        performanceOverlay = enabled
        watchPerformanceFrames()
        if enabled { measureFrame() }
        refreshPerformanceOverlay()
        refreshDemoTool()
        syncChromeBars()
    }

    func watchPerformanceFrames() {
        stopPerformanceClock?()
        stopPerformanceClock = nil
        displayFrameMs = nil
        lastPerformanceRefresh = 0
        guard performanceOverlay, browserActive, let preview else { return }
        stopPerformanceClock = preview.loomFrames(maxFps: 0) { [weak self] elapsed in
            guard let self, elapsed > 0 else { return }
            let now = CACurrentMediaTime()
            guard now - self.lastPerformanceRefresh >= 0.25 else { return }
            self.lastPerformanceRefresh = now
            self.displayFrameMs = elapsed * 1000
            self.refreshPerformanceOverlay()
        }
    }

    private func measureFrame() {
        let start = LoomBenchCounters.counters()?.instructions
        preview?.renderDeveloperFrame()
        let end = LoomBenchCounters.counters()?.instructions
        sampledInstructions = start.flatMap { first in end.map { $0 - first } }
    }

    func refreshPerformanceOverlay() {
        performanceLabel.isHidden = !performanceOverlay
        guard performanceOverlay, let metrics = preview?.metrics else { return }
        let instructions = sampledInstructions.map { String(format: "%.2f M", Double($0) / 1_000_000) } ?? "—"
        let frame = displayFrameMs.map { String(format: "%.1f ms frame · ", $0) } ?? ""
        performanceLabel.stringValue = String(format: " %@%.2f ms update · %@ insn/sample · %d layers ",
            frame, metrics.lastFlush + metrics.lastLayout + metrics.lastRender, instructions, metrics.liveLayers)
        canvas.needsLayout = true
    }

    public func writeDemoStore(_ key: String, json: String?) throws {
        guard !key.isEmpty, let store = config.demoTools?.store else { throw LoomToolError("A key and a connected Demo store are required") }
        try store.write(key, json.map(DemoArtifacts.value))
        refreshDemoTool()
    }

    func updateDiagnostics(_ values: [LoomCompilation.Failure], isError: Bool = false) {
        diagnostics = values
        let currentText = source
        diagnosticSource = currentText
        diagnosticIndex = 0
        let quickFixAvailability = syncDiagnosticMarks(in: currentText, isError: isError)
        refreshDiagnosticsView(quickFixAvailability: quickFixAvailability)
    }

    func jumpToDiagnostic() {
        guard diagnosticSource == source, diagnostics.indices.contains(diagnosticIndex) else { return }
        let diagnostic = diagnostics[diagnosticIndex]
        guard diagnostic.line > 0 else { return }
        let range = LoomSyntax.range(source, line: diagnostic.line, column: diagnostic.column)
        window?.makeFirstResponder(codeView)
        codeView.setSelectedRange(range)
        codeView.scrollRangeToVisible(range)
        codeView.showFindIndicator(for: range)
    }

    @discardableResult
    public func applyDemoQuickFix() -> Bool {
        guard diagnostics.indices.contains(diagnosticIndex), let (range, text) = quickFix(for: diagnostics[diagnosticIndex]) else {
            toolPane.text += "\n\nNo quick fix for the selected diagnostic."
            return false
        }
        codeView.insertText(text, replacementRange: range)
        return true
    }

    func quickFix(for failure: LoomCompilation.Failure) -> (NSRange, String)? {
        guard failure.line > 0 else { return nil }
        let currentText = source
        guard diagnosticSource == currentText else { return nil }
        return quickFix(for: failure, in: currentText as NSString,
                        location: LoomSyntax.range(currentText, line: failure.line, column: failure.column).location)
    }

    func quickFix(for failure: LoomCompilation.Failure, in text: NSString, location findLocation: @autoclosure () -> Int) -> (NSRange, String)? {
        let replacement: (String, String)
        if failure.message.hasPrefix("padding after a fixed .frame") {
            replacement = ("padding", "margin")
        } else if failure.message.hasPrefix("unknown view ") || failure.message.hasPrefix("unknown modifier .") {
            let isView = failure.message.hasPrefix("unknown view ")
            let typed = String(failure.message.dropFirst(isView ? "unknown view ".count : "unknown modifier .".count))
            let choices = isView ? LoomSyntax.views : LoomSyntax.modifiers + Array(PropKey.aliases.keys) + ["margin"]
            let matches = Set(choices.filter { Self.oneCharacterEdit(typed, $0) })
            guard matches.count == 1, let match = matches.first else { return nil }
            replacement = (typed, match)
        } else {
            return nil
        }
        let location = findLocation()
        let offset = location < text.length && text.character(at: location) == 46 ? location + 1 : location
        let range = NSRange(location: offset, length: replacement.0.utf16.count)
        guard NSMaxRange(range) <= text.length, text.substring(with: range) == replacement.0 else { return nil }
        return (range, replacement.1)
    }

    private static func oneCharacterEdit(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs), b = Array(rhs)
        if a.count == b.count { return zip(a, b).filter { $0 != $1 }.count == 1 }
        guard abs(a.count - b.count) == 1 else { return false }
        let longer = a.count > b.count ? a : b
        let shorter = a.count > b.count ? b : a
        let mismatch = zip(longer, shorter).prefix { $0 == $1 }.count
        return longer.dropFirst(mismatch + 1).elementsEqual(shorter.dropFirst(mismatch))
    }

    public func captureDemoSnapshot() {
        if let view = preview {
            let scale = rasterScale ?? window?.backingScaleFactor ?? 2
            snapshot = view.snapshotImage(scale: scale)
        }
        snapshotStatus = snapshot.map { "Captured \($0.width)×\($0.height) pixels" } ?? "Snapshot failed"
        refreshDemoTool()
    }

    public func setDemoGolden() {
        guard let snapshot else { return }
        goldenLoad?.cancel()
        goldenLoad = nil
        golden = snapshot
        snapshotStatus = "Current capture is the golden"
        refreshDemoTool()
    }

    public func compareDemoSnapshot() {
        if let snapshot, let golden {
            do { snapshotStatus = try DemoArtifacts.compare(snapshot, golden: golden).text }
            catch { snapshotStatus = String(describing: error) }
        } else {
            snapshotStatus = "Capture a preview and choose a golden first"
        }
        refreshDemoTool()
    }

    func export(_ data: Data, name: String) {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do { try data.write(to: url, options: .atomic) }
            catch { self?.toolPane.text = String(describing: error) }
        }
    }

    private func openGolden() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        if #available(macOS 11.0, *) {
            panel.allowedContentTypes = [.png]
        } else {
            panel.allowedFileTypes = ["png"]
        }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.goldenLoad?.cancel()
            self.goldenLoad = nil
            let finish: (CGImage?, Bool) -> Void = { [weak self] image, pending in
                guard let self, !pending else { return }
                if let image { self.golden = image }
                self.snapshotStatus = image == nil ? "Unable to decode PNG" : "Loaded golden"
                self.refreshDemoTool()
            }
            if let decode = Self.decodeExternalImage {
                self.snapshotStatus = "Loading golden"
                self.refreshDemoTool()
                self.goldenLoad = decode(url, finish)
            } else {
                let data = try? LoomToolJSON.readBytes(url, limit: 64 << 20)
                let image = data.flatMap { NSBitmapImageRep(data: $0)?.cgImage }
                finish(image, false)
            }
        }
    }

    public func startDemoRecording() {
        guard let preview else { return }
        replay.onChange = { [weak self] in self?.refreshDemoTool() }
        replay.start(preview)
    }

    public func stopDemoRecording() { replay.stop() }

    public func playDemoRecording() {
        guard let preview else { return }
        do {
            try replay.play(preview)
            refreshDemoTool()
            toolPane.text = "Replay finished\n" + toolPane.text
        } catch {
            toolPane.text = String(describing: error)
        }
    }

    public var demoRecordedTest: String? { replay.test }

    public func tapDemoElement(_ id: String) {
        if let preview, let element = preview.element(id: id), preview.automationTap(element) {
            replay.append(.tap(id))
            preview.updateNow()
        }
    }

    private static func agentHelp(_ spec: LoomToolSpec) -> String {
        spec.description + "\n\n" + spec.parameters.map { name, type, description in
            "\(name)  \(type)\(spec.required.contains(name) ? " (required)" : "")\n  \(description)"
        }.joined(separator: "\n")
    }

    public func runDemoAgent(_ name: String, arguments: String) {
        guard let agent = config.demoTools?.agent?() else {
            toolPane.text = "This host has no agent tool connection"
            return
        }
        guard let args = LoomJSON.decodeUTF8(Data(arguments.utf8), maxBytes: 1 << 20, maxNodes: 32_768)?.json as? [String: Any] else {
            toolPane.text = "Arguments must be a JSON object"
            return
        }
        let result = agent.call(name, args)
        let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        toolPane.text = data.map { String(decoding: $0, as: UTF8.self) } ?? "No response"
    }
}

private protocol DemoAccessibilityNode: AnyObject {
    func accessibilityRole() -> NSAccessibility.Role?
    func accessibilityLabel() -> String?
    func accessibilityValue() -> Any?
    func accessibilityHelp() -> String?
    func accessibilityFrame() -> NSRect
    func accessibilityChildren() -> [Any]?
}

extension NSView: DemoAccessibilityNode {}
extension NSAccessibilityElement: DemoAccessibilityNode {}
