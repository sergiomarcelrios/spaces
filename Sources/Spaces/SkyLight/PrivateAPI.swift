import AppKit
import ApplicationServices

/// All private SkyLight/CGS/HIServices symbols, resolved at runtime with dlsym.
/// A missing symbol leaves the property nil; callers degrade and `PrivateAPI.report()` logs it once.
enum PrivateAPI {
    typealias ConnID = Int32
    typealias FMainConnection = @convention(c) () -> ConnID
    typealias FCopyManagedDisplaySpaces = @convention(c) (ConnID) -> Unmanaged<CFArray>?
    typealias FGetActiveSpace = @convention(c) (ConnID) -> UInt64
    typealias FDisplayCurrentSpace = @convention(c) (ConnID, CFString) -> UInt64
    typealias FCopyActiveMenuBarDisplay = @convention(c) (ConnID) -> Unmanaged<CFString>?
    typealias FMoveWindowsToSpace = @convention(c) (ConnID, CFArray, UInt64) -> Void
    typealias FWindowsSpaces = @convention(c) (ConnID, CFArray, CFArray) -> Void
    typealias FCopySpacesForWindows = @convention(c) (ConnID, Int32, CFArray) -> Unmanaged<CFArray>?
    typealias FAXGetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    typealias FSpaceSetCompatID = @convention(c) (ConnID, UInt64, Int32) -> CGError
    typealias FSetWindowListWorkspace = @convention(c) (ConnID, UnsafePointer<CGWindowID>, Int32, Int32) -> CGError
    typealias FGetSymbolicHotKeyValue = @convention(c) (Int32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt32>) -> CGError
    typealias FIsSymbolicHotKeyEnabled = @convention(c) (Int32) -> Bool
    typealias FSetSymbolicHotKeyEnabled = @convention(c) (Int32, Bool) -> CGError

    private static let skylight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private(set) static var missing: [String] = []

    private static func load<T>(_ names: String..., as: T.Type) -> T? {
        for n in names {
            if let h = skylight, let p = dlsym(h, n) { return unsafeBitCast(p, to: T.self) }
            if let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), n) { return unsafeBitCast(p, to: T.self) } // RTLD_DEFAULT
        }
        missing.append(names.joined(separator: "/"))
        return nil
    }

    static let mainConnection = load("SLSMainConnectionID", "CGSMainConnectionID", as: FMainConnection.self)
    static let copyManagedDisplaySpaces = load("SLSCopyManagedDisplaySpaces", "CGSCopyManagedDisplaySpaces", as: FCopyManagedDisplaySpaces.self)
    static let getActiveSpace = load("SLSGetActiveSpace", "CGSGetActiveSpace", as: FGetActiveSpace.self)
    static let displayCurrentSpace = load("SLSManagedDisplayGetCurrentSpace", "CGSManagedDisplayGetCurrentSpace", as: FDisplayCurrentSpace.self)
    static let copyActiveMenuBarDisplay = load("SLSCopyActiveMenuBarDisplayIdentifier", "CGSCopyActiveMenuBarDisplayIdentifier", as: FCopyActiveMenuBarDisplay.self)
    static let moveWindowsToManagedSpace = load("SLSMoveWindowsToManagedSpace", "CGSMoveWindowsToManagedSpace", as: FMoveWindowsToSpace.self)
    static let addWindowsToSpaces = load("SLSAddWindowsToSpaces", "CGSAddWindowsToSpaces", as: FWindowsSpaces.self)
    static let removeWindowsFromSpaces = load("SLSRemoveWindowsFromSpaces", "CGSRemoveWindowsFromSpaces", as: FWindowsSpaces.self)
    static let copySpacesForWindows = load("SLSCopySpacesForWindows", "CGSCopySpacesForWindows", as: FCopySpacesForWindows.self)
    static let spaceSetCompatID = load("SLSSpaceSetCompatID", "CGSSpaceSetCompatID", as: FSpaceSetCompatID.self)
    static let setWindowListWorkspace = load("SLSSetWindowListWorkspace", "CGSSetWindowListWorkspace", as: FSetWindowListWorkspace.self)
    static let axGetWindow = load("_AXUIElementGetWindow", as: FAXGetWindow.self)
    static let getSymbolicHotKeyValue = load("CGSGetSymbolicHotKeyValue", "SLSGetSymbolicHotKeyValue", as: FGetSymbolicHotKeyValue.self)
    static let isSymbolicHotKeyEnabled = load("CGSIsSymbolicHotKeyEnabled", "SLSIsSymbolicHotKeyEnabled", as: FIsSymbolicHotKeyEnabled.self)
    static let setSymbolicHotKeyEnabled = load("CGSSetSymbolicHotKeyEnabled", "SLSSetSymbolicHotKeyEnabled", as: FSetSymbolicHotKeyEnabled.self)

    static var connection: ConnID { mainConnection?() ?? 0 }

    /// Touch every symbol once and log the missing ones.
    static func report() -> [String: Bool] {
        let all: [(String, Any?)] = [
            ("mainConnection", mainConnection), ("copyManagedDisplaySpaces", copyManagedDisplaySpaces),
            ("getActiveSpace", getActiveSpace), ("displayCurrentSpace", displayCurrentSpace),
            ("copyActiveMenuBarDisplay", copyActiveMenuBarDisplay), ("moveWindowsToManagedSpace", moveWindowsToManagedSpace),
            ("addWindowsToSpaces", addWindowsToSpaces), ("removeWindowsFromSpaces", removeWindowsFromSpaces),
            ("copySpacesForWindows", copySpacesForWindows), ("spaceSetCompatID", spaceSetCompatID),
            ("setWindowListWorkspace", setWindowListWorkspace), ("axGetWindow", axGetWindow),
            ("getSymbolicHotKeyValue", getSymbolicHotKeyValue), ("isSymbolicHotKeyEnabled", isSymbolicHotKeyEnabled),
            ("setSymbolicHotKeyEnabled", setSymbolicHotKeyEnabled),
        ]
        var r: [String: Bool] = [:]
        for (n, v) in all { r[n] = v != nil }
        if !missing.isEmpty { Log.warn("private API missing (features degrade): \(missing.joined(separator: ", "))") }
        return r
    }

    // MARK: convenience wrappers

    static func managedDisplaySpaces() -> [[String: Any]] {
        if Demo.on { return Demo.topology() }
        guard let f = copyManagedDisplaySpaces else { return [] }
        return (f(connection)?.takeRetainedValue() as? [[String: Any]]) ?? []
    }

    static func activeMenuBarDisplayUUID() -> String? {
        copyActiveMenuBarDisplay?(connection)?.takeRetainedValue() as String?
    }

    static func windowID(of element: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        guard let f = axGetWindow, f(element, &id) == .success, id != 0 else { return nil }
        return id
    }

    /// Space ids a window is on (mask 0x7 = all).
    static func spaces(forWindow wid: CGWindowID) -> [Int] {
        guard let f = copySpacesForWindows else { return [] }
        let arr = f(connection, 0x7, [NSNumber(value: wid)] as CFArray)?.takeRetainedValue() as? [NSNumber]
        return arr?.map(\.intValue) ?? []
    }

    static func moveWindows(_ ids: [CGWindowID], toSpace sid: Int) -> Bool {
        guard let f = moveWindowsToManagedSpace else { return false }
        f(connection, ids.map { NSNumber(value: $0) } as CFArray, UInt64(sid))
        return true
    }
}
