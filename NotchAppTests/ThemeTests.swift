import Foundation
import SwiftUI
import Testing
@testable import Notch

/// Keeps Theme.swift in sync with design/tokens.json.
struct ThemeTests {
    private static func loadTokens() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("design/tokens.json")
        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data)
        return try #require(object as? [String: Any])
    }

    /// Flattens nested objects into "a.b.c" paths.
    private static func flatten(_ dict: [String: Any], prefix: String = "") -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, value) in dict {
            let path = prefix.isEmpty ? key : "\(prefix).\(key)"
            if let nested = value as? [String: Any] {
                out.merge(flatten(nested, prefix: path)) { a, _ in a }
            } else {
                out[path] = value
            }
        }
        return out
    }

    private static func section(_ tokens: [String: Any], _ path: String) throws -> [String: Any] {
        var current: Any = tokens
        for part in path.split(separator: ".") {
            let dict = try #require(current as? [String: Any], "\(path) is not an object")
            current = try #require(dict[String(part)], "missing \(path)")
        }
        return try #require(current as? [String: Any], "\(path) is not an object")
    }

    private static func parseHex(_ string: String) -> UInt32? {
        guard string.hasPrefix("#"), string.count == 7 else { return nil }
        return UInt32(string.dropFirst(), radix: 16)
    }

    // MARK: Colors

    @Test func colorHexTableMatchesTokens() throws {
        let colors = Self.flatten(try Self.section(Self.loadTokens(), "color"))
        var expected: [String: UInt32] = [:]
        for (path, value) in colors {
            let string = try #require(value as? String, "color.\(path) is not a string")
            let parsed: UInt32 = try #require(Self.parseHex(string), "color.\(path) is not #RRGGBB: \(string)")
            expected[path] = parsed
        }

        for (path, value) in expected {
            #expect(Theme.Colors.hex[path] == value, "color.\(path)")
        }
        let extras = Set(Theme.Colors.hex.keys).subtracting(expected.keys)
        #expect(extras.isEmpty, "Theme.Colors.hex has keys not in tokens.json: \(extras.sorted())")
    }

    @Test func colorConstantsUseTheirToken() throws {
        let constants: [String: Color] = [
            "notch": Theme.Colors.notch,
            "surface": Theme.Colors.surface,
            "surfaceRaised": Theme.Colors.surfaceRaised,
            "input": Theme.Colors.input,
            "chip": Theme.Colors.chip,
            "track": Theme.Colors.track,
            "divider": Theme.Colors.divider,
            "dashedBorder": Theme.Colors.dashedBorder,
            "textPrimary": Theme.Colors.textPrimary,
            "textSecondary": Theme.Colors.textSecondary,
            "textTertiary": Theme.Colors.textTertiary,
            "textQuaternary": Theme.Colors.textQuaternary,
            "textEmphasis": Theme.Colors.textEmphasis,
            "textOnAccent": Theme.Colors.textOnAccent,
            "accent": Theme.Colors.accent,
            "accentTintBg": Theme.Colors.accentTintBg,
            "accentTintBorder": Theme.Colors.accentTintBorder,
            "accentTextMuted": Theme.Colors.accentTextMuted,
            "chipText": Theme.Colors.chipText,
            "status.needsYou": Theme.Colors.statusNeedsYou,
            "status.working": Theme.Colors.statusWorking,
            "status.asked": Theme.Colors.statusAsked,
            "status.done": Theme.Colors.statusDone,
            "status.idle": Theme.Colors.statusIdle,
            "status.idleRing": Theme.Colors.statusIdleRing,
            "status.failed": Theme.Colors.statusFailed,
            "pomodoro": Theme.Colors.pomodoro,
            "pomodoroText": Theme.Colors.pomodoroText,
            "pomodoroLongBreak": Theme.Colors.pomodoroLongBreak,
            "airdrop.border": Theme.Colors.airdropBorder,
            "airdrop.bg": Theme.Colors.airdropBg,
            "airdrop.text": Theme.Colors.airdropText,
            "weatherSun": Theme.Colors.weatherSun,
            "switchOn": Theme.Colors.switchOn,
            "switchOff": Theme.Colors.switchOff,
            "switchKnob": Theme.Colors.switchKnob,
            "fileBadge.image": Theme.Colors.fileBadgeImage,
            "fileBadge.document": Theme.Colors.fileBadgeDocument,
            "fileBadge.archive": Theme.Colors.fileBadgeArchive,
            "fileBadge.audio": Theme.Colors.fileBadgeAudio,
            "fileBadge.video": Theme.Colors.fileBadgeVideo,
            "fileBadge.code": Theme.Colors.fileBadgeCode,
            "fileBadge.folder": Theme.Colors.fileBadgeFolder,
            "fileBadge.other": Theme.Colors.fileBadgeOther,
            "fileBadge.text": Theme.Colors.fileBadgeText,
            "dropZone.border": Theme.Colors.dropZoneBorder,
            "dropZone.borderActive": Theme.Colors.dropZoneBorderActive,
            "dropZone.bg": Theme.Colors.dropZoneBg,
            "dropZone.bgActive": Theme.Colors.dropZoneBgActive,
            "airdropActive.border": Theme.Colors.airdropActiveBorder,
            "airdropActive.bg": Theme.Colors.airdropActiveBg,
            "todo.checkboxBorder": Theme.Colors.todoCheckboxBorder,
            "clipboard.text": Theme.Colors.clipboardText,
            "clipboard.copiedBg": Theme.Colors.clipboardCopiedBg,
            "agents.rowBg": Theme.Colors.agentsRowBg,
            "agents.rowIdleBg": Theme.Colors.agentsRowIdleBg,
            "agents.rowNeedsYouBorder": Theme.Colors.agentsRowNeedsYouBorder,
            "agents.selectedBorder": Theme.Colors.agentsSelectedBorder,
            "agents.commandBg": Theme.Colors.agentsCommandBg,
            "agents.commandText": Theme.Colors.agentsCommandText,
            "agents.dotHalo": Theme.Colors.agentsDotHalo,
            "mirror.previewBg": Theme.Colors.mirrorPreviewBg,
            "web.privateBg": Theme.Colors.webPrivateBg,
            "web.privateBorder": Theme.Colors.webPrivateBorder,
            "web.privateText": Theme.Colors.webPrivateText,
        ]
        #expect(Set(constants.keys) == Set(Theme.Colors.hex.keys))
        for (path, color) in constants {
            let hex = try #require(Theme.Colors.hex[path], "no hex for \(path)")
            #expect(color == Color(hex: hex), "Theme.Colors constant for \(path)")
        }
    }

    // MARK: Numbers

    private static let numbers: [String: CGFloat] = [
        "font.size.micro": Theme.FontSize.micro,
        "font.size.caption": Theme.FontSize.caption,
        "font.size.small": Theme.FontSize.small,
        "font.size.tab": Theme.FontSize.tab,
        "font.size.body": Theme.FontSize.body,
        "font.size.section": Theme.FontSize.section,
        "font.size.title": Theme.FontSize.title,
        "font.size.headline": Theme.FontSize.headline,
        "font.size.display": Theme.FontSize.display,
        "font.size.timerMedium": Theme.FontSize.timerMedium,
        "font.size.lyricsLine": Theme.FontSize.lyricsLine,
        "font.size.lyricsLineSmall": Theme.FontSize.lyricsLineSmall,
        "font.size.timerLarge": Theme.FontSize.timerLarge,
        "font.size.timerPage": Theme.FontSize.timerPage,

        "radius.notchClosedBottom": Theme.Radius.notchClosedBottom,
        "radius.dragTargetBottom": Theme.Radius.dragTargetBottom,
        "radius.peekBottom": Theme.Radius.peekBottom,
        "radius.panelBottom": Theme.Radius.panelBottom,
        "radius.card": Theme.Radius.card,
        "radius.innerCard": Theme.Radius.innerCard,
        "radius.row": Theme.Radius.row,
        "radius.control": Theme.Radius.control,
        "radius.pill": Theme.Radius.pill,
        "radius.albumArtSmall": Theme.Radius.albumArtSmall,
        "radius.albumArt": Theme.Radius.albumArt,
        "radius.albumArtLarge": Theme.Radius.albumArtLarge,
        "radius.webView": Theme.Radius.webView,

        "spacing.xs": Theme.Spacing.xs,
        "spacing.sm": Theme.Spacing.sm,
        "spacing.md": Theme.Spacing.md,
        "spacing.lg": Theme.Spacing.lg,
        "spacing.xl": Theme.Spacing.xl,
        "spacing.xxl": Theme.Spacing.xxl,

        "size.menuBarHeight": Theme.Size.menuBarHeight,
        "size.headerHeight": Theme.Size.headerHeight,
        "size.panelWidth": Theme.Size.panelWidth,
        "size.panelPadding.sides": Theme.Size.panelPaddingSides,
        "size.panelPadding.bottom": Theme.Size.panelPaddingBottom,
        "size.pageHeight": Theme.Size.pageHeight,
        "size.homeRowHeight": Theme.Size.homeRowHeight,
        "size.scrollFade": Theme.Size.scrollFade,
        "size.homeWideCardWeight": Theme.Size.homeWideCardWeight,
        "size.displayTracking": Theme.Size.displayTracking,
        "size.temperature": Theme.Size.temperature,
        "size.eventBar.width": Theme.Size.eventBarWidth,
        "size.eventBar.height": Theme.Size.eventBarHeight,
        "size.eventBar.radius": Theme.Size.eventBarRadius,
        "size.closedWidth.music": Theme.Size.closedWidthMusic,
        "size.closedWidth.timer": Theme.Size.closedWidthTimer,
        "size.closedWidth.agentDone": Theme.Size.closedWidthAgentDone,
        "size.closedWidth.agentNeedsYou": Theme.Size.closedWidthAgentNeedsYou,
        "size.closedWidth.notice": Theme.Size.closedWidthNotice,
        "size.closedWidth.dragTarget": Theme.Size.dragTargetWidth,
        "size.dragTargetHeight": Theme.Size.dragTargetHeight,
        "size.peek.width": Theme.Size.peekWidth,
        "size.peek.height": Theme.Size.peekHeight,
        "size.tabPadding.v": Theme.Size.tabPaddingV,
        "size.tabPadding.h": Theme.Size.tabPaddingH,
        "size.iconButton": Theme.Size.iconButton,
        "size.statusDot": Theme.Size.statusDot,
        "size.tabDot": Theme.Size.tabDot,
        "size.tabGap": Theme.Size.tabGap,
        "size.rowPaddingV": Theme.Size.rowPaddingV,
        "size.sideLabel": Theme.Size.sideLabel,
        "size.switch.width": Theme.Size.switchWidth,
        "size.switch.height": Theme.Size.switchHeight,
        "size.switch.knob": Theme.Size.switchKnob,
        "size.minTouchTarget": Theme.Size.minTouchTarget,
        "size.swipeThreshold": Theme.Size.swipeThreshold,
        "size.media.artEar": Theme.Size.mediaArtEar,
        "size.media.artPeek": Theme.Size.mediaArtPeek,
        "size.media.artHome": Theme.Size.mediaArtHome,
        "size.media.artPage": Theme.Size.mediaArtPage,
        "size.media.artQueue": Theme.Size.mediaArtQueue,
        "size.media.progressPeek": Theme.Size.mediaProgressPeek,
        "size.media.progressHome": Theme.Size.mediaProgressHome,
        "size.media.progressPage": Theme.Size.mediaProgressPage,
        "size.media.transportButtonLarge": Theme.Size.mediaTransportButtonLarge,
        "size.media.playButton": Theme.Size.mediaPlayButton,
        "size.media.playButtonLarge": Theme.Size.mediaPlayButtonLarge,
        "size.media.transportGlyphLarge": Theme.Size.mediaTransportGlyphLarge,
        "size.media.waveformEarHeight": Theme.Size.mediaWaveformEarHeight,
        "size.media.waveformEarBar": Theme.Size.mediaWaveformEarBar,
        "size.media.waveformEarGap": Theme.Size.mediaWaveformEarGap,
        "size.media.waveformPageHeight": Theme.Size.mediaWaveformPageHeight,
        "size.media.waveformPageBar": Theme.Size.mediaWaveformPageBar,
        "size.media.waveformPageGap": Theme.Size.mediaWaveformPageGap,
        "size.shelf.sectionPadding": Theme.Size.shelfSectionPadding,
        "size.shelf.gridGap": Theme.Size.shelfGridGap,
        "size.shelf.tileHeight": Theme.Size.shelfTileHeight,
        "size.shelf.removeButton": Theme.Size.shelfRemoveButton,
        "size.shelf.removeOffset": Theme.Size.shelfRemoveOffset,
        "size.shelf.homePreview": Theme.Size.shelfHomePreview,
        "size.shelf.previewGap": Theme.Size.shelfPreviewGap,
        "size.shelf.buttonPaddingV": Theme.Size.shelfButtonPaddingV,
        "size.shelf.homeButtonPadding": Theme.Size.shelfHomeButtonPadding,
        "size.shelf.borderWidth": Theme.Size.shelfBorderWidth,
        "size.shelf.dashLength": Theme.Size.shelfDashLength,
        "size.shelf.dashGap": Theme.Size.shelfDashGap,
        "size.dropZone.inset": Theme.Size.dropZoneInset,
        "size.dropZone.cameraGap": Theme.Size.dropZoneCameraGap,
        "size.dropZone.glyph": Theme.Size.dropZoneGlyph,
        "size.dropZone.activeScale": Theme.Size.dropZoneActiveScale,
        "size.dropZone.inactiveOpacity": Theme.Size.dropZoneInactiveOpacity,
        "size.pomodoro.ringEar": Theme.Size.pomodoroRingEar,
        "size.pomodoro.ringEarStroke": Theme.Size.pomodoroRingEarStroke,
        "size.pomodoro.ringPeek": Theme.Size.pomodoroRingPeek,
        "size.pomodoro.ringPeekStroke": Theme.Size.pomodoroRingPeekStroke,
        "size.pomodoro.ringHome": Theme.Size.pomodoroRingHome,
        "size.pomodoro.ringHomeStroke": Theme.Size.pomodoroRingHomeStroke,
        "size.pomodoro.ringPage": Theme.Size.pomodoroRingPage,
        "size.pomodoro.ringPageStroke": Theme.Size.pomodoroRingPageStroke,
        "size.pomodoro.ringPageGap": Theme.Size.pomodoroRingPageGap,
        "size.pomodoro.chipPaddingV": Theme.Size.pomodoroChipPaddingV,
        "size.pomodoro.buttonPaddingV": Theme.Size.pomodoroButtonPaddingV,
        "size.pomodoro.buttonPaddingH": Theme.Size.pomodoroButtonPaddingH,
        "size.pomodoro.buttonGap": Theme.Size.pomodoroButtonGap,
        "size.pomodoro.homeButtonPaddingH": Theme.Size.pomodoroHomeButtonPaddingH,
        "size.pomodoro.adjustButton": Theme.Size.pomodoroAdjustButton,
        "size.pomodoro.customFieldWidth": Theme.Size.pomodoroCustomFieldWidth,
        "size.pomodoro.chipIconGap": Theme.Size.pomodoroChipIconGap,
        "size.pomodoro.listRing": Theme.Size.pomodoroListRing,
        "size.pomodoro.listRingStroke": Theme.Size.pomodoroListRingStroke,
        "size.pomodoro.listRowPaddingV": Theme.Size.pomodoroListRowPaddingV,
        "size.pomodoro.listGap": Theme.Size.pomodoroListGap,
        "size.shelf.quickActionHeight": Theme.Size.shelfQuickActionHeight,
        "size.system.sideWidth": Theme.Size.systemSideWidth,
        "size.system.chartHeight": Theme.Size.systemChartHeight,
        "size.system.processValueWidth": Theme.Size.systemProcessValueWidth,
        "size.notice.peekIcon": Theme.Size.noticePeekIcon,
        "size.notice.levelWidth": Theme.Size.noticeLevelWidth,
        "size.notice.levelHeight": Theme.Size.noticeLevelHeight,
        "size.media.artCompact": Theme.Size.mediaArtCompact,
        "size.media.compactPlayerHeight": Theme.Size.mediaCompactPlayerHeight,
        "size.media.largeArtColumn": Theme.Size.mediaLargeArtColumn,
        "size.media.transportCompact": Theme.Size.mediaTransportCompact,
        "size.media.playCompact": Theme.Size.mediaPlayCompact,
        "size.media.controlsHeight": Theme.Size.mediaControlsHeight,
        "size.media.recentRowArt": Theme.Size.mediaRecentRowArt,
        "size.media.recentRowsVisible": Theme.Size.mediaRecentRowsVisible,
        "size.media.recentTileColumns": Theme.Size.mediaRecentTileColumns,
        "size.pomodoro.satelliteHome": Theme.Size.pomodoroSatelliteHome,
        "size.pomodoro.satelliteHomeStroke": Theme.Size.pomodoroSatelliteHomeStroke,
        "size.pomodoro.satelliteTools": Theme.Size.pomodoroSatelliteTools,
        "size.pomodoro.satelliteToolsStroke": Theme.Size.pomodoroSatelliteToolsStroke,
        "size.pomodoro.presetsWidth": Theme.Size.pomodoroPresetsWidth,
        "size.pomodoro.deleteButton": Theme.Size.pomodoroDeleteButton,
        "size.pomodoro.innerButtonHome": Theme.Size.pomodoroInnerButtonHome,
        "size.pomodoro.innerButtonTools": Theme.Size.pomodoroInnerButtonTools,
        "size.todo.checkbox": Theme.Size.todoCheckbox,
        "size.todo.checkboxBorder": Theme.Size.todoCheckboxBorder,
        "size.todo.checkboxRadius": Theme.Size.todoCheckboxRadius,
        "size.todo.checkGlyph": Theme.Size.todoCheckGlyph,
        "size.todo.rowPaddingV": Theme.Size.todoRowPaddingV,
        "size.todo.rowGap": Theme.Size.todoRowGap,
        "size.todo.inputHeight": Theme.Size.todoInputHeight,
        "size.clipboard.rowPaddingV": Theme.Size.clipboardRowPaddingV,
        "size.clipboard.itemGap": Theme.Size.clipboardItemGap,
        "size.clipboard.thumbnail": Theme.Size.clipboardThumbnail,
        "size.clipboard.thumbnailRadius": Theme.Size.clipboardThumbnailRadius,
        "size.agents.sessionListWidth": Theme.Size.agentsSessionListWidth,
        "size.agents.statStripHeight": Theme.Size.agentsStatStripHeight,
        "size.agents.statRing": Theme.Size.agentsStatRing,
        "size.agents.limitLabelWidth": Theme.Size.agentsLimitLabelWidth,
        "size.agents.limitDetailWidth": Theme.Size.agentsLimitDetailWidth,
        "size.agents.homeLimitBarWidth": Theme.Size.agentsHomeLimitBarWidth,
        "size.agents.laneLabelWidth": Theme.Size.agentsLaneLabelWidth,
        "size.agents.laneHeight": Theme.Size.agentsLaneHeight,
        "size.agents.barHeight": Theme.Size.agentsBarHeight,
        "size.agents.subBarHeight": Theme.Size.agentsSubBarHeight,
        "size.agents.markerSize": Theme.Size.agentsMarkerSize,
        "size.agents.toolNameWideWidth": Theme.Size.agentsToolNameWideWidth,
        "size.agents.itemGap": Theme.Size.agentsItemGap,
        "size.agents.sectionRadius": Theme.Size.agentsSectionRadius,
        "size.agents.cardPadding": Theme.Size.agentsCardPadding,
        "size.agents.captionTracking": Theme.Size.agentsCaptionTracking,
        "size.agents.buttonPaddingV": Theme.Size.agentsButtonPaddingV,
        "size.agents.buttonPaddingH": Theme.Size.agentsButtonPaddingH,
        "size.agents.buttonsGap": Theme.Size.agentsButtonsGap,
        "size.agents.idleRingWidth": Theme.Size.agentsIdleRingWidth,
        "size.agents.activityTimeWidth": Theme.Size.agentsActivityTimeWidth,
        "size.agents.toolIconWidth": Theme.Size.agentsToolIconWidth,
        "size.agents.toolNameWidth": Theme.Size.agentsToolNameWidth,
        "size.agents.tookWidth": Theme.Size.agentsTookWidth,
        "size.agents.commandMaxHeight": Theme.Size.agentsCommandMaxHeight,
        "size.agents.tickLabelWidth": Theme.Size.agentsTickLabelWidth,
        "size.agents.subagentIndent": Theme.Size.agentsSubagentIndent,
        "size.agents.awayIndent": Theme.Size.agentsAwayIndent,
        "size.agents.activityGap": Theme.Size.agentsActivityGap,
        "size.agents.detailsGap": Theme.Size.agentsDetailsGap,
        "size.agents.gaugesWidth": Theme.Size.agentsGaugesWidth,
        "size.agents.gaugeHeight": Theme.Size.agentsGaugeHeight,
        "size.agents.homeNameWidth": Theme.Size.agentsHomeNameWidth,
        "size.agents.homeRowPaddingV": Theme.Size.agentsHomeRowPaddingV,
        "size.agents.homeButtonPaddingV": Theme.Size.agentsHomeButtonPaddingV,
        "size.agents.earButtonPaddingV": Theme.Size.agentsEarButtonPaddingV,
        "size.agents.earButtonPaddingH": Theme.Size.agentsEarButtonPaddingH,
        "size.agents.earButtonRadius": Theme.Size.agentsEarButtonRadius,
        "size.agents.earCheck": Theme.Size.agentsEarCheck,
        "size.agents.dotHalo": Theme.Size.agentsDotHalo,
        "size.agents.pulseScale": Theme.Size.agentsPulseScale,
        "size.web.goPaddingH": Theme.Size.webGoPaddingH,
        "size.web.tabHeight": Theme.Size.webTabHeight,
        "size.web.tabMinWidth": Theme.Size.webTabMinWidth,
        "size.web.tabMaxWidth": Theme.Size.webTabMaxWidth,
        "size.web.tabPaddingH": Theme.Size.webTabPaddingH,
        "size.web.tabGap": Theme.Size.webTabGap,
        "size.web.tabCountBox": Theme.Size.webTabCountBox,
        "size.web.progressHeight": Theme.Size.webProgressHeight,
        "size.web.noticePaddingV": Theme.Size.webNoticePaddingV,
        "size.web.noticePaddingH": Theme.Size.webNoticePaddingH,
        "size.web.noticeInset": Theme.Size.webNoticeInset,
        "size.web.findFieldWidth": Theme.Size.webFindFieldWidth,
        "size.web.downloadProgressWidth": Theme.Size.webDownloadProgressWidth,
        "size.web.startTileWidth": Theme.Size.webStartTileWidth,
        "size.web.startMaxWidth": Theme.Size.webStartMaxWidth,
        "size.mirror.gap": Theme.Size.mirrorGap,
        "size.mirror.sideWidth": Theme.Size.mirrorSideWidth,
        "size.mirror.glyph": Theme.Size.mirrorGlyph,
    ]

    @Test func numericTokensMatchTheme() throws {
        let tokens = try Self.loadTokens()
        var jsonNumbers: [String: Double] = [:]
        for prefix in ["font.size", "radius", "spacing", "size"] {
            for (path, value) in Self.flatten(try Self.section(tokens, prefix), prefix: prefix) {
                if value is String { continue }  // e.g. closedWidth.idle = "hardware"
                jsonNumbers[path] = try #require(value as? Double, "\(path) is not a number")
            }
        }

        for (path, value) in jsonNumbers {
            let themeValue = try #require(Self.numbers[path], "no Theme constant mapped for \(path)")
            #expect(Double(themeValue) == value, "\(path)")
        }
        let extras = Set(Self.numbers.keys).subtracting(jsonNumbers.keys)
        #expect(extras.isEmpty, "mapping has paths not in tokens.json: \(extras.sorted())")
    }

    // MARK: Motion

    @Test func motionTokensMatchTheme() throws {
        let motion = try Self.section(Self.loadTokens(), "motion")
        let expand = try #require(motion["expand"] as? [String: Any])
        let collapse = try #require(motion["collapse"] as? [String: Any])

        func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }
        func ms(_ key: String) throws -> Double {
            let value = try #require(motion[key] as? Double, "motion.\(key)")
            return value / 1000
        }

        let response = try #require(expand["response"] as? Double)
        let dampingFraction = try #require(expand["dampingFraction"] as? Double)
        let collapseDelayHover = try ms("collapseDelayHoverMs")
        let agentDoneDisplay = try ms("agentDoneDisplayMs")
        let agentPulse = try ms("agentPulseMs")
        let copiedFlash = try ms("copiedFlashMs")
        let webNoticeDisplay = try ms("webNoticeDisplayMs")
        let pictureInPictureReturn = try ms("pictureInPictureReturnMs")
        let pictureInPictureSettle = try ms("pictureInPictureSettleMs")
        let confirmWindow = try ms("confirmWindowMs")
        let peekDelay = try ms("peekDelayMs")
        let waveform = try #require(motion["waveformBarMs"] as? [String: Any])
        let waveformMin = try #require(waveform["min"] as? Double) / 1000
        let waveformMax = try #require(waveform["max"] as? Double) / 1000

        #expect(close(Theme.Motion.expandResponse, response))
        #expect(close(Theme.Motion.expandDampingFraction, dampingFraction))
        #expect(close(Theme.Motion.collapseResponse, try #require(collapse["response"] as? Double)))
        #expect(close(Theme.Motion.collapseDampingFraction, try #require(collapse["dampingFraction"] as? Double)))
        // Collapsing must not overshoot below the closed notch.
        #expect(Theme.Motion.collapseDampingFraction >= 1)
        #expect(close(Theme.Motion.collapseDelayHover, collapseDelayHover))
        #expect(close(Theme.Motion.peekDelay, peekDelay))
        #expect(close(Theme.Motion.agentDoneDisplay, agentDoneDisplay))
        #expect(close(Theme.Motion.deviceNoticeDisplay, try ms("deviceNoticeDisplayMs")))
        #expect(close(Theme.Motion.alertDisplay, try ms("alertDisplayMs")))
        #expect(close(Theme.Motion.noticeTick, try ms("noticeTickMs")))
        #expect(close(Theme.Motion.lyricsTick, try ms("lyricsTickMs")))
        #expect(close(Theme.Motion.lyricsLead, try ms("lyricsLeadMs")))
        #expect(close(Theme.Motion.lyricsResync, try ms("lyricsResyncMs")))
        #expect(close(Theme.Motion.lyricsSyncSettle, try ms("lyricsSyncSettleMs")))
        #expect(close(Theme.Motion.agentPulse, agentPulse))
        #expect(close(Theme.Motion.copiedFlash, copiedFlash))
        #expect(close(Theme.Motion.webNoticeDisplay, webNoticeDisplay))
        #expect(close(Theme.Motion.pictureInPictureReturn, pictureInPictureReturn))
        #expect(close(Theme.Motion.pictureInPictureSettle, pictureInPictureSettle))
        #expect(close(Theme.Motion.confirmWindow, confirmWindow))
        #expect(close(Theme.Motion.waveformBarMin, waveformMin))
        #expect(close(Theme.Motion.waveformBarMax, waveformMax))

        // "200ms ease"
        let switchSpec = try #require(motion["switch"] as? String)
        let switchMs = try #require(switchSpec.split(separator: "ms").first.flatMap { Double($0) })
        #expect(close(Theme.Motion.switchDuration, switchMs / 1000))
    }

    // MARK: Accent

    @Test func accentOptionsMatchTokens() throws {
        let options = try #require(try Self.loadTokens()["accentOptions"] as? [String: String])
        #expect(Set(options.keys) == Set(AccentChoice.allCases.map(\.rawValue)))
        for choice in AccentChoice.allCases {
            let text = try #require(options[choice.rawValue]).dropFirst()
            #expect(UInt32(text, radix: 16) == choice.hex, "accentOptions.\(choice.rawValue)")
        }
        #expect(AccentChoice.amber.hex == Theme.Colors.hex["accent"])
    }

    @Test func mixMovesEachChannel() {
        #expect(Theme.Colors.mix(0x000000, 0xFFFFFF, 0.5) == 0x808080)
        #expect(Theme.Colors.mix(0x102030, 0x102030, 0.7) == 0x102030)
        #expect(Theme.Colors.mix(0x000000, 0xF5A623, 1) == 0xF5A623)
        #expect(Theme.Colors.mix(0x000000, 0xF5A623, 0) == 0x000000)
    }
}
