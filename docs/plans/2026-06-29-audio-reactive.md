# Audio-reactive Island Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Drive the island's EQ bars, hull glow, and idle-face sway from the *real* audio playing on the Mac, falling back to today's deterministic simulation when capture is off or unavailable.

**Architecture:** One `AudioLevelMonitor` (ObservableObject) owns a ScreenCaptureKit audio `SCStream`, computes RMS + log-spaced FFT bands off the audio buffers (pure, tested DSP), smooths them with an attack/decay envelope, and publishes `level`/`bands`/`hasLiveAudio` on the main actor. IslandState owns it and starts/stops it only while `audioReactiveEnabled && media.isPlaying`. Three view surfaces read the published values when `hasLiveAudio`, else use the existing `barHeight` sim.

**Tech Stack:** Swift 5.9, SwiftUI/AppKit, ScreenCaptureKit (audio capture on the existing Screen-Recording permission), Accelerate/vDSP (RMS + FFT). macOS 14.

**Design doc:** `docs/plans/2026-06-29-audio-reactive-design.md`

**Conventions:** TDD throughout (@superpowers:test-driven-development) — write the failing test, watch it fail, minimal impl, watch it pass, commit. Build with `swift build`, test with `swift test`. Pure DSP lives in a new `AudioDSP.swift` + `Envelope` so it is unit-tested without any audio hardware; the SCStream plumbing is integration (untested, same boundary as `MediaRemoteStream`).

---

## Task 1: Settings flag `audioReactiveEnabled`

**Files:**
- Modify: `Sources/Perch/AppSettings.swift` (mirror the existing `clipboardEnabled` bool at line 22)
- Test: `Tests/PerchTests/AppSettingsTests.swift`

**Step 1: Write the failing test**

Add to `AppSettingsTests`:
```swift
func testAudioReactiveDefaultsOffAndRoundTrips() {
    let d = UserDefaults(suiteName: "audio-reactive-test")!
    d.removePersistentDomain(forName: "audio-reactive-test")
    let s = AppSettings(defaults: d)
    XCTAssertFalse(s.audioReactiveEnabled, "opt-in: defaults OFF")
    s.audioReactiveEnabled = true
    let reloaded = AppSettings(defaults: d)
    XCTAssertTrue(reloaded.audioReactiveEnabled, "persists across loads")
}
```
> NOTE: confirm `AppSettings` has an injectable `defaults:` init (existing `AppSettingsTests` show the pattern). If not, mirror exactly how an existing bool like `clipboardEnabled` is tested there and adapt this test to that style.

**Step 2: Run to verify it fails**

Run: `swift test --filter AppSettingsTests/testAudioReactiveDefaultsOffAndRoundTrips`
Expected: FAIL — `value of type 'AppSettings' has no member 'audioReactiveEnabled'`.

**Step 3: Minimal implementation**

In `AppSettings.swift`, next to `clipboardEnabled` (line 22), add the property:
```swift
@Published var audioReactiveEnabled: Bool { didSet { save(audioReactiveEnabled, "audioReactiveEnabled") } }
```
And in the initializer, load it defaulting to `false` (mirror how `clipboardEnabled` is loaded — likely `load("audioReactiveEnabled", false)` or `defaults.bool(forKey:)`).

**Step 4: Run to verify it passes**

Run: `swift test --filter AppSettingsTests`
Expected: PASS.

**Step 5: Commit**

```bash
git add Sources/Perch/AppSettings.swift Tests/PerchTests/AppSettingsTests.swift
git commit -m "feat(audio): add audioReactiveEnabled setting (opt-in, default off)"
```

---

## Task 2: Pure DSP — RMS amplitude

**Files:**
- Create: `Sources/Perch/AudioDSP.swift`
- Test: `Tests/PerchTests/AudioDSPTests.swift`

**Step 1: Write the failing test**

