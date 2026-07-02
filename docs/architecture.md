# Perch Architecture Map

> **What this is:** a navigational map of Perch — the doc a new contributor (or
> `/speckit-specify`) reads first to understand the system before touching it. It is a
> MAP, not a manual: it names every subsystem, points at its types and its spec, and
> traces the load-bearing data flows. For as-built behavioral detail, follow the links to
> the numbered specs under [`specs/`](../specs/). For the rules that govern the code, read
> the [constitution](../.specify/memory/constitution.md).

## 1. System Overview

Perch is a macOS **notch / Dynamic-Island companion** (v0.5.0). A single borderless,
non-activating floating panel is fused to the hardware notch and driven through an explicit
four-state machine (`idle → minimal → compact → expanded`). Everything else — now-playing,
audio-reactive visuals, weather, calendar, clipboard, the companion face, HUD suppression —
plugs into that shell as either a resting surface (glanceable, no interaction) or an
expanded module body. When nothing is happening the island is invisible, bezel-occluded,
and click-through; it wakes on its own for live activity and expands on hover / click /
swipe / hotkey / file-drop.

**Tech stack:** SwiftUI + AppKit, built with Swift Package Manager, shipped as a signed,
non-sandboxed `.app` bundle on macOS 14+. Key frameworks: **ScreenCaptureKit** (system-audio
capture + menu-bar mirror), **EventKit** (calendar / reminders), **CoreAudio** (volume HUD),
**MediaRemote** via the vendored BSD-3 `mediaremote-adapter` (universal now-playing),
**CoreLocation** (weather location), **QuickLook** (clipboard file thumbnails), and
**SwiftData** (on-disk clipboard history). No non-permissive dependencies — the only
vendored code is the BSD-3 adapter (Principle IX, Native-First).

## 2. Subsystem Map

Documented subsystems link to their reverse-spec; subsystems present in the codebase graph
but not yet spec'd are marked "—" (candidates for the next `/speckit-specify` pass).

| Subsystem | Key types | Spec |
|---|---|---|
| **Island state, window & layout** | `IslandState`, `IslandObservers`, `IslandPhase`, `IslandTab`, `IslandMetrics`, `NotchGeometry`, `IslandPanel`, `IslandWindowController`, `HullHitTestView`, `IslandRootView`, `IslandShape`, `Motion` | [002-island-state](../specs/002-island-state/spec.md) |
| **Media / Now-Playing** | `MediaBridge`, `MediaRemoteStream`, `LyricsService`, `LRCParser`, `CompactNowPlaying`, `MediaDashboard`, `MediaTransport`, vendored `mediaremote-adapter` | [001-media-nowplaying](../specs/001-media-nowplaying/spec.md) |
| **Audio-reactive visuals** | `AudioLevelMonitor`, `AudioDSP`, `AudioFFT`, `Envelope`, `StreamOutputForwarder`, `EQBars`, `HullGlow`, `Waveform` | [003-audio-reactive](../specs/003-audio-reactive/spec.md) |
| **Weather** | `WeatherModel`, `WeatherCondition`, Open-Meteo decoders (`OMResponse`, `GeoResponse`), `PrecipitationCanvas`, `WeatherTile` | [004-weather](../specs/004-weather/spec.md) |
| **Clipboard history** | `ClipboardHistory`, `ClipboardCapture`, `ClipEntry` / `ClipContent` (SwiftData), `ThumbnailService` | [005-clipboard](../specs/005-clipboard/spec.md) |
| **Companion character (idle face)** | `CompanionFace`, `Character`, `FaceMotor`, `BoopStreak`, `Mood`, `IdleFace` (view) | [006-companion](../specs/006-companion/spec.md) |
| Settings / configuration | `AppSettings` (~45 tunables), `SettingsEnums` (String-backed `CaseIterable`), `SettingsView`, settings control kit, `SettingsNotchPreview` | — not yet spec'd |
| Menu-bar hiding + HUD / volume suppression | `HUDMonitor`, `HUDEvent`, `HUDDevice`, `VolumeMath`, `MenuBarItemsModel`, `MenuBarItemClass`, `BarItem`, `BarActivation` (AX/synthetic fallback ladder) | — not yet spec'd |
| Media-key interception (event tap) | `MediaKey`, `MediaKeyInterceptor`, `InterceptorCore`, `Debounce` (ObjC) | — not yet spec'd |
| Brightness | `BrightnessController` (private `DisplayServices` via `dlopen`, capability-gated) | — not yet spec'd |
| Camera / mic activity | `AVActivityMonitor`, `CamView`, `CameraPreview` (`AVCaptureVideoPreviewLayer`) | — not yet spec'd |
| Onboarding / permissions | `OnboardingPermission` (accessibility / calendar / camera / reminders / screenRecording), onboarding flow + demo components | — not yet spec'd |
| Pomodoro / focus | `PomodoroModel` (surfaces as the minimal glow line / Today live activity) | — not yet spec'd |
| Shortcuts (Do module) | `ShortcutsModel`, `ShortcutRunResult`, `DoView`, `ShortcutCapsule` | — not yet spec'd |
| Power / battery | `PowerMonitor` (IOKit.ps), `BatteryLevel`, `ChargeEvent`, charge pill | — not yet spec'd |
| Hotkeys | Carbon `EventHotKey` global toggle (wired in `main.swift`) | — not yet spec'd |
| Today / calendar | `TodayModel` (EventKit), `CalendarInfo`, `TodayEvent`, reminders + filters, `TodayView` | — not yet spec'd |
| Weather precipitation effects | `PrecipitationCanvas` (rain / snow / thunder), `WeatherAnimationLevel`, `ExpandedWeatherBackdrop` | — (covered by 004) |
| App bootstrap | `AppDelegate`, `main.swift`, `AppVersion` / What's-New, `Info.plist` embed | — not yet spec'd |
| Shelf (file drop) | `ShelfItem` / `ShelfView`, `NotchDropDelegate` | — (surface of 002) |

