# Build Plan

> **Status:** M1–M9 are all built. This file is kept as the record of the order the app was
> built in; what changed along the way is in `DECISIONS.md`, and current behavior is in `SPEC.md`.

Each milestone ends with the app running on the Mac. Check the acceptance criteria before moving on.

## M1 — Shell, window, geometry
- Xcode project (macOS app, SwiftUI lifecycle + AppDelegate), accessory policy, status item, stable signing.
- `NotchGeometry` (+ tests), `NotchPanel`, one window per notched screen, re-layout on screen changes.
- `NotchShape` + closed ⇄ expanded spring animation; click to open, click-outside / Esc to close.
- Header with tab placeholders split around the camera spacer; empty pages.
**Done when:** the closed shape is indistinguishable from the hardware notch; opening never steals focus from the front app; clicks outside the shape reach apps underneath; works after closing the lid with an external display attached.

## M2 — Theme, module system, settings skeleton
- `Theme.swift` from `design/tokens.json`.
- `NotchModule`, `ModuleRegistry`, `ActivityCenter` (+ priority resolver tests).
- In-panel Settings page: module switches + behavior switches, persisted; launch at login; hover mode.
**Done when:** toggling a module removes its tab live and calls `stop()`.

## M3 — Media
- Adapter stream → notifications → AppleScript fallback chain; source picker; transport; artwork.
- Home card, Media page, now-playing ears.
**Done when:** Spotify, Apple Music, and a browser tab (YouTube) all show correctly, including art updates on skip.

## M4 — Shelf + AirDrop + drag target
- Drag-target mode with the two zones; Shelf storage, expiry, drag-out, remove, AirDrop all.
**Done when:** a Finder drag can be kept on the shelf, survives an app restart, and can be dragged into Mail; AirDrop sheet appears in front.

## M5 — Home page: date, weather, calendar
- Today card with weather (WeatherKit or Open-Meteo) and next event.
**Done when:** Home matches `design/Prototype.dc.html` Home layout.

## M6 — Tools: Pomodoro, To-do, Clipboard
- Pomodoro state machine (+ tests), notifications, timer ears.
- To-do with SwiftData; text-field focus-on-demand.
- Clipboard poller with concealed-type filtering, ⌘⇧V shortcut, copy/paste actions.
**Done when:** typing in the to-do field works without the panel stealing focus afterwards; password-manager copies never appear.

## M7 — Agents (Claude Code)
- Localhost listener + token, hook installer with diff/backup, session store, Agents page, Home card,
  needs-permission and done ears, Allow/Deny round-trip via `PermissionRequest`.
- StatusLine forwarder for context/limit/cost gauges.
**Done when:** running two Claude Code sessions shows both; a permission prompt can be approved from the closed notch; quitting the app never blocks Claude.

## M8 — Mirror & Web
- Lazy camera with mirror; persistent WKWebView with address bar, bookmarks, search engine setting.
**Done when:** camera light turns off within a second of closing the notch; audio in the web view keeps playing when collapsed.

## M9 — Polish
- Full Settings window (page order, Home card picker, per-module settings, permissions status, shortcuts).
- Full-screen hide, multi-display options, ⌘1–⌘8 tab shortcuts, accessibility pass, idle CPU ≈ 0%.

## Later
Built since M9: the System page, lyrics, Reminders sync, notch alerts, the Agents timeline.

Still open: HUD replacement, per-app volume mixer, to-do favorites/auto-archive, reorderable live-activity priority.
