# Feature Specification: Companion Character

**Feature Branch**: `006-companion`
**Created**: 2026-07-01
**Status**: Documented (as-built, v0.5.0)
**Input**: Brownfield reverse-spec of shipped behavior.

> Brownfield spec — documents the shipped implementation as of v0.5.0, not a proposal.

## Overview

The Companion Character is the little animated face that lives in Perch's idle notch: two
parametric eyes rendered as SwiftUI `Shape`s in the slim visible "chin" below the hardware
notch. The eyes blink, glance toward the pointer, and shift expression with an idle mood-drift
state machine plus direct interaction (hover / boop / pet) and a few conservative context
signals (mic-cam awareness, focus-end relief, clipboard "noticed"). It is deliberately an
EYE-DRIVEN personality — no body, no text, no sound — that stays inside the slim chin
(`IslandMetrics.idleFaceLip` = 28pt) so it never breaks the "invisible until you look" notch
aesthetic. Every motion is a pure function of
the timeline date and degrades to a static frame under Reduce Motion.

The subsystem is split into a pure, unit-tested logic core (`CompanionFace.swift`,
`Character.swift`) and a thin SwiftUI render layer (`Views/IdleFace.swift`). It appears only in
the `.idle` phase when the user's `idleFaceEnabled` setting is on and the notch is a real
hardware notch (not a synthetic pill).

## User Scenarios & Testing *(mandatory)*

### User Story 1 - A calm face that idles, dozes, and sleeps (Priority: P1)

When nothing is happening, the notch shows a pair of eyes that blink, subtly track the cursor,
and gradually get sleepier the longer the machine sits untouched — relaxing, then dozing with
heavy lids and a slow nod, then falling asleep (closed eyes, a slow breathe, and a drifting
"Z z" accent). Any cursor movement wakes it instantly.

**Why this priority**: This is the always-on default state and the core of the feature —
the "contented, low-needs companion" that is happiest left alone (the Clippy inversion). It is
what the user sees the vast majority of the time.

**Independent Test**: Enable "Cool face animation while idle", leave the notch idle, and watch
the eyes progress alert → relaxed → dozing → asleep at the tuned thresholds (~6s / ~20s / ~45s);
move the mouse and confirm the face wakes to alert immediately.

**Acceptance Scenarios**:

1. **Given** the idle face is enabled and the cursor has just moved, **When** a frame ticks,
   **Then** the eyes are `.idle` (open, blinking on a ~3.6s cycle, gently tracking the cursor).
2. **Given** the cursor has sat still for `relaxAfter` (6s) but under `dozeAfter` (20s),
   **When** a frame ticks, **Then** the mood is `.relaxed` and the face still reads `.idle`.
3. **Given** the cursor has sat still past `dozeAfter` (20s), **When** a frame ticks, **Then**
   the face is `.sleepy` (half lids) with a slow nod.
4. **Given** the cursor has sat still past `sleepAfter` (45s), **When** a frame ticks, **Then**
   the face is `.asleep` (thin closed line), breathing, with a drifting "Z z" accent.
5. **Given** the face is asleep, **When** the cursor moves by more than 0.5pt, **Then** idle
   time resets to 0 and the face returns to `.idle` on the next tick.

---

### User Story 2 - Poke and pet the face (direct interaction) (Priority: P1)

The user can hover the chin to make the eyes go happy (`^ ^` arcs), tap it for a surprised
"boop" (wide eyes, raised brows, a "!" pop and a recoil bounce), and sweep the cursor back and
forth across the chin to "pet" it (heart eyes, a floating ♥, and a content wiggle). Petting also
wakes a sleeping face.

**Why this priority**: Direct touch is the primary way the companion is meant to be engaged —
"reacts mostly to the user touching it". These interactions take precedence over idle mood.

**Independent Test**: Hover the chin (eyes arc happy); click it (surprised boop + "!"); sweep
left-right-left-right across it (heart eyes + ♥). Each should override whatever mood the face
was in.

