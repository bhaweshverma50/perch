import AppKit
import Combine
import CoreAudio

struct HUDEvent: Equatable {
    let level: Float     // 0…1
    let muted: Bool
}


/// Watches the default output device's volume/mute via CoreAudio property listeners
/// and surfaces a transient event that auto-dismisses 1.6s after the LAST change
/// (every change re-arms the timer). The island shows it as a pill under the notch.
@MainActor
final class HUDMonitor: ObservableObject {
    @Published private(set) var event: HUDEvent?

    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var dismissWork: DispatchWorkItem?
    private var started = false
    /// The attach itself reads back current values — don't flash a HUD on launch.
    private var suppressUntil = Date.distantPast

    private var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyVolumeScalar,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)
    private var muteAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)
    private var defaultDeviceAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    private lazy var listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        // Already dispatched onto main by AddPropertyListenerBlock.
        MainActor.assumeIsolated { self?.volumeChanged() }
    }
    private lazy var deviceListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        MainActor.assumeIsolated { self?.reattach() }
    }

    func start() {
        guard !started else { return }
        started = true
        suppressUntil = Date().addingTimeInterval(0.5)
        attach()
        // Headphones in/out, AirPods connect, etc. — follow the default device.
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
                                            &defaultDeviceAddress, .main, deviceListener)
    }

    private func reattach() {
        detach()
        suppressUntil = Date().addingTimeInterval(0.5)   // device switch isn't a user volume change
        attach()
    }

    private func attach() {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                         &defaultDeviceAddress, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return }
        deviceID = id

        // Some devices only publish per-channel volume — fall back to channel 1.
        if !AudioObjectHasProperty(deviceID, &volumeAddress) {
            volumeAddress.mElement = 1
        }
        if AudioObjectHasProperty(deviceID, &volumeAddress) {
            AudioObjectAddPropertyListenerBlock(deviceID, &volumeAddress, .main, listener)
        }
        if AudioObjectHasProperty(deviceID, &muteAddress) {
            AudioObjectAddPropertyListenerBlock(deviceID, &muteAddress, .main, listener)
        }
    }

    private func detach() {
        guard deviceID != kAudioObjectUnknown else { return }
        AudioObjectRemovePropertyListenerBlock(deviceID, &volumeAddress, .main, listener)
        AudioObjectRemovePropertyListenerBlock(deviceID, &muteAddress, .main, listener)
        volumeAddress.mElement = kAudioObjectPropertyElementMain
        deviceID = AudioObjectID(kAudioObjectUnknown)
    }

    private func volumeChanged() {
        guard Date() >= suppressUntil else { return }
        guard deviceID != kAudioObjectUnknown else { return }

        var level: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(deviceID, &volumeAddress, 0, nil, &size, &level) == noErr else { return }

        var muted: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectHasProperty(deviceID, &muteAddress) {
            AudioObjectGetPropertyData(deviceID, &muteAddress, 0, nil, &size, &muted)
        }

        event = HUDEvent(level: level, muted: muted == 1)

        dismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.event = nil }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    func currentVolume() -> Float {
        guard deviceID != kAudioObjectUnknown else { return 0 }
        var level: Float32 = 0; var size = UInt32(MemoryLayout<Float32>.size)
        AudioObjectGetPropertyData(deviceID, &volumeAddress, 0, nil, &size, &level)
        return level
    }

    /// Returns true if the device actually accepted the write (drives the safety fallback in W1-b).
    @discardableResult
    func setVolume(_ level: Float) -> Bool {
        guard deviceID != kAudioObjectUnknown,
              AudioObjectHasProperty(deviceID, &volumeAddress) else { return false }
        var v = Float32(min(1, max(0, level)))
        let err = AudioObjectSetPropertyData(deviceID, &volumeAddress, 0, nil,
                                             UInt32(MemoryLayout<Float32>.size), &v)
        return err == noErr
    }

    @discardableResult
    func toggleMute() -> Bool {
        guard deviceID != kAudioObjectUnknown,
              AudioObjectHasProperty(deviceID, &muteAddress) else { return false }
        var cur: UInt32 = 0; var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(deviceID, &muteAddress, 0, nil, &size, &cur)
        var next: UInt32 = cur == 0 ? 1 : 0
        return AudioObjectSetPropertyData(deviceID, &muteAddress, 0, nil, size, &next) == noErr
    }
}
