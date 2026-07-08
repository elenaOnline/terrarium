import SwiftUI

/// The full board: a glassy-white desk holding a bento of environments, with a fixed wordmark
/// header, a floating hover popover, and the sleeping environments tucked into a disclosure.
struct BoardView: View {
    @EnvironmentObject private var store: AgentStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredID: String?
    @State private var showAsleep = false
    @State private var showDisplay = false

    private var palette: Palette { Palette(scheme: colorScheme) }
    private var visibleWindow: TimeInterval { store.sleepLookbackDays * 86_400 }

    private func parentDir(_ path: String) -> String { (path as NSString).deletingLastPathComponent }

    /// activeEnvs grouped by parent directory, preserving the sorted order (siblings already adjacent).
    private var parentGroups: [(key: String, envs: [Habitat])] {
        var order: [String] = []
        var map: [String: [Habitat]] = [:]
        for env in activeEnvs {
            let p = parentDir(env.path)
            if map[p] == nil { order.append(p) }
            map[p, default: []].append(env)
        }
        return order.map { (key: $0, envs: map[$0]!) }
    }

    private var activeEnvs: [Habitat] {
        let now = Date()
        var envs = store.terrarium.environments.filter { env in
            env.hasRunning || (env.mostRecentActivity.map { now.timeIntervalSince($0) < visibleWindow } ?? false)
        }
        // "Hide sleeping": drop individual stale Claudes even inside a live environment, and any
        // environment left empty by that filter.
        if store.hideStaleSleepers {
            envs = envs.compactMap { env in
                env.filteringAgents { $0.isRunning || $0.respondedRecently(within: visibleWindow, now: now) }
            }
        }
        // Group siblings under the same parent directory; float parents that have activity to the top.
        let liveParents = Set(envs.filter(\.hasRunning).map { parentDir($0.path) })
        return envs.sorted { a, b in
            let pa = parentDir(a.path), pb = parentDir(b.path)
            let la = liveParents.contains(pa), lb = liveParents.contains(pb)
            if la != lb { return la }
            if pa != pb { return pa < pb }
            if a.hasRunning != b.hasRunning { return a.hasRunning }
            if a.count != b.count { return a.count > b.count }
            return (a.mostRecentActivity ?? .distantPast) > (b.mostRecentActivity ?? .distantPast)
        }
    }
    private var asleepEnvs: [Habitat] {
        // When hiding stale sleepers, the fully-asleep drawer disappears too (nothing in it is recent).
        if store.hideStaleSleepers { return [] }
        let active = Set(activeEnvs.map(\.id))
        return store.terrarium.environments.filter { !active.contains($0.id) }
    }