**Acceptance Scenarios**:

1. **Given** the pointer enters the chin's hit area, **When** hovering, **Then** the face is
   `.happy` (upward eye arcs) regardless of mood.
2. **Given** a tap on the chin, **When** it lands, **Then** the face is `.boop` (wide eyes,
   raised brows, a "!" accent) for ~0.45s and the face recoils with a spring bounce.
3. **Given** the pointer sweeps back and forth across the chin with 3+ significant direction
   reversals, **When** the sweep completes, **Then** the face is `.pet` (heart eyes + floating
   ♥ + horizontal wiggle) for ~1.5s.
4. **Given** boop, pet, and hover are simultaneously true, **When** resolving the expression,
   **Then** boop wins, then pet, then hover (strict precedence).

---

### User Story 3 - Over-poking gets a self-limiting irritated reaction (Priority: P2)

If the user spams taps on the face, instead of endless free "surprise" it tips into a brief,
narrowed, red-tinted irritated glare (with a 💢 accent and a fast shake) that self-limits and
then relaxes. Over-poking gets boring, not rewarding.

**Why this priority**: A bond/anti-spam behavior — secondary to the core idle and interaction
stories, but it is the only "negative" expression and defines the companion's boundaries. It is
a reaction to over-poking, never an unmet need.

**Independent Test**: Tap the chin three times within ~0.6s and confirm the face turns
irritated (narrowed eyes, red tint, 💢, shake) for ~1.6s, then returns to normal; tapping slowly
never triggers it.

**Acceptance Scenarios**:

1. **Given** the face receives `need` (3) taps within `window` (0.6s) of each other, **When**
   the streak completes, **Then** the face is `.irritated` for ~1.6s.
2. **Given** taps arrive slower than the window apart, **When** they land, **Then** the streak
   resets and no irritation fires.
3. **Given** the face is irritated, **When** resolving the expression, **Then** irritation
   overrides direct interaction, one-shot beats, and awareness (highest precedence).

---

### User Story 4 - Privacy awareness and gentle context beats (Priority: P2)

When any app is using the microphone or camera, the face shifts to an "aware" watching look
(wide eyes scanning side to side, plus a recording-style dot — red for camera, amber for
mic-only). When a focus (pomodoro) session ends, the face plays a one-shot relief/celebration
beat as it reappears; when something is copied to the clipboard, it plays a quick "noticed"
glance. High-frequency noise (volume/brightness, every copy beyond the beat) is intentionally
ignored.

**Why this priority**: Conservative context reactions add life without recreating Clippy. They
are meaningful but rare, and never nag.

**Independent Test**: Start a mic/cam recording and confirm the scanning "aware" look + colored
dot; end a focus session and confirm a brief celebrate beat; copy text and confirm a brief
"noticed" ✓ glance.

**Acceptance Scenarios**:

1. **Given** the mic or camera is in use and the user is not directly interacting, **When**
   resolving the expression, **Then** the face is `.aware` (scanning) with a pulsing red
   (camera) or amber (mic-only) dot.
2. **Given** a focus session transitions running → stopped, **When** the face reappears in
   `.idle`, **Then** it plays a `.celebrate` beat (happy arcs + ✦) for ~2.0s.
3. **Given** the clipboard item count grows while idle, **When** the change lands, **Then** the
   face plays a `.noticed` beat (glance down + ✓) for ~1.1s.
4. **Given** a one-shot beat and mic/cam awareness both apply, **When** resolving, **Then** the
   active beat (celebrate/noticed) overrides awareness.

---

### User Story 5 - Choose a character, colour, and eye spacing (Priority: P3)

The user picks one of three built-in characters (Perch — soft tall pills; Nova — big round warm
eyes; Bolt — squat blue robot eyes), overrides the eye colour (Character/White/Accent/Blue/
Green/Gold/Pink/Red), and tunes the eye spacing with a slider. A live mini-notch preview in
Settings tracks all three choices.

