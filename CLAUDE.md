# Terrarium — project guide

A lightweight SwiftUI **macOS 26 (Liquid Glass)** utility that shows the user's Claude Code agents
("Claudes") as a calm **bento of tinted-glass "environments"**. See [README.md](README.md) for the
product overview and `design/TERRARIUM_NOTES.md` for design decisions. (The original Claude Design
mockup is kept locally and is not checked into the repo.)

## Core principle: read-only
Terrarium **only reads** data under `~/.claude`. It must never write there, wrap conversations, add
listeners, or impose structure. The only files it writes are `~/Library/Application Support/Terrarium/`
`{names,envtints}.json`. Preserve this discipline.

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
- `Sources/Clowder/Data/` — read pipeline: `LiveSessionScanner` (sessions + `kill(0)` intersected with the `ps`
  Claude set → no phantom pids), `ProcessEnricher`, `TranscriptReader` (**bounded head/tail** — transcripts hit tens of MB),
  `SubagentScanner`, `AgentScanner` (orchestrator + pruned `TranscriptCache`), `NameStore`, `NameGenerator`, `AgentScannerCLI`.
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
