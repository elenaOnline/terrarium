# Terrarium 🌿

*A glass enclosure for your coding agents.*

Terrarium is a lightweight SwiftUI utility for macOS 26 that shows your **Claude Code and Codex/ChatGPT**
agents as a calm **bento of tinted-glass environments** — which ones are running, where they live, and
what they're working on. Each agent is a little ASCII creature living communally inside the environment
(project/repo/folder) it works in — Claudes are a discrete set-theory species (`\*/ {∅∪∅} |_|`), Codex
agents a continuous-analysis one (`~*~ ⟨∂≈∂⟩ /_\`) — grouped side by side by the folder they share.

It is **strictly read-only**. It never wraps your conversations, adds listeners, or imposes any
structure — it just reads what already exists under `~/.claude` and `~/.codex`. The only files it writes
are its own preferences plus `names.json` (nicknames), `envtints.json` (colors), and `manuallayout.json`
(hand-arranged board layout).

## What it reads (all pre-existing, read-only)

| Signal | Source |
| --- | --- |
| Running Claudes | `~/.claude/sessions/<pid>.json` + `kill(pid,0)`, intersected with the `ps` Claude set (no phantom pids) |
| Model / effort / ultracode / `--add-dir` | that Claude's `ps` command line |
| Recently talked to | `~/.claude/projects/<enc>/<sessionId>.jsonl` transcripts, by mtime (bounded head/tail reads) |
| Title / last prompt / branch / recent files | the transcript |
| Children (sub-agents) | `projects/<enc>/<sessionId>/subagents/**/agent-*.jsonl` |
| Nicknames · colors | `~/Library/Application Support/Terrarium/{names,envtints}.json` *(the only files written)* |

## Build & run

```bash
swift build && swift run Terrarium              # run the app (window + menu bar)
swift run Terrarium -- --scan --verbose         # headless: print the discovered terrarium as text
./bundle.sh                                      # produce a double-clickable Terrarium.app
```

Requires macOS 26 (Tahoe), Xcode 26 / Swift 6.

## Design

A glassy-white desk holding a bento of environments that **size to their agent count** (one Claude =
a small tile; a busy cron = a wide slab) and pack together. Each environment is **tinted Liquid Glass**
— a chroma-floored pigment multiply wash (stained-glass transmission) carrying a fine ordered **dither**
(dense at top, fading down) in one of six tints (sand · clay · rose · lilac · slate · stone), randomly
assigned and re-colorable per environment. Creatures use the pixel **Departure Mono**; the wordmark and
titles are **Spectral**. Math-themed faces: awake `{∅∪∅}` (→ `{øuø}` where the font lacks ∅/∪), asleep
`{-.-}`, children `{ø,ø}`.

- **Hover** a Claude → a card of its task, branch, last activity, recent files, and the folders it can see.
- **Click** → open its session in the Claude desktop app (best-effort), else reveal the folder.
- **Click its name** → rename it. **Right-click** → reveal / copy. **Header swatch** → recolor the environment.
- Lives in a window *and* as a compact menu-bar glance (leaf + running count).

Honors Reduce Motion / Reduce Transparency. See `design/TERRARIUM_NOTES.md` for build decisions.