**Why this priority**: Personalization. Nice-to-have that layers on top of the working face;
the default (Perch, character colour, 56pt gap) is fully functional without touching it.

**Independent Test**: In Settings → Mirror, switch character and confirm the live eyes change
shape/size; change Eye colour and confirm the tint; drag Eye spacing and confirm the gap tracks
live in both the preview and the real notch.

**Acceptance Scenarios**:

1. **Given** the character picker, **When** the user selects Nova, **Then** `activeCharacterID`
   persists and the live face renders big round warm eyes.
2. **Given** a character with a per-mood tint (Nova/Bolt darken when asleep), **When** the face
   is asleep, **Then** the mood tint is used instead of the base tint.
3. **Given** Eye colour is set to a fixed colour (e.g. Blue), **When** rendering, **Then** the
   fixed hex overrides the character's own palette; `.character` keeps each one's palette.
4. **Given** the Eye spacing slider (30–90), **When** dragged, **Then** the gap updates live and
   persists.

---

### Edge Cases

- **Reduce Motion**: all animation freezes to a single static frame — the mood is forced to
  `.alert`, blink is pinned open (1.0), glances/sways/wiggles/shakes are zero, and the timeline
  is paused. Petting is disabled under Reduce Motion (`frame.petting && !Motion.reduceMotion`).
  Implemented by: Sources/Perch/Views/IdleFace.swift:57, :62-63, :79, :89.
- **Clock skew / first frame**: negative or zero idle seconds read as `.alert`, never asleep.
  The motor's first `advance` seeds `lastActive`/`lastCursor` and returns idle=0. Implemented
  by: Sources/Perch/CompanionFace.swift:20-26, :46-51.
- **Synthetic pill (no real notch)**: the face is not constructed; a small static capsule is
  drawn instead. Implemented by: Sources/Perch/Views/IslandRootView.swift:277-283.
- **Face hidden by other phases**: music/HUD/charge → `.compact`, focus → `.minimal`; only when
  none apply is the resting phase `.idle`, and the face is only rendered in the `.idle` case.
  Implemented by: Sources/Perch/IslandState.swift:184-189 (resting-phase priority);
  Sources/Perch/Views/IslandRootView.swift:276-280 (face rendered only in `.idle`).
- **Boop-streak / pet-sweep leakage**: both accumulators reset after firing and on
  gesture-end so leftover progress never leaks into the next gesture. Implemented by:
  Sources/Perch/CompanionFace.swift:83, :110-113, :119-123, :57-59.
- **One-shot beat replay**: `emitFaceEvent` auto-clears to `.none` after ~2.2s so the next time
  the face appears it does not replay a stale beat. Implemented by:
  Sources/Perch/IslandState.swift:222-228.

## Requirements *(mandatory)*

### Functional Requirements

**Idle mood-drift state machine**

- **FR-001**: The system MUST derive a sleepiness `Mood` (`.alert`, `.relaxed`, `.dozing`,
  `.asleep`) purely from how long the cursor has sat still, as a monotonic step function of idle
  seconds. Implemented by: Sources/Perch/CompanionFace.swift:10, :21-26.
- **FR-002**: The system MUST use tunable thresholds of 6s (relax), 20s (doze), and 45s (sleep),
  and MUST treat negative/zero idle time as `.alert`. Implemented by:
  Sources/Perch/CompanionFace.swift:15-17, :22-25.
- **FR-003**: The system MUST measure idle time on the render tick as time since the last
  cursor movement (movement threshold hypot > 0.5pt), resetting to 0 on ANY movement so the
  face wakes instantly. Implemented by: Sources/Perch/CompanionFace.swift:45-62.

**Expression resolution and precedence**

