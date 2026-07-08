import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// A live interactive session, as recorded in `~/.claude/sessions/<pid>.json`.
struct LiveSession: Sendable {
    let pid: Int32
    let sessionId: String
    let cwd: String
    let name: String?
    let nameSource: String?
    let startedAt: Date?
    let entrypoint: String?
    let version: String?
}

/// Reads the per-pid session registry and keeps only sessions whose process is still alive.
enum LiveSessionScanner {
    static func scan() -> [LiveSession] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: ClaudeHome.sessions,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var out: [LiveSession] = []
        for url in entries where url.pathExtension == "json" {
            guard
                let data = try? Data(contentsOf: url),
                let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                let sessionId = obj["sessionId"] as? String
            else { continue }

            let pid = (obj["pid"] as? NSNumber)?.int32Value
                ?? Int32(url.deletingPathExtension().lastPathComponent) ?? -1
            // Drop stale registry files whose process has exited.
            guard pid > 0, isAlive(pid) else { continue }

            let cwd = (obj["cwd"] as? String) ?? ""
            let started = (obj["startedAt"] as? NSNumber).map {
                Date(timeIntervalSince1970: $0.doubleValue / 1000.0)
            }
            out.append(LiveSession(
                pid: pid,
                sessionId: sessionId,
                cwd: cwd,
                name: obj["name"] as? String,
                nameSource: obj["nameSource"] as? String,
                startedAt: started,
                entrypoint: obj["entrypoint"] as? String,
                version: obj["version"] as? String
            ))
        }
        return out
    }

    /// `kill(pid, 0)` probe. Alive if it succeeds or fails with EPERM (exists, not ours to signal).
    static func isAlive(_ pid: Int32) -> Bool {
        #if canImport(Darwin)
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
        #else
        return false
        #endif
    }
}
