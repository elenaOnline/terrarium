import Foundation

/// Headless `--scan` mode: prints the discovered terrarium as text.
/// Lets us verify the data layer without launching the GUI.
enum AgentScannerCLI {
    static func run(verbose: Bool) -> Never {
        let names = NameStore().snapshot()
        let terrarium = AgentScanner.scan(customNames: names)

        print("🌿 Terrarium — \(terrarium.environmentCount) environment(s), "
            + "\(terrarium.allAgents.count) agent(s), \(terrarium.runningCount) running\n")

        for env in terrarium.environments {
            let live = env.hasRunning ? "●" : "○"
            print("\(live) \(env.name)  [\(EnvTint.seeded(env.path).rawValue)]  \(Pretty.shortPath(env.path))")
            for agent in env.agents {
                let dot = agent.isRunning ? "▸" : " "
                let running = agent.isRunning ? "RUNNING" : "idle"
                var meta: [String] = [agent.provider.noun, running]
                if let m = agent.prettyModel { meta.append(m) }
                if let e = agent.prettyEffort { meta.append(e) }
                if agent.ultracode { meta.append("ultracode") }
                if let pid = agent.pid { meta.append("pid \(pid)") }
                if agent.isRunning {
                    let live = agent.liveSubagents().count
                    if live > 0 { meta.append("\(live) baby agent(s) live") }
                } else if agent.subagentCount > 0 {
                    meta.append("\(agent.subagentCount) subagent(s) total")
                }
                meta.append("active \(Pretty.relative(agent.lastActivity))")

                print("  \(dot) \(agent.displayName)  [\(meta.joined(separator: " · "))]")
                if let title = agent.title { print("      title: \(title)") }
                if verbose {
                    if let branch = agent.gitBranch { print("      branch: \(branch)") }
                    if !agent.recentFiles.isEmpty {
                        let files = agent.recentFiles.prefix(5).map { "\($0.tool) \($0.fileName)" }
                        print("      files: \(files.joined(separator: ", "))")
                    }
                    if !agent.subagents.isEmpty {
                        print("      subagents: \(agent.subagents.map(\.id).prefix(5).joined(separator: ", "))")
                    }
                }
            }
            print("")
        }
        exit(0)
    }
}
