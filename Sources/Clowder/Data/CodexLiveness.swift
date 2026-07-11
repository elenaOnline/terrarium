import Foundation

/// A single read-only, global "is any Codex process around at all" gate.
///
/// Codex has no per-session OS process the way a Claude Code session does — every rollout lives
/// inside one ChatGPT.app / Codex.app process, so there is no `kill(pid, 0)` equivalent per agent.
/// This runs one `ps` and only ever answers a single yes/no question for the whole scan; it never
/// maps a process to a session, and never signals a process. See `CodexScanner` for how the gate is
/// combined with rollout mtime into the actual per-agent `isRunning` flag.
enum CodexLiveness {
    /// True iff any ChatGPT.app/Codex.app process (the app itself or one of its "Codex (Service)" /
    /// "Codex (Renderer)" helpers) is present in the process table.
    static func isCodexAppRunning() -> Bool {
        guard let raw = runPS() else { return false }
        for line in raw.split(separator: "\n") {
            if line.contains("/Applications/ChatGPT.app") || line.contains("/Applications/Codex.app") {
                return true
            }
        }
        return false
    }

    private static func runPS() -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-Aww", "-o", "command="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}
