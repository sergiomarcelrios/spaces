import Foundation
import SpacesCore

// spacesctl — debug CLI for the running Spaces app.
// Usage: spacesctl <command...>   e.g. `spacesctl space goto 3`, `spacesctl state dump`
// Prints the JSON result; exit code 0 on ok, 1 on app error, 2 on connection error.

var args = Array(CommandLine.arguments.dropFirst())
var raw = false
if args.first == "--raw" { raw = true; args.removeFirst() }
if args.isEmpty || args == ["help"] || args == ["--help"] { args = ["help"] }

do {
    let data = try IPC.send(args)
    if raw {
        FileHandle.standardOutput.write(data)
        print()
        exit(0)
    }
    guard let obj = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] else {
        FileHandle.standardError.write("bad response\n".data(using: .utf8)!)
        exit(1)
    }
    if obj["ok"] as? Bool == true {
        let result = obj["result"] ?? NSNull()
        if let s = result as? String {
            print(s)
        } else if JSONSerialization.isValidJSONObject(result) {
            let out = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
            print(String(data: out, encoding: .utf8)!)
        } else {
            print(result)
        }
        exit(0)
    } else {
        FileHandle.standardError.write("error: \(obj["error"] ?? "unknown")\n".data(using: .utf8)!)
        exit(1)
    }
} catch {
    FileHandle.standardError.write("error: \(error)\n".data(using: .utf8)!)
    exit(2)
}
