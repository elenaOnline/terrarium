import SwiftUI

/// Publishes the bounds of the currently-hovered agent so the board can float one popover above it.
struct HoverAnchorKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { current, _ in current })
    }
}

/// The hover popover: task title (serif), branch + "spoke", the latest line, recent files, path.
struct AgentPopover: View {
    let agent: Agent
    let now: Date
    @Environment(\.palette) private var palette

    private var recentFiles: [RecentFile] { Array(agent.recentFiles.prefix(4)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(agent.title ?? agent.displayName)
                .font(TerrariumFonts.serif(15, semibold: true))
                .foregroundStyle(palette.ink)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                if let branch = agent.gitBranch {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.triangle.branch").font(.system(size: 8))
                        Text(branch).font(TerrariumFonts.mono(10))
                    }
                    .foregroundStyle(palette.graphite)
                    .padding(.horizontal, 5).padding(.vertical, 1.5)
                    .background(palette.wash, in: Capsule())
                }
                Text(spokeText).font(TerrariumFonts.mono(10)).foregroundStyle(palette.faint)
            }

            Divider().overlay(palette.line)

            Text(lineText)
                .font(.system(size: 11).italic())
                .foregroundStyle(palette.graphite)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if !recentFiles.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(recentFiles) { file in
                        Button { AgentActions.revealFile(file.path) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "doc").font(.system(size: 9)).foregroundStyle(palette.faint)
                                Text(file.fileName).font(TerrariumFonts.mono(10)).foregroundStyle(palette.ink)
                                    .lineLimit(1).truncationMode(.head)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }

            if !agent.addedDirs.isEmpty {
                Text("can also see").font(.system(size: 9.5, weight: .medium)).foregroundStyle(palette.faint)
                ForEach(agent.addedDirs, id: \.self) { dir in
                    Button { AgentActions.revealFolder(dir) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "folder").font(.system(size: 9)).foregroundStyle(palette.indigo.opacity(0.8))
                            Text(Pretty.shortPath(dir, keep: 2)).font(TerrariumFonts.mono(10))
                                .foregroundStyle(palette.graphite).lineLimit(1).truncationMode(.middle)
                        }
                    }.buttonStyle(.plain)
                }
            }

            Text(Pretty.shortPath(agent.cwd, keep: 3))
                .font(TerrariumFonts.mono(10)).foregroundStyle(palette.faint)
                .lineLimit(1).truncationMode(.middle)

            metaFooter
        }
        .padding(14)
        .frame(width: 264, alignment: .leading)
        .popoverGlass(palette)
    }

    @ViewBuilder private var metaFooter: some View {
        let bits: [String] = {
            // Only tag the provider when it isn't the (still overwhelmingly common) Claude default —
            // keeps an all-Claude board's popovers exactly as quiet as before.
            var b: [String] = agent.provider == .codex ? [agent.provider.noun] : []
            if let m = agent.prettyModel { b.append(m) }
            if let e = agent.prettyEffort { b.append(e) }
            if agent.ultracode { b.append("ultracode") }
            let live = agent.liveSubagents(now: now).count
            if live > 0 { b.append("\(live) working") }
            else if agent.subagentCount > 0 { b.append("\(agent.subagentCount) helpers") }
            return b
        }()
        if !bits.isEmpty {
            Text(bits.joined(separator: " · "))
                .font(TerrariumFonts.mono(9.5)).foregroundStyle(palette.faint)
        }
    }

    private var spokeText: String {
        let rel = Pretty.relative(agent.lastActivity, now: now)
        return rel == "now" ? "spoke just now" : "spoke \(rel) ago"
    }
    private var lineText: String {
        if let p = agent.lastPrompt, !p.isEmpty { return "❯ \(p)" }
        return "just getting settled…"
    }
}
