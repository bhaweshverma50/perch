# Feature Specification: Audio-Reactive Visuals

**Feature Branch**: `003-audio-reactive`
**Created**: 2026-07-01
**Status**: Documented (as-built, v0.5.0)
**Input**: Brownfield reverse-spec of shipped behavior.

> Brownfield spec — documents the shipped implementation as of v0.5.0, not a proposal.

## Overview

Audio-Reactive Visuals drives three of the island's ambient surfaces — the compact
now-playing EQ bars, the hull edge glow, and the idle companion face's sway — from the
*actual* audio playing on the Mac, rather than from a fixed sine simulation. It is an
**opt-in** feature (`audioReactiveEnabled`, default OFF).

The signal source is a single `AudioLevelMonitor` that captures **system output** audio
via ScreenCaptureKit (on the Screen-Recording permission Perch already holds for its
menu-bar mirror — no new prompt), runs pure DSP off the main actor (RMS amplitude +
8 log-spaced FFT bands, attack/decay envelope smoothing, an auto-gain/AGC per-band
mapping), and publishes three `@Published` values on the main actor: `level`, `bands`,
and `hasLiveAudio`. When capture is unavailable, denied, paused, or the feature is off,
`hasLiveAudio` is false and every consumer falls back to the pre-existing deterministic
`sin`-based simulation. No audio is ever recorded, buffered to disk, or transmitted, and
Perch's own process audio is excluded from capture.

The subsystem is owned by `IslandState` (a god node in the codebase graph) and gated by an
`IslandObservers` Combine pipeline that starts/stops capture only while `audioReactiveEnabled
&& media.isPlaying`, debounced by 400 ms so a quick pause/skip does not tear down and rebuild
the `SCStream`.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - EQ bars dance to the real song (Priority: P1)

A user opts into audio-reactive visuals and plays music. The compact now-playing EQ bars
(four bars on the right shoulder of the notch, and the five-bar `Waveform` HUD companion)
move to the *actual* spectrum of the track — bass-heavy sections push the lower bars,
bright sections push the higher bars — instead of running the fixed loop.

**Why this priority**: The EQ bars are the most visible reactive surface and the headline
of the feature; they are the first thing a user notices reacting to the music. This is the
minimum viable slice — the monitor + DSP + one consumer already delivers the "it reacts to
my music" value.

**Independent Test**: Enable "Audio-reactive visuals" in Settings, play music with system
output audible, and observe the four compact EQ bars tracking the song's frequency content
(not a repeating pattern). Pause → bars settle to the sim/rest. Disable the setting → bars
return to the fixed sim and capture stops.

**Acceptance Scenarios**:

1. **Given** `audioReactiveEnabled` is on and music is playing with live audio flowing,
   **When** the track's spectrum changes, **Then** the four EQ bars' heights track
   `audio.bands[1,3,4,6]` (lower-mid, mid, upper-mid, high), auto-scaled by the monitor's
   AGC, glided by a 0.09 s ease-out between buffer publishes.
2. **Given** `hasLiveAudio` is false (feature off, capture failed, or paused),
   **When** the compact is shown, **Then** the EQ bars run the deterministic sim
   (`barHeight(t:bar:)`) or hold at rest, unchanged from pre-feature behavior.
3. **Given** Reduce Motion is on, **When** music plays with live audio, **Then** the bars
   show a static staggered pattern and do NOT react to audio at all.

---

### User Story 2 - Hull glow breathes with amplitude (Priority: P2)

While music plays, the island's black hull gains a soft, blurred accent-tinted edge glow
whose intensity rises and falls with the audio's loudness — an ambient "the notch is alive"
touch, tinted to the album art when available.

**Why this priority**: A secondary, ambient surface. Adds polish once the EQ bars (P1) are
in place, but the feature is still worthwhile without it. Explicitly kept subtle (a small
accent shadow, not a strobe).

**Independent Test**: With the feature on and music playing, watch the hull's outer edge
gain a gentle colored bloom that pulses with track loudness; pausing or disabling the
feature removes it entirely.

**Acceptance Scenarios**:

1. **Given** live audio, a visible phase, music playing, and Reduce Motion off,
   **When** `audio.level` changes, **Then** the `HullGlow` overlay opacity is
   `0.18 + level * 0.5`, tinted to the album-art tint (or the accent color).
