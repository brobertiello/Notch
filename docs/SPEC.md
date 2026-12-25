# Product Spec

## 1. States of the notch

| State | Size | Trigger |
|---|---|---|
| **Closed / idle** | Exactly the hardware notch (≈190×32 pt, measured at runtime) | Default |
| **Closed / live activity ("ears")** | Notch widens left and right; content sits in the "ears" beside the camera | A module publishes an activity |
| **Peek** | ≈420×100 pt (never narrower than the current ears), bottom radius 22 | Hover the notch for 120 ms (when "Open on hover" is off) |
| **Drag target** | Drops down to ≈460×116 pt with two to four zones | A file drag enters the notch area |
| **Expanded** | ≈840 pt wide, height fits content (≈500 pt), bottom radius 30 | Click the notch or peek (or hover, if "Open on hover" is on) |

- Collapse when: user clicks outside the panel, presses Esc, or (hover mode) the mouse leaves for > 300 ms.
- **Peek** shows the current live activity's quick controls (now playing: art, title, progress,
  prev/play-pause/next; Pomodoro: ring, time, Pause/Reset; agent needs you: command + Deny/Allow;
  agent done: summary + Jump to terminal). With nothing live it shows the time and date (next
  calendar event from M5). Mouse leaving for > 300 ms collapses it; clicking it (outside a control)
  opens the full panel.
- Expansion springs out of the notch (width + height + corner radius animate together); see `tokens.json → motion`.
- The panel's top edge is flush with the screen top; the top corners are square, bottom corners rounded.

### 1.1 Closed-notch live activities (priority order, highest first)

| # | Activity | Left ear | Right ear | Width | Duration |
|---|---|---|---|---|---|
| 1 | Agent needs permission | Pulsing amber dot + session name | Short action ("npm test?") + **Allow** button | 470 | Until resolved |
| 2 | Meeting starting | Video/calendar icon (calendar color) + title | "in 4 min" / "now" | 460 | From N min before (Settings › General › Alerts, default 5) to 5 min after the start or the end |
| 3 | Alert | Icon + "Low battery" / "Memory pressure critical" / busy app / "5-hour limit" | "10%" / "5.2 GB" / "180% CPU" / "82%" | 460 | Battery 20 % and limits: 20 s; battery 10 %: until plugged in; memory and busy app: while it lasts |
| 4 | Agent finished | Green check + session name | "Done · N files" | 400 | 4 s, then falls through |
| 5 | Charger, headphones | Bolt / AirPods icon + "Charging" / device name | "54%" / "L 80% · R 78%" | 460 | 5 s |
| 6 | Pomodoro running | Mini progress ring | `MM:SS` countdown (orange) | 300 | While running |
| 7 | Now playing | Album art (20 pt, r5) | 5-bar live waveform | 290 | While playing |
| — | Idle | — | — | notch | — |

- Priority order is fixed for v1 (shown read-only in Settings); make it reorderable later.
- Clicking the Allow button in the ear resolves the request without opening the panel.
- Notices (2, 3, 5) peek with a detail line and actions — **Join** for a meeting with a Zoom / Meet /
  Teams / Webex / FaceTime link, **Quit** for a busy app or the biggest memory user — and an ×.
  Swiping left or right over one dismisses it.
- Alerts: battery warnings at 20 % and 10 % once per discharge, a busy app at ≥ 90 % of a core for
  about a minute (checked every 30 s), memory pressure going critical, 80 % and 95 % of the Claude
  5-hour or weekly limit once per window. Each kind has a switch in Settings › General › Alerts.
- Activities from disabled modules are never shown.
- Two-finger trackpad swipes over the notch (Settings › General › Trackpad, on by default): down opens,
  up closes fully (from the peek, or over the open panel's tab bar; the hover peek doesn't come back
  until the pointer leaves), left/right over the now-playing ears go to
  the previous/next track (±10 s for Web page media). A haptic tick confirms a swipe and marks a dragged
  file reaching a drop zone.

## 2. Expanded panel

