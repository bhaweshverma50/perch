# Perch Constitution

Perch is a macOS notch / Dynamic-Island companion app (SwiftUI + AppKit, Swift Package
Manager). It fuses a single borderless panel to the hardware notch and moves it through an
explicit set of states. This constitution encodes the principles Perch has actually
demonstrated across its design docs and source — it is descriptive of how Perch is built,
and prescriptive for how it must keep being built.

## Core Principles

### I. Reimplement, Never Copy (License Discipline)

Perch stays free of viral-license contamination so a future closed or paid option remains
open.

- Perch MUST NOT copy source from GPL-licensed apps (e.g. `boring.notch` (GPLv3), `Ice`,
  `Maccy`). Their **ideas** — API choices, spring values, fallback ladders, technique
  sequencing — are free to study and reimplement; their **`.swift` files are not**.
- Any file that mirrors a known technique from a GPL app MUST cite the *idea* it borrows
  (not copied code) in a comment.
- Third-party code MUST be vendored only under permissive licenses (the vendored
  `mediaremote-adapter` is BSD-3-Clause and is attributed under `vendor/` and in the
  README). MIT/Apache libraries are permissible; their attribution MUST be preserved.

*Rationale:* pasting one GPLv3 file makes all of Perch GPLv3, killing its differentiation
and its distribution freedom for a one-time convenience.

### II. Pure, Testable Cores

Deterministic logic MUST be separated from UI, IO, and side effects, and MUST be unit-tested.

- Decision and math logic (e.g. `MediaKey` decoding, `VolumeMath`, `IslandMetrics`
  geometry, `Waveform`/`AudioDSP`, `PetSweep`/`BoopStreak`/`FaceMotor`/`Companion` mood,
  `LRCParser`) MUST be pure functions or value types over their inputs — no AppKit, no
  clocks, no network reads inside the tested surface.
- Every new deterministic behavior MUST land with tests; the suite (~181 tests / 168+
  reported) MUST stay green. Geometry MUST be provable without touching AppKit — metrics
  take screen values in and return rects out, including negative-origin multi-display cases.
- Live IO (SCStream audio, the MediaRemote stream, event taps) is the **integration
  boundary** and is exempt from unit tests; the pure logic it feeds is NOT exempt.

*Rationale:* the notch UI cannot be exercised in CI, so correctness lives in the pure
cores that the UI merely renders.

### III. Parametric SwiftUI Over Animation Blobs

The companion face and reactive visuals MUST be rendered as parametric, deterministic,
seek-safe SwiftUI — `Shape` / `Canvas` / `TimelineView` — NOT pre-baked animation blobs.

- Every visual behavior MUST be a pure function of the `TimelineView` date (unit-testable
  like `blinkScale` / `mood(idleSeconds:)`); the static Reduce-Motion frame MUST be
  designed first and the animation second.
- Lottie MUST NOT be used for the face or any live-reactive visual. It plays pre-baked
  timelines and cannot respond per-frame to live inputs, and its dynamic framework is a
  packaging landmine that has crashed the bare-binary bundle (dyld). Any future purely
  decorative pre-canned loop MAY use `airbnb/lottie-ios` linked **statically** — never
  `lottie-spm` dynamic.

*Rationale:* a reactive character must respond to cursor and app state every frame and be
seekable for tests; a timeline blob can do neither and drags a fragile dependency in.

### IV. Injectable Seams for TCC-Gated Services

Every permission-gated capability (camera, microphone, screen recording, calendar,
reminders, accessibility) MUST sit behind an injectable / isolated seam so tests never
touch real permissions, and MUST degrade gracefully when denied.

- The pure DSP / decision logic MUST be extractable and tested with synthetic inputs; the
  live capture path (SCStream, CoreAudio/CoreMediaIO `IsRunningSomewhere`, EventKit) MUST
  be a thin adapter on the far side of the seam.
- A capability MUST be gated on its permission and MUST NOT crash or hang when the
  permission is absent — denial flips a capability flag (e.g. `hasLiveAudio = false`), not
  an exception.
- Tests MUST NOT require Accessibility, Screen Recording, Camera, Mic, Calendar, or
  Reminders access to run.

