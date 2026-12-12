import AppKit
import ApplicationServices
import ServiceManagement

enum Permissions {
    static var accessibility: Bool { AXIsProcessTrusted() }

    /// Shows the system Accessibility prompt (adds the app to the list) if not yet trusted.
    @discardableResult
    static func requestAccessibility() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilityPane() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }

    /// Polls until trusted, then calls back once on main.
    static func whenAccessibilityGranted(_ body: @escaping () -> Void) {
        if accessibility { body(); return }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
            if accessibility { t.invalidate(); body() }
        }
    }
}

enum LoginItem {
    static var enabled: Bool { SMAppService.mainApp.status == .enabled }
    static var statusDescription: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "enabled"
        case .notRegistered: return "notRegistered"
        case .requiresApproval: return "requiresApproval"
        case .notFound: return "notFound"
        @unknown default: return "unknown"
        }
    }

    static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            Log.info("login item \(on ? "registered" : "unregistered"): \(statusDescription)")
        } catch {
            Log.warn("login item \(on ? "register" : "unregister") failed: \(error)")
        }
    }
}
