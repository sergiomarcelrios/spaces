import AppKit
import SwiftUI
import SpacesCore

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let r, g, b, a: CGFloat
        if s.count == 6 {
            r = CGFloat((v >> 16) & 0xFF) / 255; g = CGFloat((v >> 8) & 0xFF) / 255; b = CGFloat(v & 0xFF) / 255; a = 1
        } else {
            r = CGFloat((v >> 24) & 0xFF) / 255; g = CGFloat((v >> 16) & 0xFF) / 255; b = CGFloat((v >> 8) & 0xFF) / 255; a = CGFloat(v & 0xFF) / 255
        }
        self.init(srgbRed: r, green: g, blue: b, alpha: a)
    }
    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "#000000" }
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
}

extension Color {
    init(hex: String, fallback: Color = .accentColor) {
        if let c = NSColor(hex: hex) { self.init(nsColor: c) } else { self = fallback }
    }
}

enum SpaceVisuals {
    static func color(_ rec: SpaceRecord?) -> NSColor { rec.flatMap { NSColor(hex: $0.colorHex) } ?? .controlAccentColor }

    /// Icon as an image (SF Symbol, tinted) or nil for emoji/none.
    static func symbolImage(_ icon: SpaceIcon, color: NSColor?, pointSize: CGFloat = 13) -> NSImage? {
        guard case .symbol(let name) = icon,
              let base = NSImage(systemSymbolName: name, accessibilityDescription: name) else { return nil }
        var cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        if let color { cfg = cfg.applying(.init(paletteColors: [color])) }
        let img = base.withSymbolConfiguration(cfg) ?? base
        img.isTemplate = color == nil
        return img
    }

    /// Small filled circle with number (badge) for menus / switcher.
    static func badge(_ text: String, color: NSColor, size: CGFloat = 16) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            color.setFill(); NSBezierPath(ovalIn: r).fill()
            let p = NSMutableParagraphStyle(); p.alignment = .center
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size * 0.6, weight: .bold),
                                                        .foregroundColor: NSColor.white, .paragraphStyle: p]
            let s = NSAttributedString(string: text, attributes: attrs)
            let h = s.size().height
            s.draw(in: NSRect(x: 0, y: (r.height - h) / 2, width: r.width, height: h))
            return true
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// Run a shell command synchronously, returning (status, stdout).
@discardableResult
func shell(_ cmd: String, timeout: TimeInterval = 10) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-c", cmd]
    let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
    var data = Data()
    let lock = NSLock()
    pipe.fileHandleForReading.readabilityHandler = { h in
        let d = h.availableData
        lock.lock(); data.append(d); lock.unlock()
    }
    do { try p.run() } catch { return (-1, "\(error)") }
    let deadline = Date().addingTimeInterval(timeout)
    while p.isRunning && Date() < deadline { usleep(5_000) }
    if p.isRunning { p.terminate(); p.waitUntilExit() }
    pipe.fileHandleForReading.readabilityHandler = nil
    let rest = pipe.fileHandleForReading.readDataToEndOfFile()
    lock.lock(); data.append(rest); lock.unlock()
    let out = String(data: data, encoding: .utf8) ?? ""
    return (p.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines))
}

/// Local SwiftUI view state without `@State` (the CLT toolchain lacks the SwiftUIMacros plugin that SDK 27's @State needs).
/// Usage: `@StateObject private var name = Box("")` → `name.v`, `$name.v`.
final class Box<T>: ObservableObject {
    @Published var v: T
    init(_ v: T) { self.v = v }
}
