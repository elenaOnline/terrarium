# Terrarium — project guide

A lightweight SwiftUI **macOS 26 (Liquid Glass)** utility that shows the user's **Claude Code and Codex/ChatGPT**
coding agents as a calm **bento of tinted-glass "environments"**. Both providers are read the same way (sessions
grouped by working folder) and merged into the same environments; each `Agent` carries a `provider` (`.claude`/`.codex`)
that only branches the critter design + open action. See [README.md](README.md) for the product overview and
`design/TERRARIUM_NOTES.md` for design decisions. (The original Claude Design mockup is kept locally, not in the repo.)

## Core principle: read-only
Terrarium **only reads** data under `~/.claude` **and `~/.codex`**. It must never write under either, wrap
conversations, add listeners, or impose structure. The only files it writes are UserDefaults (appearance/filter dials,
per-env collapse) and `~/Library/Application Support/Terrarium/{names,envtints,manuallayout}.json`. Preserve this discipline.

## Build / run / verify
```bash
swift build
swift run Terrarium                          # the app (window + menu bar)
swift run Terrarium -- --scan --verbose      # headless data dump — the fast correctness check
./bundle.sh                                  # produce Terrarium.app (release + fonts + icon)
```
- `--scan` verifies the data layer without the GUI.
- Test hooks (env, inert otherwise): `TERRARIUM_CLAUDE_HOME` (fake `~/.claude`), `CLOWDER_FORCE_SCHEME=dark|light`.
- Note: the SPM **product/binary** is `Terrarium`; the **target/source dir** is still `Sources/Clowder`
  (renaming the dir was deliberately avoided). So `.build/debug/Terrarium` is the binary, `Clowder` the module.

## Layout
- `Sources/Clowder/Data/` — read pipeline: `LiveSessionScanner` (Claude sessions + `kill(0)` intersected with the `ps`
  Claude set → no phantom pids), `ProcessEnricher`, `TranscriptReader` (**bounded head/tail** — transcripts hit tens of MB),
  `SubagentScanner`, `AgentScanner` (orchestrator + pruned `TranscriptCache`; appends the Codex agents before grouping),
  `NameStore`, `NameGenerator`, `AgentScannerCLI`. Codex side (all read-only over `~/.codex`): `CodexScanner`
  (globs `sessions/**/rollout-*.jsonl`, partitions top-level vs subagent files, merges by `cwd`), `CodexTranscriptReader`
  (**bounded head/tail** — rollouts hit ~15 MB), `CodexLiveness` (one-shot ChatGPT.app `ps` gate).
- `Sources/Clowder/Models/Agent.swift` — `Agent`, `Habitat` (an environment; named `Habitat` to avoid clashing
  with SwiftUI `@Environment`), `Terrarium` (snapshot). All `Sendable`.
- `Sources/Clowder/State/` — `AgentStore` (`@MainActor`, timer refresh, coalesced, re-applies names/tints post-scan),
  `EnvTintStore` (seeded-per-path tint + persisted overrides).
- `Sources/Clowder/Theme/` — `TerrariumTheme` (glassy-white palette, `EnvTint` + `glassPigment`/`creatureInk`, geometry),
  `TerrariumFonts` (bundled Departure Mono + Spectral, ∅∪↔ø/u glyph fallback), `DitherTexture` (@2× Bayer dither),
  `AgentStatus` (running/done/asleep).
- `Sources/Clowder/Views/` — `BoardView` (desk + bento) → `EnvFlowLayout` → `HabitatView` (tinted-glass panel) →
  `AgentTileView` → `CritterView`/`NamePill`/`AgentPopover`, plus `BottleIcon`, `TerraGlass`, `TerrariumMenuBar`.
- `Sources/Clowder/Resources/Fonts/` — bundled fonts (SIL OFL).

## Conventions
- Swift 5 language mode; macOS 26 deployment; arm64. Keep the scan pure/`Sendable` (runs off-main); `@Published` on `@MainActor`.
- Honor `accessibilityReduceMotion` / `reduceTransparency`. Status hues (indigo/green/amber/red) are reserved — env tints stay clear of them.
- Tinted glass = low-alpha high-chroma **pigment multiply** wash (not pale surface paint). Critters in `creatureInk`, antenna full ink.
