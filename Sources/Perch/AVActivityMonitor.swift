import Foundation
import Combine
import CoreAudio
import CoreMediaIO

/// Mirrors the system privacy indicators into the island: is ANY app using the
/// microphone or camera right now? This is the honest, sustainable form of "call
/// awareness" on macOS — CallKit doesn't exist here, and identifying the caller
/// requires private-API hacks that break across releases. Device-in-use does not.
///
/// Mic is event-driven (CoreAudio property listener on the default input device);
/// camera is a cheap 2s CMIO property poll (the same approach Apple's open-source
/// "Guard" camera monitor uses — CMIO has no reliable system-wide listener).
@MainActor
final class AVActivityMonitor: ObservableObject {
    @Published private(set) var micActive = false
    @Published private(set) var camActive = false

    var isActive: Bool { micActive || camActive }

    private var micDeviceID = AudioObjectID(kAudioObjectUnknown)
    private var camTimer: AnyCancellable?
    private var started = false

    private var runningAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    private var defaultInputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultInputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    private lazy var micListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        MainActor.assumeIsolated { self?.readMic() }
    }
    private lazy var deviceListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        MainActor.assumeIsolated { self?.attachMic() }
    }

    func start() {
        guard !started else { return }
        started = true
        attachMic()
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
                                            &defaultInputAddress, .main, deviceListener)
        camTimer = Timer.publish(every: 2.0, tolerance: 0.5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.readCam() }
        readCam()
    }

    private func attachMic() {
        if micDeviceID != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(micDeviceID, &runningAddress, .main, micListener)
            micDeviceID = AudioObjectID(kAudioObjectUnknown)
        }
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                         &defaultInputAddress, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return }
        micDeviceID = id
        AudioObjectAddPropertyListenerBlock(id, &runningAddress, .main, micListener)
        readMic()
    }

    private func readMic() {
        guard micDeviceID != kAudioObjectUnknown else { return }
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(micDeviceID, &runningAddress, 0, nil, &size, &running) == noErr else { return }
        let active = running != 0
        if micActive != active { micActive = active }
    }

    private func readCam() {
        guard AppSettings.shared.privacyDotsEnabled else {
            if camActive { camActive = false }
            return
        }
        let active = Self.anyCameraRunning()
        if camActive != active { camActive = active }
    }

    /// Transport types we trust as a REAL capture camera. CMIO's
    /// `kCMIODevicePropertyTransportType` is a UInt32 that reuses the IOKit /
    /// CoreAudio four-char transport codes (per the header: "Constants for some of
    /// the values for this property can be found in <IOKit/audio/IOAudioTypes.h>").
    ///
    /// This is a conservative INCLUDE-list: physically-wired capture devices only.
    /// Everything else is excluded — virtual/DAL plug-ins (OBS, Snap, etc.),
    /// Continuity Capture (iPhone, advertised wired OR wireless), AirPlay, aggregate
    /// devices, Bluetooth, and Unknown — because those are exactly the sources that
    /// light the green dot while the user's real camera is off. A missed real-camera
    /// dot is a far smaller sin than a stuck false one, so unknown ⇒ not counted.
    nonisolated static let realCameraTransports: Set<UInt32> = [
        UInt32(kAudioDeviceTransportTypeBuiltIn),      // 'bltn' — FaceTime HD camera
        UInt32(kAudioDeviceTransportTypeUSB),          // 'usb ' — most external webcams
        UInt32(kAudioDeviceTransportTypeThunderbolt),  // 'thun' — Studio Display, eGPU cams
        UInt32(kAudioDeviceTransportTypePCI),          // 'pci ' — internal capture cards
        UInt32(kAudioDeviceTransportTypeFireWire),     // '1394' — legacy capture rigs
    ]

    /// Pure decision: is a REAL camera in use? Given each device's transport type and
    /// running state, returns true only if at least one device is BOTH running AND on
    /// a trusted real-camera transport. Virtual / Continuity / AirPlay devices are
    /// ignored even when they report running — that's the false-green-dot fix.
    nonisolated static func isRealCameraInUse(devices: [(transportType: UInt32, running: Bool)]) -> Bool {
        devices.contains { $0.running && realCameraTransports.contains($0.transportType) }
    }

    /// True when any REAL CMIO capture device reports "running somewhere" (the green
    /// dot). Enumerates every CMIO video device, reads its transport type + running
    /// state, then defers the include/exclude call to the pure `isRealCameraInUse`.
    nonisolated private static func anyCameraRunning() -> Bool {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject),
                                            &address, 0, nil, &dataSize) == noErr, dataSize > 0 else { return false }
        let count = Int(dataSize) / MemoryLayout<CMIOObjectID>.size
        var devices = [CMIOObjectID](repeating: 0, count: count)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject),
                                        &address, 0, nil, dataSize, &used, &devices) == noErr else { return false }

        var runningAddress = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var transportAddress = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyTransportType),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))

        var snapshot: [(transportType: UInt32, running: Bool)] = []
        for device in devices {
            var running: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            guard CMIOObjectGetPropertyData(device, &runningAddress, 0, nil, runSize, &runSize, &running) == noErr else { continue }

            // Read the transport type; if it can't be read, fall back to Unknown so the
            // pure filter excludes it (avoids a false positive on an unreadable device).
            var transport: UInt32 = UInt32(kAudioDeviceTransportTypeUnknown)
            var transportSize = UInt32(MemoryLayout<UInt32>.size)
            _ = CMIOObjectGetPropertyData(device, &transportAddress, 0, nil,
                                          transportSize, &transportSize, &transport)
            snapshot.append((transportType: transport, running: running != 0))
        }
        return isRealCameraInUse(devices: snapshot)
    }
}