2. **Given** Reduce Motion is on OR the phase is bare idle OR music is not playing OR
   `hasLiveAudio` is false, **When** the hull is drawn, **Then** the glow opacity is 0
   (no shimmer on a static notch).

---

### User Story 3 - Idle companion face sways to the beat (Priority: P3)

When the idle companion face is showing and music is playing, the face's side-to-side
"music sway" amplitude scales with the live audio level — a louder passage sways the eyes
wider — instead of a fixed magnitude.

**Why this priority**: The most incidental surface (music playing while the face is idle is
comparatively rare), and it degrades to the existing small fixed sway when there is no live
capture. Nice-to-have polish.

**Independent Test**: With the idle face on and music playing, observe the eye row swaying
wider on louder passages; with the feature off, the sway holds its small fixed amplitude.

**Acceptance Scenarios**:

1. **Given** the face is awake+idle and music is playing, **When** `audio.level` rises,
   **Then** the music sway amplitude is `sin(...) * (2 + 4 * audio.level)` — a fixed base
   of 2 lifted up to +4 by live audio.
2. **Given** there is no live capture (`audio.level == 0`), **When** the face sways,
   **Then** it falls back to the fixed base amplitude of 2.
3. **Given** Reduce Motion is on, **When** the face is idle, **Then** the sway does not
   animate. (Correction: unlike the glow and bars, the sway is NOT explicitly zeroed under
   Reduce Motion — it is frozen because the face's `TimelineView` is `paused` under Reduce
   Motion, so `t` stops advancing and the sway holds at a static offset rather than 0. See
   IdleFace.swift:57 `paused: Motion.reduceMotion` and the un-guarded `musicSway` at 105-106.)

---

### User Story 4 - Privacy-safe, cost-bounded, self-healing capture (Priority: P1)

A privacy-conscious user must be able to trust that enabling the feature never records or
transmits audio, costs nothing when off, and never crashes or leaves a stuck recording
indicator — even across permission denial, display changes, or rapid pause/skip.

**Why this priority**: Sustained system-audio capture is inherently sensitive; this is a
load-bearing correctness/trust requirement, co-equal with the headline EQ story. A failure
here (leaked audio, stuck indicator, retain-cycle crash) would be unacceptable.

**Independent Test**: Toggle the feature and play/pause repeatedly; confirm the SCStream
starts only while opted-in AND playing (debounced), the screen-recording indicator clears
on stop, denying Screen Recording falls back silently to the sim, and no audio artifacts
are written anywhere.

**Acceptance Scenarios**:

1. **Given** the feature is off, **When** music plays, **Then** no `SCStream` is created
   and the monitor is idle (zero capture cost).
2. **Given** the feature is on and music is playing, **When** the user pauses then resumes
   within ~400 ms, **Then** the debounce prevents a stream teardown/rebuild flap.
3. **Given** capture fails (no display / throw / permission denied), **When** `start()`
   runs, **Then** the monitor logs, keeps `hasLiveAudio` false, drops the stream reference,
   and all surfaces stay on the sim — no crash.
4. **Given** a running capture, **When** `stop()` is called, **Then** published state is
   reset, the per-session forwarder's `monitor` back-reference is niled, and the stream is
   torn down so the recording indicator clears.

---

### Edge Cases

- **Non-Float32 / non-PCM buffer** → `mono(from:)` returns nil, the buffer is dropped, and
  `hasLiveAudio` is not flipped (stays on sim).
- **Planar vs interleaved audio layout** → both are handled; planar divides by the number of
  channel buffers ACTUALLY summed (`live`), interleaved divides by the declared channel count.
- **Late buffer from a previous capture session** (restart race) → routed to the OLD
  per-session forwarder whose `monitor` was niled in `stop()`, so it no-ops instead of
  mutating live state.
- **`stop()` racing an in-flight `beginCapture()` await** → the `guard running` check drops
  the stream/forwarder without starting capture.
- **Owner drops the monitor without calling `stop()`** → `deinit` issues a completion-handler
  `stopCapture` so the recording indicator does not linger (the retain cycle was broken so
  `deinit` is reachable).
- **Silence** → RMS 0, all bands 0; bars/glow/face settle to rest.
- **Bass-heavy content** → per-band AGC + `sqrt` compression + a mild high-band tilt keep the
  higher bars visible rather than pinning one bar; a per-frame peak-normalize was rejected
  because it pinned the loudest band to 1.0 and only moved one bar.