## 3. God Nodes

The most-connected abstractions in the codebase graph (1814 nodes / 3799 edges). If you
change one of these, expect ripples — they are the seams the whole app hangs off.

- **`IslandState`** (63 edges) — the central `@MainActor ObservableObject`. Owns `phase`,
  `tab`, every long-lived model (media, clipboard, pomodoro, today, weather, menuBar, hud,
  brightness, power, lyrics, audio, av), the resting-phase derivation, the settle lock, and
  every open / close / collapse / tab method. The state machine of Principle X lives here.
- **`AppSettings`** (56 edges) — the single source of truth (Principle V): ~45
  UserDefaults-backed tunables + `String`-backed `CaseIterable` enums. Every knob in the app
  reads from here; nothing hard-codes tunable behavior.
- **`MediaBridge`** (49 edges) — the one published now-playing surface for the UI. Owns
  source selection (MediaRemote stream vs AppleScript), the scrubber ticker + timing guard,
  transport / seek, artwork fetch, and the ambient-glow tint.
- **`ClipboardHistory`** (43 edges) — the poll-based capture engine + SwiftData store +
  projection for the Clips tab; enforces the concealed-type privacy guard.
- **`TodayModel`** (39 edges) — EventKit calendar + reminders model behind the Today tab and
  the media-dashboard calendar column.
- **`HUDMonitor`** (34 edges) — CoreAudio volume read/write/mute + capability-gated
  brightness; drives the under-notch HUD pill and (with the media-key path) the OSD
  suppression story.
- **`WeatherModel`** (30 edges) — location resolution (CoreLocation / manual geocode) +
  Open-Meteo fetch + the condition mapping that feeds both the tile and the backdrop.

(`View`, `Foundation`, `SwiftUI` also top the edge count but are framework/base types, not
Perch abstractions.)

## 4. Key Data Flows

