import AppKit
import Combine
import CoreAudio
import os

struct HUDEvent: Equatable {
    let level: Float     // 0…1
    let muted: Bool
}

/// The current output device's display name + an SF Symbol for its transport, shown
/// alongside the volume level so the user knows WHICH device they're adjusting.
struct HUDDevice: Equatable {
    let name: String
    let icon: String
}


/// Watches the default output device's volume/mute via CoreAudio property listeners
/// and surfaces a transient event that auto-dismisses 1.6s after the LAST change
/// (every change re-arms the timer). The island shows it as a pill under the notch.
@MainActor
final class HUDMonitor: ObservableObject {
    @Published private(set) var event: HUDEvent?
    /// The current output device, published separately from the volume-suppression
    /// `event` path so device reads never churn the transient pill timer. The pill
    /// shows this whenever a volume event is up.
    @Published private(set) var device: HUDDevice?

    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var dismissWork: DispatchWorkItem?
    private var started = false

    /// Swallows the system volume HUD so the pill above is the only feedback.
    private let interceptor = MediaKeyInterceptor()

    // ponytail: brightness doesn't live in HUDMonitor (it owns audio). It rides the
    // SAME interceptor via these two hooks, wired by IslandState to BrightnessController.
    // `brightnessShouldSwallow` runs on the TAP THREAD — IslandState must back it with
    // a thread-safe predicate (BrightnessController's lock), never main-actor state.
    // A unified PillCoordinator that owns both pills is deferred to W9.
    /// Tap-thread swallow predicate for brightness keys. Must be cheap + thread-safe.
    var brightnessShouldSwallow: ((MediaKey) -> Bool)?
    /// Main-actor apply for brightness keys (interceptor dispatches `onKey` to main).
    var brightnessApply: ((MediaKey) -> Void)?
    /// Thread-safe snapshot of "can we drive this device?", read by `shouldSwallow`
    /// on the tap thread. Refreshed from `attach()`/`detach()` (main). When false the
    /// keys pass through to the native HUD — no dead keys (the safety fallback).
    private struct Capability { var volume = false; var mute = false }
    private let capability = OSAllocatedUnfairLock(initialState: Capability())
    /// Whether the user wants volume keys swallowed. Read on the tap thread alongside
    /// `capability`, so the interceptor can run for brightness alone (volume off) and
    /// still pass the sound keys through. Toggled by IslandState; defaults to true.
    private let volumeEnabled = OSAllocatedUnfairLock(initialState: true)
    func setVolumeSuppression(_ on: Bool) { volumeEnabled.withLock { $0 = on } }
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
    private var nameAddress = AudioObjectPropertyAddress(
        mSelector: kAudioObjectPropertyName,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    private var transportAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyTransportType,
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
        let canVolume = AudioObjectHasProperty(deviceID, &volumeAddress)
        let canMute = AudioObjectHasProperty(deviceID, &muteAddress)
        if canVolume {
            AudioObjectAddPropertyListenerBlock(deviceID, &volumeAddress, .main, listener)
        }
        if canMute {
            AudioObjectAddPropertyListenerBlock(deviceID, &muteAddress, .main, listener)
        }
        capability.withLock { $0 = Capability(volume: canVolume, mute: canMute) }
        device = readDevice()
    }

    private func detach() {
        guard deviceID != kAudioObjectUnknown else { return }
        AudioObjectRemovePropertyListenerBlock(deviceID, &volumeAddress, .main, listener)
        AudioObjectRemovePropertyListenerBlock(deviceID, &muteAddress, .main, listener)
        volumeAddress.mElement = kAudioObjectPropertyElementMain
        deviceID = AudioObjectID(kAudioObjectUnknown)
        capability.withLock { $0 = Capability() }   // no device → pass keys through
        device = nil
    }

    /// Read the current device's display name + transport so the pill can show which
    /// output is being adjusted. The name comes back as a CFString out-param; the
    /// transport is a UInt32 we map to an SF Symbol (pure, so it's unit-tested).
    private func readDevice() -> HUDDevice? {
        guard deviceID != kAudioObjectUnknown else { return nil }

        // The name comes back as a +1 CFString (kAudioObjectPropertyName is a "copy"
        // property), so receive it as an Unmanaged and take ownership to balance it.
        var name: Unmanaged<CFString>? = nil
        var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &nameAddress, 0, nil, &nameSize, &name) == noErr,
              let resolved = name?.takeRetainedValue() as String? else { return nil }

