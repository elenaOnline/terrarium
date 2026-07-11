import Foundation

/// Everything `CodexScanner` needs from a single Codex rollout transcript
/// (`~/.codex/sessions/**/rollout-*.jsonl`).
struct ParsedCodexTranscript: Sendable {
    /// `payload.id` from the line-0 `session_meta` record — the stable identity. This is
    /// deliberately NOT `payload.session_id`, which is present on far fewer files and, for a
    /// forked/subagent thread, points at the *parent* thread rather than this file's own id.
    var id: String?
    /// Line-0 `session_meta.cwd`.
    var cwd: String?
    /// Line-0 top-level `timestamp`.
    var startedAt: Date?

    /// True iff line-0's `payload.source` is a dict containing the key `"subagent"`.
    var isSubagent = false
    /// Subagent-only: `payload.parent_thread_id` — links this child back to its parent's bare id.
    var parentThreadId: String?
    /// Subagent-only: `payload.agent_nickname` (e.g. "Gauss", "Ampere").
    var agentNickname: String?
    /// Subagent-only fallback label source: `payload.agent_path`.
    var agentPath: String?

    /// From the newest `turn_context` seen (see file note on the head/tail merge below).
    var model: String?
    var effort: String?
    var turnCwd: String?
    var workspaceRoots: [String] = []

    /// The first `user_message.message` seen — the title fallback ("FIRST user_message truncated").
    var firstPrompt: String?
    /// The newest `user_message.message` seen — the live "what are they working on" line.
    var lastPrompt: String?

    /// Newest timestamp seen anywhere in the bounded windows. `lastActivity` normally comes from a
    /// single file-mtime `stat` (see `CodexScanner`), not from parsing; this is a defensive fallback.
    var lastTimestamp: Date?

    var recentFiles: [RecentFile] = []
}

/// Streams a Codex `rollout-*.jsonl` transcript and pulls out identity, subagent linkage, the
/// runtime frame of reference (model/effort/cwd/workspace roots), prompts, and recently-touched
/// files.
///
/// Rollouts can reach 15 MB, and — verified locally — a single turn's tool output can itself run to
/// several MB, so we never read whole large files: we take a bounded window from the START (which
/// always holds line-0 `session_meta` and, verified across 73 local rollouts, the first
/// `user_message` within the first ~220 KB) and a bounded window from the END (which normally holds
/// the newest `turn_context`/`user_message`/`patch_apply_end`). The two windows are merged with the
/// tail taking priority for "newest" fields and the head as fallback — this is an honest bounded-read
/// approximation: a session whose only long-lived turn sits entirely outside both windows (verified
/// to happen on at least one very long single-turn local rollout) will report the head's older
/// snapshot rather than a mid-file one. That mirrors `TranscriptReader`'s own tail/head tolerance for
/// giant Claude transcripts. Read-only. Tolerant of partial/malformed lines (files are appended live).
enum CodexTranscriptReader {
    /// Read the whole file only below this size; above it, use head+tail windows.
    private static let wholeFileThreshold = 768 * 1024
    /// Tail window: normally enough to catch the newest turn_context / patch_apply_end / user_message.
    private static let tailBytes = 768 * 1024
    /// Head window: generous because Codex's line-0 `session_meta` carries a full system prompt
    /// (tens of KB) before the first `user_message`, which verified as far as ~220 KB deep locally.
    private static let headBytes = 512 * 1024
    private static let maxRecentFiles = 10

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Per-window accumulator. Fields are overwritten as later lines are ingested, so after a
    /// single ordered pass each holds the "newest seen in this window" value (first-write wins for
    /// `firstPrompt`, last-write wins for everything else).
    private struct Accumulator {
        var id: String?
        var cwd: String?
        var startedAt: Date?
        var isSubagent = false
        var parentThreadId: String?
        var agentNickname: String?
        var agentPath: String?

        var model: String?
        var effort: String?
        var turnCwd: String?
        var workspaceRoots: [String] = []

        var firstPrompt: String?
        var lastPrompt: String?
        var lastTimestamp: Date?

        var files: [(RecentFile, Int)] = []
    }

    static func read(url: URL) -> ParsedCodexTranscript {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0

        if size <= wholeFileThreshold {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return ParsedCodexTranscript() }
            var acc = Accumulator()
            var order = 0
            text.enumerateLines { line, _ in
                order += 1
                ingest(line: line, into: &acc, order: order)
            }
            return finalize(acc, fallback: nil)
        }

