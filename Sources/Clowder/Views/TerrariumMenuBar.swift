import SwiftUI

/// The compact menu-bar panel: who's out right now, grouped by environment, with a button to open
/// the full board. The 90% surface — a quick glance and dismiss.
struct TerrariumMenuBar: View {
    @EnvironmentObject private var store: AgentStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL

    private var palette: Palette { Palette(scheme: colorScheme) }
    private var runningEnvs: [Habitat] {
        store.terrarium.environments.filter(\.hasRunning)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Terrarium").font(TerrariumFonts.redactionWordmark(18)).foregroundStyle(palette.ink)
                Spacer()
                Text(store.terrarium.runningCount == 0 ? "quiet" : "\(store.terrarium.runningCount) out")
                    .font(TerrariumFonts.mono(10)).foregroundStyle(palette.faint)
            }

            if runningEnvs.isEmpty {
                Text("No agents are out right now.")
                    .font(TerrariumFonts.mono(11)).foregroundStyle(palette.graphite).padding(.vertical, 4)
            } else {
                ForEach(runningEnvs) { env in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            BottleIcon(size: 11, color: env.tint.dot)
                            Text(env.name).font(TerrariumFonts.serif(11, semibold: true)).foregroundStyle(palette.graphite)
                        }
                        ForEach(env.agents.filter(\.isRunning)) { agent in
                            Button { AgentActions.open(agent, openURL: openURL) } label: { row(agent, env: env) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }

            Divider()
            Button {
                openWindow(id: "board"); NSApp.activate(ignoringOtherApps: true)
            } label: {
                HStack { Text("Open Dashboard").font(TerrariumFonts.mono(11, )); Spacer(); Text("⏎").foregroundStyle(palette.faint) }
                    .foregroundStyle(palette.ink)
            }.buttonStyle(.plain)
        }
        .padding(12)
        .frame(width: 300)
        .environment(\.palette, palette)
    }

    private func row(_ agent: Agent, env: Habitat) -> some View {
        HStack(spacing: 8) {
            CritterRowGlyph(color: palette.critter(for: env.tint), provider: agent.provider)
            Text(agent.displayName).font(TerrariumFonts.mono(11)).foregroundStyle(palette.ink).lineLimit(1)
            Spacer()
            Circle().fill(palette.running).frame(width: 6, height: 6)
            Text(Pretty.relative(agent.lastActivity)).font(TerrariumFonts.mono(9)).foregroundStyle(palette.faint)
        }
        .contentShape(Rectangle())
    }
}