- **FR-004**: The system MUST resolve a base `FaceState` from mood + direct interaction with the
  precedence boop > pet > hover > mood drift (mood maps: asleep→`.asleep`, dozing→`.sleepy`,
  alert/relaxed→`.idle`). Implemented by: Sources/Perch/Character.swift:85-94.
- **FR-005**: The system MUST apply the overall per-frame precedence irritated (tap-spam) >
  direct interaction (boop/pet/happy) > one-shot beat (celebrate/noticed) > mic-cam awareness >
  mood drift. Implemented by: Sources/Perch/Views/IdleFace.swift:64-76.
- **FR-006**: The system MUST render distinct visuals per state — happy/celebrate as upward eye
  arcs (`HappyEyeArc`), pet as heart shapes (`HeartShape`), boop as wide eyes with raised flat
  brows, irritated as narrowed eyes (lid 0.34, :84) with inner-down slanted brows (:143) and a
  red tint (`angryColor`, :87), and default states as the character's eye shape with a lid-scale
  and a shine glint. Implemented by: Sources/Perch/Views/IdleFace.swift:136-168, :81-87, :316-347.

**Blink, lids, glance, and ambient motion (pure math)**

- **FR-007**: The system MUST blink on a ~3.6s period with a ~0.16s closure at the end of each
  period, computed purely from the timeline date and clamped to [0, 1]. Implemented by:
  Sources/Perch/Views/IdleFace.swift:293-304.
- **FR-008**: The system MUST compute lid scale per mood (asleep 0.10, dozing 0.45×blink,
  alert/relaxed max(0.12, blink), boop 1.0), and MUST override lids for aware (wide 1.0) and
  irritated (narrowed 0.34). Implemented by: Sources/Perch/Views/IdleFace.swift:80-86, :268-275.
- **FR-009**: The system MUST make the eyes glance toward the pointer by a clamped offset from
  the notch center (max 3pt), with the vertical axis flipped for view space; it MUST zero the
  cursor-glance for happy/pet/celebrate/irritated/boop and non-awake states, and MUST substitute
  a purpose-built motion for aware (a side-to-side scan, :90) and noticed (a fixed glance-down,
  :91). Implemented by: Sources/Perch/Views/IdleFace.swift:88-95, :306-313.
- **FR-010**: The system MUST add state-specific ambient motion derived purely from the
  timeline date: a slow nod while dozing, a breathe scale while asleep, a horizontal wiggle
  while petting, a fast shake while irritated, and a music sway while playing and awake.
  Implemented by: Sources/Perch/Views/IdleFace.swift:98-106.

**Direct interaction**

- **FR-011**: The system MUST show `.happy` on hover, and on tap MUST show `.boop` for ~0.45s
  with a recoil spring bounce (both suppressed appropriately under Reduce Motion). Implemented
  by: Sources/Perch/Views/IdleFace.swift:124-125, :281-289.
- **FR-012**: The system MUST detect a "pet" gesture as N (3) significant horizontal direction
  reversals (min magnitude 2pt) of the cursor while hovering the chin, keep `petting` true for
  ~1.5s after detection, and ignore sub-threshold jitter and same-direction drags. The detector
  MUST reset after firing and on gesture-end. Implemented by:
  Sources/Perch/CompanionFace.swift:55-61, :88-124.
- **FR-013**: The system MUST detect tap-spam via a boop streak (3 taps within 0.6s) and, when
  it fires, show `.irritated` for ~1.6s; the streak MUST reset after firing and when taps arrive
  slower than the window. Implemented by: Sources/Perch/CompanionFace.swift:65-86;
  Sources/Perch/Views/IdleFace.swift:281-283.
- **FR-014**: The system MUST read the cursor via `NSEvent.mouseLocation` on the existing 30fps
  tick rather than installing a global mouse monitor. Implemented by:
  Sources/Perch/Views/IdleFace.swift:59-60.

**Context reactions (conservative)**

