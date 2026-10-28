import AudioToolbox
import CoreAudio
import Foundation
import Observation

/// Default output device volume (0…1), kept current by Core Audio property listeners.
@MainActor
@Observable
final class SystemVolume {
    private(set) var volume: Float = 0
    /// False when the output device has no settable volume (e.g. some HDMI outputs).
    private(set) var isAvailable = false

    @ObservationIgnored private var device = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var deviceListener: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var volumeListener: AudioObjectPropertyListenerBlock?

    private static var defaultDeviceAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    private static var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)

    func start() {
        guard deviceListener == nil else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            // A callback already queued on main can arrive after stop().
            MainActor.assumeIsolated {
                guard let self, self.deviceListener != nil else { return }
                self.attachToDefaultDevice()
            }
        }
        deviceListener = listener
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, .main, listener)
        attachToDefaultDevice()
    }

    func stop() {
        detachFromDevice()
        if let deviceListener {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, .main, deviceListener)
        }
        deviceListener = nil
    }

    func set(_ value: Float) {
        guard isAvailable else { return }
        var newValue = min(max(value, 0), 1)
        let status = AudioObjectSetPropertyData(device, &Self.volumeAddress, 0, nil, UInt32(MemoryLayout<Float32>.size), &newValue)
        if status == noErr { volume = newValue }
    }

    private func attachToDefaultDevice() {
        detachFromDevice()
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else {
            isAvailable = false
            return
        }
        device = id

        var settable: DarwinBoolean = false
        isAvailable = AudioObjectHasProperty(id, &Self.volumeAddress)
            && AudioObjectIsPropertySettable(id, &Self.volumeAddress, &settable) == noErr && settable.boolValue
        guard isAvailable else { return }

        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.volumeListener != nil else { return }
                self.readVolume()
            }
        }
        volumeListener = listener
        AudioObjectAddPropertyListenerBlock(id, &Self.volumeAddress, .main, listener)
        readVolume()
    }

    private func detachFromDevice() {
        if let volumeListener, device != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(device, &Self.volumeAddress, .main, volumeListener)
        }
        volumeListener = nil
        device = AudioObjectID(kAudioObjectUnknown)
    }

    private func readVolume() {
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        if AudioObjectGetPropertyData(device, &Self.volumeAddress, 0, nil, &size, &value) == noErr {
            volume = value
        }
    }
}
