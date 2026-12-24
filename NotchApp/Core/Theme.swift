// Hand-kept mirror of design/tokens.json; ThemeTests keeps the two in sync.
import SwiftUI

enum Theme {
    enum Colors {
        /// Flattened token path ("surface", "status.needsYou", "airdrop.bg", …) → 0xRRGGBB.
        static let hex: [String: UInt32] = [
            "notch": 0x000000,
            "surface": 0x141416,
            "surfaceRaised": 0x1A1A1D,
            "input": 0x1F1F22,
            "chip": 0x26262A,
            "track": 0x2C2C30,
            "divider": 0x26262A,
            "dashedBorder": 0x3A3A40,
            "textPrimary": 0xF2F2F4,
            "textSecondary": 0xA1A1A8,
            "textTertiary": 0x8E8E96,
            "textQuaternary": 0x6B6B72,
            "textEmphasis": 0xFFFFFF,
            "textOnAccent": 0x000000,
            "accent": 0xF5A623,
            "accentTintBg": 0x1F1A12,
            "accentTintBorder": 0x3A2E18,
            "accentTextMuted": 0xC9A979,
            "chipText": 0xC9CBD1,
            "status.needsYou": 0xF5A623,
            "status.working": 0x5AA9FF,
            "status.asked": 0xB592FF,
            "status.done": 0x34C759,
            "status.idle": 0x3A3A40,
            "status.idleRing": 0x6B6B72,
            "status.failed": 0xFF5F57,
            "pomodoro": 0xFF7A45,
            "pomodoroLongBreak": 0xBF8CFF,
            "pomodoroText": 0xFF9A6E,
            "airdrop.border": 0x5AA9FF,
            "airdrop.bg": 0x0F1A26,
            "airdrop.text": 0xA9D0FF,
            "weatherSun": 0xF4C95D,
            "switchOn": 0x34C759,
            "switchOff": 0x3A3A40,
            "switchKnob": 0xFFFFFF,
            "fileBadge.image": 0x2B3A55,
            "fileBadge.document": 0x55302B,
            "fileBadge.archive": 0x2C2C30,
            "fileBadge.audio": 0x45305A,
            "fileBadge.video": 0x553F2B,
            "fileBadge.code": 0x2F4A3A,
            "fileBadge.folder": 0x2B4A55,
            "fileBadge.other": 0x303036,
            "fileBadge.text": 0xE6E6EA,
            "dropZone.border": 0x5A5A62,
            "dropZone.borderActive": 0xA1A1A8,
            "dropZone.bg": 0x121214,
            "dropZone.bgActive": 0x1C1C20,
            "airdropActive.border": 0xA9D0FF,
            "airdropActive.bg": 0x15263A,
            "todo.checkboxBorder": 0x5A5A62,
            "clipboard.text": 0xD7D7DC,
            "clipboard.copiedBg": 0x16241A,
            "agents.rowBg": 0x121214,
            "agents.rowIdleBg": 0x0B0B0C,
            "agents.rowNeedsYouBorder": 0x5A4318,
            "agents.selectedBorder": 0x3A3A40,
            "agents.commandBg": 0x0A0A0B,
            "agents.commandText": 0xE6E6EA,
            "agents.dotHalo": 0x3A2B10,
            "mirror.previewBg": 0x1E2328,
            "web.privateBg": 0x17132A,
            "web.privateBorder": 0x3B3163,
            "web.privateText": 0xB7A6F2,
        ]

        private static func token(_ path: String) -> Color {
            Color(hex: hex[path]!)
        }

        /// The token for amber; for another accent, `base` mixed toward it by `amount`.
        private static func derived(_ path: String, from base: UInt32, _ amount: Double) -> Color {
            guard accentChoice != .amber else { return token(path) }
            return Color(hex: mix(base, accentChoice.hex, amount))
        }