- **Now-playing pipeline:** `/usr/bin/perl` runs the vendored **MediaRemote adapter** (its
  `com.apple.perl` bundle id passes mediaremoted's entitlement check post-15.4) → JSON diff
  lines on stdout → **`MediaRemoteStream`** (line-buffer, parse, merge, `Snapshot`) →
  **`MediaBridge`** (timing guard + 1 Hz ticker, transport, tint) → **`IslandState`** →
  compact wings + expanded `MediaDashboard`. Falls back to AppleScript polling when the
  adapter probe exits non-zero (Principle VII).
- **Audio-reactive pipeline:** ScreenCaptureKit `SCStream` (system output, own audio
  excluded) → **`AudioLevelMonitor`** (off-main, per-session weak forwarder) → **`AudioDSP`
  / `AudioFFT` / `Envelope`** (RMS + 8 log-spaced FFT bands, attack/decay smoothing, per-band
  AGC) → publishes `level` / `bands` / `hasLiveAudio` → **EQ bars + `HullGlow` + idle-face
  sway**. Gated to `audioReactiveEnabled && media.isPlaying` (400 ms debounce); falls back to
  the deterministic `sin` sim when capture is off/denied.
- **Island state machine:** signals (transient HUD/brightness pill, charge event, playing
  media, active focus session) feed `IslandState.resting(...)`, which derives the resting
  phase by priority — pill/charge/media → **compact**, else focus → **minimal**, else
  **idle**. Hover-dwell / click / swipe / hotkey / file-drop drive **expanded**. Every
  transition commits through one `commitPhase` → one `Motion.phase(from:to:)` spring; a
  settle lock holds interrupting intents so rapid open/close never smears content.
- **Volume-HUD suppression:** a HID media key (volume up/down/mute) is decoded by the pure
  **`MediaKey`** → **`VolumeMath`** computes the resulting level → **`MediaKeyInterceptor`**
  swallows the event via a `cghidEventTap` (so the native macOS OSD never shows) → **
  `HUDMonitor`** reads/writes the CoreAudio level and surfaces Perch's own under-notch pill. A
  health watchdog re-enables the native HUD if a swallowed key produced no real change, so
  keys never feel dead (Principle VII).

## 5. Working in This Repo

Perch's go-forward workflow is **Spec Kit**. Every new feature runs the full chain:

```
/speckit-specify  →  /speckit-clarify  →  /speckit-plan  →  /speckit-tasks  →  /speckit-implement
```

- The **constitution** ([`.specify/memory/constitution.md`](../.specify/memory/constitution.md))
  governs all of it. Know these principles by name before you plan: **I. Reimplement, Never
  Copy** · **II. Pure, Testable Cores** · **III. Parametric SwiftUI Over Animation Blobs** ·
  **IV. Injectable Seams for TCC-Gated Services** · **V. Config-First (AppSettings is the
  single source of truth)** · **VI. Motion Discipline** · **VII. Graceful Degradation** ·
  **VIII. Privacy by Default** · **IX. Native-First, Minimal Dependencies** · **X. Explicit
  Island State Machine**. `/speckit-plan` runs a Constitution Check and `/speckit-analyze`
  reports violations at highest severity — unjustified violations block the plan.
- **Explore the codebase with graphify**, not blind grep. The knowledge graph lives at
  [`graphify-out/graph.json`](../graphify-out/graph.json) (report:
  [`graphify-out/GRAPH_REPORT.md`](../graphify-out/GRAPH_REPORT.md)); query it with
  `graphify query "..."` to find the types, communities, and edges behind any subsystem.
- **The git extension** creates a feature branch and an auto-commit per Spec Kit run
  (`speckit-git-feature` / `speckit-git-commit`), so each `/speckit-*` phase lands isolated
  and traceable.
- **Rebuild before you claim done** (Development Workflow gate): UI changes must be built
  into the real `.app` (release build via `scripts/run.sh`) and observed in the running notch
  — pure-logic tests do not prove the visual. Deterministic logic ships with unit tests in
  `Tests/PerchTests`; the suite must stay green before merge.

## 6. Backlog / Next Up

- **Meeting alerts** — the next Spec-Kit-driven feature: proactive calendar / meeting
  notifications surfaced in the island (builds on `TodayModel` / EventKit). Start with
  `/speckit-specify`.
- **Disabled-pending** (designed but parked, not on the active surface): **swipe gestures**
  (`SwipeAccumulator` primitive exists and is tested), **multi-display** (the island rebuilds
  on the preferred built-in notched screen only; it does not follow the pointer to an external
  display), and **Sparkle auto-update**.