```swift
import XCTest
import Accelerate
@testable import Perch

final class AudioDSPTests: XCTestCase {
    func testRMSOfSilenceIsZero() {
        XCTAssertEqual(AudioDSP.rms([Float](repeating: 0, count: 1024)), 0, accuracy: 1e-6)
    }
    func testRMSOfFullScaleSineIsRoot2Over2() {
        let n = 2048
        let s = (0..<n).map { Float(sin(2 * .pi * 440 * Double($0) / 44100)) }
        // RMS of a unit-amplitude sine ≈ 0.707.
        XCTAssertEqual(AudioDSP.rms(s), 0.707, accuracy: 0.02)
    }
    func testRMSEmptyIsZero() {
        XCTAssertEqual(AudioDSP.rms([]), 0)
    }
}
```

**Step 2: Run to verify it fails**

Run: `swift test --filter AudioDSPTests/testRMSOfSilenceIsZero`
Expected: FAIL — `AudioDSP` undefined.

**Step 3: Minimal implementation**

```swift
import Accelerate

/// Pure, hardware-free audio math: amplitude (RMS) and log-spaced spectral bands.
/// Unit-tested with synthetic buffers; `AudioLevelMonitor` feeds it real PCM.
enum AudioDSP {
    /// Root-mean-square of the samples, 0…~1 for normalized PCM. Empty → 0.
    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var result: Float = 0
        vDSP_rmsqv(samples, 1, &result, vDSP_Length(samples.count))
        return result
    }
}
```

**Step 4: Run to verify it passes**

Run: `swift test --filter AudioDSPTests`
Expected: PASS.

**Step 5: Commit**

```bash
git add Sources/Perch/AudioDSP.swift Tests/PerchTests/AudioDSPTests.swift
git commit -m "feat(audio): AudioDSP.rms (pure, tested)"
```

---

## Task 3: Pure DSP — log-spaced FFT bands

**Files:**
- Modify: `Sources/Perch/AudioDSP.swift`
- Test: `Tests/PerchTests/AudioDSPTests.swift`

**Step 1: Write the failing test**

```swift
func testSineEnergyLandsInExpectedBand() {
    let sr: Float = 44100
    let n = 1024
    let freq: Float = 2000
    let s = (0..<n).map { Float(sin(2 * .pi * Double(freq) * Double($0) / Double(sr))) }
    let bands = AudioDSP.bands(from: s, count: 8, sampleRate: sr)
    XCTAssertEqual(bands.count, 8)
    // The loudest band must be the one whose log-spaced range contains 2 kHz, and
    // every band is normalized into 0…1.
    let loudest = bands.firstIndex(of: bands.max()!)!
    XCTAssertEqual(loudest, AudioDSP.bandIndex(forHz: freq, count: 8, sampleRate: sr),
                   "2 kHz sine peaks in its own band")
    XCTAssertTrue(bands.allSatisfy { $0 >= 0 && $0 <= 1 })
}

func testBandsOfSilenceAreZero() {
    let bands = AudioDSP.bands(from: [Float](repeating: 0, count: 1024), count: 8, sampleRate: 44100)
    XCTAssertTrue(bands.allSatisfy { $0 == 0 })
}
```

**Step 2: Run to verify it fails**

Run: `swift test --filter AudioDSPTests/testSineEnergyLandsInExpectedBand`
Expected: FAIL — no `bands`/`bandIndex`.

**Step 3: Minimal implementation**

Add to `AudioDSP` (Hann window → real FFT → magnitude → group into `count` log-spaced bands → normalize):
```swift
    /// Which of `count` log-spaced bands (≈20 Hz…Nyquist) a frequency falls in.
    static func bandIndex(forHz hz: Float, count: Int, sampleRate: Float) -> Int {
        let lo: Float = 20, hi = sampleRate / 2
        let clamped = min(max(hz, lo), hi)
        let frac = log(clamped / lo) / log(hi / lo)
        return min(count - 1, max(0, Int(frac * Float(count))))
    }

    /// Magnitude spectrum of `samples` grouped into `count` log-spaced bands, each
    /// normalized to 0…1. Uses the largest power-of-two prefix of `samples`.
    static func bands(from samples: [Float], count: Int, sampleRate: Float) -> [Float] {
        let n = 1 << Int(log2(Double(max(2, samples.count))))   // power of two
        guard n >= 2 else { return [Float](repeating: 0, count: count) }
        // Hann window
        var window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        var windowed = [Float](repeating: 0, count: n)
        vDSP_vmul(samples, 1, window, 1, &windowed, 1, vDSP_Length(n))

        let half = n / 2
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        let log2n = vDSP_Length(log2(Float(n)))
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return [Float](repeating: 0, count: count)
        }
        defer { vDSP_destroy_fftsetup(setup) }
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(half))
            }
        }
        // Group magnitudes into log-spaced bands.
        var bands = [Float](repeating: 0, count: count)
        var counts = [Int](repeating: 0, count: count)
        for bin in 1..<half {                                  // skip DC
            let hz = Float(bin) * sampleRate / Float(n)
            let b = bandIndex(forHz: hz, count: count, sampleRate: sampleRate)
            bands[b] += sqrt(mags[bin]); counts[b] += 1
        }
        for i in 0..<count where counts[i] > 0 { bands[i] /= Float(counts[i]) }
        // Normalize to 0…1 against the loudest band this frame (silence stays 0).
        let peak = bands.max() ?? 0
        guard peak > 1e-6 else { return [Float](repeating: 0, count: count) }
        return bands.map { min(1, $0 / peak) }
    }
```