        var transport: UInt32 = 0
        var transportSize = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectHasProperty(deviceID, &transportAddress) {
            AudioObjectGetPropertyData(deviceID, &transportAddress, 0, nil, &transportSize, &transport)
        }
        return HUDDevice(name: resolved, icon: Self.icon(forTransport: transport, name: resolved))
    }

    /// Map a CoreAudio transport type to an SF Symbol. Pure (nonisolated) for unit-testing.
    nonisolated static func icon(forTransport transport: UInt32, name: String) -> String {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            return "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return name.localizedCaseInsensitiveContains("AirPods") ? "airpods" : "headphones"
        case kAudioDeviceTransportTypeUSB:
            return "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return "tv"
        case kAudioDeviceTransportTypeAirPlay:
            return "airplayaudio"
        default:
            return "speaker.wave.2"
        }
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

    /// Start the media-key tap so Perch's pills are the only feedback. The tap runs
    /// whenever EITHER volume or brightness suppression is on; the per-key
    /// `shouldSwallow` decides which keys to consume — volume keys need
    /// `volumeEnabled && capability`, brightness keys defer to the brightness hook
    /// (which already folds in its own setting). `shouldSwallow` reads only
    /// lock-guarded snapshots (no `self`, tap-thread safe); `onKey` applies on main.
    func startSuppression() {
        let capability = self.capability   // capture the lock, not self
        let volumeEnabled = self.volumeEnabled
        // Both closures touch brightness only through the hooks — read them up front
        // so the tap thread doesn't reach back into main-actor `self` for them.
        let brightnessSwallow = brightnessShouldSwallow
        interceptor.shouldSwallow = { key in
            switch key {
            case .soundUp, .soundDown: return volumeEnabled.withLock { $0 } && capability.withLock { $0.volume }
            case .mute:                return volumeEnabled.withLock { $0 } && capability.withLock { $0.mute }
            case .brightnessUp, .brightnessDown: return brightnessSwallow?(key) ?? false
            }
        }
        interceptor.onKey = { [weak self] key in
            switch key {
            case .soundUp:   self?.adjustVolume(.up)
            case .soundDown: self?.adjustVolume(.down)
            case .mute:      self?.toggleMute()
            case .brightnessUp, .brightnessDown: self?.brightnessApply?(key)
            }
        }
        interceptor.start()
    }

    func stopSuppression() {
        interceptor.stop()
    }

    /// Apply a volume key. Native macOS UNMUTES when you adjust volume while muted, so
    /// force-unmute first (a deterministic set-to-0, not a toggle) — otherwise the
    /// published event carries `muted: true` and the pill shows the mute glyph with no
    /// level even though the level moved. On main (onKey is dispatched to main).
    func adjustVolume(_ dir: VolumeMath.Direction) {
        if isMuted() { forceUnmute() }
        setVolume(VolumeMath.stepped(currentVolume(), dir))
    }

    func currentVolume() -> Float {
        guard deviceID != kAudioObjectUnknown else { return 0 }
        var level: Float32 = 0; var size = UInt32(MemoryLayout<Float32>.size)
        AudioObjectGetPropertyData(deviceID, &volumeAddress, 0, nil, &size, &level)
        return level
    }

    func isMuted() -> Bool {
        guard deviceID != kAudioObjectUnknown,
              AudioObjectHasProperty(deviceID, &muteAddress) else { return false }
        var cur: UInt32 = 0; var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(deviceID, &muteAddress, 0, nil, &size, &cur)
        return cur == 1
    }

    /// Deterministically set mute → off (unlike `toggleMute()`), so adjusting volume
    /// while muted always lands unmuted.
    @discardableResult
    func forceUnmute() -> Bool {
        guard deviceID != kAudioObjectUnknown,
              AudioObjectHasProperty(deviceID, &muteAddress) else { return false }
        var off: UInt32 = 0
        return AudioObjectSetPropertyData(deviceID, &muteAddress, 0, nil,
                                          UInt32(MemoryLayout<UInt32>.size), &off) == noErr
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
