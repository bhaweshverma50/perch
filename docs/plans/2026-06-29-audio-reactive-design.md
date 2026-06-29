# Audio-reactive island — design

Date: 2026-06-29
Branch: `feat/weather`
Status: approved, pending implementation plan

## Goal

Make the island react to the **actual** audio playing, not a fixed `sin`. Today two
waveforms (`Waveform.swift`, `CompactNowPlaying.swift`) fake an EQ with a deterministic
`barHeight(index, t)`. Replace the data source with real output levels and feed three
surfaces from one shared signal.

## Decisions (locked)

- **Real audio, with graceful fallback** to the existing deterministic sim when capture
  is unavailable/denied. The sim already exists — fallback is free.
- **Capture API: ScreenCaptureKit audio** (`SCStreamConfiguration.capturesAudio`, macOS
  13+). Runs on the **Screen Recording permission Perch already holds** (menu-bar
  capture) — no new prompt. Perch already links ScreenCaptureKit.
  - Rejected: Core Audio process tap (`AudioHardwareCreateProcessTap`, 14.2+) — adds a
    separate "System Audio Recording" TCC prompt + `NSAudioCaptureUsageDescription` and a
    higher OS floor, for no real gain here.
- **Three consumer surfaces in v1:** EQ bars (make real), hull glow pulse, idle-face beat.
- **Setting `audioReactiveEnabled`, default OFF.** Opt-in (sustained capture + taste).
- **Privacy:** amplitude/spectrum only; never persisted or transmitted;
  `excludesCurrentProcessAudio = true`.

## Architecture

### Source — `AudioLevelMonitor.swift` (new)

```swift
@MainActor final class AudioLevelMonitor: ObservableObject {
    @Published private(set) var level: Float        // 0…1 smoothed RMS (amplitude)
    @Published private(set) var bands: [Float]       // ~8 log-spaced FFT magnitudes 0…1
    @Published private(set) var hasLiveAudio: Bool   // false → consumers use the sim
    func start()
    func stop()
}
```

- Owns an `SCStream`: `capturesAudio = true`, `excludesCurrentProcessAudio = true`,
  content filter on the main display, minimal video footprint.
- Audio `CMSampleBuffer` arrives on a background `SCStreamOutput` queue → extract Float32
  PCM → vDSP RMS + 8-band FFT (log-spaced) → attack/decay envelope smoothing → hop to
  MainActor → publish `level` / `bands`.
- `hasLiveAudio` flips true once real buffers flow; false on stop / start-failure / denial.

### Lifecycle (perf-bounded)

- Owned by `IslandState` (like `MediaBridge` / `WeatherModel`).
- Stream runs **only** when `audioReactiveEnabled` AND `media.isPlaying`. Stops when
  music stops or the setting goes off. Zero cost when off.
- SCK start throws / permission denied → `hasLiveAudio = false` → all surfaces fall back
  to today's deterministic sim. No dead feature, no crash.

### Consumers (cheap)

1. **EQ bars** (`Waveform`, `CompactNowPlaying`): height = `hasLiveAudio ? bands[i] :
   barHeight(index, t)`. Reduce-motion + paused paths unchanged.
2. **Hull glow** (`IslandRootView` edge hairline / shadow): opacity + radius scaled by
   `level` over a subtle range; gated playing + awake.
3. **Idle face** (`IdleFace`): `musicSway` magnitude from `level` instead of fixed sin.
   Respects the dormant/pause latch already in place (only awake + playing).

### Setting

`audioReactiveEnabled` in `AppSettings` + one Settings control. Copy: "Reads output
levels via Screen Recording permission — nothing is recorded or stored."

## Testing (TDD)

Pure DSP extracted and unit-tested with synthetic buffers:
- `AudioDSP.rms(_:)` — silence → 0, full-scale → ~1.
- `AudioDSP.bands(from:count:)` — a known-frequency sine lands in the expected band.
- `Envelope.step(...)` — attack rises, decay falls, monotonic, clamped 0…1.

SCStream plumbing is integration (untested), same boundary as `MediaRemoteStream`.

## Determinism note

Real audio is intentionally non-seek-safe / non-deterministic — that breaks the
"pure from `t`" invariant by design. Mitigation: the deterministic sim stays as the
fallback, and tests target the pure DSP, not the live stream.

## Effort

- Source + DSP + tests: ~1 day
- Three consumers + setting: ~0.5 day
- Total: ~1.5 days

## Risks / open items for the plan

- SCStream requires a video content filter even for audio-focus; minimize the video
  footprint and confirm CPU cost while gated to playing.
- Confirm the SCK audio buffer format (sample rate / channel count / interleaving) and
  PCM extraction path from `CMSampleBuffer`.
- Restarting the stream on every play/pause flap — debounce if it proves churny.
