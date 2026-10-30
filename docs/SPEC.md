# Product Spec

## 1. States of the notch

| State | Size | Trigger |
|---|---|---|
| **Closed / idle** | Exactly the hardware notch (≈190×32 pt, measured at runtime) | Default |
| **Closed / live activity ("ears")** | Notch widens left and right; content sits in the "ears" beside the camera | A module publishes an activity |
| **Peek** | ≈420×100 pt (never narrower than the current ears), bottom radius 22 | Hover the notch for 120 ms (when "Open on hover" is off) |
| **Drag target** | Drops down to ≈460×116 pt with two zones | A file drag enters the notch area |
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
| 2 | Agent finished | Green check + session name | "Done · N files" | 400 | 4 s, then falls through |
| 3 | Pomodoro running | Mini progress ring | `MM:SS` countdown (orange) | 300 | While running |
| 4 | Now playing | Album art (20 pt, r5) | 5-bar live waveform | 290 | While playing |
| — | Idle | — | — | notch | — |

- Priority order is fixed for v1 (shown read-only in Settings); make it reorderable later.
- Clicking the Allow button in the ear resolves the request without opening the panel.
- Activities from disabled modules are never shown.
- Two-finger trackpad swipes over the notch (Settings › General › Trackpad, on by default): down opens,
  up closes (peek, or the open panel where nothing scrolls), left/right over the now-playing ears go to
  the previous/next track (±10 s for Web page media). A haptic tick confirms a swipe and marks a dragged
  file reaching a drop zone.

## 2. Expanded panel

### 2.1 Header (40 pt tall, aligned with the notch)
- **Left of camera:** tabs `Home`, `Media`, `Shelf`, `Tools` (pill tabs; active = filled chip, white, semibold).
- **Center:** empty spacer exactly the notch width (camera housing).
- **Right of camera:** tabs `Agents`, `Web`, `Mirror`, then a **Settings** icon button.
- Agents tab shows an amber dot while any request is pending.
- Disabled modules remove their tab. Home and Settings are always present.

### 2.2 Pages (each has its own layout)

**Home** — 3-column grid, rows 200 pt:
- Row 1: Now playing (1.35fr) · Today (date, weather, next calendar event) · Pomodoro ring.
- Row 2: Claude agents summary (span 2; inline Allow/Deny for a pending request) · Shelf preview (3 thumbnails + "AirDrop all").
- Cards for disabled modules disappear; the grid reflows.

**Media**
- Left card: 220 pt art, source picker chips (Spotify / Apple Music / Browser), title, artist, waveform, scrubber with elapsed/remaining, prev/play-pause/next.
- Right card: "Up next" (next 3 tracks, click to play where the player supports it) + output volume slider.

**Shelf**
- Dashed drop area, 6-column grid of file tiles (thumbnail or type badge, name, size, × remove).
- Items expire after 1 day (configurable); pinned items (pin badge) never expire. Drag a tile out to use the file anywhere.
- Right-click a tile: Open, Pin, Copy Path, Convert To (PNG / JPEG / HEIC) and Resize (50%, 25%, 2048 px,
  1024 px) for images, Compress (HEVC 1080p / H.264 720p MP4) for videos, Compress to ZIP, Remove. Results
  land on the Shelf as new items; the original stays.
- Actions: AirDrop all, Zip all, Clear shelf (keeps pinned items). Empty state: "Shelf is empty — drag files onto the notch".

**Tools** — 3 equal columns:
- **Pomodoro:** mode chips (Focus 25 / Short break 5 / Long break 15), large ring, `MM:SS`, "N focus sessions today", Start/Pause, Reset. Notification + optional sound at transitions; long break after 4 focus sessions.
- **To-do:** checklist with done count, add-task field. Synced with a Reminders list ("Notch" by default,
  changeable in Settings › Tools) so it matches the owner's iPhone; tasks checked off show until the end
  of the day. The first sync moves local items into Reminders. Off (or no access): a local list as before.
- **Clipboard:** a Clear button (click twice to confirm) beside Pause. Recent items (text, code in mono, images, links) with source app tag; click to copy (shows "Copied" for 1.5 s); ⌥-click to paste into the front app. Concealed/transient pasteboard types are never stored. Global shortcut ⌘⇧V opens this page.

**Agents** (Claude Code)
- Left: session list — name (project folder), status line, where it runs (Terminal / VS Code / Desktop), age. Status dot colors: amber = needs you, blue = working, green = done, grey ring = idle.
- Right top: **Permission request card** — tool, command/target in mono, cwd, buttons **Allow once**, **Always allow `<rule>`**, **Deny**. Several pending: ‹ 2 of 3 › steps through the queue. When none pending: a **while you were away** summary (turns that ended while the page wasn't showing: session, outcome, duration, the start of Claude's final reply; "Got it" or leaving the page clears it), else "No pending requests" + last decision. Home's agents card shows the same summary as one row.
- Right bottom: live activity for the selected session — tool calls with tool icon, name and target in mono (the newest highlighted while working), other events as text — and gauges: context used %, 5-hour limit %, session cost. All from the existing hooks and read-only transcript reads; nothing is added to the agents' context.
- "Jump to terminal" focuses the app hosting the session.

**Web**
- One toolbar row: back / forward / reload, address field (plain words → search engine from Settings; lock or private glyph; zoom % when not 100%), Go, a Picture in Picture button while the tab has a video, then four menus — bookmarks, page (find, zoom, mobile site), protections (shield), tabs (count).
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

**Settings** (gear) — two columns in-panel, plus a full Settings window later:
- **Modules:** one switch per module with a one-line description. Off = tab, Home card, live activity and background work all stop.
- **Behavior:** Open full panel on hover (default off → hover peeks, click opens), Hide over full-screen apps (on), Show on external displays (off), Launch at login (on).
- **Closed-notch priority:** read-only list (v1).
- Full Settings window (v1.1): Pages (reorder tabs, choose Home cards), per-module settings, Permissions status with deep links, Shortcuts.

## 3. Global behavior
- Multi-display: one panel per screen that has a notch; on notchless screens draw a virtual notch only if "Show on external displays" is on.
- Full-screen apps: hide by default.
- Keyboard: Esc closes; ⌘1–⌘8 switch tabs while open; global shortcut to toggle the panel (default Fn+Space — changed from ⌥Space, which the owner uses elsewhere; configurable in M9).
- Accessibility: every control is a real button with a label; all text ≥ 4.5:1 on its background.

## 4. Data shown in the mockups
All names in the mockups (tracks, sessions, files) are placeholders. Weather location: Cupertino, CA by default, configurable; units °F.

## 5. Out of scope for v1
Volume/brightness HUD replacement, lock-screen widgets, system monitor, per-app volume mixer, lyrics, notifications mirroring. Keep them in mind for the module system.
