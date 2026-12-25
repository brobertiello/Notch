# Notch

A native macOS utility that turns the MacBook notch into a panel: now playing, a file shelf,
timers, to-dos, clipboard history, a small browser, system stats, and live status for
[Claude Code](https://claude.com/claude-code) sessions — with permission requests you can
approve without leaving what you're doing.

Swift 6, SwiftUI hosted in an AppKit `NSPanel`, no third-party packages. A personal project,
built for my own Mac.

<p align="center"><img src="docs/images/home.png" width="840" alt="The expanded panel on its Home page: now playing, today, a Pomodoro timer, Claude Code sessions with a pending request, and the file shelf"></p>

## What it does

Closed, the panel is exactly the shape of the hardware notch. When something is happening it
widens into two "ears" beside the camera — here a Claude Code session asking to run a command,
with the Allow button right in the notch:

<p align="center"><img src="docs/images/closed-needs-you.png" width="470" alt="The closed notch widened to show a session name on the left and a command with an Allow button on the right"></p>

Hover to peek at the current activity's controls; click (or two-finger swipe down) to open the
full panel. Live activities have a fixed priority: an agent needing permission, a meeting about
to start, alerts (battery, memory pressure, a busy app, plan limits), an agent finishing,
charger and headphones, a running timer, now playing.

| Page | |
|---|---|
| **Home** | Now playing, date / weather / next calendar event, the current timer, Claude Code sessions and the shelf at a glance. |
| **Media** | System-wide now playing (Spotify, Apple Music, browsers), transport, scrubber, live waveform, output device and AirPlay, recently played, and time-synced lyrics you can click to jump. |
| **Shelf** | Drag files onto the notch to keep them, AirDrop them, zip them, or convert them (images to JPEG / PNG / HEIC, videos to smaller MP4). Items expire after a day unless pinned. |
| **Tools** | Up to four Pomodoro timers, a to-do list (optionally kept in Reminders so it syncs with a phone), and clipboard history with pins, search and paste-as-plain-text. Concealed pasteboard types (password managers) are never stored. |
| **Agents** | Every Claude Code session on the Mac: what it is doing, a timeline of the turn, context and cost, plan limits — and Allow / Always allow / Deny for permission requests. |
| **Web** | A small persistent browser: tabs, private tabs, content blocking, per-site settings, Picture in Picture, downloads to the shelf. Audio keeps playing when the notch closes. |
| **Mirror** | A camera preview. The camera runs only while the page is visible. |
| **System** | CPU, GPU, memory, network, disk and battery charts, and the top processes. Sampled only while the page is visible. |

<p align="center"><img src="docs/images/agents.png" width="840" alt="The Agents page: sessions grouped by what needs you, a permission request with Allow once, Always allow and Deny, and the selected session's timeline and activity"></p>

<p align="center"><img src="docs/images/media.png" width="840" alt="The Media page: artwork, transport, waveform, output controls and recently played"></p>

<p align="center"><img src="docs/images/tools.png" width="840" alt="The Tools page: a Pomodoro timer, a to-do list and clipboard history"></p>

<p align="center"><img src="docs/images/shelf.png" width="840" alt="The Shelf page with five files"></p>

<p align="center"><img src="docs/images/system.png" width="548" alt="System charts for CPU, memory, GPU, network, disk and battery"></p>

The screenshots use sample data (a Debug build can show demo tracks and take simulated agent
events).

## How it works

- **The window.** One borderless, non-activating `NSPanel` per notched display, sized to the
  hardware notch at runtime. It never takes keyboard focus from the app you're in, except while
  you are typing in one of its text fields. Clicks outside its shape pass through.
- **Modules.** Every feature is a `NotchModule` with its own service, views and settings. Turning
  one off in Settings stops its work — timers, streams, the camera, the web view — not just its tab.
- **Event-driven.** Hover uses tracking areas, media uses a stream and notifications, agents use
  hooks. The one deliberate poll is the pasteboard's change count, twice a second.
- **Claude Code.** Notch installs hooks (showing the diff and backing up
  `~/.claude/settings.json` first) that post events to a token-protected server on the loopback
  interface. A permission request is held open until you answer in the notch; if Notch isn't
  running, Claude Code carries on as if it weren't installed.
- **Design tokens.** Colors, sizes, radii and timings live in `design/tokens.json` and
  `Theme.swift`; a test keeps the two in step, and views don't hard-code values.
- **Tests.** Over 750 unit tests cover the pure logic: geometry, the live-activity priority
  resolver, the Pomodoro state machine, hook decoding, shelf and clipboard storage, layout math.

More in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md), [`docs/SPEC.md`](docs/SPEC.md) and the
running log of design decisions in [`docs/DECISIONS.md`](docs/DECISIONS.md). The project was
built milestone by milestone ([`docs/BUILD_PLAN.md`](docs/BUILD_PLAN.md)) with Claude Code;
`CLAUDE.md` is the rulebook it works under.

## Build and run

Requires a Mac on macOS 14 or later, Xcode 26, and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`). The Xcode project is generated from `project.yml` and is not committed.

```bash
scripts/dev.sh test      # generate the project, build, run the tests
scripts/dev.sh run       # build Debug and launch it
scripts/dev.sh install   # Release build into /Applications, then launch
```

On a display without a notch, turn on *Show on external displays* (menu bar item › Settings ›
General) to get a drawn one.

**Signing.** The project builds ad-hoc signed with no setup. macOS forgets Accessibility
permission for an ad-hoc app on every rebuild, so for regular use copy
`Config/Signing.local.xcconfig.example` to `Config/Signing.local.xcconfig` and fill in your team ID.

**Driving a Debug build from the shell** (how the screenshots above were taken):

```bash
scripts/notch-debug.swift open tab:agents
scripts/notch-debug.swift media:demo
```

## Permissions and privacy

Notch is not sandboxed and asks only for what a page needs, when it needs it:

| Permission | Used for |
|---|---|
| Automation (Spotify, Music) | Reading what's playing; play, pause, skip |
| Calendar | The next event on Home, meeting heads-ups |
| Reminders | The to-do list, when syncing is on |
| Camera | The Mirror page, only while it shows |
| Bluetooth | AirPods battery levels |
| Notifications | Timer transitions |
| Accessibility | Pasting a clipboard item into the front app |

Everything stays on the Mac. There is no account, no analytics and no server. The network is
used for: the weather (city-level coordinates to [Open-Meteo](https://open-meteo.com)), lyrics
(track title and artist to [LRCLIB](https://lrclib.net)), content-blocking filter lists for the
Web page, and whatever you browse there.

## Acknowledgements

- [ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) (BSD-3-Clause) is
  vendored in `ThirdParty/` for system-wide now playing.
- Prior art that shaped the design is listed, with licenses, in
  [`docs/REFERENCES.md`](docs/REFERENCES.md). GPL projects were read for ideas only; no code was
  copied from them.
- The original design mockups are in [`design/`](design/).

## License

[MIT](LICENSE). The vendored `ThirdParty/mediaremote-adapter` keeps its own BSD-3-Clause license.
