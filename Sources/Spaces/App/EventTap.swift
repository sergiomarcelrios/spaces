import AppKit
import CoreGraphics

/// One shared session event tap (mouse moves/drags/clicks, modifier changes, key downs). Handlers run on the main
/// thread and return true to swallow the event. Re-enabled automatically when macOS disables it on timeout.
final class EventTap {
    static let shared = EventTap()
    typealias Handler = (CGEventType, CGEvent) -> Bool

    private var tap: CFMachPort?
    private var handlers: [(name: String, fn: Handler)] = []
    private(set) var reenabled = 0
    private(set) var events = 0

    func add(_ name: String, _ fn: @escaping Handler) {
        handlers.append((name, fn))
        if tap == nil { start() }
    }

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func start() {
        guard tap == nil else { return }
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .flagsChanged, .keyDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let cb: CGEventTapCallBack = { _, type, event, refcon in
            let me = Unmanaged<EventTap>.fromOpaque(refcon!).takeUnretainedValue()
            return me.dispatch(type, event)
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: cb, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            Log.warn("eventtap: create failed (Accessibility?) — retrying when granted")
            return
        }
        tap = t
        let src = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        Log.info("eventtap: running")
    }

    /// Start the tap if it never started (Accessibility arrived late) or turn it back on if macOS disabled it.
    func ensureRunning() {
        if let tap { if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) } } else { start() }
    }
    func disableForTest() { if let tap { CGEvent.tapEnable(tap: tap, enable: false) } }

    private func dispatch(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            reenabled += 1
            Log.warn("eventtap: re-enabled after \(type == .tapDisabledByTimeout ? "timeout" : "user input")")
            return Unmanaged.passUnretained(event)
        }
        events &+= 1
        var swallow = false
        for h in handlers where h.fn(type, event) { swallow = true }
        return swallow ? nil : Unmanaged.passUnretained(event)
    }

    func registerCommands() {
        IPCServer.shared.register("eventtap state") { _ in
            ["running": self.isRunning, "handlers": self.handlers.map(\.name), "reenabled": self.reenabled, "events": self.events]
        }
    }
}

/// Screen geometry helpers in global top-left ("CG") coordinates, used by tap handlers.
enum CGGeo {
    static var primaryHeight: CGFloat { NSScreen.primary?.frame.height ?? 0 }
    static func toCocoa(_ p: CGPoint) -> NSPoint { NSPoint(x: p.x, y: primaryHeight - p.y) }
    static func toCG(_ r: NSRect) -> CGRect { CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height) }
    static func screen(at p: CGPoint) -> NSScreen? {
        let c = toCocoa(p)
        return NSScreen.screens.first { NSMouseInRect(c, $0.frame, false) || (c.y == $0.frame.maxY && c.x >= $0.frame.minX && c.x < $0.frame.maxX) }
    }
}
