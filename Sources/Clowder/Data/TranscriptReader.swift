import Foundation

/// Everything Terrarium needs from a single session transcript (`<sessionId>.jsonl`).
struct ParsedTranscript: Sendable {
    var sessionId: String
    var cwd: String?
    var gitBranch: String?
    var title: String?
    var lastPrompt: String?
    var lastActivity: Date?
    var recentFiles: [RecentFile] = []
}

/// Streams a JSONL transcript and pulls out title, last prompt, cwd, git branch,
/// most-recent activity time, and the files the agent recently worked in.
///
/// Transcripts can be tens of MB, so we never read whole large files: recent state lives at the
/// TAIL, and the title (if anywhere) near the HEAD — so we read bounded windows of each.
/// Read-only. Tolerant of partial / malformed lines (transcripts are appended live).
enum TranscriptReader {
    private static let fileTools: Set<String> = ["Edit", "MultiEdit", "Write", "Read", "NotebookEdit"]
    private static let maxRecentFiles = 10

    /// Read the whole file only below this size; above it, use head+tail windows.
    private static let wholeFileThreshold = 768 * 1024
    private static let tailBytes = 512 * 1024
    private static let headBytes = 128 * 1024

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

    static func read(url: URL, sessionId: String) -> ParsedTranscript {
        var result = ParsedTranscript(sessionId: sessionId)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0

        if size <= wholeFileThreshold {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return result }
            var files: [(RecentFile, Int)] = []
            var order = 0
            text.enumerateLines { line, _ in
                order += 1
                ingest(line: line, into: &result, files: &files, order: order)
            }
            result.recentFiles = dedupeMostRecent(files)
            return result
        }

        // Large file: parse the tail for recent state, then (only if needed) the head for the title.
        if let tail = readWindow(url: url, fromEnd: true, bytes: tailBytes) {
            var files: [(RecentFile, Int)] = []
            var order = 0
            tail.enumerateLines { line, _ in
                order += 1
                ingest(line: line, into: &result, files: &files, order: order)
            }
            result.recentFiles = dedupeMostRecent(files)
        }
        if result.title == nil, let head = readWindow(url: url, fromEnd: false, bytes: headBytes) {
            head.enumerateLines { line, _ in
                guard result.title == nil,
                      let data = line.data(using: .utf8),
                      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      (obj["type"] as? String) == "ai-title",
                      let t = obj["aiTitle"] as? String, !t.isEmpty else { return }
                result.title = t
            }
        }
        return result
    }

    /// Parse one JSONL line into the accumulating result.
    private static func ingest(line: String, into result: inout ParsedTranscript,
                               files: inout [(RecentFile, Int)], order: Int) {
        guard let lineData = line.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any]
        else { return }

        switch obj["type"] as? String {
        case "ai-title":
            if let t = obj["aiTitle"] as? String, !t.isEmpty { result.title = t }
        case "last-prompt":
            if let p = obj["lastPrompt"] as? String, !p.isEmpty { result.lastPrompt = p }
        default:
            break
        }

        if let cwd = obj["cwd"] as? String, !cwd.isEmpty { result.cwd = cwd }
        if let branch = obj["gitBranch"] as? String, !branch.isEmpty { result.gitBranch = branch }

        let ts = (obj["timestamp"] as? String).flatMap(parseDate)
        if let ts { result.lastActivity = maxDate(result.lastActivity, ts) }

        if (obj["isSidechain"] as? Bool) == true { return }

        if let message = obj["message"] as? [String: Any],
           let content = message["content"] as? [[String: Any]] {
            for block in content where (block["type"] as? String) == "tool_use" {
                guard let tool = block["name"] as? String, fileTools.contains(tool),
                      let input = block["input"] as? [String: Any] else { continue }
                let path = (input["file_path"] as? String)
                    ?? (input["notebook_path"] as? String)
                    ?? (input["path"] as? String)
                guard let path, !path.isEmpty else { continue }
                files.append((RecentFile(path: path, tool: tool, at: ts), order))
            }
        }
    }

    /// Read a byte window from the start or end of the file, trimmed to whole lines.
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