- **FR-015**: The system MUST show an `.aware` scanning look with a pulsing recording dot (red
  for camera, amber for mic-only) whenever the mic or camera is in use and the user is not
  directly interacting and no beat is active. Implemented by:
  Sources/Perch/Views/IdleFace.swift:71, :200-206; Sources/Perch/AVActivityMonitor.swift:14-19.
- **FR-016**: The system MUST play a one-shot `.celebrate` beat (~2.0s) when a focus session
  ends and a `.noticed` beat (~1.1s) when the clipboard item count grows, driven by transient
  `FaceEvent`s that auto-clear after ~2.2s. Implemented by: Sources/Perch/IslandState.swift:48,
  :222-228; Sources/Perch/IslandObservers.swift:42-54; Sources/Perch/Views/IdleFace.swift:68-69,
  :255-264.
- **FR-017**: The system MUST NOT react to high-frequency signals (volume/brightness keys,
  every copy beyond the single "noticed" beat), and MUST communicate only through eyes + tiny
  accents (no text bubbles, popups, or sound). Implemented by: Sources/Perch/Views/IdleFace.swift
  (accent set limited to ZZZ/♥/!/♪/💢/✓/✦/privacy-dot at :187-217); design intent in
  docs/plans/2026-06-26-companion-character-design.md:100-117.

**Character model, persistence, and appearance**

- **FR-018**: The system MUST model a companion as a pure `Codable` `Character` (id, name,
  eyeShape capsule/round/rect, eyeW, eyeH, optional tint, per-mood moodTint, isBuiltIn) with
  three visually distinct built-ins (Perch, Nova, Bolt). Implemented by:
  Sources/Perch/Character.swift:19-22, :45-80.
- **FR-019**: The system MUST resolve a state's colour as the per-mood tint if present, else the
  base tint, else white; and MUST let the user override the eye colour globally
  (`.character`/`.accent`/fixed hex) via `IdleFaceColor`. Implemented by:
  Sources/Perch/Character.swift:24-43, :57-60; Sources/Perch/Views/IdleFace.swift:243-249.
- **FR-020**: The system MUST persist companion preferences (`idleFaceEnabled`,
  `activeCharacterID`, `idleFaceColor`, `idleFaceEyeGap`) as plain values in UserDefaults via the
  `AppSettings` `didSet { save() }` pattern, resolving the active character by plain-Swift lookup
  (never a SwiftData `#Predicate`), with a fallback to Perch. Implemented by:
  Sources/Perch/AppSettings.swift:66-76, :192-195; Sources/Perch/Character.swift:78-79.
- **FR-021**: The system MUST expose a Settings UI (character picker, eye-colour picker, eye
  spacing slider 30–90) with a live mini-notch preview that tracks character, colour, and gap.
  Implemented by: Sources/Perch/Views/SettingsView.swift:301-328;
  Sources/Perch/Views/Settings/SettingsNotchPreview.swift:219-249.

**Rendering, gating, and accessibility**

- **FR-022**: The system MUST render the face only in the `.idle` phase, only when
  `idleFaceEnabled` is on, and only on a real hardware notch (not a synthetic pill), living in a
  visible chin/lip below the notch; when disabled or synthetic, no face is constructed.
  Implemented by: Sources/Perch/Views/IslandRootView.swift:276-283, :36;
  Sources/Perch/IslandMetrics.swift:122-130.
- **FR-023**: The system MUST render all face graphics as SwiftUI `Shape`/`TimelineView`
  parametric drawing (no Lottie/sprite assets) at 30fps, and MUST pause the timeline (freeze to
  a static frame) under Reduce Motion. Implemented by: Sources/Perch/Views/IdleFace.swift:57,
  :177-183, :316-347.
- **FR-024**: The system MUST mark the face as `accessibilityHidden` (it is decorative), and its
  pure animation/expression math MUST remain SwiftUI-free and deterministic so it can be
  unit-tested. Implemented by: Sources/Perch/Views/IdleFace.swift:129;
  Sources/Perch/CompanionFace.swift:4-6.