    var body: some View {
        ZStack {
            desk
            VStack(spacing: 0) {
                header
                    .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 18)
                // Coarse tick: status changes slowly and the scan already refreshes every 4s, so a
                // fast tick would only re-pack the bin-packed board for nothing.
                TimelineView(.periodic(from: .now, by: 10)) { ctx in
                    content(now: ctx.date)
                }
            }
        }
        .environment(\.palette, palette)
        .environment(\.ditherOpacity, store.ditherOpacity)
        .environment(\.glassOpacity, store.glassOpacity)
        .environment(\.ditherBlur, store.ditherBlur)
        .environment(\.ditherGrain, store.ditherGrain)
        .frame(minWidth: 520, minHeight: 460)
        .preferredColorScheme(forcedScheme)
    }

    /// Test hook: `CLOWDER_FORCE_SCHEME=dark|light` pins the appearance for screenshots.
    private var forcedScheme: ColorScheme? {
        switch ProcessInfo.processInfo.environment["CLOWDER_FORCE_SCHEME"] {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }

    private var desk: some View {
        ZStack {
            LinearGradient(stops: [
                .init(color: palette.deskTop, location: 0),
                .init(color: palette.deskMid, location: 0.40),
                .init(color: palette.deskBottom, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            DeskDots(color: palette.deskDot)
            RadialGradient(colors: [palette.deskBloom, .clear],
                           center: UnitPoint(x: 0.86, y: 0.12), startRadius: 0, endRadius: 640)
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            HStack(alignment: .lastTextBaseline, spacing: 12) {
                Text("Terrarium")
                    .font(TerrariumFonts.redactionWordmark(46))
                    .foregroundStyle(palette.ink)
                Text("\(store.terrarium.allAgents.count) agents · \(store.terrarium.environmentCount) environments")
                    .font(TerrariumFonts.mono(11))
                    .foregroundStyle(palette.faint)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            sleepControls
            appearanceButton
            runningPill
            refreshButton
        }
    }

    /// How far back sleeping Claudes are shown (1–7 days), with the "hide sleeping" toggle underneath.
    private var sleepControls: some View {
        let days = Int(store.sleepLookbackDays)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "moon.zzz.fill").font(.system(size: 12)).foregroundStyle(palette.graphite)
                Slider(value: $store.sleepLookbackDays, in: 1...7, step: 1)
                    .frame(width: 104)
                    .tint(palette.indigo)
                Text("\(days)d")
                    .font(TerrariumFonts.mono(11)).foregroundStyle(palette.graphite)
                    .frame(width: 20, alignment: .leading)
            }
            .help("How far back to show sleeping Claudes")
            Toggle(isOn: $store.hideStaleSleepers) {
                Text("hide sleeping").font(TerrariumFonts.mono(10)).foregroundStyle(palette.faint)
            }
            .toggleStyle(.switch).controlSize(.mini).tint(palette.indigo)
            .help("Hide Claudes idle longer than \(days) day\(days == 1 ? "" : "s") — even inside a live environment")
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(palette.line).frame(width: 1, height: 34).offset(x: 9)
        }
        .padding(.trailing, 5)
    }

    /// Appearance dials: dither opacity and global glass opacity, in a small popover.
    private var appearanceButton: some View {
        Button { showDisplay.toggle() } label: {
            Image(systemName: "slider.horizontal.3").font(.system(size: 12, weight: .medium))
        }
        .buttonStyle(.plain).foregroundStyle(palette.graphite).help("Glass & dither")
        .popover(isPresented: $showDisplay, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Appearance").font(TerrariumFonts.redactionName(15)).foregroundStyle(palette.ink)
                opacityRow("Dither", value: $store.ditherOpacity)
                opacityRow("Dither blur", value: $store.ditherBlur)
                sizeRow("Dither size", value: $store.ditherGrain)
                opacityRow("Glass", value: $store.glassOpacity)
            }
            .padding(18).frame(width: 250)
        }
    }

    private func opacityRow(_ label: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(TerrariumFonts.mono(11)).foregroundStyle(palette.graphite)
                Spacer()
                Text("\(Int((value.wrappedValue * 100).rounded()))%")
                    .font(TerrariumFonts.mono(11)).foregroundStyle(palette.faint)
            }
            Slider(value: value, in: 0...1).tint(palette.indigo)
        }
    }

    private func sizeRow(_ label: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(TerrariumFonts.mono(11)).foregroundStyle(palette.graphite)
                Spacer()
                Text("\(Int(value.wrappedValue.rounded()))").font(TerrariumFonts.mono(11)).foregroundStyle(palette.faint)
            }
            Slider(value: value, in: 1...5, step: 1).tint(palette.indigo)
        }
    }

    private var runningPill: some View {
        HStack(spacing: 6) {
            Circle().fill(palette.running).frame(width: 7, height: 7)
            Text("\(store.terrarium.runningCount) running")
                .font(TerrariumFonts.mono(11)).foregroundStyle(palette.graphite)
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(palette.wash, in: Capsule())
    }

    private var refreshButton: some View {
        Button { Task { await store.refresh() } } label: {
            Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .medium))
        }
        .buttonStyle(.plain).foregroundStyle(palette.graphite).help("Refresh")
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                if !store.hasLoaded {
                    centered { ProgressView().controlSize(.small); Text("gathering your Claudes…").font(TerrariumFonts.mono(11)).foregroundStyle(palette.faint) }
                } else if activeEnvs.isEmpty && asleepEnvs.isEmpty {
                    centered { CritterView(status: .asleep, color: palette.faint, scale: 1.4); Text("No Claudes have moved in yet.").font(TerrariumFonts.serif(15)).foregroundStyle(palette.ink); Text("Start a Claude Code session and they'll appear here.").font(TerrariumFonts.mono(11)).foregroundStyle(palette.faint) }
                } else if activeEnvs.isEmpty {
                    centered { Text("The terrarium is quiet.").font(TerrariumFonts.serif(15)).foregroundStyle(palette.ink); Text("No Claudes are out right now.").font(TerrariumFonts.mono(11)).foregroundStyle(palette.faint) }
                } else {
                    // One grid per parent directory, each under a caption — so the grouping is visible.
                    VStack(alignment: .leading, spacing: 22) {
                        ForEach(parentGroups, id: \.key) { group in
                            VStack(alignment: .leading, spacing: 9) {
                                Text(Pretty.shortPath(group.key, keep: 2))
                                    .font(TerrariumFonts.mono(11))
                                    .foregroundStyle(palette.faint)
                                    .lineLimit(1).truncationMode(.middle)
                                    .padding(.leading, 2)
                                GridPackLayout {
                                    ForEach(group.envs) { env in environmentView(env, now: now) }
                                }
                            }
                        }
                    }
                }
                if !asleepEnvs.isEmpty { asleepDisclosure(now: now) }
            }
            .padding(.horizontal, 22).padding(.bottom, 26)
        }
        .scrollIndicators(.hidden)
        .overlayPreferenceValue(HoverAnchorKey.self) { anchors in
            GeometryReader { geo in
                if let id = hoveredID, let anchor = anchors[id], let agent = agent(for: id) {
                    AgentPopover(agent: agent, now: now)
                        .environment(\.palette, palette)
                        .position(popoverPosition(for: geo[anchor], in: geo.size))
                        .transition(.scale(scale: 0.96, anchor: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.82), value: hoveredID)
        }
    }

    private func environmentView(_ env: Habitat, now: Date) -> some View {
        HabitatView(
            env: env, now: now,
            isCollapsed: store.isCollapsed(env),
            onRename: { store.rename($0, to: $1) },
            onToggleCollapse: {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { store.toggleCollapse(env) }
            },
            onHoverChange: handleHover,
            onPickTint: { store.setTint($0, for: env) }
        )
    }

    @ViewBuilder
    private func asleepDisclosure(now: Date) -> some View {
        let sleepers = asleepEnvs.flatMap(\.agents).count
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showAsleep.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showAsleep ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                    Text("sleeping · \(asleepEnvs.count) environments · \(sleepers) Claudes").font(TerrariumFonts.mono(11))
                }.foregroundStyle(palette.faint)
            }.buttonStyle(.plain)
            if showAsleep {
                GridPackLayout {
                    ForEach(asleepEnvs) { env in environmentView(env, now: now).opacity(0.85) }
                }
            }
        }
        .padding(.top, 6)
    }

    private func centered<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 10) { content() }
            .frame(maxWidth: .infinity).padding(.top, 60)
    }

    // MARK: hover

    private func handleHover(_ agent: Agent, _ hovering: Bool) {
        if hovering { hoveredID = agent.id }
        else if hoveredID == agent.id {
            let id = agent.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { if hoveredID == id { hoveredID = nil } }
        }
    }
    private func agent(for id: String) -> Agent? { store.terrarium.allAgents.first { $0.id == id } }

    private func popoverPosition(for rect: CGRect, in size: CGSize) -> CGPoint {
        let half: CGFloat = 92, gap: CGFloat = 10
        let above = rect.minY - gap - half
        let y = above - half < 8 ? rect.maxY + gap + half : above
        let x = min(max(rect.midX, 132), size.width - 132)
        return CGPoint(x: x, y: y)
    }
}

/// The desk's faint dot-grid — a whisper of texture for the glass to refract (17pt pitch, 1pt dots).
struct DeskDots: View {
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            let pitch: CGFloat = 17
            var y: CGFloat = pitch / 2
            while y < size.height {
                var x: CGFloat = pitch / 2
                while x < size.width {
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1, height: 1)), with: .color(color))
                    x += pitch
                }
                y += pitch
            }
        }
        .allowsHitTesting(false)
    }
}
