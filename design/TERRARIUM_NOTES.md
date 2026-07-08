# Terrarium — implementation decisions (v2)

Source of truth: `design/terrarium-mockup/` (Claude Design mockup + Product Spec & Handoff).
This note records decisions where the build must go beyond the static mock.

## Naming
- App + wordmark: **Terrarium**. Agents are **Claudes** ("clods" in v1 was a transcription typo).
- Types renamed: `Clod`→`Agent`, `ProjectGroup`→`Environment`, `Clowder`→`Terrarium`, `Clod*`→`Agent*`.

## Critter sprite (Departure Mono, 3 lines)
```
 \*/        antenna (Claude spark)
{∅∪∅}       face  (math-themed)
 |_|        body  (bars + underscore legs, from the mock)
```
- Faces by status — awake `{∅∪∅}`, asleep `{-.-}`, done keeps awake face muted, child (sub-agent) head-only `{∅,∅}`.
- **Glyph fallback (per user):** if the critter font lacks ∅ (U+2205) / ∪ (U+222A), use `ø` for ∅ and `u` for ∪ → `{øuø}` / `{ø,ø}`. Detected at runtime via CoreText. Departure Mono lacks ∅/∪ (verified) so it renders `{øuø}`; SF Mono has them.
- Children = heads only, ~⅔ scale, reduced opacity, clustered in a row beneath the parent.

## Status (read-only mapping)
- `running` — process alive (indigo dot). `done` — not running, active recently, muted ~60%. `asleep` — not running, old, sleeping face.
- waiting/blocked from the spec need signals we can't read passively, so they're out of scope (honest, read-only).

## Layout — bento environments
- Each environment = dithered tinted panel; width ∝ agent columns (`cols*112 + 36`), packed with a wrapping flow (bin-pack feel). One agent = small tile; many = wide slab.
- Header on a frosted glass bar: bottle glyph (was ⌂ house) + name + ×count + path + a color button.

## Backgrounds
- **Glassy white** desk; environment panels are translucent tinted glass (glassier than the mock's whiter look) with a per-tint **ordered dither** (dense at top, fading down), generated at runtime at a **finer cell (~2px)** than the mock's 4px, tiled repeat-x. Tints: sand · clay · rose · lilac · slate · stone · plus blue/indigo/mist/sage — all kept clear of the status hues.
- Tint is **randomly assigned per environment** on first sight and **persisted** (by cwd) in Clowder's own `envtints.json`; a per-environment button re-rolls/cycles the color.
- Labels / name pills are **more opaque** than the mock for readability.

## Fonts (bundled, SIL OFL)
- Departure Mono (critters, name pills, paths, counts). Spectral (wordmark, environment names, hover titles — Redaction was unavailable). SF Pro (body/controls). Registered at launch from the app bundle.

## Motifs
- Lean into math: ∅ ∪ faces, `×count`, set-notation accents where tasteful.

## Decisions & evaluator record (req 13 traceability)
- **Fonts:** Departure Mono + Spectral bundled (SIL OFL). Redaction (the pixel-serif) was not reachable
  online, so Spectral stands in for the wordmark/env names (documented fallback). Faces render `{øuø}`
  (Departure Mono lacks ∅/∪ → ø/u fallback, per brief).
- **Menu-bar glyph:** `leaf.fill` + live running count (on-brand terrarium plant + the mock's "glyph + count").
- **Colour control:** the header swatch opens a menu of the six tints (explicit pick), and tints persist.
- **Tinted-glass recipe (v3):** authored by a Fable-5 design escalation (the one permitted). The key move is
  a low-alpha, high-chroma pigment *multiply* wash (stained-glass transmission) over `.ultraThinMaterial`,
  with a per-tint chroma floor, an exponent-1.7 dither fade (no seam), @2x dither, `creatureInk` critters
  with a full-ink identity antenna, and indigo-navy shadows. See the panel stack in `HabitatView.panel`.
- **Evaluators:** a 4-reviewer + judge workflow evaluated v2 against these requirements, the mockup, and
  correctness (verdict: gaps-remain, 5 must-fix). All 5 must-fixes + most should-fixes were applied in v3,
  including a distribution-crash fix (fonts now load from `Contents/Resources/Fonts`, verified by launching
  the `.app` from a directory with no `.build` sibling).
- **Naming:** SPM product/binary renamed to `Terrarium`; target dir stays `Sources/Clowder`. Env override key
  is `TERRARIUM_CLAUDE_HOME` (legacy `CLOWDER_CLAUDE_HOME` still accepted).

## v4 decisions (grid + glass pass)
- **Redaction** (SIL OFL) now bundled — grade 35 for the wordmark, grade 20 for environment names.
- **Grid layout:** environments are rectangles on a fixed grid via a custom `GridPackLayout` (first-fit pack;
  each `HabitatView` publishes `envSpanCols` from its agent count). Replaced the flow layout that overlapped.
- **Glassier:** panels are `.ultraThinMaterial` + a faint tint ground + the dither at ~50%; name pills / header
  bar / popover use translucent materials (as translucent as the desk).
- **Dither height gotcha:** the dither band must be sized inside a `GeometryReader` bounded to the panel —
  a `maxHeight:.infinity` dither (even as an overlay) inflates the panel's measured height in a custom Layout
  and stretches small panels. This bit us for several iterations; keep the GeometryReader.
- **Critters:** one uniform colour (`creatureInk` pushed ~48% toward ink), font 15 — legible over the 50% dither.
- **Sleep lookback slider** (1–7 days, persisted in `UserDefaults` via `AgentStore.sleepLookbackDays`) controls
  how far back sleeping Claudes appear.
- **Parent-directory grouping:** `activeEnvs` sorts by parent dir (siblings adjacent), floating parents that
  contain a running Claude to the top.