*Rationale:* TCC prompts and denials are the norm on macOS; the app must be testable and
usable regardless of what the user granted.

### V. Config-First (AppSettings Is the Single Source of Truth)

`AppSettings` (UserDefaults-backed, ~45 tunables, `SettingsEnums` as `String`-backed
`CaseIterable`) MUST be the one place behavior is tuned. Magic numbers MUST NOT be
scattered through the code.

- New tunable behavior MUST be added as an `AppSettings` property (persisted via the
  `didSet { save() }` pattern) with a `String`-backed, `CaseIterable`, `Identifiable`
  enum for multi-choice options. Persistence MUST use Codable-in-UserDefaults; SwiftData
  `#Predicate` MUST NOT be relied on (it silently no-ops in this SPM build).
- Observation MUST be **scoped**: views observe the specific model they render and
  `IslandState` subscribes only to phase-relevant edges. Blanket `objectWillChange`
  forwarding that re-renders the whole tree (e.g. off the 1 Hz position tick) MUST NOT be
  introduced.
- Each settings panel MUST carry a live notch preview that tracks the settings it edits.

*Rationale:* one source of truth plus scoped invalidation is exactly why Perch's engine
beats a global-tick competitor on smoothness; blanket invalidation is a measured lag
source.

### VI. Motion Discipline

Motion MUST feel native and MUST NOT reflow content mid-animation.

- There MUST be one spring family with per-transition tuning, expressed as central `Motion`
  / `Theme` constants (open ≈ `spring(0.42, 0.80)`, close ≈ `spring(0.45, 1.0)`
  critically damped — zero bezel overshoot; module morph = width leads, height staggers).
  Phase transitions MUST route through `withAnimation(Motion.*)`; children MUST NOT carry
  loose `.animation(value:)` that fights the phase spring.
- The panel MUST pre-grow once to its largest resting/expanded size so module-to-module
  morphs animate the SwiftUI hull only and never resize the AppKit window (window resizes
  rebuild tracking areas and fire phantom `mouseExited`). Content MUST be laid out at
  destination size and masked by the animating hull — no mid-spring reflow.
- Click-through MUST be honest: a flipped hit-test passes clicks outside the live island
  hull straight through to the menu bar beneath.
- Reduce Motion MUST degrade springs to opacity cross-fades.

*Rationale:* the original "cheap, laggy, squashy" complaint traced directly to a debug
build, one generic spring, and content reflowing inside the springing frame.

### VII. Graceful Degradation

Every capture / IO path MUST have a deterministic fallback and MUST never present a dead or
crashing feature.

- Now-playing MUST fall back from the MediaRemote stream to AppleScript when the entitled
  perl bridge `test` exits non-zero.
- Audio-reactive visuals MUST fall back to the deterministic simulation when capture is
  unavailable or denied.
- OS-specific capabilities MUST be capability-gated (e.g. brightness HUD gated on private
  `DisplayServices`; the media-key event tap MUST run a health watchdog and re-enable the
  native HUD when a swallowed key produced no real change so keys never feel dead).

*Rationale:* private APIs and TCC can vanish under the app at any macOS release; a wired
fallback keeps the feature alive instead of broken.

### VIII. Privacy by Default

Perch MUST minimize what it captures and MUST make active capture visible.

- Clipboard capture MUST check pasteboard types *before* reading data and MUST NOT store
  concealed / transient / auto-generated types (password managers) or user-excluded types.
- Audio-reactive capture MUST use amplitude/spectrum only, MUST set
  `excludesCurrentProcessAudio = true`, and MUST NOT persist or transmit captured audio.
- In-use microphone and camera MUST surface an on-surface privacy dot (amber mic / red
  cam). The companion MUST NOT gain deep screen-content awareness that needs
  Accessibility/Screen-Recording scraping.

*Rationale:* Perch lives permanently in the menu bar with several sensitive permissions;
default-minimal capture and visible in-use signals are the price of that trust.

### IX. Native-First, Minimal Dependencies

Perch MUST stay a lean, native SwiftPM app.