### 2.1 Header (40 pt tall, aligned with the notch)
- **Left of camera:** tabs `Home`, `Media`, `Shelf`, `Tools` (pill tabs; active = filled chip, white, semibold).
- **Center:** empty spacer exactly the notch width (camera housing).
- **Right of camera:** tabs `Agents`, `Web`, `Mirror`, `System`, then a **Settings** gear that opens the Settings window (there's no in-panel Settings page).
- Tabs carry a small activity mark: Media a green dot while playing, Tools a dot while a timer runs, Shelf its item count, Web a speaker while a tab plays sound, Agents an accent dot while a request is pending.
- Disabled modules remove their tab. Home is always present.

### 2.2 Pages (each has its own layout)

**Home** — 3-column grid, rows fill the page (209 pt):
- Row 1: Now playing (compact: art, title, transport beside it, scrubber) · Today (date, weather, next calendar event; after the last one, tomorrow's first) · Pomodoro (104 pt ring with play/pause and reset inside; beside it the cycle as four dots, the next phase and its length, and the other timers as small rings with a dashed + — hover for a timer's time, right-click to delete it).
- Row 2: Claude agents (span 2): session count and 5-hour / weekly meters in the header; a pending request with inline Allow/Deny, else a question with Answer ↗, else the while-you-were-away row; then sessions by what needs you first (running subagents as ↳ n; five rows, three under a top row), each opening on the Agents page; room the rows leave shows the first session's latest activity (up to five lines) · Shelf (dashed outline, a 4 × 2 grid of previews — "+n" in the last place past eight — the name and size of the file under the pointer, AirDrop all, Open).
- Cards for disabled modules disappear; the grid reflows.

**Media** — two layouts; clicking the artwork switches between them with a morph (remembered):
- **Compact (default):** a tall top card — art, title/artist with prev/play-pause/next to the right, a shortened scrubber with the waveform beside it, and under the waveform one control row: player menu, mute and PiP (Web media), output device menu, AirPlay, volume. Below, a shorter card of **Recently played** (6 tiles).
- **Large:** the art fills its own card on the left; the right card has title, transport, scrubber, waveform, a scrolling Recently played list (4 rows visible; "Up next" tab for Apple Music) and the same control row.
- **Lyrics** (a tab beside Recently played in both layouts): time-synced lines from LRCLIB follow the song as four centered lines — the one just sung, the one being sung (larger, filling in left to right as it is sung), and the next two — rolling up line by line; clicking a line jumps the song to it. Lines switch exactly when they start (0.15 s early, for the roll); while lyrics show, Spotify's and Music's position is read from the player over AppleScript after each playback change and every 15 s, because the system now-playing feed runs about a second behind. Plain lyrics scroll. Looked up only while the tab shows (title, artist, album, length are sent to lrclib.net), cached in Application Support.
- Recently played is kept by Notch itself (last 24 tracks with thumbnails, in Application Support) — it starts empty.

**Shelf**
- Dragging files onto the closed notch shows drop zones: Keep on Shelf, AirDrop, Zip (any real files), and To JPEG (all images) or Compress (all videos, H.264 720p MP4). Zip and convert results land on the Shelf; the originals are untouched. File promises (Mail, Photos) get only Keep and AirDrop.
- Dashed drop area, 6-column grid of file tiles (thumbnail or type badge, name, size). Hovering (or keyboard focus) shows × remove, pin, copy path and a ⋯ menu.
- Keyboard while the page shows: arrows move focus, Space Quick Looks, Return opens, P pins, Delete removes.
- Items expire after 1 day (configurable); pinned items (pin badge) never expire. Drag a tile out to use the file anywhere.
- Right-click a tile: Open, Pin, Copy Path, Convert To (PNG / JPEG / HEIC) and Resize (50%, 25%, 2048 px,
  1024 px) for images, Compress (HEVC 1080p / H.264 720p MP4) for videos, Compress to ZIP, Remove. Results
  land on the Shelf as new items; the original stays.
- Actions: AirDrop all, Zip all, Clear shelf (keeps pinned items). Empty state: "Shelf is empty — drag files onto the notch".

**Tools** — 3 equal columns:
- **Timers:** a large ring (phase label, `MM:SS` — click to type a custom time, play/pause and reset inside the ring). Presets to its right while stopped — 5 / 15 / 25 with phase icons; they fade out and the ring recenters while running. Up to 4 timers: the others ride as small rings in a row underneath (click one to bring it up; gray × to delete; dashed + to add). Notification + optional sound at transitions; long break after 4 focus sessions.
- Keyboard while the page shows: ↑↓ move through the list, ←→ switch between To-do and Clipboard, Return toggles/copies, ⌥Return pastes, Delete removes. Optional hints under the lists (Settings › Appearance).
- **To-do:** checklist with done count, add-task field. Synced with a Reminders list ("Notch" by default,
  changeable in Settings › Tools) so it matches the owner's iPhone; tasks checked off show until the end
  of the day. The first sync moves local items into Reminders. Off (or no access): a local list as before.
- **Clipboard:** a search field; pinned snippets (right-click › Pin, or P) stay on top, aren't evicted and survive Clear. Formatted text keeps its formatting; ⇧-click, Copy/Paste as Plain Text, or Settings › Tools › Always paste as plain text drops it. A Clear button (click twice to confirm) beside Pause. Recent items (text, code in mono, images, links) with source app tag; click to copy (shows "Copied", or "Plain Copied" when formatting was dropped, for 1.5 s); ⌥-click to paste into the front app. Concealed/transient pasteboard types are never stored. Global shortcut ⌘⇧V opens this page.

**Agents** (Claude Code)
- Two columns. Left: session list — name (project folder), status line, where it runs (Terminal / VS Code / Desktop), age — with the plan limits under it. Status dot colors: amber = needs you, violet = asked you, blue = working, green = done, grey ring = idle.
- Right top: **Permission request card** — what it wants to do, the session it is in, the tool and the hold countdown on one line, command/target in mono, buttons **Allow once**, **Always allow** (the rules it saves are named beside it), **Deny**. Several pending: ‹ 2 of 3 › steps through the queue. The page has no "while you were away" bar — the NEEDS YOU and YOUR TURN groups say what's waiting. Home's agents card still shows turns that ended while the page wasn't showing as one row (session, outcome, duration, the start of Claude's final reply); opening the Agents page clears it.
- Sessions are grouped NEEDS YOU / WORKING / DONE, each row with a context bar. Subagents sit under their session (type, the task it was given, its latest tool call while running, the start of its result when done) until the next prompt; they come from the SubagentStart/SubagentStop hooks and the `agent_id` on a subagent's tool calls.
- **Plan limits** (5-hour, weekly) sit in their own card under the session list, one line each: a meter, the percent and when it resets (amber from 80 %, red from 95 %). They come from the status line (terminal sessions) and from a small Claude Code mod Notch writes (`notch-limits`, loaded through `CLAUDE_CODE_PLUGIN_DIRS`) that saves Claude Code's readings to a file Notch watches whenever they move — so desktop sessions report them too. No sign-in or network involved.
- **Your turn**: a turn that ends by asking you something (the desktop app's wrap-up question, or a reply whose last line is a question) is "Asked you" (violet), grouped YOUR TURN, with a question-mark ear and the question in the peek — not "Done". The next prompt clears it.
- **Jump**: a session in the Claude desktop app opens its own chat ("Jump to chat": `claude://code/continue?session=local_…`, the app's id looked up from its session records); a terminal or IDE session brings that app forward. A pending request shows its chips and a hold countdown.
- Right bottom: live activity for the selected session — tool calls with a colored tool dot, name, target in mono and how long each took (the newest highlighted while working), other events as text — under a strip of the session's figures (context as a ring and cost when the status line reports them, files touched, tool calls, subagents) and its timeline (at least the last 2 minutes). All from the existing hooks and read-only transcript reads; nothing is added to the agents' context.
- "Jump to terminal" focuses the app hosting the session.

**Web**
- One toolbar row: back / forward / reload, address field (plain words → search engine from Settings; lock or private glyph; zoom % when not 100%; Go inside its right end), a Picture in Picture button while the tab has a video, then four menus grouped in one container — bookmarks, page (find, zoom, mobile site), protections (shield), tabs (count).
- Media: a tab playing audio/video is published to macOS Now Playing, so it shows as the "Web" player in the Media page, Home card, ears and peek (peek: −10 s, play/pause, +10 s, mute, Picture in Picture) and takes the media keys (⏮/⏭ skip 10 s). Tabs playing sound show a speaker (click to mute). Picture in Picture: the video flies to its corner, then the notch closes; coming back (Notch's button, or the PiP window's own back button) the notch opens first and the video flies into the page. The PiP window's ✕ just closes it.
- While the panel is open on the Web page: ⌘F find (search as you type, Return / ⌘G next, ⇧⌘G previous), ⌘+ / ⌘− / ⌘0 zoom (remembered per site). "Mobile Site" (per site) asks for the phone version.
- Tabs: a slim strip appears only with 2+ tabs (Show Tab Bar in the tabs menu hides it for good); ⌘-click opens a link in a background tab. Private tabs share a throwaway data store dropped with the last private tab and aren't restored; regular tabs reopen after relaunch (loading when first shown). A blank tab shows bookmark tiles.
- Protections: pop-ups (Block Scripted — default, clicked links open as tabs / Block All / Allow), redirect guard (no cross-site navigation by script or embedded frame without a click), native content blocking (EasyList, EasyPrivacy, URLhaus via `WKContentRuleList`, refreshed every 4 days), HTTPS upgrade, Safe Browsing warnings, no app-launching schemes, no camera/mic.
- Downloads go to the Shelf after a yes in a toast (name, size, site); apps, installers, disk images and scripts are refused outright, embedded frames can't start downloads, and files are quarantined like a Safari download (Gatekeeper checks them when opened). With the Shelf off they go to ~/Downloads.
- Blocked pop-ups/redirects show a toast over the page: Open/Follow, Always Allow (for the site), dismiss.
- Per-site (shield menu): ads & trackers, pop-up policy, redirects, JavaScript, Lockdown Mode, clear site data, reset. "Blocked This Session" lists blocked pop-ups and redirects (click one to open it in a new tab). Clear cache / cookies / all website data from the shield menu; Settings › Web lists site exceptions and stored website data.
- Web views stay alive (and keep playing) when the notch closes; the loading bar and toast float over the page so it gets every remaining point.

**Mirror**
- Camera preview (mirrored by default) with Start/Stop. Camera runs only while this page is visible.

**System**
- A 2×3 grid of graph tiles — CPU (user/system, die temperature), GPU (utilization), Memory (used/pressure), Network (down/up), Disk (read/write, SSD temperature), Battery (charge, time left, health, cycles, temperature) — each with its name, value and a line of detail on top and its chart across the full width of the tile underneath (shaded, a dashed rule at half scale) — and a Top processes card (CPU / Mem / Disk buttons choose the sort; memory in gray left of the value).
- Samples once a second, only while the page is visible. Processes are the owner's own (no privileges). Temperatures come from undocumented sensors and vanish if macOS removes them; there's no GPU sensor or fan on this Mac.

**Settings window** (gear)
- **General:** Modules (one switch each; off = tab, Home card, live activity and background work all stop), Behavior (open on hover, hide over full-screen apps, external displays, launch at login), Alerts (meeting heads-up off / 1–15 min, charging and low battery, AirPods and headphones, memory pressure and busy apps).
- **Appearance:** accent color (amber default, plus a few others; tabs, focus rings, the needs-you dot, Allow buttons, toasts), trackpad swipes, haptics, keyboard hints.
- Pages (reorder tabs, choose Home cards), per-module settings, Permissions status with deep links, Shortcuts.

## 3. Global behavior
- Multi-display: one panel per screen that has a notch; on notchless screens draw a virtual notch only if "Show on external displays" is on.
- Full-screen apps: hide by default.
- Keyboard: Esc closes; ⌘1–⌘8 switch tabs while open; on Shelf and Tools, arrows / Return / Space / Delete act on the page (not while typing, and not when the panel was opened by hovering); global shortcut to toggle the panel (default Fn+Space — changed from ⌥Space, which the owner uses elsewhere; configurable in M9).
- Accessibility: every control is a real button with a label; all text ≥ 4.5:1 on its background.

## 4. Data shown in the mockups
All names in the mockups (tracks, sessions, files) are placeholders. Weather location: Cupertino, CA until a city is chosen in Settings › Home; units °F.

## 5. Out of scope for v1
Volume/brightness HUD replacement, lock-screen widgets, per-app volume mixer, lyrics, notifications mirroring. Keep them in mind for the module system.
