# Architecture

## 1. Process & app shell
- Single app, `NSApp.setActivationPolicy(.accessory)`, menu-bar `NSStatusItem` (Open, Settings…, Quit).
- `AppDelegate` owns: `ScreenManager`, `ModuleRegistry`, `ActivityCenter`, `SettingsStore`.
- Launch at login: `SMAppService.mainApp`.
- Optional later: a tiny helper CLI (`notchctl`) for Claude hooks if HTTP isn't used.

## 2. The notch window
`NotchPanel: NSPanel`
- `styleMask: [.borderless, .nonactivatingPanel]`, `isOpaque = false`, `backgroundColor = .clear`, `hasShadow = false`.
- `level = .mainMenu + 3`.
- `collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]`.
- `canBecomeKey` returns `wantsKeyForTextInput` (false by default; set true only while a text field
  — to-do input, web address bar — is focused, then reset). This prevents stealing focus.
- `becomesKeyOnlyIfNeeded = true`; accept file drags (`registerForDraggedTypes([.fileURL])`).
- Frame is a fixed, generous rect (e.g. 900×560 pt) pinned to the top center of the screen; the SwiftUI
  content draws the animated `NotchShape` inside it. Clicks outside the visible shape must pass through:
  update `ignoresMouseEvents` based on hit-testing, or size the window to the shape on state change.
- Hosting: `NSHostingView(rootView: NotchRootView(model:))`.

