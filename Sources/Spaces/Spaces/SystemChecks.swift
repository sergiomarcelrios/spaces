import AppKit

/// macOS settings the app depends on.
enum SystemChecks {
    /// "Automatically rearrange Spaces based on most recent use" — must be OFF. Missing key means ON (macOS default).
    static var mruSpacesEnabled: Bool {
        let (rc, out) = shell("defaults read com.apple.dock mru-spaces")
        if rc != 0 { return true }
        return out == "1" || out.lowercased() == "true"
    }

    static func disableMRUSpaces() {
        Log.info("system: disabling mru-spaces and restarting Dock")
        shell("defaults write com.apple.dock mru-spaces -bool false && killall Dock")
    }

    /// "Displays have separate Spaces" (com.apple.spaces spans-displays: missing/0 = separate).
    static var separateSpaces: Bool {
        let (rc, out) = shell("defaults read com.apple.spaces spans-displays")
        return rc != 0 || out == "0"
    }

    static func register() {
        let ipc = IPCServer.shared
        ipc.register("system mru-spaces", help: "system mru-spaces [fix] — rearrange-by-recent-use status (must be off)", onMain: false) { a in
            if a.first == "fix" { disableMRUSpaces(); Thread.sleep(forTimeInterval: 1.5) }
            return ["enabled": mruSpacesEnabled, "raw": shell("defaults read com.apple.dock mru-spaces").1]
        }
        ipc.register("system separate-spaces", help: "Displays have separate Spaces") { _ in separateSpaces }
    }
}