- The stack MUST remain SwiftPM + AppKit/SwiftUI, shipping as a signed `.app` bundle with
  an embedded `Info.plist` (a bare binary is silently denied TCC prompts and killed).
- A dependency MUST be added only when a few lines of native code genuinely cannot do the
  job; new dependencies MUST be permissively licensed (see Principle I) and justified.
- Public API MUST be preferred over private (lock-screen presence is two lines of public
  API with a watchdog); private-API loopholes MUST carry a canary + fallback.

*Rationale:* every dependency is a packaging, licensing, and crash-surface liability; the
notch engine's differentiation is its leanness.

### X. Explicit Island State Machine

The island MUST be an explicit state machine over `idle` / `minimal` / `compact` /
`expanded`, with content-hugging adaptive sizing.

- Phase MUST be committed through a single transition path (`commitPhase`) driving one
  `Motion.phase(from:to:)` spring; there MUST NOT be ad-hoc phase mutation scattered across
  views. `IslandState` owns the models and gates capture (e.g. audio stream runs only when
  enabled AND playing).
- Sizing MUST hug content — each phase takes only the space its module needs; the resting
  panel size covers every resting phase so `idle ↔ compact ↔ sneak` never resize the window
  (per Principle VI).

*Rationale:* the four-state HIG Live-Activity model is Perch's core abstraction (`IslandState`
is a top god node); an implicit or duplicated state machine is where transition bugs breed.

## Platform & Technology Constraints

- **Targets:** macOS 14+ (individual capabilities may raise the floor and MUST capability-gate
  accordingly, e.g. SCStream audio 13+, process tap 14.2+ — rejected here).
- **Build/run:** release builds (`swift build -c release`) for anything user-facing; a debug
  build is not a valid "it's laggy" baseline. Ships non-sandboxed, Developer-ID + notarized +
  Hardened Runtime; Apple-signed private frameworks need no `disable-library-validation`. Mac
  App Store is out of scope.
- **Permissions:** Accessibility and Screen Recording are the held permissions (Screen
  Recording re-prompts monthly on macOS 15+); Full Disk Access is NOT required (notification
  mirroring is dropped — no stable API). Onboarding owns the TCC request UX.
- **Off-main IO:** AppleScript / `osascript`, ScreenCaptureKit capture, and stream parsing MUST
  run off the MainActor; timers MUST set `tolerance`.

## Development Workflow & Quality Gates

- **Test-alongside:** deterministic logic ships with unit tests in the existing
  `Tests/PerchTests` style; the suite MUST stay green before merge.
- **Design docs:** non-trivial features carry a dated design doc under `docs/plans/` (and a
  spike note under `docs/notes/` when feasibility is in question) recording the honest
  decision, the rejected alternatives, and the license posture.
- **YAGNI checkpoints:** speculative features (e.g. OCR-on-clipboard, Shelf, hide-icons trick)
  MUST be gated behind an explicit appetite check before building.
- **Rebuild before review:** UI changes MUST be rebuilt into the real `.app` and observed in
  the running notch before being claimed done — pure-logic tests do not prove the visual.

## Governance

This constitution supersedes ad-hoc practice. Where a design doc, code comment, or habit
conflicts with a principle here, this document wins until amended.

- **Amendments** require a version bump (per the rule below) and a dated note recording what
  changed and why. The dependent Spec Kit templates (`plan-template.md`, `spec-template.md`,
  `tasks-template.md`, `checklist-template.md`) MUST be reviewed for sync when a principle is
  added, removed, or materially redefined.
- **Compliance** is checked during `/speckit-plan` (the plan MUST include a Constitution Check
  and justify any deviation in a Complexity Tracking entry) and during `/speckit-analyze`
  (cross-artifact consistency, with constitution violations reported at highest severity).
  Unjustified violations block the plan.
- **Versioning (semantic):** MAJOR = a backward-incompatible governance change or a
  principle removed/redefined; MINOR = a new principle or a materially expanded section;
  PATCH = clarifications and wording that do not change obligations.

**Version**: 1.0.0 | **Ratified**: 2026-07-01 | **Last Amended**: 2026-07-01
