import Foundation

/// Small display-formatting helpers, kept UI-free so `--scan` can use them too.
enum Pretty {
    /// "claude-opus-4-8" -> "Opus 4.8", "claude-sonnet-5" -> "Sonnet 5", "default" -> "Default".
    /// Also prettifies Codex model ids: "gpt-5.5" -> "GPT-5.5", "gpt-5.6-sol" -> "GPT-5.6 Sol",
    /// "gpt-5.3-codex" -> "GPT-5.3 Codex".
    static func model(_ raw: String?) -> String? {
        guard var s = raw, !s.isEmpty else { return nil }
        if s == "default" { return "Default" }
        if s.hasPrefix("gpt-") {
            var rest = String(s.dropFirst("gpt-".count))
            // Drop a trailing date stamp like "-20251001", same convention Claude ids use.
            if let r = rest.range(of: #"-\d{6,}$"#, options: .regularExpression) {
                rest.removeSubrange(r)
            }
            let parts = rest.split(separator: "-").map(String.init)
            guard let version = parts.first, !version.isEmpty else { return "GPT" }
            let suffix = parts.dropFirst()
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")
            return suffix.isEmpty ? "GPT-\(version)" : "GPT-\(version) \(suffix)"
        }
        if s.hasPrefix("claude-") { s.removeFirst("claude-".count) }
        // Drop trailing date stamp like "-20251001".
        if let r = s.range(of: #"-\d{6,}$"#, options: .regularExpression) {
            s.removeSubrange(r)
        }
        let parts = s.split(separator: "-").map(String.init)
        guard let family = parts.first else { return s.capitalized }
        let versionBits = parts.dropFirst()
        let version = versionBits.joined(separator: ".")
        let familyName = family.prefix(1).uppercased() + family.dropFirst()
        return version.isEmpty ? familyName : "\(familyName) \(version)"
    }

    /// Effort token -> nicely capitalized ("xhigh" -> "Xhigh", "max" -> "Max"). nil for empty/none.
    /// Shared with Codex as-is: its verified tokens ("high", "medium", "xhigh") already capitalize correctly.
    static func effort(_ raw: String?) -> String? {
        guard let s = raw, !s.isEmpty, s != "none" else { return nil }
        if s == "xhigh" { return "XHigh" }
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    /// The last path component of a directory, tidied for display.
    static func projectName(from path: String) -> String {
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        let base = (trimmed as NSString).lastPathComponent
        return base.isEmpty ? trimmed : base
    }

    /// Human-friendly project title: strip a leading date token, turn separators into spaces, title-case.
    /// "07-02-2026_branding_cron" → "Branding Cron", "agent_dashboard" → "Agent Dashboard".
    static func projectTitle(from path: String) -> String {
        var base = projectName(from: path)
        // Strip a leading MM-DD-YYYY (or M-D-YYYY) date stamp and its trailing separator.
        if let r = base.range(of: #"^\d{1,2}-\d{1,2}-\d{4}[_-]?"#, options: .regularExpression) {
            base.removeSubrange(r)
        }
        let words = base
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .map { word -> String in
                let s = String(word)
                // Keep already-capitalized / numeric tokens as-is; otherwise Title-Case.
                if s.contains(where: \.isNumber) || s.first?.isUppercase == true { return s }
                return s.prefix(1).uppercased() + s.dropFirst()
            }
        let joined = words.joined(separator: " ")
        return joined.isEmpty ? projectName(from: path) : joined
    }

    /// A short, human path like "…/00-Projects/agent_dashboard".
    static func shortPath(_ path: String, keep: Int = 2) -> String {
        let comps = path.split(separator: "/").map(String.init)
        guard comps.count > keep else { return path }
        return "…/" + comps.suffix(keep).joined(separator: "/")
    }

    /// Compact relative time: "now", "2m", "1h", "3d", "2w".
    static func relative(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "—" }
        let s = max(0, now.timeIntervalSince(date))
        switch s {
        case ..<10: return "now"
        case ..<60: return "\(Int(s))s"
        case ..<3600: return "\(Int(s / 60))m"
        case ..<86_400: return "\(Int(s / 3600))h"
        case ..<604_800: return "\(Int(s / 86_400))d"
        default: return "\(Int(s / 604_800))w"
        }
    }
}
