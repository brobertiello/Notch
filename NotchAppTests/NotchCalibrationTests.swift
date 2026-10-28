import CoreGraphics
import Foundation
import Testing
@testable import Notch

/// Settings › General › Notch alignment: the owner's tweaks on top of the measured notch.
@Suite("NotchCalibration")
struct NotchCalibrationTests {
    /// 14" MacBook Pro: 186×32 notch centered at x = 756.
    private let measured = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                         safeAreaTop: 32, auxiliaryTopLeftWidth: 663, auxiliaryTopRightWidth: 663)

    @Test("The standard calibration leaves the measured notch unchanged")
    func standardIsIdentity() {
        #expect(measured.calibrated(.standard) == measured)
    }

    @Test("Width, height and offset adjust the notch rect")
    func adjustsRect() {
        var calibration = NotchCalibration()
        calibration.width = 4
        calibration.height = -2.5
        calibration.offsetX = 1.5
        let geometry = measured.calibrated(calibration)
        #expect(geometry.notchSize == CGSize(width: 190, height: 29.5))
        #expect(geometry.notchMidX == 757.5)
        // Still flush with the screen top.
        #expect(geometry.notchRect.maxY == 982)
        #expect(geometry.notchRect.midX == 757.5)
    }

    @Test("Out-of-range values are clamped")
    func clamps() {
        var calibration = NotchCalibration()
        calibration.width = 500
        calibration.height = -500
        calibration.bottomRadius = -3
        calibration.brightness = 2
        let clamped = calibration.clamped()
        #expect(clamped.width == NotchCalibration.widthRange.upperBound)
        #expect(clamped.height == NotchCalibration.heightRange.lowerBound)
        #expect(clamped.bottomRadius == 0)
        #expect(clamped.brightness == NotchCalibration.brightnessRange.upperBound)
        #expect(measured.calibrated(calibration).notchSize.width == 186 + NotchCalibration.widthRange.upperBound)
    }

    @Test("A virtual notch (no hardware notch) isn't calibrated")
    func virtualNotchUntouched() {
        let external = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                     safeAreaTop: 0, auxiliaryTopLeftWidth: nil, auxiliaryTopRightWidth: nil)
        var calibration = NotchCalibration()
        calibration.width = 10
        #expect(external.calibrated(calibration) == external)
    }

    @Test("Decoding fills missing fields with defaults and clamps")
    func decoding() throws {
        let data = Data(#"{"width": 3, "brightness": 9}"#.utf8)
        let calibration = try JSONDecoder().decode(NotchCalibration.self, from: data)
        #expect(calibration.width == 3)
        #expect(calibration.height == 0)
        #expect(calibration.bottomRadius == Theme.Radius.notchClosedBottom)
        #expect(calibration.brightness == NotchCalibration.brightnessRange.upperBound)
    }

    @Test("The closed radius follows the calibration; other modes keep their tokens")
    func closedRadius() {
        #expect(NotchLayout.bottomRadius(mode: .closed, closedRadius: 7) == 7)
        #expect(NotchLayout.bottomRadius(mode: .expanded, closedRadius: 7) == Theme.Radius.panelBottom)
    }

    @Test("SettingsStore saves the calibration")
    @MainActor
    func persists() {
        let defaults = UserDefaults(suiteName: "NotchCalibrationTests-\(UUID().uuidString)")!
        let settings = SettingsStore(defaults: defaults)
        #expect(settings.notchCalibration == .standard)
        settings.notchCalibration.height = -1.5
        settings.highlightNotch = true
        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.notchCalibration.height == -1.5)
        #expect(reloaded.highlightNotch == false)
    }
}
