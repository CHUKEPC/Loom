import AppKit
import CoreText
import LoomCore

extension TextBox {
    func lineFrame(_ i: Int) -> CGRect {
        let line = lines[i]
        let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
        return CGRect(x: origins[i].x, y: origins[i].y, width: ceil(w), height: lineHeight)
    }

    func lineRange(_ i: Int) -> NSRange {
        let r = CTLineGetStringRange(lines[i])
        return NSRange(location: r.location, length: r.length)
    }

    func findIndex(_ location: CGPoint) -> Int {
        guard !lines.isEmpty else { return -1 }
        if location.y == .greatestFiniteMagnitude { return lines.count - 1 }
        if location.y == 0 { return 0 }
        var closest = 0
        var closestDistance = CGFloat.greatestFiniteMagnitude
        let point = CGPoint(x: location.x, y: location.y + 5)
        for i in 0..<lines.count {
            let rect = lineFrame(i)
            let p = CGPoint(x: point.x, y: point.y + rect.height / 2)
            if rect.contains(p) { return i }
            let d = abs(p.y - rect.midY)
            if d < closestDistance {
                closestDistance = d
                closest = i
            }
        }
        return closest
    }

    func isOutsideText(_ point: CGPoint, line i: Int, nativeParagraph: Bool = false) -> Bool {
        point.x > origins[i].x + lineFrame(i).width || isBeforeNativeParagraphLeadingEdge(point, line: i, enabled: nativeParagraph)
    }

    private func isBeforeNativeParagraphLeadingEdge(_ point: CGPoint, line: Int, enabled: Bool) -> Bool {
        enabled && point.x < floor(origins[line].x) && (hostDecoration?.selectionGeometry?.constrainsLeadingEdge(line) ?? (key.align != .center))
    }

    func findCharacterIndex(_ point: CGPoint, nativeParagraph: Bool = false) -> Int {
        let i = findIndex(point)
        guard i != -1 else { return -1 }
        let line = lines[i]
        let x = point.x - origins[i].x
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        guard width > x, !isBeforeNativeParagraphLeadingEdge(point, line: i, enabled: nativeParagraph) else { return -1 }
        let index = CTLineGetStringIndexForPosition(line, CGPoint(x: x, y: 0))
        return index == string.length ? index - 1 : index
    }