### Key Entities

- **Character** (`struct`, Codable/Identifiable/Sendable): pure data for one companion — id,
  name, eye shape (capsule/round/rect), eye width/height, optional base tint and per-mood tint
  map, isBuiltIn. Built-ins: `perch` (soft tall pills), `nova` (round warm), `bolt` (squat blue
  robot). `Sources/Perch/Character.swift:45-80`.
- **FaceState** (`enum`, Codable/CaseIterable/Sendable): the resolved expression for one frame —
  idle, happy, sleepy, asleep, boop, pet (interaction/mood) plus aware, irritated (externally
  driven) and celebrate, noticed (one-shot beats). `Sources/Perch/Character.swift:11-17`.
- **EyeShapeKind** (`enum`): parametric eye silhouette — capsule / round / rect.
  `Sources/Perch/Character.swift:20-22`.
- **IdleFaceColor** (`enum`): user colour override for the eyes —
  character/white/accent/blue/green/gold/pink/red, each with a label and optional hex.
  `Sources/Perch/Character.swift:25-43`.
- **IdleFace.Mood** (`enum`): the idle sleepiness level — alert/relaxed/dozing/asleep, a pure
  step function of idle seconds. `Sources/Perch/CompanionFace.swift:10`.
- **FaceMotor** (`class`, `@State`, NOT ObservableObject): per-frame glue that threads
  idle-dwell and the pet detector across TimelineView ticks; mutated in place so it never
  invalidates the view. Returns a `Frame { idleSeconds, petting }`.
  `Sources/Perch/CompanionFace.swift:29-63`.
- **BoopStreak** (`struct`, pure): counts rapid taps to detect "stop poking me" spam; fires once
  when `need` taps land within `window`, then resets. `Sources/Perch/CompanionFace.swift:68-86`.
- **PetSweep** (`struct`, pure): detects the pet gesture by counting significant horizontal
  direction reversals; fires once, then resets. `Sources/Perch/CompanionFace.swift:92-124`.
- **FaceEvent** (`enum`, Equatable): a transient one-shot beat the idle face plays — none,
  focusEnded, copied; auto-clears after ~2.2s. `Sources/Perch/IslandState.swift:48`.
- **IdleFace** (SwiftUI `View`): the render layer — draws the eyes, brows, shine, and floating
  accents; owns hover/tap/pet detection state and drives the 30fps `TimelineView`.
  `Sources/Perch/Views/IdleFace.swift:18`.
- **AVActivityMonitor** (`class`, ObservableObject): mirrors the system privacy indicators
  (mic/cam in use) into the island; drives the `.aware` state. Mic via a CoreAudio property
  listener; camera via a 2s CMIO property poll. `Sources/Perch/AVActivityMonitor.swift:14-19`.
- **HappyEyeArc / HeartShape** (SwiftUI `Shape`s): the parametric happy arc (`◠`) and heart-eyes
  silhouette. `Sources/Perch/Views/IdleFace.swift:318-347`.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: With the cursor idle, the face reaches `.sleepy` by ~20s and `.asleep` by ~45s,
  and any cursor movement returns it to `.idle` within one 30fps tick (~33ms).
- **SC-002**: Direct interaction always overrides idle mood: hover/boop/pet visibly change the
  expression regardless of how sleepy the face was.
- **SC-003**: Tapping the face 3 times within 0.6s produces a visible irritated glare; tapping
  slowly never does.
- **SC-004**: All pure logic (mood drift, blink, glance offset, pet sweep, boop streak, face-
  state resolution, colour resolution, roster distinctness) is covered by deterministic unit
  tests that pass.
- **SC-005**: With Reduce Motion on, the face renders a single static frame with no timeline
  ticking and no petting.
- **SC-006**: Changing character / eye colour / eye spacing updates the live notch face and the
  Settings preview, and the choices survive an app relaunch.