**Step 4: Run to verify it passes**

Run: `swift test --filter AudioDSPTests`
Expected: PASS. If the FFT setup is fiddly, the RMS path (Task 2) still works — temporarily the EQ can map all bars off `level` (Task 7 note) and bands can be revisited; do NOT block the feature on FFT polish.

**Step 5: Commit**

```bash
git add Sources/Perch/AudioDSP.swift Tests/PerchTests/AudioDSPTests.swift
git commit -m "feat(audio): AudioDSP.bands — log-spaced FFT bands (pure, tested)"
```

---

## Task 4: Envelope smoothing (attack/decay)

**Files:**
- Modify: `Sources/Perch/AudioDSP.swift`
- Test: `Tests/PerchTests/AudioDSPTests.swift`

**Step 1: Write the failing test**

```swift
func testEnvelopeRisesByAttackAndFallsByDecay() {
    var e = Envelope(attack: 0.5, decay: 0.1)
    let up1 = e.step(target: 1)
    XCTAssertEqual(up1, 0.5, accuracy: 1e-5)          // 0 → halfway to 1
    let up2 = e.step(target: 1)
    XCTAssertGreaterThan(up2, up1)                     // keeps rising
    let down = e.step(target: 0)
    XCTAssertLessThan(down, up2)                       // falls toward 0
    XCTAssertGreaterThan(down, 0)                      // slowly (decay 0.1)
}

func testEnvelopeClampsAndIsMonotonicToward() {
    var e = Envelope(attack: 1, decay: 1)
    XCTAssertEqual(e.step(target: 1), 1, accuracy: 1e-6)   // attack 1 → snaps
    XCTAssertEqual(e.step(target: 0), 0, accuracy: 1e-6)
}
```

**Step 2: Run to verify it fails**

Run: `swift test --filter AudioDSPTests/testEnvelopeRisesByAttackAndFallsByDecay`
Expected: FAIL — `Envelope` undefined.

**Step 3: Minimal implementation**

```swift
/// One-pole attack/decay smoother so the visuals breathe instead of strobing.
/// `attack`/`decay` are 0…1 step fractions toward the target per call (1 = snap).
struct Envelope {
    let attack: Float
    let decay: Float
    private var value: Float = 0
    init(attack: Float, decay: Float) { self.attack = attack; self.decay = decay }

    mutating func step(target: Float) -> Float {
        let k = target > value ? attack : decay
        value += (target - value) * k
        return value
    }
}
```

**Step 4: Run to verify it passes**

Run: `swift test --filter AudioDSPTests`
Expected: PASS.

**Step 5: Commit**

```bash
git add Sources/Perch/AudioDSP.swift Tests/PerchTests/AudioDSPTests.swift
git commit -m "feat(audio): Envelope attack/decay smoother (pure, tested)"
```

---

## Task 5: `AudioLevelMonitor` — ScreenCaptureKit audio source (integration)

**Files:**
- Create: `Sources/Perch/AudioLevelMonitor.swift`
- No unit test (integration boundary, like `MediaRemoteStream`); verified by build + manual run.

**Step 1: Implement**