`NotchGeometry` (pure value type — unit test it)
```swift
struct NotchGeometry {
    let screenFrame: CGRect
    let hasHardwareNotch: Bool
    let notchSize: CGSize          // from safeAreaInsets.top + auxiliary areas, or virtual 190×32
    static func from(_ screen: NSScreen) -> NotchGeometry
}
```
- Notch height: `screen.safeAreaInsets.top` (0 → no notch).
- Notch width: `screen.frame.width - auxiliaryTopLeftArea.width - auxiliaryTopRightArea.width`.
- Treat `safeTop == 0` or nil auxiliary areas as "no notch" (covers macOS 27's below-notch menu bar mode).
- Recompute on `NSApplication.didChangeScreenParametersNotification`.

`ScreenManager` keeps one `NotchWindowController` per eligible screen; services are shared singletons.

Hover: `NSTrackingArea` over the closed-notch rect (`.mouseEnteredAndExited, .activeAlways`), debounced
collapse (300 ms). Never poll mouse location.

Full-screen detection: start with a public heuristic (frontmost app window frame == screen frame and
menu bar hidden); add private SkyLight detection only if needed.

## 3. View model
```swift
@Observable final class NotchViewModel {
    enum Mode { case closed, dragTarget, expanded }
    var mode: Mode = .closed
    var selectedTab: ModuleID = .home
    var activeActivity: LiveActivity?   // from ActivityCenter
}
```

## 4. Module system
```swift
protocol NotchModule: AnyObject, Identifiable {
    var id: ModuleID { get }
    var title: String { get }
    var icon: String { get }              // SF Symbol name
    var tabSide: TabSide { get }          // .left / .right / .none
    var isEnabled: Bool { get set }

    func start()                          // begin services; called when enabled
    func stop()                           // release everything; called when disabled / app quits

    @ViewBuilder func pageView() -> AnyView
    @ViewBuilder func homeCard() -> AnyView?
    @ViewBuilder func settingsView() -> AnyView?
}
```
Live activities:
```swift
struct LiveActivity: Identifiable, Equatable {
    enum Kind: Int, Comparable { case agentNeedsPermission = 0, agentDone, timer, nowPlaying }
    let id: String; let kind: Kind; let moduleID: ModuleID
    let expiresAt: Date?                  // agentDone = now + 4s
    let leftEar: AnyView; let rightEar: AnyView; let width: CGFloat
}
final class ActivityCenter { func publish(_:); func retract(id:); var current: LiveActivity? }
```
`current` = lowest `kind` among non-expired activities from enabled modules. Pure resolver → unit test.

Modules v1: `MediaModule`, `ShelfModule`, `ToolsModule` (Pomodoro + ToDo + Clipboard as sub-services),
`AgentsModule`, `WebModule`, `MirrorModule`, plus the fixed `HomePage` and `SettingsPage`.

## 5. Feature implementation notes

### Media (Spotify / Apple Music / any player)
Three tiers with automatic fallback:
1. **mediaremote-adapter** (BSD-3): bundle the framework + script, run
   `/usr/bin/perl mediaremote-adapter.pl <framework-path> stream` as a child `Process`, parse JSON lines.
   Run its `test` command at launch; if it fails, fall back. Interpolate elapsed time locally.
2. **Distributed notifications** (no permission): `com.apple.Music.playerInfo`,
   `com.spotify.client.PlaybackStateChanged`.
3. **AppleScript / ScriptingBridge** for transport + artwork. Needs `NSAppleEventsUsageDescription`
   and (if ever sandboxed) the apple-events entitlement. Only talk to players already running;
   run off-main with a timeout.
Waveform: fake it from playback state (animated bars) in v1.

### Shelf + AirDrop
- Drop: `.onDrop(of: [.fileURL])` on the drag-target view and the Shelf page. Copy files into
  `~/Library/Application Support/<app>/Shelf/<uuid>/` (or store security-scoped bookmarks), index in JSON.
- Drag out: `.onDrag { NSItemProvider(contentsOf: url) }`.
- Expiry: sweep on launch and hourly; default 24 h.
- AirDrop: `NSSharingService(named: .sendViaAirDrop)`, check `canPerform(withItems:)`,
  `NSApp.activate()` before `perform(withItems:)` so the sheet isn't hidden.
- Drag-target mode: detect drag entering the notch region via the panel's `draggingEntered`.

### Clipboard history
- Timer every 0.5 s comparing `NSPasteboard.general.changeCount`.
- Skip types `org.nspasteboard.ConcealedType`, `org.nspasteboard.TransientType`, `org.nspasteboard.AutoGeneratedType`.
- Store text, URLs, file refs, images (thumbnails); cap at N items (default 50); app ignore-list; pause toggle.
- Paste-to-front-app (⌥-click) requires Accessibility to synthesize ⌘V via `CGEvent`.

### Pomodoro
Pure state machine (`idle → focus → shortBreak/longBreak → focus…`), driven by a 1 s timer only while running.
`UserNotifications` at transitions. Persist daily session counts.

### To-do
SwiftData model `TodoItem { id, text, done, favorite, createdAt, completedAt }`. Optional later: mirror to Apple Reminders via EventKit.

### Date / time / weather / calendar
- Calendar: EventKit `EKEventStore.requestFullAccessToEvents`; next event today.
- Weather: WeatherKit if a paid developer account is available (entitlement + capability);
  otherwise a keyless public API (e.g. Open-Meteo) with fixed lat/long from Settings. Refresh every 30 min. °F.

### Claude agent status
Use Claude Code's official hooks. Two options — pick HTTP for v1:
- **HTTP hooks:** app runs a localhost-only listener (`Network.framework` `NWListener` on 127.0.0.1, random
  port written to `~/Library/Application Support/<app>/port`, plus a shared secret token).
- **Command hooks:** a small script that forwards stdin JSON to a Unix socket (Vibe Notch pattern).

Events to subscribe: `SessionStart`, `SessionEnd`, `UserPromptSubmit` (working), `PreToolUse`/`PostToolUse`
(tool + target), `PermissionRequest` (needs you — can return allow/deny), `Notification`
(`permission_prompt`, `idle_prompt`, …), `Stop` (done), `StopFailure`, `SubagentStart`/`SubagentStop`.
- Notification-only hooks must never block Claude: always exit 0 / respond quickly.
- `PermissionRequest`: hold the HTTP response until the user decides (with a timeout that falls back to
  Claude's normal prompt). Treat as security-sensitive: bind to localhost, require the token.
- "Always allow" writes the rule through Claude Code's own permission settings — confirm with the user.
- Usage gauges: have the user's statusLine script also POST its JSON (context %, cost, rate_limits) to the app.
- Installer: Settings button that shows a diff of the `~/.claude/settings.json` hook entries, backs up, merges.
- Session identity: `session_id` + `cwd` (display the folder name).
- Do not read Claude credentials from the keychain.

### Web
Single long-lived `WKWebView` owned by `WebModule`; hidden, not destroyed, when the notch closes.
Named persistent `WKWebsiteDataStore` so logins persist. Address bar uses the focus-on-demand rule.

### Mirror
`AVCaptureSession` created lazily, started on page appear, stopped on disappear / notch close.
`NSCameraUsageDescription`. Preview via `AVCaptureVideoPreviewLayer` in an `NSViewRepresentable`, mirrored.

## 6. Permissions checklist (Info.plist / runtime)
| Feature | Requirement |
|---|---|
| Media via AppleScript | `NSAppleEventsUsageDescription` (Automation prompt per player) |
| Camera | `NSCameraUsageDescription` |
| Calendar | `NSCalendarsFullAccessUsageDescription` |
| Location (weather, optional) | `NSLocationWhenInUseUsageDescription` |
| Paste-to-front-app, future HUD | Accessibility (System Settings → Privacy) |
| Notifications | `UNUserNotificationCenter` authorization |

## 7. Suggested project layout
```
NotchApp/
  App/            AppDelegate, StatusItem, SettingsStore
  Window/         NotchPanel, NotchWindowController, ScreenManager, NotchGeometry, NotchShape
  Core/           NotchModule, ModuleRegistry, ActivityCenter, NotchViewModel, Theme (from tokens.json)
  Modules/
    Media/ Shelf/ Tools/{Pomodoro,Todo,Clipboard}/ Agents/ Web/ Mirror/ Home/ Settings/
  ThirdParty/     mediaremote-adapter (+ LICENSE)
  Resources/
NotchAppTests/
```