- **Display parameter change** (dock/undock) → capture binds to `content.displays.first`
  (AudioLevelMonitor.swift:83) and `AudioLevelMonitor` registers NO `NotificationCenter`
  observer for `didChangeScreenParametersNotification` — confirmed by inspection; unlike
  brightness, which DOES refresh on that notification (IslandState.swift:149-152). So there is
  no automatic re-capture on a display change for the audio monitor. (The exact runtime effect
  of a mid-capture display swap — whether the OS keeps delivering audio for the now-gone
  display, or the stream errors out via `streamDidStop` and drops to the sim until the gate
  next toggles — cannot be determined from static code; a manual disable/enable of the feature,
  or a pause/resume across the 400 ms gate, will re-`start()` capture against the new
  `displays.first`.)

## Requirements *(mandatory)*

### Functional Requirements

**Signal source & lifecycle**

- **FR-001**: The system MUST capture system OUTPUT audio via a ScreenCaptureKit `SCStream`
  configured with `capturesAudio = true`, `excludesCurrentProcessAudio = true`,
  `sampleRate = 48000`, `channelCount = 2`, and a minimized video footprint (2×2, ~1 fps,
  cursor off) since only audio is read.
  *Implemented by: Sources/Perch/AudioLevelMonitor.swift:80-120*
- **FR-002**: The system MUST run capture on the Screen-Recording TCC permission Perch already
  holds and MUST NOT declare an audio-capture usage string (no `NSAudioCaptureUsageDescription`).
  *Implemented by: Sources/Perch/AudioLevelMonitor.swift:7-10, 82; Sources/Perch/Resources/Info.plist (no audio key)*
- **FR-003**: The system MUST publish exactly three observable values on the main actor:
  `level: Float` (0…1 smoothed RMS), `bands: [Float]` (8 entries), and `hasLiveAudio: Bool`.
  *Implemented by: Sources/Perch/AudioLevelMonitor.swift:23-28, 134-139*
- **FR-004**: The system MUST flip `hasLiveAudio` to true only once real audio buffers actually
  flow, and MUST reset it to false on stop, capture failure, or stream error.
  *Implemented by: Sources/Perch/AudioLevelMonitor.swift:63-78, 122-128, 138, 142-144*
- **FR-005**: `start()` and `stop()` MUST be idempotent (a second `start()` while running is a
  no-op; `stop()` resets published state and tears down the stream).
  *Implemented by: Sources/Perch/AudioLevelMonitor.swift:56-78*
- **FR-006**: The system MUST run capture ONLY while `audioReactiveEnabled && media.isPlaying`,
  debounced by 400 ms, and MUST cost nothing (no stream) when the feature is off.
  *Implemented by: Sources/Perch/IslandObservers.swift:59-66*
- **FR-007**: The system MUST perform all heavy DSP (FFT + envelopes) OFF the main actor on the
  SCK sample queue inside a queue-confined `Processor`, hopping only the final small values back
  to `@MainActor` for publish; SCK callbacks MUST be `nonisolated`.
  *Implemented by: Sources/Perch/AudioLevelMonitor.swift:32-34, 146-194, 265-281*
- **FR-008**: The system MUST break the `self → stream → self` retain cycle by using a
  per-capture-session weak `StreamOutputForwarder`, and `deinit` MUST stop any in-flight capture.
  *Implemented by: Sources/Perch/AudioLevelMonitor.swift:38-53, 101-107, 258-281*
- **FR-009**: A late buffer from a previous capture session MUST NOT mutate live state; `stop()`
  MUST nil the previous forwarder's `monitor` back-reference so stale frames no-op.
  *Implemented by: Sources/Perch/AudioLevelMonitor.swift:63-78, 101-107, 268-273*

**Privacy**

- **FR-010**: The system MUST exclude Perch's own process audio from capture and MUST NOT record,
  buffer to disk, or transmit any audio — only amplitude/spectrum values are derived in memory.
  *Implemented by: Sources/Perch/AudioLevelMonitor.swift:93 (excludesCurrentProcessAudio); design doc "Privacy" decision*
- **FR-011**: The feature MUST default OFF (opt-in) and persist its enabled state across launches.
  *Implemented by: Sources/Perch/AppSettings.swift:24, 159*

**Pure DSP**

- **FR-012**: The system MUST compute amplitude as RMS of the mono samples (empty → 0), scaled
  by ×4 and clamped to 1 before amplitude-envelope smoothing.
  *Implemented by: Sources/Perch/AudioDSP.swift:6-12; Sources/Perch/AudioLevelMonitor.swift:174*