    func nativeParagraphLink(at point: CGPoint) -> (target: String, frame: CGRect)? {
        guard !links.isEmpty else { return nil }
        let i = findIndex(point)
        guard i >= 0, string.length > 0 else { return nil }
        let line = lines[i]
        let origin = origins[i]
        let x = point.x - origin.x
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        guard x >= 0, x < width else { return nil }
        let index = min(max(0, CTLineGetStringIndexForPosition(line, CGPoint(x: x, y: point.y))), string.length - 1)
        guard let link = links.first(where: { NSLocationInRange(index, $0.range) }) else { return nil }
        let start = CTLineGetOffsetForStringIndex(line, link.range.location, nil)
        let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(link.range), nil)
        return (link.target, CGRect(x: start + origin.x, y: origin.y, width: end - start, height: ceil(ascent + ceil(descent) + leading)))
    }

    func selectedRange(start: CGPoint, current: CGPoint, byWord: Bool) -> NSRange {
        var selected = NSRange(location: NSNotFound, length: 0)
        guard !lines.isEmpty else { return selected }
        let startLine = findIndex(start)
        let currentLine = findIndex(current)
        let dif = abs(startLine - currentLine)
        let reversed = currentLine < startLine
        var i = startLine
        while reversed ? i >= currentLine : i <= currentLine {
            let line = lines[i]
            let r = lineRange(i)
            let dx = hostDecoration?.selectionGeometry?.dragX(i) ?? origins[i].x
            var startIndex = CTLineGetStringIndexForPosition(line, CGPoint(x: start.x - dx, y: start.y))
            var endIndex = CTLineGetStringIndexForPosition(line, CGPoint(x: current.x - dx, y: current.y))
            if dif > 0 {
                if i != currentLine { endIndex = r.location + r.length }
                if i != startLine { startIndex = r.location }
                if reversed {
                    if i == startLine {
                        endIndex = startIndex
                        startIndex = r.location
                    }
                    if i == currentLine {
                        startIndex = endIndex
                        endIndex = r.location + r.length
                    }
                }
            }
            if startIndex > endIndex { swap(&startIndex, &endIndex) }
            if endIndex - startIndex > 0 && (selected.location == NSNotFound || selected.location > startIndex) {
                selected.location = startIndex
            }
            selected.length += endIndex - startIndex
            i += reversed ? -1 : 1
        }
        if selected.location != NSNotFound, selected.length > 0 {
            let lo = map(selected.location, byWord: byWord, forward: false)
            let hi = map(selected.location + selected.length, byWord: byWord, forward: true)
            selected = NSRange(location: lo, length: hi - lo)
        }
        return selected
    }

    private func map(_ index: Int, byWord: Bool, forward: Bool) -> Int {
        guard byWord, string.length > 0 else { return index }
        let r = NSAttributedString(string: string as String).doubleClick(at: min(max(0, index), string.length - 1))
        return forward ? r.location + r.length : r.location
    }

    func wordRange(at point: CGPoint, nativeParagraph: Bool = false) -> NSRange? {
        let startIndex = findCharacterIndex(point, nativeParagraph: nativeParagraph)
        guard startIndex != -1, startIndex < string.length else { return nil }
        if let link = links.first(where: { NSLocationInRange(startIndex, $0.range) }) { return link.range }
        func valid(_ c: String) -> Bool {
            let tidy = c.trimmingCharacters(in: .alphanumerics)
            return tidy == "" || tidy == "_" || tidy == "\u{FFFD}"
        }
        var prev = startIndex
        var next = startIndex
        var range = NSRange(location: startIndex, length: 1)
        let char = string.substring(with: range)
        if char == "" { return nil }
        while valid(char) {
            var prevValid = valid(string.substring(with: NSRange(location: prev, length: 1)))
            var nextValid = valid(string.substring(with: NSRange(location: next, length: 1)))
            if prevValid && prev > 0 { prev -= 1 }
            if nextValid && next < string.length - 1 { next += 1 }
            range.location = prevValid ? prev : prev + 1
            range.length = next - range.location
            if prev == 0 { prevValid = false }
            if next == string.length - 1 {
                nextValid = false
                if valid(string.substring(with: NSRange(location: next, length: 1))) { range.length += 1 }
            }
            if !prevValid && !nextValid { break }
            if prev == 0 && !nextValid { break }
        }
        return NSRange(location: max(range.location, 0), length: min(max(range.length, 0), string.length))
    }

    func paragraphRange(at point: CGPoint, nativeParagraph: Bool = false) -> NSRange? {
        let startIndex = findCharacterIndex(point, nativeParagraph: nativeParagraph)
        guard startIndex != -1, string.length > 0 else { return nil }
        var first = startIndex
        var last = startIndex
        var firstFound = false
        var lastFound = false
        while (first > 0 && !firstFound) || (last < string.length - 1 && !lastFound) {
            firstFound = string.substring(with: NSRange(location: first, length: 1)) == "\n"
            lastFound = string.substring(with: NSRange(location: last, length: 1)) == "\n"
            if first > 0, !firstFound { first -= 1 }
            if last < string.length - 1, !lastFound { last += 1 }
        }
        if lastFound { last = max(min(last, string.length - 1) - 1, 0) }
        if firstFound { first = min(first + 1, string.length - 1) }
        let location = max(0, min(first, string.length))
        let length = max(0, min(last + 1 - first, string.length - location))
        return NSRange(location: location, length: length)
    }

    func selectionRects(_ selection: NSRange) -> [CGRect] {
        guard selection.location != NSNotFound, !lines.isEmpty else { return [] }
        var rest = selection
        var rects: [CGRect] = []
        for i in 0..<lines.count {
            let line = lines[i]
            let r = lineRange(i)
            guard NSIntersectionRange(r, rest).length > 0 else { continue }
            let begin = rest.location
            let length = min(r.location + r.length - begin, rest.length)
            rest.length -= length
            rest.location += length
            let end = min(begin + length, r.location + r.length)
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let startOffset = CTLineGetOffsetForStringIndex(line, begin, nil)
            var endOffset = CTLineGetOffsetForStringIndex(line, end, nil)
            if begin < end {
                var index = end - 1
                while endOffset == 0 && index > 0 {
                    endOffset = CTLineGetOffsetForStringIndex(line, index, nil)
                    index -= 1
                }
            }
            var rect = lineFrame(i)
            rect.size.width = endOffset - startOffset
            rect.origin.x = origins[i].x + startOffset
            rect.origin.y = rect.minY - rect.height + rect.height * 0.12
            rect.size.height += ceil(descent - leading)
            if let selectionX = hostDecoration?.selectionGeometry?.paintX {
                rect.origin.x = selectionX(i, rect.origin)
            }
            rects.append(rect)
        }
        return rects
    }
}