```swift
import ScreenCaptureKit
import AVFoundation
import Combine
import os

private let log = Logger(subsystem: "com.perch.app", category: "AudioLevel")

/// Reads the Mac's audio OUTPUT level via ScreenCaptureKit (runs on the Screen-Recording
/// permission Perch already holds — no new prompt). Publishes a smoothed amplitude and
/// log-spaced spectral bands for the island's reactive surfaces. Captures levels ONLY:
/// nothing is recorded, buffered to disk, or transmitted; our own process audio is
/// excluded. Falls back silently (hasLiveAudio = false) on any failure.
@MainActor
final class AudioLevelMonitor: NSObject, ObservableObject {
    static let bandCount = 8

    @Published private(set) var level: Float = 0
    @Published private(set) var bands: [Float] = Array(repeating: 0, count: bandCount)
    @Published private(set) var hasLiveAudio = false

    private var stream: SCStream?
    private let sampleQueue = DispatchQueue(label: "com.perch.audiolevel")
    private var ampEnv = Envelope(attack: 0.5, decay: 0.18)
    private var bandEnvs = (0..<bandCount).map { _ in Envelope(attack: 0.6, decay: 0.2) }
    private var sampleRate: Float = 48000
    private var running = false

    func start() {
        guard !running else { return }
        running = true
        Task { await begin() }
    }

    func stop() {
        running = false
        stream?.stopCapture { _ in }
        stream = nil
        hasLiveAudio = false
        level = 0
        bands = Array(repeating: 0, count: Self.bandCount)
    }

    private func begin() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let display = content.displays.first else { return }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let cfg = SCStreamConfiguration()
            cfg.capturesAudio = true
            cfg.excludesCurrentProcessAudio = true
            cfg.sampleRate = Int(sampleRate)
            cfg.channelCount = 2
            // Keep the (required) video path as cheap as possible — we only want audio.
            cfg.width = 2; cfg.height = 2; cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)

            let s = SCStream(filter: filter, configuration: cfg, delegate: self)
            try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
            try await s.startCapture()
            stream = s
            log.debug("audio level stream started")
        } catch {
            log.error("audio level stream failed: \(error.localizedDescription, privacy: .public) — falling back to sim")
            running = false
            await MainActor.run { self.hasLiveAudio = false }
        }
    }

    private func ingest(_ samples: [Float]) {
        let rawAmp = AudioDSP.rms(samples)
        let rawBands = AudioDSP.bands(from: samples, count: Self.bandCount, sampleRate: sampleRate)
        Task { @MainActor in
            self.level = self.ampEnv.step(target: min(1, rawAmp * 3))   // scale: music rarely hits 1.0 RMS
            self.bands = zip(self.bandEnvs.indices, rawBands).map { i, t in self.bandEnvs[i].step(target: t) }
            if !self.hasLiveAudio { self.hasLiveAudio = true }
        }
    }
}

extension AudioLevelMonitor: SCStreamDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        log.error("audio stream stopped: \(error.localizedDescription, privacy: .public)")
        Task { @MainActor in self.hasLiveAudio = false }
    }
}

extension AudioLevelMonitor: SCStreamOutput {
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sb.isValid,
              let samples = Self.float32(from: sb) else { return }
        Task { @MainActor in self.ingest(samples) }
    }

    /// Mono-mixdown Float32 samples out of a CMSampleBuffer (de-interleaving as needed).
    /// NOTE: confirm the actual buffer format at runtime (SPIKE in Step 2) and adjust.
    nonisolated static func float32(from sb: CMSampleBuffer) -> [Float]? {
        guard let fmt = sb.formatDescription,
              let asbd = fmt.audioStreamBasicDescription else { return nil }
        var blockBuffer: CMBlockBuffer?
        var abl = AudioBufferList()
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sb, bufferListSizeNeededOut: nil, bufferListOut: &abl,
            bufferListSize: MemoryLayout<AudioBufferList>.size, blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &blockBuffer)
        guard status == noErr, let data = abl.mBuffers.mData else { return nil }
        let count = Int(abl.mBuffers.mDataByteSize) / MemoryLayout<Float>.size
        let ptr = data.bindMemory(to: Float.self, capacity: count)
        let ch = max(1, Int(asbd.mChannelsPerFrame))
        // Down-mix to mono by striding over interleaved channels.
        var mono = [Float](); mono.reserveCapacity(count / ch)
        var i = 0
        while i < count { mono.append(ptr[i]); i += ch }
        return mono
    }
}
```

