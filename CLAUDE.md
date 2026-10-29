# CLAUDE.md — Notch App

Personal MacBook notch utility. Runs only on the owner's Mac; never distributed.

## Stack (decided)
- Swift 6, SwiftUI views hosted in AppKit (`NSPanel`). Target macOS 14+ (test on the owner's current macOS).
- **Not sandboxed**, not Mac App Store. Signed with a **stable** Apple Development certificate
  (ad-hoc signing makes macOS drop Accessibility grants on every rebuild).
- App runs with `.accessory` activation policy (no Dock icon) plus a menu-bar status item.
- Persistence: `UserDefaults` (via Codable / the `Defaults` package) for settings; SwiftData or JSON
  files in Application Support for to-dos, shelf index, clipboard history.
- Dependencies allowed: Swift Package Manager only. Prefer MIT/BSD/Apache packages.

## Licensing rule
Boring Notch and Atoll are **GPL-3.0**. Read them for patterns, but do **not** copy code from them —
re-implement. Code may be adapted from MIT/BSD/Apache projects (NotchDrop, DynamicNotchKit,
mediaremote-adapter, Vibe Notch) with their license files kept in `ThirdParty/`. See `docs/REFERENCES.md`.

## Architecture rules
- Every feature is a **module** conforming to `NotchModule` (see `docs/ARCHITECTURE.md`). Modules are
  self-contained: own service, own views (closed ear, page, Home card), own settings view.
- Modules can be disabled in Settings; a disabled module must stop all its work (timers, streams,
  camera, web view) — not just hide its UI.
- Event-driven by default. The only intentional poll is clipboard `changeCount` (~0.5 s).
  No polling for hover (use `NSTrackingArea`), media (use streams/notifications), or agents (use hooks).
- Camera and WKWebView must be fully idle when their page is not visible / the notch is closed
  (web view stays alive but hidden; camera session stops).
- The notch panel must never steal focus, except while a text field is actively being edited.
- All colors, sizes, radii and timings come from `design/tokens.json` → a generated/hand-kept
  `Theme.swift`. No ad-hoc hex values in views.

## Design source of truth
- `docs/SPEC.md` for behavior, `design/tokens.json` for the look,
  `design/Prototype.dc.html` for the reference layout and interaction logic.
- Match the closed-notch shape exactly to the hardware notch; the panel must read as the notch growing.

## Build & test
- `scripts/dev.sh test` (regenerates the XcodeGen project, builds, runs tests); `scripts/dev.sh run` to launch.
  `scripts/dev.sh install` puts a Release build in /Applications (the daily copy; launch at login).
  It sets `DEVELOPER_DIR` to Xcode.app because `xcode-select` points at the Command Line Tools.
- Add new source files under `NotchApp/` or `NotchAppTests/`, then regenerate (never edit the .xcodeproj).
- Drive a running Debug build with `scripts/notch-debug.swift` (open, close, tab:<id>, simulate:<0-3>, …).

## Working conventions
- Work milestone by milestone from `docs/BUILD_PLAN.md`; keep the app runnable after each.
- Add a short note to `docs/DECISIONS.md` (create it) when deviating from the plan.
- Unit-test pure logic (priority resolver, Pomodoro state machine, geometry math, hook event parsing).
- Never write to `~/.claude/settings.json` without showing the diff and getting confirmation; back it up first.