- **FR-013**: The system MUST group the FFT magnitude spectrum into `bandCount = 8` log-spaced
  bands from ~20 Hz to Nyquist, using a Hann window and a real (radix-2) FFT over the largest
  power-of-two prefix of the samples.
  *Implemented by: Sources/Perch/AudioDSP.swift:14-72; AudioLevelMonitor.swift:23*
- **FR-014**: The `groupBands` output MUST be RAW per-band average amplitude (NOT per-frame
  peak-normalized), so the presentation-side AGC can scale each band independently.
  *Implemented by: Sources/Perch/AudioDSP.swift:55-72*
- **FR-015**: On the hot capture path the system MUST use a reusable `AudioFFT` (owns one
  `vDSP_create_fftsetup` + Hann window for a fixed 1024 size, destroyed in `deinit`) rather than
  building/tearing down an FFT setup per buffer.
  *Implemented by: Sources/Perch/AudioDSP.swift:75-130; AudioLevelMonitor.swift:161*
- **FR-016**: The system MUST smooth `level` and each band with a one-pole attack/decay
  `Envelope` (attack rises faster than decay) so visuals glide instead of strobing.
  *Implemented by: Sources/Perch/AudioDSP.swift:132-144; AudioLevelMonitor.swift:163-166, 174, 190*
- **FR-017**: Per-band presentation MUST apply an AGC (a slowly-decaying peak across all bands,
  `agcPeak = max(frameMax, agcPeak * 0.992)`), `sqrt` compression to lift quiet bands, and a mild
  per-band tilt (`1 + 0.12 * i`) so higher bands stay visible against bass-heavy content — each
  band mapped independently into 0…1.
  *Implemented by: Sources/Perch/AudioLevelMonitor.swift:176-191*
- **FR-018**: The system MUST down-mix multi-channel SCK Float32 Linear PCM to mono, handling
  BOTH interleaved (stride by channel count) and planar/non-interleaved (one buffer per channel)
  layouts, and MUST return nil for any non-Float32 / non-PCM format.
  *Implemented by: Sources/Perch/AudioLevelMonitor.swift:196-255*

**Consumers**

- **FR-019**: The compact EQ bars MUST render four bars mapping band indices `[1, 3, 4, 6]` onto
  the `restHeight…maxHeight` range when `animating && hasLiveAudio`, glided by a 0.09 s ease-out;
  otherwise they MUST run the deterministic sim (`barHeight`) or hold at rest.
  *Implemented by: Sources/Perch/Views/CompactNowPlaying.swift:310-356*
- **FR-020**: The compact EQ bars MUST render a static staggered pattern and NOT react to audio
  under Reduce Motion.
  *Implemented by: Sources/Perch/Views/CompactNowPlaying.swift:330-333*
- **FR-021**: The `Waveform` HUD companion (5 bars) MUST remain a purely deterministic,
  seek-safe simulation (three-sine `barHeight(index:at:)`), with a frozen mid pattern under
  Reduce Motion. (As shipped in v0.5.0 it is NOT wired to live audio.)
  *Implemented by: Sources/Perch/Views/Waveform.swift:1-68*
- **FR-022**: The hull glow overlay MUST be active only when Reduce Motion is off, the phase is
  eligible (non-idle, or the idle-face chin), music is playing, AND `hasLiveAudio` is true;
  otherwise its opacity MUST be 0.
  *Implemented by: Sources/Perch/Views/IslandRootView.swift:336-357*
- **FR-023**: When active, the hull glow MUST be a soft blurred `IslandShape` stroke, opacity
  `0.18 + level * 0.5`, tinted to `media.artworkTint` (falling back to the accent color), and
  MUST NOT hit-test.
  *Implemented by: Sources/Perch/Views/IslandRootView.swift:347-357*
- **FR-024**: The hull glow MUST render in its OWN overlay observing `audio` directly (not
  through `state`), so its per-frame re-renders never re-evaluate the hull's sizing frame /
  spring transaction.
  *Implemented by: Sources/Perch/Views/IslandRootView.swift:145-151, 336-343*