**Step 2: SPIKE — confirm buffer format at runtime, then build**

The CMSampleBuffer extraction above assumes interleaved Float32. Confirm by running the app with music playing and logging `asbd.mFormatFlags` / `mChannelsPerFrame` once; adjust `float32(from:)` if it is non-interleaved or Int16. (Reuse `scripts/run.sh` to launch a bundled build that has the Screen-Recording entitlement context.)

Run: `swift build`
Expected: Build complete.

**Step 3: Commit**

```bash
git add Sources/Perch/AudioLevelMonitor.swift
git commit -m "feat(audio): AudioLevelMonitor — SCK audio capture → RMS/bands (integration)"
```

---

## Task 6: Own + gate the monitor in IslandState

**Files:**
- Modify: `Sources/Perch/IslandState.swift` (near `let media = MediaBridge()` line 68 / `let weather = WeatherModel()` line 76)
- Modify: `Sources/Perch/IslandObservers.swift` (add a gate: start/stop on `audioReactiveEnabled && media.isPlaying`)

**Step 1: Implement**

In `IslandState`, add the model:
```swift
let audio = AudioLevelMonitor()
```
In `IslandObservers` (mirror the existing settings/media observation pattern), add a sink that recomputes the gate whenever `settings.audioReactiveEnabled` or `media.isPlaying` changes:
```swift
// Audio-reactive capture runs only while opted-in AND music is actually playing.
func bindAudioGate(settings: AppSettings, media: MediaBridge, audio: AudioLevelMonitor) {
    Publishers.CombineLatest(settings.$audioReactiveEnabled, media.$isPlaying)
        .map { $0 && $1 }
        .removeDuplicates()
        .sink { [weak audio] shouldRun in shouldRun ? audio?.start() : audio?.stop() }
        .store(in: &bag)
}
```
Call `observers.bindAudioGate(settings: settings, media: media, audio: audio)` from `IslandState.init` alongside the other `observers.bind…` calls (~line 126-152).

**Step 2: Build**

Run: `swift build && swift test`
Expected: Build complete; 171 tests pass (168 + 3 new DSP/envelope groups so far — exact count may differ; all green).

**Step 3: Commit**

```bash
git add Sources/Perch/IslandState.swift Sources/Perch/IslandObservers.swift
git commit -m "feat(audio): own AudioLevelMonitor in IslandState, gate to opted-in + playing"
```

---

## Task 7: Consumer — real EQ bars

**Files:**
- Modify: `Sources/Perch/Views/Waveform.swift` (5 bars)
- Modify: `Sources/Perch/Views/CompactNowPlaying.swift` (`EQBars`, 4 bars)
- Test: existing `WaveformTests` must stay green (the sim path is unchanged).

**Step 1: Implement**

Both views gain an optional live source. Pass the published `bands` + `hasLiveAudio` down from the call site (the views already receive `playing`/`animating`). When `hasLiveAudio`, height = `bands[mapIndexToBand(i)]`; else the existing `barHeight`. Keep the Reduce-Motion and paused branches exactly as-is.

`Waveform` (5 bars ← 8 bands, sample bands `[0,2,3,5,7]` for spread):
```swift
var bands: [Float] = []          // live FFT bands; empty → use the sim
private static let pick = [0, 2, 3, 5, 7]
// inside the live branch:
bars { idx in bands.isEmpty ? Self.barHeight(index: idx, at: t)
                            : max(0.15, CGFloat(bands[Self.pick[idx]])) }
```
`EQBars` (4 bars ← 8 bands, pick `[1,3,4,6]`): same shape, mapping to its `restHeight…maxHeight` range.

> If Task 3's FFT was deferred, pass `level` instead and map all bars off the single amplitude — still "real," just not per-frequency.

**Step 2: Build + test**

Run: `swift build && swift test --filter WaveformTests`
Expected: Build complete; WaveformTests green (sim path intact).

