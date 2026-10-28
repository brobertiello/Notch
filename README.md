# Notch App — Design Handoff

A personal, local-only MacBook notch utility (NotchBox-style), built natively in Swift.
This bundle is the handoff from the design phase to implementation in Claude Code.

## What's in here

| Path | What it is |
|---|---|
| `CLAUDE.md` | Project instructions for Claude Code — read automatically when you open this folder |
| `docs/SPEC.md` | Product spec: pages, widgets, closed-notch states, settings, behaviors |
| `docs/ARCHITECTURE.md` | Technical plan: window, geometry, module system, per-feature implementation notes |
| `docs/BUILD_PLAN.md` | Milestones in build order, each with acceptance criteria |
| `docs/REFERENCES.md` | Prior art, open-source projects to learn from, and their licenses |
| `design/tokens.json` | Colors, type, radii, spacing, sizes, motion — the source of truth for the look |
| `design/*.dc.html` | The design canvas artboards (see `design/README.md`) |

## Chosen direction

- **Expanded panel:** Direction A — page tabs split left/right around the camera housing.
- **Closed notch:** Direction D — "ears" that show the highest-priority live activity.
- **Agents page:** borrows Direction C's session list + permission card layout.
- The interactive reference is `design/Prototype.dc.html`. It encodes the intended behavior
  (tab switching, priority logic, Pomodoro, to-dos, settings toggles) in its `<script>` block,
  which is a useful behavioral reference even though the file needs the design-canvas runtime to render.

## Development

Requires Xcode 26+ and XcodeGen (`brew install xcodegen`). The Xcode project is generated from
`project.yml` and is not committed.

```bash
scripts/dev.sh test      # regenerate project, build, run unit tests
scripts/dev.sh run       # build Debug and (re)launch the app
scripts/dev.sh generate  # regenerate Notch.xcodeproj to open in Xcode
```

Debug builds can be driven from the shell (see `NotchApp/App/DebugControl.swift`):

```bash
scripts/notch-debug.swift simulate:0 open tab:settings
```

Signing: ad-hoc by default. Before M6, set up a stable certificate — see
`Config/Signing.local.xcconfig.example` and `docs/DECISIONS.md`.

## Status

- [x] M1 — Shell, window, geometry
- [x] M2 — Theme, module system, settings skeleton (modules are placeholders)
- [x] M3 — Media: adapter + fallbacks, Home card, Media page, ears, peek. Verified live with Spotify, YouTube in Chrome and Apple Music radio (Music "Up next" unverified: no library playlist to test with)
- [x] M4 — Shelf, AirDrop, drag target (real Finder/Mail/AirDrop drags pending owner check — see docs/DECISIONS.md)
- [x] M5 — Home: Today card (date, Open-Meteo weather, next calendar event) and the spec grid
- [x] M6 — Tools: Pomodoro (ears, notifications), To-do, Clipboard history (Fn+V); focus-on-demand typing (owner checks pending — see docs/DECISIONS.md)
- [x] M7 — Agents: Claude Code hooks via the notch-hook bridge, permission approvals from the notch, status-line gauges (installed; real approval flow pending owner check)
- [x] M8 — Mirror (camera only while visible) & Web (persistent WKWebView parked off-screen when closed)
- [x] M9 — Settings window, tab order, Home card picker, shortcut presets, permissions, full-screen hiding
- Owner checks pending: see "Pending owner verification" notes in docs/DECISIONS.md
