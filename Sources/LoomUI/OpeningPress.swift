import AppKit

final class LoomOpeningPress {
    private static var dispatching: LoomOpeningPress?
    private static var tracking: LoomOpeningPress?

    let event: NSEvent
    private weak var source: LoomView?
    private weak var window: NSWindow?
    private let start: NSPoint
    private var dragged = false
    private var isProtected = false
    private var monitor: Any?
    private var deactivation: NSObjectProtocol?
    var onRelease: ((NSPoint, Bool) -> Void)?

    private init(event: NSEvent, source: LoomView, window: NSWindow) {
        self.event = event
        self.source = source
        self.window = window
        self.start = window.convertPoint(toScreen: event.locationInWindow)
    }

    static func dispatch(_ event: NSEvent, from source: LoomView, activate: () -> Void) {
        let previous = dispatching
        tracking?.finish(at: nil)
        let press = source.window.map { LoomOpeningPress(event: event, source: source, window: $0) }
        tracking = press
        dispatching = press
        press?.install()
        defer { dispatching = previous }
        activate()
    }

    static func current(in window: NSWindow?, event: NSEvent? = nil) -> LoomOpeningPress? {
        guard let window, let press = tracking, press.window === window else { return nil }
        if press === dispatching { return press }
        if let event, press.isOpeningDown(event) { return press }
        return nil
    }

    static func event(for source: LoomView) -> NSEvent? {
        guard let press = tracking, press.source === source, press.window === source.window else { return nil }
        return press.event
    }

    static func consume(_ event: NSEvent, from source: LoomView) -> Bool {
        guard let press = tracking, press.source === source else { return false }
        return press.consume(event)
    }

    private func install() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            self?.consume(event) == true ? nil : event
        }
        deactivation = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: nil) { [weak self] _ in
            self?.finish(at: nil)
        }
    }

    func protect() {
        guard !isProtected else { return }
        isProtected = true
        source?.openingPressDidPresent()
    }

    private func isOpeningDown(_ event: NSEvent) -> Bool {
        event.type == .leftMouseDown && event.timestamp == self.event.timestamp && event.eventNumber == self.event.eventNumber
    }

    func consume(_ event: NSEvent) -> Bool {
        guard monitor != nil, event.timestamp >= self.event.timestamp else { return false }
        switch event.type {
        case .leftMouseDown:
            if isOpeningDown(event) { return isProtected }
            finish(at: nil)
            return false
        case .leftMouseDragged:
            let point = screenPoint(of: event)
            dragged = dragged || hypot(point.x - start.x, point.y - start.y) >= 3
            return isProtected
        case .leftMouseUp:
            let consumed = isProtected
            finish(at: consumed ? screenPoint(of: event) : nil)
            return consumed
        default:
            return false
        }
    }

    private func screenPoint(of event: NSEvent) -> NSPoint {
        event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
    }

    private func finish(at point: NSPoint?) {
        if Self.tracking === self { Self.tracking = nil }
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if let deactivation {
            NotificationCenter.default.removeObserver(deactivation)
            self.deactivation = nil
        }
        let release = onRelease
        onRelease = nil
        if isProtected { source?.openingPressDidFinish(at: point) }
        if let point { release?(point, dragged) }
    }
}

public extension LoomView {
    var pressTapEvent: NSEvent? { LoomOpeningPress.event(for: self) }

    static func protectOpeningPress(in window: NSWindow?) {
        LoomOpeningPress.current(in: window)?.protect()
    }
}