final class LoomTextSelection {
    weak var element: Element?
    var range = NSRange(location: NSNotFound, length: 0)
    weak var anchorElement: Element?
    var anchor: CGPoint?
    var downLocation: CGPoint?
    var observers: [NSObjectProtocol] = []

    var hasSelection: Bool { element != nil && range.location != NSNotFound }

    deinit {
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }
}

extension LoomView {
    func textBox(_ e: Element) -> TextBox? {
        guard e.kind == .text, !e.style.hidden else { return nil }
        return e.textLayout as? TextBox
    }

    func textPoint(_ e: Element, _ box: TextBox, root p: CGPoint) -> CGPoint {
        let local = drawnPoint(p, in: e) ?? CGPoint(x: -CGFloat.greatestFiniteMagnitude, y: -CGFloat.greatestFiniteMagnitude)
        let inset = e.style.padding
        let content = CGRect(x: inset.leading, y: inset.top, width: e.frame.width - inset.horizontal, height: e.frame.height - inset.vertical)
        let dx: CGFloat
        switch e.style.textAlign {
        case .center: dx = ((content.width - box.size.width) / 2).rounded()
        case .end: dx = content.width - box.size.width
        default: dx = 0
        }
        let dy = max(0, ((content.height - box.size.height) / 2).rounded())
        return CGPoint(x: local.x - content.minX - max(0, dx), y: local.y - content.minY - dy)
    }

    func selectableText(at p: CGPoint) -> (Element, TextBox, CGPoint)? {
        guard let (e, _) = hitTextInteraction(at: p, matching: { $0.kind == .text && $0.style.selectable }), let box = textBox(e) else { return nil }
        let local = textPoint(e, box, root: p)
        guard local.x >= 0, local.y >= 0, local.x <= box.size.width, local.y <= box.size.height else { return nil }
        return (e, box, local)
    }

    public var selectedTextRange: NSRange? {
        guard textSelection.hasSelection, textSelection.range.length > 0 else { return nil }
        return textSelection.range
    }

    public var selectedText: String? {
        guard let range = selectedTextRange, let element = textSelection.element, let box = textBox(element),
              range.upperBound <= box.string.length else { return nil }
        return box.string.substring(with: range)
    }

    func selectionColor(for element: Element) -> CGColor {
        if window?.isKeyWindow == false { return NSColor.lightGray.cgColor }
        return textSelectionColor?(element) ?? theme.colorOrNil(.token("selection")) ?? theme.color(.token("accent"), default: "accent").copy(alpha: 0.3) ?? NSColor.selectedTextBackgroundColor.cgColor
    }

    public func setTextSelection(_ e: Element?, _ range: NSRange) {
        let previous = textSelection.element
        textSelection.element = range.location == NSNotFound ? nil : e
        textSelection.range = textSelection.element == nil ? NSRange(location: NSNotFound, length: 0) : range
        renderer.selectionHolder = textSelection.element
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let previous = previous, previous !== textSelection.element {
            (previous.renderObject as? TextLayer)?.selection = nil
        }
        if let e = textSelection.element {
            (e.renderObject as? TextLayer)?.selection = (textSelection.range, selectionColor(for: e))
        }
    }

    func preservesSelection(on target: Element) -> Bool {
        guard let preserve = preservesTextSelectionOnPress, let element = textSelection.element,
              hasTextSelection(in: element) else { return false }
        return preserve(element, target)
    }