        /// `a` moved `t` of the way to `b`, per channel. Pure — tested.
        static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
            func channel(_ shift: UInt32) -> UInt32 {
                let x = Double((a >> shift) & 0xFF), y = Double((b >> shift) & 0xFF)
                return UInt32((x + (y - x) * min(max(t, 0), 1)).rounded()) << shift
            }
            return channel(16) | channel(8) | channel(0)
        }

        static let notch = token("notch")
        static let surface = token("surface")
        static let surfaceRaised = token("surfaceRaised")
        static let input = token("input")
        static let chip = token("chip")
        static let track = token("track")
        static let divider = token("divider")
        static let dashedBorder = token("dashedBorder")
        static let textPrimary = token("textPrimary")
        static let textSecondary = token("textSecondary")
        static let textTertiary = token("textTertiary")
        static let textQuaternary = token("textQuaternary")
        static let textEmphasis = token("textEmphasis")
        static let textOnAccent = token("textOnAccent")
        /// Settings › Appearance › Accent (set by `SettingsStore`, read on the main thread). Amber uses
        /// its exact tokens; the other choices derive their tints from the accent.
        nonisolated(unsafe) static var accentChoice = AccentChoice.amber

        static var accent: Color { derived("accent", from: 0x000000, 1) }
        static var accentTintBg: Color { derived("accentTintBg", from: 0x000000, 0.12) }
        static var accentTintBorder: Color { derived("accentTintBorder", from: 0x141416, 0.22) }
        static var accentTextMuted: Color { derived("accentTextMuted", from: 0x8E8E96, 0.55) }
        static let chipText = token("chipText")
        static var statusNeedsYou: Color { derived("status.needsYou", from: 0x000000, 1) }
        static let statusWorking = token("status.working")
        /// A turn that ended by asking you something (not a permission prompt).
        static let statusAsked = token("status.asked")
        static let statusDone = token("status.done")
        static let statusIdle = token("status.idle")
        /// Outline of the idle session dot (SPEC: "grey ring = idle").
        static let statusIdleRing = token("status.idleRing")
        static let statusFailed = token("status.failed")
        static let pomodoro = token("pomodoro")
        static let pomodoroLongBreak = token("pomodoroLongBreak")
        static let pomodoroText = token("pomodoroText")
        static let airdropBorder = token("airdrop.border")
        static let airdropBg = token("airdrop.bg")
        static let airdropText = token("airdrop.text")
        static let weatherSun = token("weatherSun")
        static let switchOn = token("switchOn")
        static let switchOff = token("switchOff")
        static let switchKnob = token("switchKnob")
        /// Shelf type-badge backgrounds by file category (keyed in `ShelfFileKind`).
        static let fileBadgeImage = token("fileBadge.image")
        static let fileBadgeDocument = token("fileBadge.document")
        static let fileBadgeArchive = token("fileBadge.archive")
        static let fileBadgeAudio = token("fileBadge.audio")
        static let fileBadgeVideo = token("fileBadge.video")
        static let fileBadgeCode = token("fileBadge.code")
        static let fileBadgeFolder = token("fileBadge.folder")
        static let fileBadgeOther = token("fileBadge.other")
        static let fileBadgeText = token("fileBadge.text")
        /// "Keep on Shelf" zone of the drag target; `Active` = under the cursor.
        static let dropZoneBorder = token("dropZone.border")
        static let dropZoneBorderActive = token("dropZone.borderActive")
        static let dropZoneBg = token("dropZone.bg")
        static let dropZoneBgActive = token("dropZone.bgActive")
        /// AirDrop zone under the cursor.
        static let airdropActiveBorder = token("airdropActive.border")
        static let airdropActiveBg = token("airdropActive.bg")
        /// Outline of an unchecked to-do checkbox.
        static let todoCheckboxBorder = token("todo.checkboxBorder")
        /// Clipboard history row text; `copiedBg` tints the row that was just copied.
        static let clipboardText = token("clipboard.text")
        static let clipboardCopiedBg = token("clipboard.copiedBg")
        /// Agents page session rows (idle rows sit darker), the selected/needs-you row outline,
        /// the permission card's command block, and the ring around the pulsing ear dot.
        static let agentsRowBg = token("agents.rowBg")
        static let agentsRowIdleBg = token("agents.rowIdleBg")
        static var agentsRowNeedsYouBorder: Color { derived("agents.rowNeedsYouBorder", from: 0x000000, 0.36) }
        static let agentsSelectedBorder = token("agents.selectedBorder")
        static let agentsCommandBg = token("agents.commandBg")
        static let agentsCommandText = token("agents.commandText")
        static var agentsDotHalo: Color { derived("agents.dotHalo", from: 0x000000, 0.22) }
        /// Mirror page camera area (behind the placeholder / before the first frame).
        static let mirrorPreviewBg = token("mirror.previewBg")
        /// Private tabs: the address field and tab pill tint, and their glyph and text.
        static let webPrivateBg = token("web.privateBg")
        static let webPrivateBorder = token("web.privateBorder")
        static let webPrivateText = token("web.privateText")
    }

    enum FontSize {
        static let micro: CGFloat = 10
        static let caption: CGFloat = 11
        static let small: CGFloat = 12
        static let tab: CGFloat = 12.5
        static let body: CGFloat = 13
        static let section: CGFloat = 14
        static let title: CGFloat = 15
        static let headline: CGFloat = 22
        static let display: CGFloat = 30
        /// Pomodoro Home card countdown.
        static let timerMedium: CGFloat = 20
        static let timerLarge: CGFloat = 34
        /// Tools page countdown inside the (compact) ring.
        static let timerPage: CGFloat = 26
        /// The line being sung: the lyrics card under the player, and the large layout's list.
        static let lyricsLine: CGFloat = 24
        static let lyricsLineSmall: CGFloat = 18
    }

    enum Fonts {
        static func ui(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
            .system(size: size, weight: weight)
        }

        static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
            .system(size: size, weight: weight, design: .monospaced)
        }

        static var caption: Font { ui(FontSize.caption) }
        static var small: Font { ui(FontSize.small) }
        static var body: Font { ui(FontSize.body) }
        static var title: Font { ui(FontSize.title) }
        static var headline: Font { ui(FontSize.headline) }
        static var display: Font { ui(FontSize.display) }
        static var timerMedium: Font { mono(FontSize.timerMedium, weight: .semibold) }
        static var timerLarge: Font { mono(FontSize.timerLarge, weight: .semibold) }
        static var timerPage: Font { mono(FontSize.timerPage, weight: .semibold) }
    }

    enum Radius {
        static let notchClosedBottom: CGFloat = 12
        static let dragTargetBottom: CGFloat = 22
        static let peekBottom: CGFloat = 22
        static let panelBottom: CGFloat = 30
        static let card: CGFloat = 18
        static let innerCard: CGFloat = 12
        static let row: CGFloat = 10
        static let control: CGFloat = 8
        static let pill: CGFloat = 999
        static let albumArtSmall: CGFloat = 5
        static let albumArt: CGFloat = 12
        static let albumArtLarge: CGFloat = 16
        /// Web page's live web view frame.
        static let webView: CGFloat = 14
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 6
        static let md: CGFloat = 10
        static let lg: CGFloat = 12
        static let xl: CGFloat = 16
        static let xxl: CGFloat = 20
    }

    enum Size {
        static let menuBarHeight: CGFloat = 32
        static let headerHeight: CGFloat = 40
        static let panelWidth: CGFloat = 840
        static let panelPaddingSides: CGFloat = 20
        static let panelPaddingBottom: CGFloat = 20
        static let pageHeight: CGFloat = 430
        /// How much of a scrolling list's bottom edge fades out (see `bottomFade`).
        static let scrollFade: CGFloat = 20
        /// Two rows and the gap between them fill `pageHeight` exactly.
        static let homeRowHeight: CGFloat = 209
        /// Relative width of the Home "Now playing" card (SPEC §2.2: 1.35fr · 1fr · 1fr).
        static let homeWideCardWeight: CGFloat = 1.35
        /// Letter spacing of the Today card's big date (display size).
        static let displayTracking: CGFloat = -0.5
        /// Today card current temperature.
        static let temperature: CGFloat = 18
        static let eventBarWidth: CGFloat = 3
        static let eventBarHeight: CGFloat = 26
        static let eventBarRadius: CGFloat = 2
        // closedWidth.idle is "hardware": the measured notch width, not a constant.
        static let closedWidthMusic: CGFloat = 290
        static let closedWidthTimer: CGFloat = 300
        static let closedWidthAgentDone: CGFloat = 400
        static let closedWidthAgentNeedsYou: CGFloat = 470
        static let closedWidthNotice: CGFloat = 460
        static let dragTargetWidth: CGFloat = 460
        static let dragTargetHeight: CGFloat = 116
        static let peekWidth: CGFloat = 420
        static let peekHeight: CGFloat = 100
        static let tabPaddingV: CGFloat = 6
        static let tabPaddingH: CGFloat = 11
        static let iconButton: CGFloat = 32
        static let statusDot: CGFloat = 8
        static let tabDot: CGFloat = 7
        static let tabGap: CGFloat = 2
        static let rowPaddingV: CGFloat = 8
        static let sideLabel: CGFloat = 14
        static let switchWidth: CGFloat = 40
        static let switchHeight: CGFloat = 24
        static let switchKnob: CGFloat = 18
        static let minTouchTarget: CGFloat = 28
        /// How far two fingers travel on the trackpad before a swipe over the notch acts.
        static let swipeThreshold: CGFloat = 28

        static let mediaArtEar: CGFloat = 20
        static let mediaArtPeek: CGFloat = 44
        static let mediaArtHome: CGFloat = 110
        static let mediaArtPage: CGFloat = 220
        static let mediaArtQueue: CGFloat = 36
        static let mediaProgressPeek: CGFloat = 3
        static let mediaProgressHome: CGFloat = 4
        static let mediaProgressPage: CGFloat = 5
        static let mediaTransportButtonLarge: CGFloat = 44
        static let mediaPlayButton: CGFloat = 36
        static let mediaPlayButtonLarge: CGFloat = 52
        static let mediaTransportGlyphLarge: CGFloat = 20
        static let mediaWaveformEarHeight: CGFloat = 16
        static let mediaWaveformEarBar: CGFloat = 3
        static let mediaWaveformEarGap: CGFloat = 2
        static let mediaWaveformPageHeight: CGFloat = 30
        static let mediaWaveformPageBar: CGFloat = 4
        static let mediaWaveformPageGap: CGFloat = 3
        /// Media page: the compact player (C) and the large-artwork layout (D).
        /// System tab.
        static let systemSideWidth: CGFloat = 250
        /// A tile's chart, along its bottom edge.
        static let systemChartHeight: CGFloat = 70
        static let systemProcessValueWidth: CGFloat = 52
        /// Closed-notch notices (meeting, battery, AirPods, alerts).
        static let noticePeekIcon: CGFloat = 24
        static let noticeLevelWidth: CGFloat = 120
        static let noticeLevelHeight: CGFloat = 4
        static let mediaArtCompact: CGFloat = 140
        static let mediaCompactPlayerHeight: CGFloat = 172
        static let mediaLargeArtColumn: CGFloat = 370
        static let mediaTransportCompact: CGFloat = 36
        static let mediaPlayCompact: CGFloat = 42
        static let mediaControlsHeight: CGFloat = 28
        static let mediaRecentRowArt: CGFloat = 28
        static let mediaRecentRowsVisible: CGFloat = 4
        static let mediaRecentTileColumns: CGFloat = 6

        static let shelfSectionPadding: CGFloat = 18
        static let shelfGridGap: CGFloat = 14
        static let shelfTileHeight: CGFloat = 92
        /// The pin / copy path / more strip over a hovered or focused tile.
        static let shelfQuickActionHeight: CGFloat = 26
        static let shelfRemoveButton: CGFloat = 22
        /// How far the × button sticks out past the tile's top-right corner.
        static let shelfRemoveOffset: CGFloat = 6
        static let shelfHomePreview: CGFloat = 52
        static let shelfPreviewGap: CGFloat = 8
        static let shelfButtonPaddingV: CGFloat = 9
        static let shelfHomeButtonPadding: CGFloat = 7
        /// Dashed/solid outline of the shelf section, Home card and drop zones.
        static let shelfBorderWidth: CGFloat = 1.5
        static let shelfDashLength: CGFloat = 5
        static let shelfDashGap: CGFloat = 4

        static let dropZoneInset: CGFloat = 14
        /// Gap between the hardware notch's bottom and the drop zones.
        static let dropZoneCameraGap: CGFloat = 4
        static let dropZoneGlyph: CGFloat = 16
        static let dropZoneActiveScale: CGFloat = 1.03
        static let dropZoneInactiveOpacity: CGFloat = 0.6

        /// Pomodoro rings: outer size and stroke (the stroke is inset by its width, as in the prototype SVGs).
        static let pomodoroRingEar: CGFloat = 18
        static let pomodoroRingEarStroke: CGFloat = 3
        static let pomodoroRingPeek: CGFloat = 36
        static let pomodoroRingPeekStroke: CGFloat = 4
        static let pomodoroRingHome: CGFloat = 104
        static let pomodoroRingHomeStroke: CGFloat = 6
        /// With the presets beside it, as wide as a Tools column allows.
        static let pomodoroRingPage: CGFloat = 162
        static let pomodoroRingPageStroke: CGFloat = 7
        /// Space between the phase chips and the Tools-page ring.
        static let pomodoroRingPageGap: CGFloat = 12
        static let pomodoroChipPaddingV: CGFloat = 5
        static let pomodoroButtonPaddingV: CGFloat = 9
        static let pomodoroButtonPaddingH: CGFloat = 22
        static let pomodoroButtonGap: CGFloat = 8
        static let pomodoroHomeButtonPaddingH: CGFloat = 14
        /// −/+ buttons beside the Tools page ring; the custom-minutes field in the chip row.
        static let pomodoroAdjustButton: CGFloat = 28
        static let pomodoroCustomFieldWidth: CGFloat = 30
        static let pomodoroChipIconGap: CGFloat = 3
        /// Rows for the other timers under the big one.
        static let pomodoroListRing: CGFloat = 22
        static let pomodoroListRingStroke: CGFloat = 3
        static let pomodoroListRowPaddingV: CGFloat = 6
        static let pomodoroListGap: CGFloat = 6
        /// The other timers' small rings: stacked beside the Home ring, in a row under the Tools one.
        static let pomodoroSatelliteHome: CGFloat = 22
        static let pomodoroSatelliteHomeStroke: CGFloat = 3
        static let pomodoroSatelliteTools: CGFloat = 50
        static let pomodoroSatelliteToolsStroke: CGFloat = 4
        static let pomodoroPresetsWidth: CGFloat = 52
        static let pomodoroDeleteButton: CGFloat = 15
        /// Play/pause and reset inside the big rings.
        static let pomodoroInnerButtonHome: CGFloat = 24
        static let pomodoroInnerButtonTools: CGFloat = 32

        static let todoCheckbox: CGFloat = 16
        static let todoCheckboxBorder: CGFloat = 1.5
        static let todoCheckboxRadius: CGFloat = 5
        static let todoCheckGlyph: CGFloat = 8
        static let todoRowPaddingV: CGFloat = 7
        static let todoRowGap: CGFloat = 2
        static let todoInputHeight: CGFloat = 32

        static let clipboardRowPaddingV: CGFloat = 9
        static let clipboardItemGap: CGFloat = 8
        static let clipboardThumbnail: CGFloat = 16
        static let clipboardThumbnailRadius: CGFloat = 4

        static let agentsSessionListWidth: CGFloat = 248
        /// Home agents card: the 5-hour and weekly meters in its header.
        static let agentsHomeLimitBarWidth: CGFloat = 36
        /// Agents page: the right rail (plan limits, context, totals) and the selected agent's timeline.
        /// The selected session's figures, in one strip in its card.
        static let agentsStatStripHeight: CGFloat = 34
        static let agentsStatRing: CGFloat = 18
        /// Plan limits under the session list: "5-hour" · bar · "42% · 4:10".
        static let agentsLimitLabelWidth: CGFloat = 44
        static let agentsLimitDetailWidth: CGFloat = 72
        static let agentsLaneLabelWidth: CGFloat = 96
        static let agentsLaneHeight: CGFloat = 24
        static let agentsBarHeight: CGFloat = 10
        static let agentsSubBarHeight: CGFloat = 8
        static let agentsMarkerSize: CGFloat = 12
        static let agentsToolNameWideWidth: CGFloat = 56
        /// Dot ↔ name, ear items, card buttons.
        static let agentsItemGap: CGFloat = 8
        static let agentsSectionRadius: CGFloat = 16
        static let agentsCardPadding: CGFloat = 18
        /// Letter spacing of the "PERMISSION REQUEST" caption.
        static let agentsCaptionTracking: CGFloat = 0.4
        static let agentsButtonPaddingV: CGFloat = 8
        static let agentsButtonPaddingH: CGFloat = 14
        /// Space above the permission card's buttons.
        static let agentsButtonsGap: CGFloat = 14
        static let agentsIdleRingWidth: CGFloat = 1.5
        static let agentsActivityTimeWidth: CGFloat = 38
        static let agentsToolIconWidth: CGFloat = 14
        static let agentsToolNameWidth: CGFloat = 40
        static let agentsTookWidth: CGFloat = 30
        /// Room a timeline tick's time label needs to its right.
        static let agentsTickLabelWidth: CGFloat = 36
        /// Subagent rows sit under their session, indented past a guide line.
        static let agentsSubagentIndent: CGFloat = 14
        /// Lines up a finished task's message with its name (past the status dot).
        static let agentsAwayIndent: CGFloat = 16
        static let agentsActivityGap: CGFloat = 7
        static let agentsDetailsGap: CGFloat = 18
        /// The request card's command box grows with its text up to this, then scrolls.
        static let agentsCommandMaxHeight: CGFloat = 96
        static let agentsGaugesWidth: CGFloat = 160
        static let agentsGaugeHeight: CGFloat = 4
        static let agentsHomeNameWidth: CGFloat = 90
        static let agentsHomeRowPaddingV: CGFloat = 7
        static let agentsHomeButtonPaddingV: CGFloat = 5
        static let agentsEarButtonPaddingV: CGFloat = 2
        static let agentsEarButtonPaddingH: CGFloat = 8
        static let agentsEarButtonRadius: CGFloat = 6
        static let agentsEarCheck: CGFloat = 14
        /// Width of the ring around the pulsing "needs you" dot, and how far it grows per pulse.
        static let agentsDotHalo: CGFloat = 3
        static let agentsPulseScale: CGFloat = 1.5

        /// The Web address bar's "Go" button.
        static let webGoPaddingH: CGFloat = 14
        /// Web tab strip pills (shown with two or more tabs).
        static let webTabHeight: CGFloat = 24
        static let webTabMinWidth: CGFloat = 64
        static let webTabMaxWidth: CGFloat = 180
        static let webTabPaddingH: CGFloat = 8
        static let webTabGap: CGFloat = 4
        /// The tab-count box on the tabs menu button.
        static let webTabCountBox: CGFloat = 18
        /// Loading bar along the top of the page.
        static let webProgressHeight: CGFloat = 2
        /// Blocked pop-up / redirect toast over the bottom of the page.
        static let webNoticePaddingV: CGFloat = 6
        static let webNoticePaddingH: CGFloat = 12
        static let webNoticeInset: CGFloat = 12
        static let webFindFieldWidth: CGFloat = 160
        static let webDownloadProgressWidth: CGFloat = 90
        /// Blank tab's bookmark tiles.
        static let webStartTileWidth: CGFloat = 150
        static let webStartMaxWidth: CGFloat = 560

        /// Mirror page: gap between the camera area and the side column, the column's width,
        /// and the placeholder's video glyph.
        static let mirrorGap: CGFloat = 14
        static let mirrorSideWidth: CGFloat = 230
        static let mirrorGlyph: CGFloat = 40
    }

    enum Motion {
        static let expandResponse: Double = 0.4
        static let expandDampingFraction: Double = 0.78
        static var expand: Animation {
            .spring(response: expandResponse, dampingFraction: expandDampingFraction)
        }
        /// Shrinking (closing, a narrower closed activity). Critically damped: an overshooting
        /// spring would dip under the closed size and show the hardware notch below the shape.
        static let collapseResponse: Double = 0.3
        static let collapseDampingFraction: Double = 1.0
        static var collapse: Animation {
            .spring(response: collapseResponse, dampingFraction: collapseDampingFraction)
        }

        static let collapseDelayHover: TimeInterval = 300.0 / 1000
        static let peekDelay: TimeInterval = 120.0 / 1000
        static let agentDoneDisplay: TimeInterval = 4000.0 / 1000
        /// How long a charger or AirPods notice stays in the closed notch.
        static let deviceNoticeDisplay: TimeInterval = 5000.0 / 1000
        /// How long a passing warning (battery at 20 %) stays.
        static let alertDisplay: TimeInterval = 20000.0 / 1000
        /// How often a notice's countdown redraws.
        static let noticeTick: TimeInterval = 5000.0 / 1000
        /// How often synced lyrics check which line is being sung.
        static let lyricsTick: TimeInterval = 500.0 / 1000
        /// Lines switch this much before they start, so the roll lands as the line is sung.
        static let lyricsLead: TimeInterval = 150.0 / 1000
        /// While lyrics show: how often the position is re-read from Spotify / Music.
        static let lyricsResync: TimeInterval = 15000.0 / 1000
        /// Wait after a playback change before re-reading the position (the player settles).
        static let lyricsSyncSettle: TimeInterval = 250.0 / 1000
        /// Half-cycle of the pulsing "needs you" dot.
        static let agentPulse: TimeInterval = 900.0 / 1000
        static let copiedFlash: TimeInterval = 1500.0 / 1000
        /// How long a blocked pop-up / redirect toast stays up.
        static let webNoticeDisplay: TimeInterval = 8000.0 / 1000
        /// The notch opens this long before a video leaves Picture in Picture, so it lands in
        /// the page instead of flying to where the page was parked.
        static let pictureInPictureReturn: TimeInterval = 450.0 / 1000
        /// How long the video takes to fly from the page into its Picture in Picture window; the
        /// notch closes after that.
        static let pictureInPictureSettle: TimeInterval = 550.0 / 1000
        /// How long a "Clear all?" stays armed for its confirming second click.
        static let confirmWindow: TimeInterval = 3000.0 / 1000
        static let switchDuration: TimeInterval = 200.0 / 1000
        static var switchAnimation: Animation { .easeInOut(duration: switchDuration) }
        /// Each waveform bar's half-cycle; bars spread across this range so they drift apart.
        static let waveformBarMin: TimeInterval = 380.0 / 1000
        static let waveformBarMax: TimeInterval = 760.0 / 1000
    }
}

/// The accent colors Settings › Appearance offers (`accentOptions` in tokens.json).
enum AccentChoice: String, CaseIterable, Codable, Sendable {
    case amber, blue, green, violet, pink, graphite

    var label: String { rawValue.capitalized }

    var hex: UInt32 {
        switch self {
        case .amber: 0xF5A623
        case .blue: 0x5AA9FF
        case .green: 0x34C759
        case .violet: 0xBF8CFF
        case .pink: 0xFF6FAE
        case .graphite: 0xD7D7DC
        }
    }
}

extension Color {
    /// 0xRRGGBB, sRGB, opaque.
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}
