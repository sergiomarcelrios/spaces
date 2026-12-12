import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"
    static let build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "0"
    let launchedAt = Date()

    func applicationDidFinishLaunching(_ note: Notification) {
        // Single instance: give an old copy (e.g. one quitting during install) 3 s to exit, else leave.
        let others = { NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != getpid() && !$0.isTerminated } }
        let deadline = Date().addingTimeInterval(3)
        while !Demo.on && !others().isEmpty && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        if !Demo.on, let o = others().first {
            Log.warn("another instance is running (pid \(o.processIdentifier)) — exiting")
            exit(0)
        }
        Demo.resetIfSnapshotting()
        Log.info("launch v\(Self.version) (\(Self.build)) pid=\(getpid()) path=\(Bundle.main.bundlePath) ax=\(Permissions.accessibility)")
        IPCServer.shared.start()
        registerCoreCommands()
        StatusBarController.shared.install()
        AppModules.startAll()
        IPCServer.shared.markReady()

        if Demo.on { Demo.start(); return }  // no permission prompts, onboarding or login item in demo mode
        if !Permissions.accessibility {
            Permissions.requestAccessibility()
        }
        if !Settings.current.onboardingDone || !Permissions.accessibility { OnboardingWindow.show() }
        Permissions.whenAccessibilityGranted {
            Log.info("accessibility granted")
            AppModules.accessibilityGranted()
        }
        let firstRunKey = "didConfigureLoginItem"
        if !UserDefaults.standard.bool(forKey: firstRunKey) {
            LoginItem.set(true)
            UserDefaults.standard.set(true, forKey: firstRunKey)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModules.terminate()
        Log.info("terminate")
    }

    private func registerCoreCommands() {
        let ipc = IPCServer.shared
        ipc.register("ping", help: "liveness") { _ in "pong" }
        ipc.register("app info", help: "version, pid, permissions") { [launchedAt] _ in
            [
                "version": Self.version, "build": Self.build, "pid": Int(getpid()),
                "bundlePath": Bundle.main.bundlePath,
                "accessibility": Permissions.accessibility,
                "screenRecording": Permissions.screenRecording,
                "loginItem": LoginItem.statusDescription,
                "uptime": Date().timeIntervalSince(launchedAt),
                "rssMB": Double(Self.residentMemory()) / 1_048_576,
                "footprintMB": Double(Self.footprintMemory()) / 1_048_576,
            ] as [String: Any]
        }
        ipc.register("app quit", help: "terminate the app") { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { NSApp.terminate(nil) }
            return "bye"
        }
        ipc.register("app request-ax", help: "show Accessibility prompt") { _ in Permissions.requestAccessibility() }
        ipc.register("login-item", help: "login-item [on|off] — status / set") { args in
            if let a = args.first { LoginItem.set(a == "on") }
            return LoginItem.statusDescription
        }
        ipc.register("menubar", help: "status item frame + window number + title") { _ in
            let sb = StatusBarController.shared
            return [
                "visible": sb.item.isVisible,
                "windowNumber": sb.windowNumber,
                "frame": sb.buttonFrame.map { ["x": $0.minX, "y": $0.minY, "w": $0.width, "h": $0.height] } ?? NSNull(),
                "title": sb.item.button?.attributedTitle.string ?? "",
                "hasImage": sb.item.button?.image != nil,
            ] as [String: Any]
        }
        ipc.register("menubar menu", help: "titles of the dropdown menu items") { _ in
            let menu = NSMenu()
            for b in StatusBarController.shared.menuBuilders { b(menu) }
            return Self.describe(menu)
        }
    }

    static func describe(_ menu: NSMenu) -> [Any] {
        menu.items.map { mi -> Any in
            if mi.isSeparatorItem { return "---" }
            if let sub = mi.submenu { return [mi.title: describe(sub)] }
            return mi.title
        }
    }

    static func residentMemory() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? info.resident_size : 0
    }

    /// Physical footprint (what Activity Monitor's "Memory" column and jetsam use): this process's dirty + compressed
    /// memory. Unlike RSS it does not count clean pages of shared system frameworks (SwiftUI/AppKit __TEXT, __OBJC_RO…),
    /// which RSS picks up the first time a view touches them (+30 MB on the first Quick Switcher open, ~+1 MB footprint).
    static func footprintMemory() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? info.phys_footprint : 0
    }
}

/// Feature modules plug in here so AppDelegate stays small.
enum AppModules {
    static var onStart: [() -> Void] = []
    static var onAccessibility: [() -> Void] = []
    static var onTerminate: [() -> Void] = []

    static func startAll() {
        Modules.register()
        onStart.forEach { $0() }
    }
    static func accessibilityGranted() { onAccessibility.forEach { $0() } }
    static func terminate() { onTerminate.forEach { $0() } }
}
