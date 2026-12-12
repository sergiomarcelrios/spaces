import Foundation
import SpacesCore

enum Paths {
    static var support: URL { IPC.supportDir }
    static func file(_ name: String) -> URL { support.appendingPathComponent(name) }
}

/// A value backed by a versioned JSON file in Application Support. Saves are debounced (or forced with `flush`).
final class Persisted<T: Codable> {
    private let store: JSONStore<T>
    private var pending: DispatchWorkItem?
    var value: T { didSet { scheduleSave() } }

    init(_ fileName: String, version: Int = 1, migrations: [Int: JSONStore<T>.Migration] = [:], default def: @autoclosure () -> T) {
        store = JSONStore(url: Paths.file(fileName), currentVersion: version, migrations: migrations)
        do {
            value = try store.load() ?? def()
        } catch {
            Log.error("persist: failed to load \(fileName): \(error) — backing up and using defaults")
            let bak = store.url.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.copyItem(at: store.url, to: bak)
            value = def()
        }
        AppModules.onTerminate.append { [weak self] in self?.flush() }
    }

    private func scheduleSave() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flush() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    func flush() {
        pending?.cancel(); pending = nil
        do { try store.save(value) } catch { Log.error("persist: save \(store.url.lastPathComponent) failed: \(error)") }
    }

    var url: URL { store.url }
}

enum Settings {
    static let store = Persisted<AppSettings>("settings.json", default: AppSettings())
    static var current: AppSettings {
        get { store.value }
        set { let old = store.value; store.value = newValue; if old != newValue { NotificationCenter.default.post(name: .settingsChanged, object: nil) } }
    }
}

extension Notification.Name {
    static let settingsChanged = Notification.Name("spaces.settingsChanged")
    static let spacesChanged = Notification.Name("spaces.spacesChanged")          // topology or records changed
    static let currentSpaceChanged = Notification.Name("spaces.currentSpaceChanged") // userInfo: display, from, to
}
