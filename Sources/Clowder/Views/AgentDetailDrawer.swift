import SwiftUI

/// The trailing (right-hand) detail drawer: everything the popover omits, for the selected agent.
///
/// Re-resolves its `Agent` by id on every render — from `store.terrarium.allAgents`, exactly like
/// `BoardView.agent(for:)` — and never caches a copy, so timestamps, recent files and subagent
/// activity stay live across every publish. When the selected id is set but no longer present in the
/// snapshot (a transient drop, or a pruned session), the panel stays open with a quiet "moved on"
/// state instead of disappearing; if the id reappears later it simply repopulates.
struct AgentDetailDrawer: View {
    @ObservedObject var store: AgentStore

    @Environment(\.palette) private var palette
    @Environment(\.glassOpacity) private var glassOpacity
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.openURL) private var openURL

    static let width: CGFloat = 340

    private var now: Date { store.board.now }

    private var agent: Agent? {
        guard let id = store.selectedAgentID else { return nil }
        return store.terrarium.allAgents.first { $0.id == id }
    }
    /// The habitat containing the selected agent, resolved the same way — used for its tint + name.
    private var habitat: Habitat? {
        guard let agent else { return nil }
        return store.terrarium.environments.first { env in env.agents.contains { $0.id == agent.id } }
    }
    private var tint: EnvTint { habitat?.tint ?? .slate }

    var body: some View {
        Group {
            if let agent {
                populated(agent)
            } else if store.selectedAgentID != nil {
                movedOn
            }
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.trailing, 22)
        .padding(.top, 96)     // clears the hidden-title-bar drag region + the header wordmark
        .padding(.bottom, 22)
    }

    // MARK: populated

    @ViewBuilder
    private func populated(_ agent: Agent) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(agent)
                .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 12)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    taskSection(agent)
                    locationSection(agent)
                    // Show runtime whenever there's model/effort to show — not only when running.
                    // Claude only knows model/effort for a live process (so idle Claude still hides it),
                    // but Codex reads them from turn_context and they persist while idle, so an idle
                    // Codex agent still surfaces its model/effort here (equivalence with the popover/CLI).
                    if agent.isRunning || agent.prettyModel != nil || agent.prettyEffort != nil {
                        runtimeSection(agent)
                    }
                    recentFilesSection(agent)
                    helpersSection(agent)
                    footer(agent)
                }
                .padding(.horizontal, 16).padding(.bottom, 18)
            }
            .scrollIndicators(.hidden)
        }
        .background(drawerGlass)
    }

    // MARK: identity header

    @ViewBuilder
    private func header(_ agent: Agent) -> some View {
        let status = AgentStatus.of(agent, now: now)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                CritterView(status: status, color: palette.critter(for: tint), seed: Bounce.seed(agent.sessionId), provider: agent.provider)
                    .frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text(agent.displayName)
                        .font(TerrariumFonts.serif(18, semibold: true))
                        .foregroundStyle(palette.ink)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Circle().fill(status.dotColor(palette)).frame(width: 7, height: 7)
                            Text(status.label).font(TerrariumFonts.mono(11)).foregroundStyle(palette.graphite)
                        }
                        HStack(spacing: 3) {
                            Image(systemName: agent.isCustomNamed ? "pencil.circle.fill" : "sparkles")
                                .font(.system(size: 8.5))
                            Text(agent.isCustomNamed ? "named" : "auto")
                                .font(TerrariumFonts.mono(9))
                        }
                        .foregroundStyle(palette.faint)
                        Text(agent.provider.noun.lowercased())
                            .font(TerrariumFonts.mono(9))
                            .foregroundStyle(palette.faint)
                    }
                }
                Spacer(minLength: 0)
                closeButton
            }
            if agent.isRunning || agent.provider == .codex {
                Button { AgentActions.open(agent, openURL: openURL) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: agent.provider == .claude ? "arrow.up.forward.app.fill" : "folder.fill")
                            .font(.system(size: 11))
                        Text(agent.provider == .claude ? "Open in Claude" : "Reveal Folder in Finder")
                            .font(TerrariumFonts.mono(12))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(palette.indigo, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var closeButton: some View {
        Button { store.clearSelection() } label: {
            Image(systemName: "xmark.circle.fill").font(.system(size: 16))
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.faint)
        .help("Close")
    }

    // MARK: task

    @ViewBuilder
    private func taskSection(_ agent: Agent) -> some View {
        section("Task") {
            Text(agent.title ?? agent.displayName)
                .font(TerrariumFonts.serif(14, semibold: true))
                .foregroundStyle(palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let branch = agent.gitBranch {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 8))
                    Text(branch).font(TerrariumFonts.mono(10))
                }
                .foregroundStyle(palette.graphite)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(palette.wash, in: Capsule())
            }
            Text(promptText(agent))
                .font(.system(size: 12).italic())
                .foregroundStyle(palette.graphite)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    private func promptText(_ agent: Agent) -> String {
        if let p = agent.lastPrompt, !p.isEmpty { return "❯ \(p)" }
        return "just getting settled…"
    }

    // MARK: location

    @ViewBuilder
    private func locationSection(_ agent: Agent) -> some View {
        section("Location") {
            if let habitat {
                Text(habitat.name).font(TerrariumFonts.mono(11)).foregroundStyle(palette.graphite)
            }
            pathRow(agent.cwd, showCopy: true)
            if !agent.addedDirs.isEmpty {
                Text("can also see").font(TerrariumFonts.mono(9)).foregroundStyle(palette.faint).padding(.top, 2)
                ForEach(agent.addedDirs, id: \.self) { dir in
                    pathRow(dir, showCopy: false)
                }
            }
        }
    }

    private func pathRow(_ path: String, showCopy: Bool) -> some View {
        HStack(spacing: 6) {
            Text(path)
                .font(TerrariumFonts.mono(11))
                .foregroundStyle(palette.ink)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Button { AgentActions.revealFolder(path) } label: {
                Image(systemName: "folder").font(.system(size: 10))
            }.buttonStyle(.plain).foregroundStyle(palette.faint).help("Reveal in Finder")
            if showCopy {
                Button { AgentActions.copy(path) } label: {
                    Image(systemName: "doc.on.doc").font(.system(size: 10))
                }.buttonStyle(.plain).foregroundStyle(palette.faint).help("Copy path")
            }
        }
    }

    // MARK: runtime

    @ViewBuilder
    private func runtimeSection(_ agent: Agent) -> some View {
        section("Runtime") {
            VStack(alignment: .leading, spacing: 5) {
                if let model = agent.prettyModel { runtimeRow("model", model) }
                if let effort = agent.prettyEffort { runtimeRow("effort", effort) }
                if agent.ultracode { runtimeRow("ultracode", "on") }
                runtimeRow("started", agoText(agent.startedAt))
                runtimeRow("spoke", agoText(agent.lastActivity))
            }
        }
    }
    private func runtimeRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(label).font(TerrariumFonts.mono(10)).foregroundStyle(palette.faint).frame(width: 58, alignment: .leading)
            Text(value).font(TerrariumFonts.mono(11)).foregroundStyle(palette.graphite)
        }
    }

    // MARK: recent files

    @ViewBuilder
    private func recentFilesSection(_ agent: Agent) -> some View {
        section("Recent files · \(agent.recentFiles.count)") {
            if agent.recentFiles.isEmpty {
                Text("No files touched yet.").font(TerrariumFonts.mono(10)).foregroundStyle(palette.faint)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(agent.recentFiles.enumerated()), id: \.offset) { _, file in
                        Button { AgentActions.revealFile(file.path) } label: {
                            HStack(spacing: 7) {
                                Image(systemName: symbol(for: file.kind))
                                    .font(.system(size: 10)).foregroundStyle(palette.faint).frame(width: 14)
                                Text(file.fileName)
                                    .font(TerrariumFonts.mono(11)).foregroundStyle(palette.ink)
                                    .lineLimit(1).truncationMode(.head)
                                Spacer(minLength: 4)
                                Text(file.tool).font(TerrariumFonts.mono(9)).foregroundStyle(palette.faint)
                                Text(agoText(file.at)).font(TerrariumFonts.mono(9)).foregroundStyle(palette.faint)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
    private func symbol(for kind: RecentFile.Kind) -> String {
        switch kind {
        case .edit: return "pencil"
        case .write: return "square.and.pencil"
        case .read: return "doc.text"
        case .notebook: return "book.closed"
        }
    }

    // MARK: helpers (subagents)

    @ViewBuilder
    private func helpersSection(_ agent: Agent) -> some View {
        let liveIDs = Set(agent.liveSubagents(now: now).map(\.id))
        section("Helpers · \(liveIDs.count)/\(agent.subagentCount)") {
            if agent.subagents.isEmpty {
                Text("No helpers spun up yet.").font(TerrariumFonts.mono(10)).foregroundStyle(palette.faint)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(agent.subagents.enumerated()), id: \.offset) { _, sub in
                        HStack(spacing: 8) {
                            ChildHead(color: palette.critter(for: tint), seed: Bounce.seed(sub.id), provider: sub.provider)
                                .frame(width: 20, height: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(sub.label ?? "helper").font(TerrariumFonts.mono(11)).foregroundStyle(palette.ink)
                                Text(liveIDs.contains(sub.id) ? "working" : "idle")
                                    .font(TerrariumFonts.mono(9)).foregroundStyle(palette.faint)
                            }
                            Spacer(minLength: 4)
                            Text(agoText(sub.lastActivity)).font(TerrariumFonts.mono(9)).foregroundStyle(palette.faint)
                        }
                    }
                }
            }
        }
    }

    // MARK: footer

    @ViewBuilder
    private func footer(_ agent: Agent) -> some View {
        HStack(spacing: 6) {
            Text(agent.displaySessionId)
                .font(TerrariumFonts.mono(9)).foregroundStyle(palette.faint)
                .lineLimit(1).truncationMode(.middle)
            Button { AgentActions.copy(agent.sessionId) } label: {
                Image(systemName: "doc.on.doc").font(.system(size: 9))
            }.buttonStyle(.plain).foregroundStyle(palette.faint).help("Copy session id")
        }
        .padding(.top, 4)
    }

    // MARK: moved-on empty state

    private var movedOn: some View {
        let provider = AgentProvider.from(id: store.selectedAgentID ?? "")
        return VStack(spacing: 10) {
            Spacer(minLength: 30)
            CritterView(status: .asleep, color: palette.faint, scale: 1.2, provider: provider)
            Text("This \(provider.noun) has moved on.")
                .font(TerrariumFonts.serif(15)).foregroundStyle(palette.ink)
            Text("It'll reappear here if it comes back.")
                .font(TerrariumFonts.mono(11)).foregroundStyle(palette.faint)
                .multilineTextAlignment(.center)
            Button { store.clearSelection() } label: {
                Text("Close").font(TerrariumFonts.mono(11)).foregroundStyle(palette.graphite)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(palette.wash, in: Capsule())
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20).padding(.vertical, 20)
        .background(drawerGlass)
    }

    // MARK: shared bits

    private func agoText(_ date: Date?) -> String {
        let rel = Pretty.relative(date, now: now)
        guard date != nil else { return rel }   // Pretty.relative already renders nil as "—"
        return rel == "now" ? "just now" : "\(rel) ago"
    }

    /// A labeled section: a small faint mono caption over its content, in a consistent stack.
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(TerrariumFonts.mono(10))
                .tracking(0.6)
                .foregroundStyle(palette.faint)
            content()
        }
    }

    /// The app's glass vocabulary (the `popoverGlass` family: frosted thin material floored via
    /// `max` with `glassOpacity`, white stroke, navy shadow), rounded to `TerraGeometry.envRadius`.
    /// Under `accessibilityReduceTransparency`, a solid palette surface stands in for the material.
    @ViewBuilder
    private var drawerGlass: some View {
        let shape = RoundedRectangle(cornerRadius: TerraGeometry.envRadius, style: .continuous)
        if reduceTransparency {
            shape.fill(palette.ground)
                .overlay(shape.strokeBorder(palette.line, lineWidth: 1))
        } else {
            shape.fill(.thinMaterial.opacity(max(0.5, glassOpacity)))
                .overlay(shape.strokeBorder(.white.opacity(palette.isDark ? 0.14 : 0.6), lineWidth: 1))
                .shadow(color: palette.shadow.opacity(0.34), radius: 24, y: 14)
                .shadow(color: palette.shadow.opacity(0.16), radius: 6, y: 3)
        }
    }
}
