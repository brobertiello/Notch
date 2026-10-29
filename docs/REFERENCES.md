# References & Licenses

| Project | License | Use it for | May copy code? |
|---|---|---|---|
| [MrKai77/DynamicNotchKit](https://github.com/MrKai77/DynamicNotchKit) | MIT | Notch window, expand/collapse, notchless fallback | Yes (keep LICENSE) |
| [Lakr233/NotchDrop](https://github.com/Lakr233/NotchDrop) | MIT | Shelf, AirDrop, expiry | Yes (keep LICENSE) |
| [ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) | BSD-3-Clause | System-wide now playing after macOS 15.4 | Yes — vendor it (keep LICENSE) |
| [farouqaldori/vibe-notch](https://github.com/farouqaldori/vibe-notch) | Apache-2.0 | Claude Code hooks → socket → approvals UI | Yes (keep NOTICE; drop its analytics) |
| [TheBoredTeam/boring.notch](https://github.com/TheBoredTeam/boring.notch) | GPL-3.0 | Window flags, focus-on-demand, camera engine, fullscreen handling, HUD | **No — read only** |
| [Ebullioscopic/Atoll](https://github.com/Ebullioscopic/Atoll) | GPL-3.0 | Clipboard, gestures, stats, mixer | **No — read only** |
| [gokulsvision/my-notch](https://github.com/gokulsvision/my-notch) | GPL-3.0 | Persistent WKWebView tab | **No — read only** |
| [sindresorhus/KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts), [Defaults](https://github.com/sindresorhus/Defaults), [LaunchAtLogin](https://github.com/sindresorhus/LaunchAtLogin-Modern) | MIT | Shortcuts, settings, login item | Yes (SPM) |
| [Maccy](https://github.com/p0deje/Maccy) | MIT | Clipboard polling & filtering patterns | Yes (keep LICENSE) |
| [EasyList / EasyPrivacy](https://easylist.to) | GPL-3.0 or CC BY-SA 3.0 | Web content blocking (filter data) | Downloaded at runtime, never bundled or committed |
| [URLhaus filter](https://gitlab.com/malware-filter/urlhaus-filter) | CC0 (lists) | Web malware-site blocking | Downloaded at runtime |

Docs:
- Claude Code hooks: https://code.claude.com/docs/en/hooks
- NSScreen safe area / auxiliary areas, NSPanel, NSSharingService, AVCaptureSession, EventKit, WeatherKit — Apple Developer Documentation.

Key gotchas (from research):
- MediaRemote is entitlement-gated since macOS 15.4; the perl adapter is a loophole Apple could close — keep fallbacks.
- Ad-hoc signing resets Accessibility grants on every rebuild — use a stable certificate.
- A Stop hook that exits with code 2 blocks Claude from stopping; notification hooks must exit 0.
- Claude Code transcript JSONL format is undocumented; prefer hook payloads.
- Competitor feature ideas worth keeping in mind: NotchNook's persistent tray and to-do favorites/auto-archive, Boring Notch's screenshot-hiding (`sharingType = .none`), Atoll's `open -a App /path` to push files to the shelf, NotchDrop's ⌥-click delete.