        var tailAcc = Accumulator()
        if let tail = readWindow(url: url, fromEnd: true, bytes: tailBytes) {
            var order = 0
            tail.enumerateLines { line, _ in
                order += 1
                ingest(line: line, into: &tailAcc, order: order)
            }
        }
        var headAcc = Accumulator()
        if let head = readWindow(url: url, fromEnd: false, bytes: headBytes) {
            var order = 0
            head.enumerateLines { line, _ in
                order += 1
                ingest(line: line, into: &headAcc, order: order)
            }
        }
        return finalize(tailAcc, fallback: headAcc)
    }

    // MARK: - line ingestion

    private static func ingest(line: String, into acc: inout Accumulator, order: Int) {
        guard let data = line.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return }

        let ts = (obj["timestamp"] as? String).flatMap(parseDate)
        if let ts { acc.lastTimestamp = maxDate(acc.lastTimestamp, ts) }

        switch obj["type"] as? String {
        case "session_meta":
            // A forked/subagent rollout's line 0 is its OWN identity, but verified locally: it can be
            // immediately followed by a second `session_meta` replaying the *parent* thread's own
            // record (the fork's "forked_from" history) — same `type`, different `id`/no
            // `parent_thread_id`. Only the first `session_meta` in a window is ever this file's own,
            // so identity fields are first-write-wins here (unlike everything else, which is newest-wins).
            guard acc.id == nil, let payload = obj["payload"] as? [String: Any] else { return }
            acc.id = payload["id"] as? String
            acc.cwd = payload["cwd"] as? String
            acc.startedAt = ts
            if let source = payload["source"] as? [String: Any], source["subagent"] != nil {
                acc.isSubagent = true
            }
            acc.parentThreadId = payload["parent_thread_id"] as? String
            acc.agentNickname = payload["agent_nickname"] as? String
            acc.agentPath = payload["agent_path"] as? String

        case "turn_context":
            guard let payload = obj["payload"] as? [String: Any] else { return }
            if let m = payload["model"] as? String, !m.isEmpty { acc.model = m }
            var effort = payload["effort"] as? String
            if effort == nil,
               let collab = payload["collaboration_mode"] as? [String: Any],
               let settings = collab["settings"] as? [String: Any] {
                effort = settings["reasoning_effort"] as? String
            }
            if let effort, !effort.isEmpty { acc.effort = effort }
            if let c = payload["cwd"] as? String, !c.isEmpty { acc.turnCwd = c }
            if let roots = payload["workspace_roots"] as? [String], !roots.isEmpty {
                acc.workspaceRoots = roots
            }

        case "event_msg":
            guard let payload = obj["payload"] as? [String: Any] else { return }
            switch payload["type"] as? String {
            case "user_message":
                guard let message = payload["message"] as? String, !message.isEmpty else { return }
                if acc.firstPrompt == nil { acc.firstPrompt = message }
                acc.lastPrompt = message
            case "patch_apply_end":
                guard let changes = payload["changes"] as? [String: Any] else { return }
                for (path, changeAny) in changes {
                    guard !path.isEmpty, let change = changeAny as? [String: Any],
                          let kind = change["type"] as? String else { continue }
                    let tool: String
                    switch kind {
                    case "add": tool = "Write"
                    case "delete": tool = "Delete"
                    default: tool = "Edit"   // "update"
                    }
                    acc.files.append((RecentFile(path: path, tool: tool, at: ts), order))
                }
            default:
                break
            }

        default:
            break
        }
    }

    // MARK: - merge

    private static func finalize(_ primary: Accumulator, fallback: Accumulator?) -> ParsedCodexTranscript {
        var result = ParsedCodexTranscript()
        // Identity / subagent linkage only ever appears on line 0, which only the head window (or a
        // whole-file single pass, passed as `primary` with `fallback == nil`) can see.
        result.id = primary.id ?? fallback?.id
        result.cwd = primary.cwd ?? fallback?.cwd
        result.startedAt = primary.startedAt ?? fallback?.startedAt
        result.isSubagent = primary.isSubagent || (fallback?.isSubagent ?? false)
        result.parentThreadId = primary.parentThreadId ?? fallback?.parentThreadId
        result.agentNickname = primary.agentNickname ?? fallback?.agentNickname
        result.agentPath = primary.agentPath ?? fallback?.agentPath

        result.model = primary.model ?? fallback?.model
        result.effort = primary.effort ?? fallback?.effort
        result.turnCwd = primary.turnCwd ?? fallback?.turnCwd
        result.workspaceRoots = !primary.workspaceRoots.isEmpty ? primary.workspaceRoots : (fallback?.workspaceRoots ?? [])

        result.firstPrompt = fallback?.firstPrompt ?? primary.firstPrompt
        result.lastPrompt = primary.lastPrompt ?? fallback?.lastPrompt ?? result.firstPrompt
        result.lastTimestamp = maxDate(primary.lastTimestamp, fallback?.lastTimestamp)

        result.recentFiles = dedupeMostRecent(primary.files + (fallback?.files ?? []))
        return result
    }

    // MARK: - byte windows (mirrors TranscriptReader's discipline)

    private static func readWindow(url: URL, fromEnd: Bool, bytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        guard size > 0 else { return nil }
        let window = UInt64(bytes)

        var data: Data
        if fromEnd {
            let start = size > window ? size - window : 0
            try? handle.seek(toOffset: start)
            data = (try? handle.readToEnd()) ?? Data()
            // Drop a leading partial line so the first parsed line is complete.
            if start > 0, let nl = data.firstIndex(of: 0x0A) {
                data = data.subdata(in: (nl + 1)..<data.endIndex)
            }
        } else {
            try? handle.seek(toOffset: 0)
            data = (try? handle.read(upToCount: bytes)) ?? Data()
            // Drop a trailing partial line.
            if UInt64(data.count) < size, let nl = data.lastIndex(of: 0x0A) {
                data = data.subdata(in: data.startIndex..<nl)
            }
        }
        return String(data: data, encoding: .utf8)
    }

    private static func dedupeMostRecent(_ files: [(RecentFile, Int)]) -> [RecentFile] {
        var latest: [String: (RecentFile, Int)] = [:]
        for (f, ord) in files {
            if let existing = latest[f.path], existing.1 >= ord { continue }
            latest[f.path] = (f, ord)
        }
        return latest.values
            .sorted { $0.1 > $1.1 }
            .prefix(maxRecentFiles)
            .map(\.0)
    }

    private static func parseDate(_ s: String) -> Date? {
        isoFractional.date(from: s) ?? isoPlain.date(from: s)
    }

    private static func maxDate(_ a: Date?, _ b: Date?) -> Date? {
        switch (a, b) {
        case let (a?, b?): return max(a, b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        default: return nil
        }
    }
}