## Constraints, rationale and landmines

**Why eye-driven, not a body (the visible-chin fault line).** The hardware notch's top strip is
bezel-occluded (camera housing, no pixels), so the companion can only live in the visible lip
BELOW the notch — `IslandMetrics.idleFaceLip`, shipped at 28pt, notch-width wide (the design
doc's original 20pt estimate was grown to 28 in the shipped constant). Eyes (~9–13pt tall per
character) plus a reserved top margin for brows/accents (`bezelGap` = 6pt) leave only a few
points of vertical play. Expression inside the eyes is "free"; a body, hands, or roaming pet
would force the lip into a permanent visible tab (an aesthetic regression), so those are
explicitly out of scope. (Sources/Perch/IslandMetrics.swift:40; Sources/Perch/Views/IdleFace.swift:45,
:50; design rationale in docs/plans/2026-06-26-companion-character-design.md:30-46.)

**Why parametric SwiftUI, not Lottie.** Lottie plays pre-baked timelines and can't cheaply
respond per-frame to live inputs (cursor, app state); a reactive 2-eye face needs per-frame
math. A prior Lottie "crash" was actually a packaging miss (only the bare binary was copied, so
the dynamic `Lottie.xcframework` was missing at launch → dyld crash — a known codebase landmine).
Rule: all face rendering stays `Shape`/`Canvas`/`TimelineView`.
(docs/plans/2026-06-26-companion-character-design.md:48-60.)

**House-style constraints (non-negotiable).**
- Every behavior is a pure function of the TimelineView date, unit-testable like `blinkScale`;
  the static Reduce-Motion frame is designed first, animation second.
- No global mouse monitor — the cursor is read via `NSEvent.mouseLocation` on the existing 30fps
  tick (a global monitor previously caused lag). `FaceMotor` is a plain `@State` class, NOT an
  ObservableObject, so it never invalidates the view (the TimelineView already redraws each
  tick). (Sources/Perch/CompanionFace.swift:29-32; docs/plans/2026-06-26-companion-character-design.md:63-70.)
- Persistence is Codable-in-UserDefaults via `AppSettings didSet { save() }`. NEVER SwiftData
  `#Predicate` — it silently no-ops in this SPM build (a documented codebase landmine); character
  lookup is a plain-Swift `first { $0.id == id }`. (Sources/Perch/Character.swift:78-79.)

**The Clippy inversion (design philosophy).** The companion is a contented, low-needs pet:
happiest left alone (neglect → peaceful sleep, never nagging or "death"), communicating only
through eyes + tiny accents (never text, popups, or sound), reacting mostly to being touched and
only rarely to specific meaningful events, and ignoring high-frequency noise (volume/brightness/
most clipboard — the HUD pills already cover those). One-click off via `idleFaceEnabled`. The
irritated state is a reaction to over-poking, never an unmet need.
(docs/plans/2026-06-26-companion-character-design.md:100-117.)

**Distinctness constraint.** Built-in characters must be visually distinct via eye SHAPE + SIZE
+ colour, not shape alone (a capsule and a circle both read as a dot on a small box — that's why
"Perch" and "Pip" once looked identical). Enforced by a unit test asserting unique
`shape-WxH` tuples across the roster. (Sources/Perch/Character.swift:4-8;
Tests/PerchTests/CharacterTests.swift:40-46.)

**Platform gotchas / permissions.**
- The `.aware` state depends on `AVActivityMonitor`, which reads system device-in-use state
  (this is the honest, sustainable form of "call awareness" on macOS — CallKit doesn't exist and
  caller identity needs fragile private APIs). Mic is event-driven via a CoreAudio property
  listener on the default input device; camera is a cheap 2s CMIO property poll (CMIO has no
  reliable system-wide listener). It reports device-in-use, not per-app, and needs no special
  entitlement to observe. (Sources/Perch/AVActivityMonitor.swift:1-51.)
