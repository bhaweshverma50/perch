# Perch Companion Character — Design

_2026-06-26 · branch `feat/companion-character`_

Turn Perch's minimal idle face (two blinking capsule eyes that glance at the cursor) into a
charming desktop companion — without breaking the "invisible until you look" notch aesthetic.

## ⚠️ Direction update (2026-06-29) — roaming pixel pet

Kaomoji text engine is being **dropped** (read flat/fake in practice). Parametric **eyes
kept**. New primary direction: a roaming **pixel-art pet** (Shimeji / Bongo-Cat vibe) in a
**separate transparent click-through overlay window** (`PetPanel`) that walks the menu bar —
NOT confined to the 20pt chin. Trades "invisible until you look" for a living companion
(user's explicit choice). Verified feasible via font + window + sprite spikes.

**Pixel-pet roadmap:** P1 walking skeleton → P2 MVP (one pet, idle/walk/sleep/type,
types-when-you-type, 3-mode toggle, remove kaomoji) → P3 reactions + speech bubbles + roster
→ P4 create-your-own / import / `.perchpet` → P5 adventure mode (drag/throw, full-desktop, multi-display).

**Build status — P1 walking skeleton DONE:** original generated "Bit" eyes-creature
(`assets/sprites/eyes/`, via `tools/genpet.py`); `PetPanel` + `PetController` + `PetSprite`
(crisp `.interpolation(.none)`); pure `PetMotor` (unit-tested); idle+walk along the menu bar
right of the notch; behind the **Roaming pet** setting (default on for beta). Next: sleep/type
wired to real signals, remove kaomoji roster, the 3-mode toggle, reactions + bubbles.

## Verdict

**Build it — as an EYE-DRIVEN personality, not a body.** The wishlist splits cleanly along one
fault line: the visible "chin".

### The fault line: the 20pt chin

- The hardware notch's top strip is **bezel-occluded → physically invisible** (camera housing,
  no pixels). The character can only live in the visible lip BELOW the notch.
- That lip (`IslandMetrics.idleFaceLip`) is **20pt** tall, notch-width wide. Eyes (11pt) +
  `topMargin` (3pt) leave **~6pt of vertical play**.
- The face shows **only in `.idle`** (when `idleFaceEnabled`). Music → `.compact`, focus →
  `.minimal`, HUD/charge → `.compact` all **hide it** the moment those events fire.

Consequence:
- **Expression is free** — anything inside the 11pt eyes (blink, lid-slant, sleepy/sad/angry
  shapes, tint, twitch) fits with zero hull change, exactly like the existing `HappyEyeArc` swap.
- **Body / hands are not** — no vertical room below, nothing visible above. Hands can only be
  tiny peek-and-retract nubs in side margins, or force growing the lip into a visible "tab"
  (an aesthetic regression — gate behind an opt-in setting).

## Rendering: parametric SwiftUI, NOT Lottie

Lottie's earlier "crash" was a **packaging** miss, not a Lottie bug: `scripts/run.sh` copies
only the bare binary, so airbnb's dynamic `Lottie.xcframework` was missing at launch → dyld
crash. Fixable (embed+sign) or sidestepped (`airbnb/lottie-ios` source links statically).

But Lottie is the **wrong tool** for a reactive 2-eye face regardless: it plays pre-baked
timelines and can't cheaply respond per-frame to live inputs (cursor, app state). boring.notch
confirms the call — **its own face is pure SwiftUI** (`MinimalFaceFeatures` = RoundedRectangle
+ Timer; `HelloAnimation` = bezier `Shape`); it uses Lottie ONLY for the music visualizer
(fed from remote LottieFiles URLs, zero bundled assets).

**Rule:** all face rendering stays `Shape`/`Canvas`/`TimelineView`. Lottie only if a future
decorative pre-canned loop wants it — and then `airbnb/lottie-ios` (static), not `lottie-spm`.

## House-style constraints (non-negotiable)

- Every behavior is a **pure function of the TimelineView date** (unit-testable like
  `blinkScale`); design the **static Reduce-Motion frame first**, animation second.
- **No global mouse monitor** — read `NSEvent.mouseLocation` on the existing 30fps tick
  (a monitor previously caused lag). Pet-detection reuses the `SwipeAccumulator` pattern.
- Persistence via **Codable-in-UserDefaults** (`AppSettings` `didSet { save() }` pattern).
  **Never** SwiftData `#Predicate` (silently no-ops in this SPM build).

## Target architecture (Phase 1+)

Refactor `IdleFace` → a `FaceEngine` view rendering a pure-data `Character` (Codable struct:
`eyeShape`, `eyeGap`, `eyeSize`, tint, blink timings, expression map) at a derived `FaceState`.
Current face becomes `Character.perch` so existing tests stay green. Built-ins are static
literals; user customs are the same struct as JSON in UserDefaults. One render path, N
characters.

