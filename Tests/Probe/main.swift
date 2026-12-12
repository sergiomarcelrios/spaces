import AppKit
import ApplicationServices
import Foundation

// spacesprobe — independent ground-truth reader for integration tests.
// Deliberately does NOT share code with the app: own dlsym bindings, own AX reads.
// Runs from Terminal (needs Terminal's Accessibility grant for AX/event commands).

func out(_ v: Any) {
    let d = try! JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])
    print(String(data: d, encoding: .utf8)!)
}
func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }

let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
func sym<T>(_ name: String, _: T.Type) -> T? {
    guard let p = dlsym(sky, name) ?? dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
    return unsafeBitCast(p, to: T.self)
}
typealias MainConn = @convention(c) () -> Int32
typealias CopyMDS = @convention(c) (Int32) -> Unmanaged<CFArray>?
typealias AXGetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

func cgsSpaces() -> [[String: Any]] {
    guard let conn = sym("SLSMainConnectionID", MainConn.self) ?? sym("CGSMainConnectionID", MainConn.self),
          let copy = sym("SLSCopyManagedDisplaySpaces", CopyMDS.self) ?? sym("CGSCopyManagedDisplaySpaces", CopyMDS.self),
          let arr = copy(conn())?.takeRetainedValue() as? [[String: Any]] else { fail("CGS unavailable") }
    return arr.map { d in
        let current = (d["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int
        let spaces = (d["Spaces"] as? [[String: Any]] ?? []).enumerated().map { (i, s) -> [String: Any] in
            ["index": i + 1, "id": s["ManagedSpaceID"] ?? 0, "uuid": s["uuid"] ?? "", "type": s["type"] ?? 0,
             "current": (s["ManagedSpaceID"] as? Int) == current]
        }
        return ["display": d["Display Identifier"] ?? "", "currentID": current ?? 0, "spaces": spaces]
    }
}

func axAttr(_ e: AXUIElement, _ a: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
}
func axFrame(_ e: AXUIElement) -> [String: Double]? {
    guard let p = axAttr(e, kAXPositionAttribute), let s = axAttr(e, kAXSizeAttribute) else { return nil }
    var pt = CGPoint.zero, sz = CGSize.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &pt); AXValueGetValue(s as! AXValue, .cgSize, &sz)
    return ["x": pt.x, "y": pt.y, "w": sz.width, "h": sz.height]
}
func axWindows(pid: pid_t) -> [[String: Any]] {
    let app = AXUIElementCreateApplication(pid)
    let getWin = sym("_AXUIElementGetWindow", AXGetWindow.self)
    return (axAttr(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).map { w in
        var id: CGWindowID = 0
        _ = getWin?(w, &id)
        return ["id": Int(id), "title": axAttr(w, kAXTitleAttribute) as? String ?? "", "frame": axFrame(w) ?? [:]]
    }
}
func dumpAX(_ e: AXUIElement, depth: Int, max: Int) -> [String: Any] {
    var d: [String: Any] = ["role": axAttr(e, kAXRoleAttribute) as? String ?? "",
                            "title": axAttr(e, kAXTitleAttribute) as? String ?? "",
                            "id": axAttr(e, "AXIdentifier") as? String ?? ""]
    if let f = axFrame(e) { d["frame"] = f }
    if depth < max, let kids = axAttr(e, kAXChildrenAttribute) as? [AXUIElement] {
        d["children"] = kids.map { dumpAX($0, depth: depth + 1, max: max) }
    }
    return d
}
func cgWindows(pid: pid_t?) -> [[String: Any]] {
    let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.filter { pid == nil || ($0[kCGWindowOwnerPID as String] as? Int32) == pid }.map {
        ["id": $0[kCGWindowNumber as String] ?? 0, "layer": $0[kCGWindowLayer as String] ?? 0,
         "owner": $0[kCGWindowOwnerName as String] ?? "", "name": $0[kCGWindowName as String] ?? "",
         "onscreen": $0[kCGWindowIsOnscreen as String] ?? false, "bounds": $0[kCGWindowBounds as String] ?? [:],
         "alpha": $0[kCGWindowAlpha as String] ?? 1]
    }
}
func pidOf(_ name: String) -> pid_t? {
    NSWorkspace.shared.runningApplications.first { $0.localizedName == name || $0.bundleIdentifier == name }?.processIdentifier
}
func postKey(_ code: CGKeyCode, flags: CGEventFlags) {
    let src = CGEventSource(stateID: .hidSystemState)
    let d = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)!; d.flags = flags
    let u = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)!; u.flags = flags
    d.post(tap: .cghidEventTap); usleep(20_000); u.post(tap: .cghidEventTap)
}
func parseFlags(_ s: String) -> CGEventFlags {
    var f: CGEventFlags = []
    for p in s.split(separator: "+") {
        switch p.lowercased() {
        case "cmd": f.insert(.maskCommand); case "ctrl": f.insert(.maskControl)
        case "alt", "opt": f.insert(.maskAlternate); case "shift": f.insert(.maskShift)
        case "fn": f.insert(.maskSecondaryFn)
        default: break
        }
    }
    return f
}