**Step 3: Commit**

```bash
git add Sources/Perch/Views/Waveform.swift Sources/Perch/Views/CompactNowPlaying.swift
git commit -m "feat(audio): EQ bars react to real FFT bands when live, sim fallback"
```

---

## Task 8: Consumer — hull glow pulse

**Files:**
- Modify: `Sources/Perch/Views/IslandRootView.swift` (the hull edge hairline / shadow, ~lines 60-90)

**Step 1: Implement**

Read `state.audio.level` (and `audioReactiveEnabled`). Map `level` (0…1) onto a *subtle* boost of the existing edge hairline opacity and/or shadow radius — e.g. `radius = base + level * 6`, `opacity = base + level * 0.25`. Gate to `media.isPlaying && awake` so a static notch never shimmers. Reduce Motion → ignore `level` (hold at base).

**Step 2: Build**

Run: `swift build`
Expected: Build complete.

**Step 3: Commit**

```bash
git add Sources/Perch/Views/IslandRootView.swift
git commit -m "feat(audio): hull edge glow pulses with amplitude while playing"
```

---

## Task 9: Consumer — idle-face beat

**Files:**
- Modify: `Sources/Perch/Views/IdleFace.swift` (the `musicSway` line ~94)

**Step 1: Implement**

Pass `media`-adjacent `audio.level` into `IdleFace` (it already `@ObservedObject var media`). Replace the fixed-magnitude sway:
```swift
let musicSway: CGFloat = (playing && awake && state == .idle)
    ? CGFloat(sin(t * .pi * 2 / 0.5)) * (2 + 4 * CGFloat(audioLevel)) : 0
```
where `audioLevel` is `0` unless audio-reactive is live. This keeps the dormant/pause latch correct (sway only when awake+playing, which already prevents dormancy).

**Step 2: Build + test**

Run: `swift build && swift test --filter CompanionTests`
Expected: Build complete; CompanionTests green (dormancy logic unchanged).

**Step 3: Commit**

```bash
git add Sources/Perch/Views/IdleFace.swift
git commit -m "feat(audio): idle-face sway amplitude tracks real audio level"
```

---

## Task 10: Settings control

**Files:**
- Modify: `Sources/Perch/Views/SettingsView.swift` (Media or General panel — mirror an existing toggle row)

**Step 1: Implement**

Add a real (not `soon: true`) toggle bound to `settings.audioReactiveEnabled`, with helper copy: "Reacts to the audio playing — bars, glow, and face move with the music. Reads output levels via Screen Recording permission; nothing is recorded or stored." Mirror the exact row component an existing live toggle uses.

**Step 2: Build**

Run: `swift build`
Expected: Build complete.

**Step 3: Commit**

```bash
git add Sources/Perch/Views/SettingsView.swift
git commit -m "feat(audio): settings toggle for audio-reactive island"
```

---

## Task 11: Full verification + manual check

**Step 1:** `swift build && swift test` → all green.

**Step 2:** Manual (`scripts/run.sh`): enable the setting, play music →
- bars track the song (not a fixed loop), glow pulses, face sways with volume;
- pause music → stream stops, surfaces settle to sim/rest;
- toggle setting off → capture stops, zero CPU from the monitor;
- deny/revoke Screen Recording → `hasLiveAudio=false`, everything falls back to the sim, no crash.

**Step 3: Final commit (if any tweaks):**

```bash
git commit -am "test(audio): full verification — reactive surfaces + fallback"
```

---

## Notes / guardrails

- **No Info.plist change:** SCK audio uses the Screen-Recording TCC grant (a System-Settings toggle), which needs no usage string. Do NOT add `NSAudioCaptureUsageDescription` (that is the Core-Audio-tap path we rejected).
- **Privacy is load-bearing:** never write audio to disk or send it anywhere; `excludesCurrentProcessAudio = true`; this is amplitude/spectrum only.
- **Perf:** the stream exists only while opted-in AND playing. If play/pause flapping churns the stream, add a ~1s debounce in the gate (Task 6).
- **Determinism:** the live path is intentionally non-seek-safe; the deterministic sim stays the fallback and the tests target the pure DSP, never the live stream.
