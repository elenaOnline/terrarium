import Foundation

/// The runtime "frame of reference" for a live agent, parsed from its `ps` command line.
struct ProcessInfoBits: Sendable {
    var model: String?
    var effort: String?
    var ultracode: Bool = false
    var resumeSessionId: String?
    var addedDirs: [String] = []
}

/// Runs `ps` once and extracts the model / effort / ultracode / --add-dir flags per pid.
///
/// These flags are visible in the argv of each `.../claude-code/<ver>/claude.app/Contents/MacOS/claude`
/// process; we never touch the process itself, we just read what launched it.
enum ProcessEnricher {
    static func snapshot() -> [Int32: ProcessInfoBits] {
        guard let raw = runPS() else { return [:] }
        var map: [Int32: ProcessInfoBits] = [:]
        for line in raw.split(separator: "\n") {
            let trimmed = line.drop(while: { $0 == " " })
            guard let sp = trimmed.firstIndex(of: " ") else { continue }
            guard let pid = Int32(trimmed[..<sp]) else { continue }
            let command = String(trimmed[trimmed.index(after: sp)...])
            // Only the actual Claude Code agent processes carry these flags.
            guard command.contains("--output-format") || command.contains("--model") else { continue }
            map[pid] = parse(command: command)
        }
        return map
    }

    static func parse(command: String) -> ProcessInfoBits {
        var bits = ProcessInfoBits()
        bits.model = firstMatch(in: command, pattern: #"--model\s+(\S+)"#)
        bits.effort = firstMatch(in: command, pattern: #"--effort\s+(\S+)"#)
        bits.resumeSessionId = firstMatch(in: command, pattern: #"--resume\s+([0-9a-fA-F-]{8,})"#)
        if let settings = firstMatch(in: command, pattern: #"--settings\s+(\{[^}]*\})"#),
           let data = settings.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            bits.ultracode = (obj["ultracode"] as? Bool) ?? false
        }
        bits.addedDirs = allMatches(in: command, pattern: #"--add-dir\s+(\S+(?:\s\S+)*?)(?=\s--|\s*$)"#)
        return bits
    }

    // MARK: - regex helpers

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    private static func allMatches(in text: String, pattern: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return re.matches(in: text, range: range).compactMap { m in
            guard m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: text) else { return nil }
            return String(text[r]).trimmingCharacters(in: .whitespaces)
        }
    }

    private static func runPS() -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        // -A all processes, -ww unlimited-width command so long argv isn't truncated.
        proc.arguments = ["-Aww", "-o", "pid=,command="]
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
