import AppKit
import ApplicationServices
import SpacesCore

/// Move a window (ours or another app's) to another Space.
/// Strategies, tried in order, each verified with `CGSCopySpacesForWindows`:
///  1. `sls`        — SLSMoveWindowsToManagedSpace
///  2. `addremove`  — SLSAddWindowsToSpaces + SLSRemoveWindowsFromSpaces
///  3. `compat`     — SLSSpaceSetCompatID + SLSSetWindowListWorkspace (works for other apps on recent macOS)
///  4. `drag`       — fallback: hold the window by its title bar (synthetic mouse down), switch Space, release;
///                    macOS carries a dragged window along.
enum SpaceMover {
    enum Method: String, CaseIterable { case sls, addremove, compat, drag }

    struct Result { var ok: Bool; var method: String; var spaces: [Int]; var ms: Int; var tried: [String: Bool] }

    /// Remembered first method that worked for a foreign window / own window.
    private static var workingForeign: Method?

    static func windowSpaces(_ wid: CGWindowID) -> [Int] { PrivateAPI.spaces(forWindow: wid) }

    static func ownerPID(_ wid: CGWindowID) -> pid_t? {
        guard let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], wid) as? [[String: Any]],
              let pid = info.first?[kCGWindowOwnerPID as String] as? Int32 else { return nil }
        return pid
    }

    /// Synchronous; must run off the main thread for the `drag` method (it waits for the switch).
    static func move(_ wid: CGWindowID, to target: LiveSpace, methods: [Method]? = nil) -> Result {
        let t0 = Date()
        let foreign = ownerPID(wid) != getpid()
        var order = methods ?? Method.allCases
        if methods == nil, foreign, let w = workingForeign { order.removeAll { $0 == w }; order.insert(w, at: 0) }
        var tried: [String: Bool] = [:]
        for m in order {
            let ok = attempt(m, wid: wid, target: target)
            tried[m.rawValue] = ok
            if ok {
                if foreign && methods == nil { workingForeign = m }
                return Result(ok: true, method: m.rawValue, spaces: windowSpaces(wid), ms: Int(Date().timeIntervalSince(t0) * 1000), tried: tried)
            }
        }
        return Result(ok: false, method: "", spaces: windowSpaces(wid), ms: Int(Date().timeIntervalSince(t0) * 1000), tried: tried)
    }

    private static func landed(_ wid: CGWindowID, _ sid: Int, timeout: TimeInterval = 0.15) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            let s = windowSpaces(wid)
            if s == [sid] || (s.contains(sid) && s.count == 1) { return true }
            usleep(20_000)
        } while Date() < end
        return false
    }

    private static func attempt(_ m: Method, wid: CGWindowID, target: LiveSpace) -> Bool {
        let sid = target.id
        let before = windowSpaces(wid)
        if before == [sid] { return true }
        let c = PrivateAPI.connection
        switch m {
        case .sls:
            guard PrivateAPI.moveWindows([wid], toSpace: sid) else { return false }
            return landed(wid, sid)
        case .addremove:
            guard let add = PrivateAPI.addWindowsToSpaces, let rem = PrivateAPI.removeWindowsFromSpaces else { return false }
            let w = [NSNumber(value: wid)] as CFArray
            add(c, w, [NSNumber(value: sid)] as CFArray)
            let others = before.filter { $0 != sid }
            if !others.isEmpty { rem(c, w, others.map { NSNumber(value: $0) } as CFArray) }
            return landed(wid, sid)
        case .compat:
            guard let setCompat = PrivateAPI.spaceSetCompatID, let setWS = PrivateAPI.setWindowListWorkspace else { return false }
            let tag: Int32 = 0x79616265   // arbitrary workspace id
            _ = setCompat(c, UInt64(sid), tag)
            var w = wid
            _ = setWS(c, &w, 1, tag)
            _ = setCompat(c, UInt64(sid), 0)
            return landed(wid, sid)
        case .drag:
            return dragWithSwitch(wid, to: target)
        }
    }

    // MARK: drag-with-switch fallback

    /// Grab the title bar with a synthetic mouse down, switch Spaces while held, release.
    static func dragWithSwitch(_ wid: CGWindowID, to target: LiveSpace) -> Bool {
        // the window must be visible to be grabbed: go to its Space first
        let onSpaces = windowSpaces(wid)
        let source = IPCServer.main { SpaceManager.shared.allSpaces.first { onSpaces.contains($0.id) } }
        if let src = source, !src.isCurrent {
            guard SpaceSwitcher.shared.switchSync(to: src) != nil else { return false }
            // keyboard switches animate for ~0.4 s; clicks during the animation are dropped
            usleep(SpaceSwitcher.shared.lastMethod == "gesture" ? 150_000 : 450_000)
        }
        guard let grip = titleBarPoint(wid) else { return false }
        let src = CGEventSource(stateID: .hidSystemState)
        let saved = CGEvent(source: nil)?.location ?? grip
        var last = grip
        func post(_ t: CGEventType, _ p: CGPoint) {
            guard let ev = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left) else { return }
            ev.setIntegerValueField(.mouseEventClickState, value: 1)
            if t == .leftMouseDragged {
                ev.setIntegerValueField(.mouseEventDeltaX, value: Int64((p.x - last.x).rounded()))
                ev.setIntegerValueField(.mouseEventDeltaY, value: Int64((p.y - last.y).rounded()))
            }
            last = p
            ev.post(tap: .cghidEventTap)
        }
        CGWarpMouseCursorPosition(grip)
        post(.leftMouseDown, grip); usleep(60_000)
        // a small real drag so the window server treats it as a window drag
        for i in 1...4 { post(.leftMouseDragged, CGPoint(x: grip.x + CGFloat(i), y: grip.y)); usleep(15_000) }
        let switched = SpaceSwitcher.shared.switchWhileHolding(to: target) != nil
        usleep(120_000)
        let endPt = CGPoint(x: grip.x + 4, y: grip.y)
        post(.leftMouseDragged, endPt); usleep(20_000)
        post(.leftMouseUp, endPt)
        CGWarpMouseCursorPosition(saved)
        return switched && landed(wid, target.id, timeout: 0.8)
    }

    /// A point on the window's title bar that is not a button: AX window position + (width/2, 10).
    static func titleBarPoint(_ wid: CGWindowID) -> CGPoint? {
        guard let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], wid) as? [[String: Any]],
              let b = info.first?[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
        return CGPoint(x: (b["X"] ?? 0) + (b["Width"] ?? 0) / 2, y: (b["Y"] ?? 0) + 10)
    }

    static func registerCommands() {
        let ipc = IPCServer.shared
        ipc.register("window spaces", help: "window spaces <wid> — Space ids a window is on") { a in
            let wid = CGWindowID(try argInt(a, 0, "wid"))
            return ["wid": wid, "spaces": windowSpaces(wid), "owner": ownerPID(wid) ?? 0]
        }
        ipc.register("window move-to-space", help: "window move-to-space <wid> <space ref> [method…] — verified via CGS", onMain: false) { a in
            let wid = CGWindowID(try argInt(a, 0, "wid"))
            let ref = try arg(a, 1, "space")
            guard let s = IPCServer.main({ SpaceManager.shared.resolve(ref) }) else { throw IPCServer.CommandError("no space \(ref)") }
            let ms = a.dropFirst(2).compactMap(Method.init(rawValue:))
            let r = move(wid, to: s, methods: ms.isEmpty ? nil : ms)
            return ["ok": r.ok, "method": r.method, "spaces": r.spaces, "target": s.id, "ms": r.ms, "tried": r.tried]
        }
    }
}