let a = Array(CommandLine.arguments.dropFirst())
atexit { print("\u{04}"); fflush(stdout) }
switch a.first ?? "" {
case "spaces": out(cgsSpaces())
case "current":
    out(cgsSpaces().map { d -> [String: Any] in
        let sp = (d["spaces"] as! [[String: Any]]).first { $0["current"] as! Bool }
        return ["display": d["display"]!, "index": sp?["index"] ?? 0, "id": sp?["id"] ?? 0]
    })
case "ax-trusted": out(AXIsProcessTrusted())
case "request":
    let k = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    _ = AXIsProcessTrustedWithOptions([k: true] as CFDictionary)
    out(CGRequestScreenCaptureAccess())
case "screen-recording": out(CGPreflightScreenCaptureAccess())
case "cgwindows":
    let pid = a.count > 1 ? (Int32(a[1]) ?? pidOf(a[1])) : nil
    out(cgWindows(pid: pid))
case "ax-windows":
    guard a.count > 1, let pid = Int32(a[1]) ?? pidOf(a[1]) else { fail("usage: ax-windows <pid|name>") }
    out(axWindows(pid: pid))
case "ax-tree":
    guard a.count > 1, let pid = Int32(a[1]) ?? pidOf(a[1]) else { fail("usage: ax-tree <pid|name> [depth]") }
    out(dumpAX(AXUIElementCreateApplication(pid), depth: 0, max: a.count > 2 ? Int(a[2]) ?? 6 : 6))
case "key":
    guard a.count > 1, let code = UInt16(a[1]) else { fail("usage: key <keycode> [cmd+shift...]") }
    postKey(code, flags: a.count > 2 ? parseFlags(a[2]) : []); usleep(40_000); out(true)
case "type":
    // type <text> — unicode keyboard events (layout independent)
    let text = a.dropFirst().joined(separator: " ")
    let src = CGEventSource(stateID: .hidSystemState)
    for ch in text.utf16 {
        var c = ch
        let d = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true)!, u = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false)!
        d.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c); u.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
        d.flags = []; u.flags = []
        d.post(tap: .cghidEventTap); u.post(tap: .cghidEventTap); usleep(15_000)
    }
    out(true)
case "move":
    guard a.count >= 3, let px = Double(a[1]), let py = Double(a[2]) else { fail("usage: \(a[0]) <x> <y> (got \(a.dropFirst()))") }
    // move <x> <y> — warp cursor (top-left global coords)
    let pt = CGPoint(x: px, y: py)
    CGWarpMouseCursorPosition(pt)
    // real mouseMoved events so hover-tracking UI (MC Spaces bar, hover strip) reacts
    for dy in [3.0, 1.5, 0.0] {
        CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .mouseMoved,
                mouseCursorPosition: CGPoint(x: pt.x, y: pt.y + dy), mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(30_000)
    }
    out(true)
case "mdown", "mdrag", "mup":
    guard a.count >= 3, let px = Double(a[1]), let py = Double(a[2]) else { fail("usage: \(a[0]) <x> <y> (got \(a.dropFirst()))") }
    // mdown|mdrag|mup <x> <y> [steps] — left-button events (mdrag interpolates from the current location)
    let to = CGPoint(x: px, y: py)
    let src = CGEventSource(stateID: .hidSystemState)
    let ty: CGEventType = a[0] == "mdown" ? .leftMouseDown : a[0] == "mup" ? .leftMouseUp : .leftMouseDragged
    // optional trailing "flags=ctrl+shift": modifier flags carried by the mouse events (a real drag with a key held)
    let mflags = a.first { $0.hasPrefix("flags=") }.map { parseFlags(String($0.dropFirst(6))) } ?? []
    if ty == .leftMouseDragged {
        let from = CGEvent(source: nil)?.location ?? to
        let n = a.count > 3 ? Int(a[3]) ?? 10 : 10
        var prev = from
        for i in 1...n {
            let t = Double(i) / Double(n)
            let pt = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
            let ev = CGEvent(mouseEventSource: src, mouseType: ty, mouseCursorPosition: pt, mouseButton: .left)!
            ev.setIntegerValueField(.mouseEventDeltaX, value: Int64((pt.x - prev.x).rounded()))
            ev.setIntegerValueField(.mouseEventDeltaY, value: Int64((pt.y - prev.y).rounded()))
            ev.setIntegerValueField(.mouseEventClickState, value: 1)
            ev.flags = mflags
            ev.post(tap: .cghidEventTap)
            prev = pt
            usleep(16_000)
        }
    } else {
        let cur = CGEvent(source: nil)?.location ?? .zero
        if ty == .leftMouseDown && hypot(cur.x - to.x, cur.y - to.y) > 0.5 {
            CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: to, mouseButton: .left)?.post(tap: .cghidEventTap)
            usleep(50_000)
        }
        let ev = CGEvent(mouseEventSource: src, mouseType: ty, mouseCursorPosition: to, mouseButton: .left)!
        ev.setIntegerValueField(.mouseEventClickState, value: 1)
        ev.flags = mflags
        ev.post(tap: .cghidEventTap)
        usleep(20_000)
    }
    out(true)