## Roadmap

- **Phase 0 — instant wins (APPROVED, building now):** closer eyes + gap slider · expression
  set · idle mood-drift (alert→relaxed→dozing→sleeping+zzz) · hover-back-and-forth to pet.
  All inside today's 20pt chin, no architecture change.
- **Phase 1 — DONE: unified `Character` engine + roster + colors.** One Codable `Character`
  (in `Character.swift`) with two render engines behind `engine`:
  - `.parametric` — drawn eye Shapes, now with `eyeShape` (capsule/round/rect): Perch, Pip, Bolt.
  - `.text` — a kaomoji string per `FaceState` (frame-swap, face+arms as glyphs): Neko, Hugo,
    Flex, Shrug, Bear, Stare. Font-render spike confirmed macOS SF+fallback draws the whole
    kaomoji keyboard with no tofu.
  Shared `FaceState` (idle/happy/sleepy/asleep/boop/pet) resolved by one pure
  `IdleFace.faceState(...)`. Per-character `tint` + `moodTint` + a user "Eye colour" override
  (`IdleFaceColor`). Settings: Character picker + Eye-colour picker; preview tracks both.
  `activeCharacterID` persisted. All pure logic unit-tested (`CharacterTests`).
- **Phase 2 — Tier-1 customization** sliders (color/shape/gap/size) saved as Codable customs.
- **Phase 3 — conservative context reactions** (wire `AVActivityMonitor` — not currently
  observed; privacy gaze, focus-end celebration, charger sparkle) + passive boop-streak bond
  (where irritated/angry live: a reaction to over-poking, never an unmet need).
- **Phase 4 — hands** (gated peek-nubs / opt-in taller lip) + Character Studio + `.perchface` export.

## The Clippy inversion (design philosophy)

The pet is a **contented, low-needs** companion — happiest left alone (neglect → peaceful
sleep, never nagging/death). Communicates **only through eyes + tiny accents** — never text,
popups, or sound. Reacts mostly to **the user touching it**; only rarely to specific
meaningful events; **ignores** high-frequency noise (volume/brightness/most clipboard — the
HUD pills already cover those). One-click off (`idleFaceEnabled`). The precise opposite of why
Clippy failed.

## Kill list (don't build)

- Hunger/energy care-loop with decay — invisible when idle-hidden; recreates Clippy.
- Speech bubbles / tips / any text the pet "says".
- Sound effects (default-off at most).
- Deep screen-content awareness (needs AX/Screen-Recording perms; separate risky project).
- Reactions to high-frequency signals (volume/brightness keys, every copy).
- Sprite-sheet / user-drawn art (blurs at 11pt, breaks determinism, no asset pipeline today).
- Full-body / roaming / desktop-pet stunts (grows the lip into a permanent tab).

---

## Phase 0 — detailed scope (this branch)

Decisions locked with the user: start at Phase 0; eyes **tightened (~56) + a live slider**.

1. **Closer eyes + gap slider.** `eyeGap` default 78 → **56**. New `AppSettings.idleFaceEyeGap`
   (Double, default 56), a `SliderRow` in the Appearance "Mirror" group, and the settings
   notch-preview tracks it live. `IdleFace` reads the setting (observes `AppSettings.shared`).

2. **Expression vocabulary** (pure, eye-internal): `neutral`, `happy` (existing `HappyEyeArc`),
   `sleepy` (heavy half-lid), `asleep` (thin flat line). Each has a static frame for Reduce
   Motion. Structured so `sad`/`suspicious`/`angry` slot in later with no refactor.

3. **Idle mood-drift state machine.** Pure `mood(idleSeconds:)` →
   `alert → relaxed → dozing → asleep`. Driven by idle-dwell measured on the tick (time since
   last cursor movement); **any** cursor movement wakes it. Dozing = half-lids + slow nod;
   asleep = closed line + breathing scale + a drifting `z` accent. Reduce Motion = static
   per-mood frame. Thresholds are tunable constants (demo-friendly defaults).

4. **Hover-back-and-forth to pet.** A pure `PetSweep` accumulator (mirrors `SwipeAccumulator`):
   fed cursor dx on the tick while hovering the chin; N direction-reversals in a window →
   `petting` → happy arcs + gentle wobble (+ wakes from sleep). No global monitor. Reduce
   Motion = static happy arcs on detect.

Frame-state (idle-dwell timestamp, last cursor, pet accumulator) lives in a thin `@State`
class advanced once per tick; all DECISIONS are pure static funcs / value structs, unit-tested
in the `IdleFaceTests` style.

_No separate implementation-plan doc — this section is the plan for a 4-item, single-view phase._