- **FR-025**: The idle-face music sway amplitude MUST be `sin(...) * (2 + 4 * audio.level)` while
  awake+idle+playing, degrading to the fixed base of 2 when `audio.level` is 0. Under Reduce
  Motion the sway MUST NOT animate — but note it is frozen (the face `TimelineView` is `paused`
  under Reduce Motion so `t` stops advancing), NOT explicitly amplitude-zeroed the way the glow
  and bars are; the `musicSway` expression itself has no Reduce-Motion guard. It MUST respect the
  existing dormant/pause latch (`playing = media.isPlaying && showMusicLiveActivity`, and
  `awake && state == .idle`).
  *Implemented by: Sources/Perch/Views/IdleFace.swift:26-30, 57 (paused), 78, 105-106*
- **FR-026**: Consumers that read live audio (`EQBars`, `HullGlow`, `IdleFace`) MUST observe the
  `AudioLevelMonitor` directly, because nested `@Published` values do not propagate through
  `IslandState`.
  *Implemented by: Sources/Perch/Views/CompactNowPlaying.swift:17-20, 315; Sources/Perch/Views/IslandRootView.swift:341-342; Sources/Perch/Views/IdleFace.swift:26-30*

**Ownership & settings**

- **FR-027**: `IslandState` MUST own the single `AudioLevelMonitor` instance (alongside
  `MediaBridge`, `WeatherModel`, etc.) and pass it to the consumer views.
  *Implemented by: Sources/Perch/IslandState.swift:77-78, 128-133; IslandRootView.swift:150, 268, 280*
- **FR-028**: Settings MUST expose a single live (non-"Soon") toggle "Audio-reactive visuals"
  bound to `audioReactiveEnabled` under the Media group.
  *Implemented by: Sources/Perch/Views/SettingsView.swift:291-299*

### Key Entities

- **AudioLevelMonitor** (`@MainActor final class : NSObject, ObservableObject`): the single
  capture-to-surface source. Owns the `SCStream`, the off-main `Processor`, and the per-session
  forwarder; publishes `level`, `bands` (8), `hasLiveAudio`. `bandCount` static = 8, sample rate
  48 kHz. (Sources/Perch/AudioLevelMonitor.swift)
- **AudioLevelMonitor.Processor** (`final class : @unchecked Sendable`): queue-confined off-main
  DSP. Owns the reusable `AudioFFT`, the amplitude `Envelope`, the 8 band `Envelope`s, and the
  `agcPeak` auto-gain reference. Runs entirely on the SCK sample queue.
- **StreamOutputForwarder** (`final class : NSObject, SCStreamOutput, SCStreamDelegate`): a fresh
  per-session bridge holding the monitor **weakly**, so the stream's strong retention of its
  delegate/output does not create a retain cycle and stale cross-restart frames no-op.
- **AudioDSP** (`enum`): pure, hardware-free math — `rms(_:)`, `bandIndex(forHz:count:sampleRate:)`,
  `bands(from:count:sampleRate:)`, and the shared `groupBands(...)`.
- **AudioFFT** (`final class : @unchecked Sendable`): a reusable fixed-size (1024) FFT setup +
  Hann window for the hot path; `deinit` destroys the vDSP setup.
- **Envelope** (`struct`): one-pole attack/decay smoother; `step(target:)` moves the stored value
  toward the target by `attack` (rising) or `decay` (falling).
- **EQBars** (`View`, in CompactNowPlaying): four bars; live path maps bands `[1,3,4,6]`, sim
  path uses `barHeight(t:bar:)`, Reduce-Motion static.
- **Waveform** (`View`): five-bar deterministic sim EQ companion to the HUD (not live-wired).
- **HullGlow** (`private View`, in IslandRootView): the ambient audio-driven hull edge bloom.
- **IdleFace** (`View`): the companion face; consumes `audio.level` for its music sway.
- **IslandState** (`@MainActor ObservableObject`, god node — 63 edges): owns the monitor and the
  observer coordinator.
- **IslandObservers** (`@MainActor final class`): owns the Combine gate that starts/stops capture.
- **AppSettings.audioReactiveEnabled** (`@Published Bool`): the opt-in flag (default false).

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: With the feature on and music playing, the EQ bars visibly track the track's
  changing spectrum rather than a repeating loop (distinct band movement per song section).
- **SC-002**: With the feature OFF, the `AudioLevelMonitor` creates no `SCStream` and consumes no
  capture resources; every reactive surface behaves identically to the pre-feature simulation.
- **SC-003**: Denying or revoking Screen Recording, or capturing with no available display, never
  crashes the app and always falls back to the deterministic sim (`hasLiveAudio == false`).
