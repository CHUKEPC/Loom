import AppKit
import LoomCore

struct LoomScrollRequest {
    enum Target {
        case anchor(String)
        case offset(CGFloat)
    }

    let id: String
    let target: Target
    let animated: Bool
}

extension LoomView {
    static let installScrollLibrary: Void = {
        LoomStandardLibrary.pluginActions["scroll.to"] = { args, call in
            guard let view = call.origin as? LoomView, let id = args.first?.asString else { return }
            let anchor = args.count > 1 ? args[1].asString ?? "" : ""
            let animated = args.count > 2 ? args[2].isTruthy : true
            view.requestScroll(LoomScrollRequest(id: id, target: .anchor(anchor), animated: animated))
        }
        LoomStandardLibrary.pluginActions["scroll.toOffset"] = { args, call in
            guard let view = call.origin as? LoomView, let id = args.first?.asString else { return }
            guard args.count > 1, let offset = args[1].asDouble, offset.isFinite else { return }
            let animated = args.count > 2 ? args[2].isTruthy : true
            view.requestScroll(LoomScrollRequest(id: id, target: .offset(CGFloat(offset)), animated: animated))
        }
    }()

    func requestScroll(_ request: LoomScrollRequest) {
        scrollRequests.append(request)
        loomRuntimeNeedsFlush(runtime)
    }

    func performScrollRequests() {
        let requests = scrollRequests
        scrollRequests.removeAll()
        guard !requests.isEmpty else { return }
        updateNow()
        for request in requests { performScroll(request) }
    }

    private func performScroll(_ request: LoomScrollRequest) {
        var found = element(id: request.id)
        if found == nil, runtime.realizeRow(withId: request.id) != nil {
            updateNow()
            found = element(id: request.id)
        }
        guard let target = found, !target.style.hidden else { return }
        switch request.target {
        case let .offset(offset):
            guard target.kind.isScroll else { return }
            scrollAxis(target, to: offset, animated: request.animated)
        case let .anchor(anchor):
            if target.kind.isScroll {
                scrollToEdge(target, anchor: anchor, animated: request.animated)
            } else {
                scrollToElement(target, anchor: anchor, animated: request.animated)
            }
        }
    }

    private func scrollAxis(_ scroll: Element, to offset: CGFloat, animated: Bool) {
        if scroll.kind == .hscroll {
            self.scroll(scroll, byX: offset - scroll.scrollOffset.x)
        } else {
            self.scroll(scroll, toOffset: offset, animated: animated)
        }
    }

    private func scrollToEdge(_ scroll: Element, anchor: String, animated: Bool) {
        let end: Bool
        switch anchor {
        case "bottom", "trailing", "end": end = true
        default: end = false
        }
        if scroll.kind == .hscroll {
            scrollAxis(scroll, to: end ? max(0, scroll.contentSize.width - scroll.frame.width) : 0, animated: animated)
        } else {
            scrollAxis(scroll, to: end ? scroll.maxScrollOffset : 0, animated: animated)
            if end { scroll.sticksToBottom = true }
        }
    }

    private func scrollToElement(_ e: Element, anchor: String, animated: Bool) {
        var p = e.layoutParent
        while let x = p, !x.kind.isScroll { p = x.layoutParent }
        guard let scroll = p else { return }
        let frame = absoluteFrame(e)
        let viewport = absoluteFrame(scroll)
        let horizontal = scroll.kind == .hscroll
        let start = horizontal ? frame.minX - viewport.minX + scroll.scrollOffset.x : frame.minY - viewport.minY + scroll.scrollOffset.y
        let length = horizontal ? frame.width : frame.height
        let visible = horizontal ? scroll.frame.width : scroll.frame.height
        let current = horizontal ? scroll.scrollOffset.x : scroll.scrollOffset.y
        let target: CGFloat
        switch anchor {
        case "top", "leading", "start": target = start
        case "center": target = start - (visible - length) / 2
        case "bottom", "trailing", "end": target = start + length - visible
        default:
            if start < current { target = start }
            else if start + length > current + visible { target = min(start, start + length - visible) }
            else { return }
        }
        scrollAxis(scroll, to: target, animated: animated)
    }
}