- The face is `accessibilityHidden` (decorative), so it is invisible to VoiceOver by design.
- The face never renders on synthetic pills (non-notch Macs); the idle chin only exists on real
  hardware notches. (Sources/Perch/IslandMetrics.swift:122-130.)

## Test coverage

The pure cores are unit-tested in the house deterministic style (no SwiftUI, seeded times):

- **`Tests/PerchTests/CompanionTests.swift`** — `mood(idleSeconds:)` (alert/relaxed/dozing/
  asleep thresholds, negative-idle guard, monotonicity), `PetSweep` (alternating sweeps fire,
  same-direction ignored, sub-threshold jitter ignored, reset-after-fire, reset clears
  progress), `BoopStreak` (fast taps fire, slow taps reset, reset after firing).
- **`Tests/PerchTests/CharacterTests.swift`** — `faceState` precedence (boop > pet > hover >
  mood; mood mapping), colour resolution (mood override wins, nil when untinted), roster lookup
  + distinct-shapes invariant.
- **`Tests/PerchTests/IdleFaceTests.swift`** — `blinkScale` (open most of cycle, dips mid-blink,
  periodic, bounded [0,1]) and `eyeOffset` (far-right pin, center-is-zero, magnitude clamped to
  max, right-and-up direction with flipped y).

The SwiftUI render layer (`IdleFace` view body, accents, per-eye drawing) is not unit-tested; it
is exercised visually and gated behind the tested pure functions it renders.

## Known gaps / future

- **Roaming pixel-pet (`PetPanel`/`PetController`/`PetMotor`/`PetSprite`) is NOT in the shipped
  v0.5.0 source tree.** The design doc describes a "2026-06-29 direction update" toward a roaming
  Shimeji/Bongo-Cat-style pet in a separate transparent click-through overlay window (P1 "walking
  skeleton DONE" per the doc), but no such files exist under `Sources/Perch/`. This is a design/
  spike direction, not shipped behavior. (docs/plans/2026-06-26-companion-character-design.md:8-24.)
- **The `.text` / kaomoji engine is NOT in the shipped `Character` struct.** The Phase-1 doc
  describes a two-engine model (`.parametric` + `.text` kaomoji roster: Neko, Hugo, Flex, Shrug,
  Bear, Stare), but the shipped `Character` has no `engine` field and only parametric eyes; the
  doc itself notes the kaomoji engine "is being dropped (read flat/fake in practice)". Only the
  three parametric built-ins (Perch, Nova, Bolt) ship. (Sources/Perch/Character.swift:45-80;
  docs/plans/2026-06-26-companion-character-design.md:12-14, :84-93.)
- **User-custom characters are not yet buildable.** `activeCharacterID` comment notes "user
  customs come later"; Phase-2 tier-1 customization sliders (colour/shape/gap/size saved as
  Codable customs) and Phase-4 Character Studio / `.perchface` export are future.
  (Sources/Perch/AppSettings.swift:71; docs/plans/2026-06-26-companion-character-design.md:94, :98.)
- **Idle thresholds are global constants, not per-character.** A code TODO ("ponytail: plain
  constants; promote to a per-character field in Phase 1") flags moving `relaxAfter`/`dozeAfter`/
  `sleepAfter` onto `Character`. (Sources/Perch/CompanionFace.swift:12-14.)
- **Hands** (gated peek-nubs or an opt-in taller lip) remain a Phase-4 idea and are not built.
  (docs/plans/2026-06-26-companion-character-design.md:98.)
- **The naming "Cool face animation while idle" vs `idleFaceEnabled`** is a cosmetic label
  mismatch, and the doc's "56pt" gap default (Phase-0 note) is now expressed as `idleFaceEyeGap`
  default 56 with a 30–90 slider — worth a glance if the copy is ever revisited.
  (Sources/Perch/Views/SettingsView.swift:304; Sources/Perch/AppSettings.swift:193.)