- **SC-004**: Pausing and resuming within ~400 ms does not visibly tear down and rebuild the
  capture stream (debounce holds the session).
- **SC-005**: No audio is written to disk or transmitted off the device at any point; Perch's own
  output is excluded from capture.
- **SC-006**: Under Reduce Motion, none of the three surfaces *animate* to audio: bars static,
  glow held at 0, and the face sway frozen (its timeline is paused, so the eyes do not move —
  though the sway amplitude is frozen rather than explicitly zeroed; see FR-025).

## Constraints, rationale and landmines

**Why ScreenCaptureKit audio, not a Core Audio process tap** (design decision, locked):
`SCStreamConfiguration.capturesAudio` runs on the **Screen-Recording** TCC grant Perch already
holds for its menu-bar mirror (`MenuBarItems.swift`, onboarding requests it), so it needs **no new
prompt and no Info.plist usage string**. The rejected alternative — `AudioHardwareCreateProcessTap`
(macOS 14.2+) — would have added a separate "System Audio Recording" TCC prompt plus an
`NSAudioCaptureUsageDescription` and a higher OS floor, for no real gain. Do NOT add
`NSAudioCaptureUsageDescription` — the shipped Info.plist deliberately has no audio key.
(docs/plans/2026-06-29-audio-reactive-design.md; docs/plans/2026-06-29-audio-reactive.md "Notes/guardrails")

**Privacy is load-bearing**: `excludesCurrentProcessAudio = true`; amplitude/spectrum only; never
persisted, buffered, or transmitted. This is the explicit trust boundary of the feature and the
reason it is opt-in.

**Concurrency correctness** (the load-bearing point per the file header): the heavy FFT + envelope
DSP runs on the SCK sample queue inside a `@unchecked Sendable` `Processor` (single-queue
confinement, mirroring the `InterceptorCore` pattern used elsewhere). Only small published values
hop to `@MainActor`. SCK invokes the `SCStreamOutput`/`SCStreamDelegate` callbacks on its own
queue, so they are `nonisolated`.

**Retain-cycle + restart-race landmine**: `SCStream` strongly retains its `delegate` and outputs.
Registering the monitor directly would form `self → stream → self`, leaking it and keeping the
screen-recording indicator lit. Fix: a fresh per-session `StreamOutputForwarder` that holds the
monitor **weakly**; `stop()` nils its `monitor`, so a buffer arriving late from a prior session
no-ops instead of flipping `hasLiveAudio`/`level`/`bands` during a later session. Breaking the
cycle is also what makes `deinit` reachable (it calls `stopCapture` so the indicator clears if an
owner drops the monitor without `stop()`).

**AGC over per-frame normalize** (why the band mapping is what it is): an earlier per-frame
peak-normalize pinned the loudest band to 1.0 and shrank the rest, so only one bar moved. The
shipped design keeps `groupBands` RAW and does the mapping on the presentation side: a
slowly-decaying `agcPeak` (×0.992 per buffer) auto-scales to the track's volume without collapsing
per frame, `sqrt` lifts quiet bands, and a `1 + 0.12*i` tilt keeps higher bands visible.

**SCK requires a video content filter even for audio focus**: the config keeps the video path as
cheap as possible (2×2, ~1 fps) and never reads the frames. Confirmed CPU cost is bounded by
gating capture to opted-in + playing.

**Determinism trade-off**: the live path is intentionally NON-seek-safe / non-deterministic —
that deliberately breaks the "pure from `t`" invariant the rest of the island's visuals hold to.
Mitigation: the deterministic sim stays the fallback, and unit tests target ONLY the pure DSP,
never the live stream.

**Debounce**: the start/stop gate is debounced 400 ms so a quick pause/skip does not churn the
`SCStream` (the design doc flagged stream flapping as a risk).

**Reduce Motion**: all three surfaces disable audio reactivity under Reduce Motion (bars static,
glow held at 0, face sway 0) for vestibular-sensitive users.

**No sandbox / entitlements file**: Perch ships without an `.entitlements` file (confirmed: none
exists anywhere in the repo outside `.build/`); Screen Recording is a runtime TCC grant
(`CGPreflightScreenCaptureAccess` / `CGRequestScreenCaptureAccess`, handled in onboarding), not an
entitlement. The only signing tooling in the repo is the dev bundler `scripts/run.sh:51-57`, which
`codesign`s with an "Apple Development" identity (or ad-hoc `-` when none is found) and does NOT
pass `--options runtime` — i.e. no hardened runtime and no notarization step is present in-tree.
(Whether an out-of-tree/CI release pipeline enables the hardened runtime for the notarized v0.5.0
build cannot be confirmed from this repo; nothing here does.)

