import AudioToolbox
import CoreAudio
import Foundation
import Observation

/// An audio output the Media page can switch to.
struct AudioOutput: Identifiable, Equatable, Sendable {
    let id: AudioObjectID
    let name: String
}

/// Default output device volume (0…1) and the list of outputs, kept current by Core Audio
/// property listeners.
@MainActor
@Observable
final class SystemVolume {
    private(set) var volume: Float = 0
    /// False when the output device has no settable volume (e.g. some HDMI outputs).
    private(set) var isAvailable = false
    /// Devices that can play sound, by name.
    private(set) var outputs: [AudioOutput] = []
    private(set) var currentOutputID: AudioObjectID?

    var currentOutputName: String { outputs.first { $0.id == currentOutputID }?.name ?? "Output" }

    @ObservationIgnored private var device = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var deviceListener: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var volumeListener: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var devicesListener: AudioObjectPropertyListenerBlock?

    private static var devicesAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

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
        let devices: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.devicesListener != nil else { return }
                self.readOutputs()
            }
        }
        devicesListener = devices
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.devicesAddress, .main, devices)
        attachToDefaultDevice()
        readOutputs()
    }

    func stop() {
        detachFromDevice()
        if let deviceListener {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, .main, deviceListener)
        }
        deviceListener = nil
        if let devicesListener {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.devicesAddress, .main, devicesListener)
        }
        devicesListener = nil
        outputs = []
    }

    /// Makes `id` the Mac's sound output.
    func selectOutput(_ id: AudioObjectID) {
        var value = id
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, 0, nil,
                                   UInt32(MemoryLayout<AudioObjectID>.size), &value)
    }

    private func readOutputs() {
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &Self.devicesAddress, 0, nil, &size) == noErr else { return }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &Self.devicesAddress, 0, nil, &size, &ids) == noErr else { return }
        outputs = ids.compactMap { id in
            guard Self.hasOutputStreams(id), let name = Self.name(of: id) else { return nil }
            return AudioOutput(id: id, name: name)
        }
    }

    private static func hasOutputStreams(_ id: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func name(of id: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr, let value = name?.takeRetainedValue() else { return nil }
        return value as String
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
            currentOutputID = nil
            return
        }
        device = id
        currentOutputID = id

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