case "modifier":
    guard a.count >= 3, ["shift", "ctrl", "alt", "cmd"].contains(a[1]), ["down", "up"].contains(a[2]) else { fail("usage: modifier <shift|ctrl|alt|cmd> <down|up>") }
    // modifier <shift|ctrl|alt|cmd> <down|up> — flagsChanged event
    let m: [String: (CGKeyCode, CGEventFlags)] = ["shift": (56, .maskShift), "ctrl": (59, .maskControl), "alt": (58, .maskAlternate), "cmd": (55, .maskCommand)]
    let (kc, fl) = m[a[1]]!
    let ev = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: kc, keyDown: a[2] == "down")!
    ev.type = .flagsChanged
    ev.flags = a[2] == "down" ? fl : []
    ev.post(tap: .cghidEventTap)
    usleep(40_000)   // let the event leave before the process exits
    out(true)
case "mouse":
    out(["x": NSEvent.mouseLocation.x, "y": NSEvent.mouseLocation.y])
case "screens":
    out(NSScreen.screens.map { s -> [String: Any] in
        let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 0
        let uuid = CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? ""
        return ["id": Int(id), "uuid": uuid, "name": s.localizedName,
                "frame": ["x": s.frame.minX, "y": s.frame.minY, "w": s.frame.width, "h": s.frame.height]]
    })
case "capture":
    // capture <path> [x y w h]  (global top-left coords) — runs screencapture under the probe's TCC identity
    guard a.count > 1 else { fail("usage: capture <path> [x y w h]") }
    var pa = ["-x"]
    if a.count >= 6 { pa += ["-R", "\(a[2]),\(a[3]),\(a[4]),\(a[5])"] }
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = pa + [a[1]]
    try! p.run(); p.waitUntilExit(); out(p.terminationStatus == 0 && FileManager.default.fileExists(atPath: a[1]))
case "extras":
    // status items of an app via AXExtrasMenuBar
    guard a.count > 1, let pid = Int32(a[1]) ?? pidOf(a[1]) else { fail("usage: extras <pid|name>") }
    let app = AXUIElementCreateApplication(pid)
    guard let bar = axAttr(app, "AXExtrasMenuBar") else { out([]); exit(0) }
    out((axAttr(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? []).map { e -> [String: Any] in
        ["title": axAttr(e, kAXTitleAttribute) as? String ?? "", "desc": axAttr(e, kAXDescriptionAttribute) as? String ?? "",
         "frame": axFrame(e) ?? [:]]
    })
case "imgstat":
    // imgstat <png> — size, luminance mean/stddev and distinct colours (sampled): a capture that actually rendered
    // something is not one flat colour (soak visual checks)
    guard a.count > 1, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fail("usage: imgstat <png> (readable image)") }
    let w = img.width, h = img.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    var n = 0.0, sum = 0.0, sq = 0.0, colours = Set<UInt32>()
    let step = max(1, (w * h) / 200_000)
    for i in stride(from: 0, to: w * h, by: step) {
        let r = Double(px[i*4]), g = Double(px[i*4+1]), b = Double(px[i*4+2])
        let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
        n += 1; sum += l; sq += l * l
        if colours.count < 5000 { colours.insert(UInt32(px[i*4]) << 16 | UInt32(px[i*4+1]) << 8 | UInt32(px[i*4+2])) }
    }
    let mean = sum / max(n, 1)
    out(["w": w, "h": h, "mean": mean, "stddev": (max(0, sq / max(n, 1) - mean * mean)).squareRoot(), "colours": colours.count])
case "frontmost": out(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "")
case "idle": out(CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!))
case "stepwin":
    // stepwin <flagfile> — a regular window that, like Terminal, snaps its content size to 37×23 steps (rounding UP,
    // the worst case for fitting a cell). Stays open while <flagfile> exists (max 180 s).
    guard a.count > 1 else { fail("usage: stepwin <flagfile>") }
    final class StepDelegate: NSObject, NSWindowDelegate {
        var busy = false
        func windowDidResize(_ n: Notification) {
            guard !busy, let w = n.object as? NSWindow else { return }
            let c = w.contentRect(forFrameRect: w.frame).size
            let s = NSSize(width: (c.width / 37).rounded(.up) * 37, height: (c.height / 23).rounded(.up) * 23)
            if s != c { busy = true; w.setContentSize(s); busy = false }
        }
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let win = NSWindow(contentRect: NSRect(x: 300, y: 300, width: 37 * 16, height: 23 * 16), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    let del = StepDelegate()
    win.delegate = del
    win.title = "Probe Step Window"
    win.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    let flag = a[1], started = Date()
    Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
        if !FileManager.default.fileExists(atPath: flag) || Date().timeIntervalSince(started) > 180 { exit(0) }
    }
    out(true)
    app.run()
default:
    fail("commands: spaces | current | ax-trusted | screen-recording | cgwindows [pid|name] | ax-windows <pid|name> | ax-tree <pid|name> [depth] | key <code> [mods] | screens | frontmost | idle")
}