    public func hasTextSelection(in element: Element) -> Bool {
        textSelection.element === element && textSelection.hasSelection && textSelection.range.length > 0
    }

    public func clearTextSelection(in element: Element) {
        guard textSelection.element === element || textSelection.anchorElement === element else { return }
        clearTextSelection()
    }

    public func clearTextSelection() {
        textSelection.anchor = nil
        textSelection.anchorElement = nil
        guard textSelection.element != nil else { return }
        setTextSelection(nil, NSRange(location: NSNotFound, length: 0))
    }

    func refreshSelectionColor() {
        guard let e = textSelection.element else { return }
        (e.renderObject as? TextLayer)?.selection = (textSelection.range, selectionColor(for: e))
    }

    func observeKeyWindow(_ window: NSWindow?) {
        for o in textSelection.observers { NotificationCenter.default.removeObserver(o) }
        textSelection.observers = []
        guard let window = window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            textSelection.observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.refreshSelectionColor()
                self?.refreshSpoilerPlayback()
                self?.syncInactivePause()
                self?.syncWindowMaterials()
            })
        }
        for (name, object) in [(NSWindow.didBecomeMainNotification, window as AnyObject?), (NSWindow.didResignMainNotification, window as AnyObject?), (NSApplication.didBecomeActiveNotification, nil), (NSApplication.didResignActiveNotification, nil)] {
            textSelection.observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                self?.syncWindowMaterials()
            })
        }
        if LoomView.nativeEmojiPlayback {
            textSelection.observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                self?.refreshInlinePlayback()
            })
        }
        refreshSpoilerPlayback()
        syncInactivePause()
        syncWindowMaterials()
    }

    func selectionMouseDown(_ event: NSEvent, _ p: CGPoint) -> Bool {
        let shift = event.modifierFlags.contains(.shift)
        if !shift { clearTextSelection() }
        guard let (e, box, local) = selectableText(at: p),
              !usesNativeParagraphTextInteraction || !e.style.disabled else { return false }
        let line = box.findIndex(local)
        guard line != -1, !box.isOutsideText(local, line: line, nativeParagraph: usesNativeParagraphTextInteraction) else { return false }
        if !usesNativeParagraphTextInteraction || !shift { window?.makeFirstResponder(self) }
        if shift { return true }
        textSelection.anchorElement = e
        textSelection.anchor = local
        textSelection.downLocation = event.locationInWindow
        return true
    }

    func selectionMouseDragged(_ event: NSEvent) -> Bool {
        guard let e = textSelection.anchorElement, let anchor = textSelection.anchor, let box = textBox(e) else { return false }
        if let down = textSelection.downLocation {
            let old = (ceil(down.x), ceil(down.y))
            let new = (ceil(event.locationInWindow.x), round(event.locationInWindow.y))
            if abs(old.0 - new.0) <= 1 && abs(old.1 - new.1) <= 1 { return true }
        }
        let current = textPoint(e, box, root: convert(event.locationInWindow, from: nil))
        if event.clickCount == 2, e.style.selectWhole {
            setTextSelection(e, NSRange(location: 0, length: box.string.length))
            return true
        }
        setTextSelection(e, box.selectedRange(start: anchor, current: current, byWord: event.clickCount == 2))
        return true
    }

    func selectionMouseUp(_ event: NSEvent) -> Bool {
        let p = convert(event.locationInWindow, from: nil)
        let anchored = textSelection.anchorElement
        textSelection.anchor = nil
        textSelection.anchorElement = nil
        textSelection.downLocation = nil
        if event.clickCount >= 2,
           let e = anchored ?? (usesNativeParagraphTextInteraction ? selectableText(at: p)?.0 : nil),
           let box = textBox(e) {
            let local = textPoint(e, box, root: p)
            let range = event.clickCount == 3 ? box.paragraphRange(at: local, nativeParagraph: usesNativeParagraphTextInteraction) :
                (e.style.selectWhole ? NSRange(location: 0, length: box.string.length) : box.wordRange(at: local, nativeParagraph: usesNativeParagraphTextInteraction))
            if let range = range { setTextSelection(e, range) }
            return true
        }
        if event.clickCount == 1, event.modifierFlags.contains(.shift), textSelection.hasSelection, let e = textSelection.element, let box = textBox(e) {
            if anchored == nil, isTextInteractionOccluded(at: p, matching: { $0 === e }) {
                return false
            }
            var range = textSelection.range
            let index = box.findCharacterIndex(textPoint(e, box, root: p), nativeParagraph: usesNativeParagraphTextInteraction)
            if index >= 0, index < range.location {
                range.length += range.location - index
                range.location = index
            } else if index > range.location + range.length {
                range.length = index - range.location
            }
            setTextSelection(e, range)
            return true
        }
        return textSelection.hasSelection || anchored != nil
    }

    func refreshSpoilerPlayback() {
        renderer.dustFrozen = !(window.map { $0.isKeyWindow || !$0.canBecomeKey } ?? false)
        refreshInlinePlayback()
    }

    func refreshInlinePlayback() {
        inlinePlaybackRuns &+= 1
        if renderer.tracksHostedGlass { refreshHostedGlass() }
        guard renderer.hasPlayableMedia else { return }
        guard let window, !isHiddenOrHasHiddenAncestor, let layer else {
            stopInlinePlayback()
            return
        }
        let playbackWindow = LoomView.nativeEmojiPlayback
            ? (window.isKeyWindow || !window.canBecomeKey) && (LoomFrameClock.assumeVisible || window.occlusionState.contains(.visible))
            : window.isKeyWindow
        guard playbackWindow || renderer.viewportPlaybackHosts.count > 0 else {
            stopInlinePlayback()
            return
        }
        let visible = visibleRect
        let attachedViewport = visible.isEmpty ? nil : layer.convert(visible, to: content)
        let scrolling = pacesHostedStartsWhileScrolling && renderer.hostedStartClock() - lastHostedScrollAt < LoomView.hostedStartHold
        let outrunsStarts = scrolling && hostedScrollSpeed * (LoomView.hostedStartDwell + LoomView.hostedStartLead) > max(visible.width, visible.height)
        renderer.hostedStartDwell = scrolling ? LoomView.hostedStartDwell : 0
        renderer.hostedScrollVelocity = scrolling ? hostedScrollVelocity : .zero
        renderer.hostedStartBudget = outrunsStarts ? 0 : scrolling ? LoomView.hostedStartsPerScrollPass : Int.max
        renderer.heldHostedStarts = false
        if !renderer.nativePlayback.isEmpty { updateNativePlayback(visible: playbackWindow ? visible : nil) }
        renderer.updateInlinePlayback(visible: playbackWindow ? attachedViewport : nil, attachedViewport: attachedViewport)
        if renderer.heldHostedStarts, !hostedStartRetryScheduled {
            hostedStartRetryScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + LoomView.hostedStartDwell + 0.02) { [weak self] in
                guard let self else { return }
                self.hostedStartRetryScheduled = false
                self.refreshInlinePlayback()
            }
        }
    }

    private func stopInlinePlayback() {
        if !renderer.nativePlayback.isEmpty { updateNativePlayback(visible: nil) }
        renderer.updateInlinePlayback(visible: nil)
    }

    func updateNativePlayback(visible: CGRect?) {
        let dwell = visible == nil ? 0 : renderer.hostedStartDwell
        let now = dwell > 0 ? renderer.hostedStartClock() : 0
        var budget = renderer.hostedStartBudget
        for (id, slot) in renderer.nativePlayback {
            guard let control = slot.control else {
                renderer.nativePlayback[id] = nil
                continue
            }
            var playable = false
            var leaves = false
            if let visible {
                let view = control.view
                if view.window != nil, !view.isHidden, view.superview != nil {
                    let rect = view.convert(view.bounds, to: self)
                    let area = slot.playing && dwell == 0 ? visible.insetBy(dx: -visible.width * 0.5, dy: -max(200, visible.height * 0.5)) : visible
                    playable = rect.intersects(area)
                    if playable, dwell > 0, !slot.playing { leaves = renderer.leavesBeforeFirstFrame(rect, visible: visible) }
                }
            }
            if !playable { slot.visibleSince = 0 }
            guard playable != slot.playing else { continue }
            if playable && budget < Int.max {
                if slot.visibleSince == 0 { slot.visibleSince = now }
                guard now - slot.visibleSince >= dwell, budget > 0, !leaves else {
                    renderer.heldHostedStarts = true
                    continue
                }
                budget -= 1
            }
            slot.playing = playable
            control.setPlayable(playable)
        }
        renderer.hostedStartBudget = budget
    }

    func noteHostedScroll(_ offset: CGPoint) {
        guard offset != hostedScrollOffset else { return }
        let now = renderer.hostedStartClock()
        let elapsed = now - lastHostedScrollAt
        if let previous = hostedScrollOffset, elapsed < LoomView.hostedStartHold {
            let interval = max(CGFloat(elapsed), 0.004)
            let velocity = CGPoint(x: (offset.x - previous.x) / interval, y: (offset.y - previous.y) / interval)
            hostedScrollVelocity = CGPoint(x: (hostedScrollVelocity.x + velocity.x) / 2, y: (hostedScrollVelocity.y + velocity.y) / 2)
            hostedScrollSpeed = hypot(hostedScrollVelocity.x, hostedScrollVelocity.y)
        } else {
            hostedScrollVelocity = .zero
            hostedScrollSpeed = 0
        }
        hostedScrollOffset = offset
        lastHostedScrollAt = now
    }

    static let hostedStartHold: CFTimeInterval = 0.15
    static let hostedStartLead: CFTimeInterval = 0.2
    static let hostedStartDwell: CFTimeInterval = 0.08
    static let hostedStartsPerScrollPass = 4

    public static var nativeEmojiPlayback = ProcessInfo.processInfo.environment["TG_LOOM_NATIVE_EMOJI"] != "0"

    func refreshHostedGlass() {
        guard window != nil, !isHiddenOrHasHiddenAncestor, let layer else { return }
        let visible = visibleRect
        guard !visible.isEmpty else { return }
        renderer.updateHostedGlass(visible: layer.convert(visible, to: content))
    }

    func scheduleInlinePlayback() {
        inlinePlaybackScheduledRuns = inlinePlaybackRuns
        guard !inlinePlaybackScheduled else { return }
        inlinePlaybackScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.inlinePlaybackScheduled = false
            guard self.inlinePlaybackRuns == self.inlinePlaybackScheduledRuns else { return }
            self.refreshInlinePlayback()
        }
    }

    func spoiler(at p: CGPoint) -> TextLayer? {
        guard let (e, local) = hitTextInteraction(at: p, matching: { $0.kind == .text && !$0.style.disabled && TextSystem.hasMarkup($0) }), let box = e.textLayout as? TextBox, !box.spoilers.isEmpty, let layer = e.renderObject as? TextLayer, !layer.revealed else { return nil }
        let o = TextLayer.origin(box, bounds: CGRect(origin: .zero, size: e.frame.size), inset: e.style.padding, align: e.style.textAlign)
        return box.spoiler(at: CGPoint(x: local.x - o.x, y: local.y - o.y)) ? layer : nil
    }

    func textCursor(at p: CGPoint) -> NSCursor? {
        if spoiler(at: p) != nil { return .pointingHand }
        if link(at: p) != nil { return .pointingHand }
        if lazyField(at: p) != nil { return .iBeam }
        guard let (e, _) = hitTextInteraction(at: p, matching: { $0.kind == .text && $0.style.selectable }), let box = textBox(e) else { return nil }
        let local = textPoint(e, box, root: p)
        guard local.x >= 0, local.y >= 0, local.x <= box.size.width, local.y <= box.size.height else { return nil }
        return .iBeam
    }

    public var selectedAttributedText: NSAttributedString? {
        guard textSelection.hasSelection, let e = textSelection.element, let box = textBox(e) else { return nil }
        let r = textSelection.range
        guard r.location + r.length <= box.string.length, r.length > 0 else { return nil }
        return attributedText(in: r, element: e, box: box)
    }

    @objc func copy(_ sender: Any?) {
        guard let text = selectedText else { return }
        if let copier = copyAttributedText, let attributed = selectedAttributedText, copier(attributed) { return }
        if copyText?(text) == true { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.declareTypes([.string], owner: nil)
        pb.setString(text, forType: .string)
    }
}