## Test coverage

Pure cores are unit-tested with synthetic buffers; the SCStream plumbing is an untested integration
boundary (same policy as `MediaRemoteStream`), except for the highest-risk pure extraction path,
which IS tested via a synthesized real `CMSampleBuffer`.

- **AudioDSPTests** (Tests/PerchTests/AudioDSPTests.swift): `rms` of silence → 0, full-scale sine
  → ~0.707, empty → 0; a known-frequency sine lands in its expected log band; silence bands all 0;
  zero-count → empty; non-power-of-two length handled; `AudioFFT` matches `AudioDSP.bands` to 1e-4;
  `Envelope` rises by attack / falls by decay / clamps and snaps at unity.
- **AudioLevelMonitorTests** (Tests/PerchTests/AudioLevelMonitorTests.swift): the interleaved-stereo
  stride math in `mono(from:)` is verified end-to-end through `withAudioBufferList` on a synthesized
  interleaved Float32 stereo `CMSampleBuffer` — averaging down-mix (line 92) and per-frame stride
  (line 100) both checked. (Confirmed: the file contains ONLY interleaved-branch tests — no
  dedicated planar/non-interleaved-layout unit test exists.)
- **WaveformTests** (Tests/PerchTests/WaveformTests.swift): the sim `barHeight` stays in 0.15…1.0,
  bars differ (no lockstep), and are deterministic — guarding the untouched fallback path.
- **AppSettingsTests** (Tests/PerchTests/AppSettingsTests.swift): contains an EXPLICIT
  `audioReactiveEnabled` case (confirmed at lines 31-34) — asserts it defaults OFF (opt-in) and
  persists across a reload, not just via a shared round-trip harness.

The live `SCStream` capture, the `Processor` AGC path, and the SwiftUI consumer wiring are NOT unit
tested — they are verified by build + manual run per the implementation plan's Task 11.

## Known gaps / future

- **`Waveform` (5-bar HUD companion) is not live-wired.** The design doc and plan (Task 7) called
  for `Waveform` to map bands `[0,2,3,5,7]`, but as shipped in v0.5.0 `Waveform.swift` remains a
  pure deterministic sim with only a stale "deferred" ponytail comment about real audio-reactivity.
  Only `EQBars` (in CompactNowPlaying) consumes live bands. (Sources/Perch/Views/Waveform.swift:9)
- **No display hot-swap recovery for the audio monitor.** Capture binds to
  `content.displays.first` (AudioLevelMonitor.swift:83); unlike brightness — which refreshes on
  `didChangeScreenParametersNotification` (IslandState.swift:149-152) — `AudioLevelMonitor`
  registers no such observer (confirmed: no `NotificationCenter`/screen-parameters code in the
  file), so nothing re-captures audio on a display change. Recovery therefore only happens the
  next time the start/stop gate re-fires `start()` (a manual feature toggle, or a pause/resume
  that crosses the 400 ms debounce), which re-binds to the new `displays.first`.
- **`SpectrumProvider` (a seed name) does not exist as a named type.** Its role — supplying the
  spectral bands to consumers — is served by `AudioLevelMonitor.bands` + `AudioDSP`/`AudioFFT`;
  there is no separate provider abstraction.
- **The planar/non-interleaved down-mix branch has no dedicated unit test** (only the interleaved
  branch is covered) even though it is exercised at runtime.
- **Design-doc effort/scope note**: the design lists "three consumer surfaces in v1" (EQ bars, hull
  glow, idle-face beat) — all three shipped; the EQ-bars surface shipped only via the compact
  `EQBars` and not the `Waveform` companion (see first gap).

## Assumptions

- Screen Recording permission is granted (Perch requests it in onboarding for the menu-bar mirror);
  without it, the feature silently degrades to the sim.
- macOS 14+ (ScreenCaptureKit audio + the concurrency model), consistent with the app's stated floor.
- The user opts in explicitly; the feature is never on by default.
- System output audio is what the user wants visualized (not microphone input) — SCK audio captures
  output, and the app's own audio is excluded.
