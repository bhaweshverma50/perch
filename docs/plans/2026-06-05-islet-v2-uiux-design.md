# Perch v2 — UI/UX Design Specification

> Research-driven redesign: Dynamic-Island state machine, content-hugging adaptive sizing,
> icon-rail navigation, live collapsed surfaces. Supersedes the v1 fixed 580×230 panel and
> the labeled tab-chip row. The functional plan in `2026-06-05-perch-v2-modules.md` still
> defines WHAT each module does; this doc defines HOW everything looks, sizes, and moves.

**Research basis** (reference captures in /tmp during the session, re-fetchable):
- NotchNook — compact playing state: 26pt art wing left of notch, EQ bars right, marquee
  title *below* the notch line, outward bottom-corner flare; expanded is WIDE AND SHORT
  (~110pt), widgets occupy 76pt "cells", header tabs top-left + gear top-right.
- BoringNotch — single-module dense expanded (~90pt tall): art left, title+transport
  center, EQ right.
- Alcove — `minimal` one-glyph pill barely wider than the notch (incl. on the lock screen).
- Apple HIG Live Activities — three presentations (minimal / compact / expanded); the
  expanded layout must be an ENLARGED VERSION of the compact one (same anchors,
  predictable growth); "present only the most essential content".
- MediaMate — full collapse + transient popups beside the notch on track change.

Sources: Apple HIG Live Activities (developer.apple.com/design/human-interface-guidelines/live-activities),
howtogeek.com "These Apps Turn Your MacBook Notch Into a Dynamic Island", lo.cafe/notchnook,
tryalcove.com, github.com/TheBoredTeam/boring.notch.

---

Coordinate system: all sizes in points (pt). Origin for the island is the horizontal screen center (notch center). Hardware notch = 185w × 32h, occluding. Screen 1512w. "Dead zone" = the central 185pt-wide × 32pt-tall hardware rectangle — NEVER place content there; it is the anchor, not an obstacle.

## 0. Design thesis

Design FROM the black notch outward. Every state is the notch *plus* symmetric or flanking growth. One spring family, one shape, four states. Kill the tab-chip row (it is the least Dynamic-Island thing in v1). Replace with a top-edge **icon rail** flanking the notch + swipe. Adopt NotchNook's **content-hugging, wide-and-short** expanded geometry (never the fixed 580×230 box — that wasted-space panel is the core v1 problem).

## 1. STATE MACHINE

Four states. Names, sizes, triggers.

| State | Panel size (w×h) | Visible shape | Purpose |
|---|---|---|---|
| **idle** | 185×32 (== notch) | invisible, hugs bezel | nothing happening |
| **minimal** | (185 + 2·wing)×32, wing≤40 → max ~265×40 | one glyph or thin wing attached to notch sides | one persistent background activity (focus glow, recording dot, AirDrop progress) |
| **compact** | 360×40 (art-left/EQ-right; + under-notch marquee → 360×58) | wings flank notch, optional 1-line marquee below | now-playing / transient event, glanceable, NO hover required |
| **expanded** | per-module, content-hugging: **W 360–620, H 92–168** (Cam 236) | full island, icon rail on top edge, module body below dead zone | interaction |

### 1.1 Transition graph (triggers)

```
                 hover-enter (pointer in expand-zone ≥ 60ms)
        ┌──────────────────────────────────────────────┐
        │                                               ▼
     [idle] ──media starts / HUD event──► [compact] ──hover──► [expanded]
        ▲          │  ▲                       │  ▲                 │
        │          │  │ media ends            │  │ pointer-leave    │ pointer-leave
        │          │  │ (3s linger→idle)      │  │ +120ms           │ +250ms grace
        │          │  └───────────────────────┘  └──────────────────┘
        │          │
        │     timer running / recording / AirDrop in-flight
        │          ▼
        └──── [minimal] ──(activity ends)──► idle
                   │ ▲
                   └─┘ hover → expanded (jumps straight to owning module)
```

- **idle → minimal**: a background activity registers (focus session running, recording, AirDrop in flight). Event-driven, no pointer.
- **idle → compact**: media starts playing, OR a HUD event fires (volume/brightness). HUD compact auto-dismisses after 1.6s back to prior state.
- **minimal/compact → expanded**: hover-enter with **60ms dwell debounce**; a Shelf drag enters the drop zone (instant, no dwell); hotkey ⌃⌥Space.
- **expanded → compact/minimal/idle**: pointer-leave the hull for **250ms** (grace), collapse to the highest-priority background state still active (§6.6). Drag in progress never collapses.
- **compact → idle**: media ends → 3s linger (track changes re-arm without flicker) → idle.

### 1.2 Stacking on the collapsed surface

- **media wings + HUD pill**: yes — HUD replaces the marquee line for 1.6s; wings persist.
- **focus glow + media wings**: glow yields — focus collapses to a 6pt orange dot on the right wing's far edge.
- **recording dot** always wins the notch's right shoulder (4pt red) — never suppressed.
- Only ONE under-notch line at a time: **HUD > now-playing title > focus countdown**.

## 2. ADAPTIVE EXPANDED SIZING (content-hugging)

All expanded modules share: top **icon rail** on y 0–32 (icons only in the flank columns left/right of the 185pt dead zone) and a **body** starting at y 36. Anything wider than the notch keeps the central 185×32 clear at EVERY animation frame; body content below y 32 may span full width.

Outer padding 14pt horizontal, 12pt bottom. Rail height 32, rail-to-body gap 4.

| Module | Body W × H | Total panel W × H | Layout |
|---|---|---|---|
| **Media** | 332 × 100 | 360 × 136 | Art 72×72 left, 2-line title+artist (marquee on overflow), transport ⏮⏯⏭ 28pt under title, 4-bar EQ far right |
| **Shelf — empty** | 332 × 64 | 360 × 100 | Dashed drop target, tray glyph + "Drop files" |
| **Shelf — N items** | clamp(332…560) × 96 | (360…588) × 132 | H-scroll 64×64 tiles, 12pt gap; width = min(560, 88 + N·76); AirDrop + Trash pads pinned right |
| **Clips** | 360 × 132 | 388 × 168 | 3 visible 40pt rows, SF Mono snippets, scroll; pin/copy on hover |
| **Bar** | clamp(332…560) × 80 | (360…588) × 116 | Two rows of 28×28 chips (8pt gap), width hugs count, then scroll |
| **Today** | 360 × (40 + N·26), N≤4 | 388 × (76…180) | Date header, then event rows: time chip + title + countdown pill; "Start Focus" button |
| **Do** | clamp(340…600) × 96 | (368…628) × 132 | Shortcut capsules 100×40, 3/row, 10pt gap; +52/row to 2 rows then scroll |
| **Cam** | 320 × 200 | 348 × 236 | 16:10 preview, the only tall module |

### 2.1 Module-switch morph rule

1. Width animates first (response 0.34), height follows after a 30ms stagger (response 0.40) — opens "like a drawer".
2. The NSPanel NEVER resizes during the morph (§7.1) — only the black shape's frame animates.
3. Content cross-fade: outgoing 1→0 over 0.12s; incoming 0→1 from +0.08s, sliding up 6pt.
4. Dead zone clamp at every interpolated frame: rail layout `x ∉ [-92.5, 92.5]`.

## 3. NAVIGATION MODEL

**Primary: top-edge icon rail flanking the notch + horizontal swipe.**

### 3.1 The rail
- Lives on the notch row (y 0–32), flank columns `[-W/2+14, -92.5]` and `[92.5, W/2-14]`.
- 20pt SF Symbols, 28×28 targets, 6pt gap. Active = white 1.0 + 3pt under-dot; inactive = white 0.45.
- Visible only in expanded; fades in 0.10s after the hull settles. 6 tabs fit at W=360.

### 3.2 Swipe
- Two-finger horizontal swipe/scroll-X switches modules through rail order (same drawer morph). Velocity > 800pt/s skips to edge.
- Swipe-down on notch = expand to last module; swipe-up on expanded = collapse.

### 3.3 Keyboard
- ⌃⌥Space toggle · ⌃⌥1…6 jump · ⌃⌥←/→ cycle. Gear glyph (16pt, 40%) top-right → settings.

### 3.4 Module classification — not everything is a tab

| Module | Surface class |
|---|---|
| Media | rail #1 (also auto-compact) |
| Shelf | rail #2 (+ drag-to-expand) |
| Clips | rail #3 |
| Today | rail #4 |
| Do | rail #5 |
| Cam | rail #6 |
| **Bar** | **secondary surface: long-press / right-click on the notch** — utility overlay, not a destination |
| **HUD** | event-driven only, never a tab |
| **AirDrop** | contextual drop-pads inside Shelf |
| **Focus** | merged into Today (§4) |

Result: exactly 6 rail tabs, no chip row.

## 4. CUT / MERGE DECISIONS

- **Focus/pomodoro → merged into Today as a "Focus Session" live activity.** A timer is event-driven, not a browsing destination — as a tab it was a near-empty panel. "Start Focus" button lives in Today; a running session shows as the minimal orange under-notch progress line (or 6pt dot when media plays) and a compact 16pt left-wing ring + `MM:SS`. The loved orange glow survives; the dead tab dies.
- **Bar** kept, demoted to long-press secondary surface.
- **Cam** kept, last rail slot.

## 5. ANIMATION SPEC

One spring family:

| Transition | response | damping | Extra |
|---|---|---|---|
| idle → minimal | 0.30 | 0.85 | wing scales from notch shoulder |
| idle/minimal → compact | 0.34 | 0.80 | symmetric outward wing growth |
| compact → expanded | 0.38 | 0.82 | width-leads (§2.1) |
| expanded → collapsed | 0.42 | 0.88 | settles, no overshoot near bezel |
| module morph | 0.34 (W) / 0.40 (H) | 0.84 | 30ms H stagger |
| HUD pill in / out | 0.28 / 0.30 | 0.78 / 0.90 | auto-out at 1.6s |

- **Content stagger** on expanded entry: rail +0.10s; body bottom-up 0.04s each, capped 0.16s total.
- **Marquee**: 30pt/s, 2s lead pause, 1.5s loop pause, 12pt gradient masks; only when overflowing.
- **matchedGeometryEffect anchors**: `media.art` (26×26 wing → 72×72 expanded — the signature DI move), `focus.ring` (wing ring → Today ring), `rail.<module>` (active-dot slide). The hull itself is NOT MGE-driven (§7.3).
- Anchor discipline: left-wing leading edge and right-wing trailing edge are fixed pivots; content grows DOWN and OUTWARD from the notch shoulders. Compact is literally the top slice of expanded (HIG predictable expansion).
- **Shape**: top corners always 0 (fused with bezel) + **outward concave fillet radius 8** where the shape meets the bezel (the NotchNook flare). Bottom radius: idle 10 / minimal 12 / compact 16 / expanded 20 (Cam 22).
- **Shadow**: black 0.35, r18, y8 — in 0.15s on expand, out 0.20s. Hairline inner stroke white 0.06 (0.5pt) to detach from dark wallpapers.

## 6. COLLAPSED LIVE SURFACES

- **6.1 Now-playing wings**: art **26×26** r6, 8pt left of the left shoulder; EQ **24×16** (4 bars 3pt, gap 3, h 4…16, ~12fps) 8pt right of the right shoulder. Marquee line y 34–50, 11/Medium @ 0.90, clamp 280pt, edge gradients.
- **6.2 Focus**: minimal = 2pt orange (#FF8A1E @ 0.9) under-notch progress line w 0→169 + soft 4pt glow; with media → 6pt dot on right wing. Compact-foreground = 16pt ring (3pt stroke) left wing + `MM:SS` 12/Semibold under-notch.
- **6.3 HUD pill**: under-notch y 34–58, **120×22** capsule r11: 12pt symbol + **84×4** track (white 0.95 on white 0.12). Auto-dismiss 1.6s, re-armed per event; slides up 6pt + fades out. No hover needed.
- **6.4 Drop highlight**: drag-enter expands instantly to Shelf; dashed 2pt white 0.25 rounded rect (8pt inset), tray glyph pulse 1.0↔1.06 @ 0.8s; valid-hover glow systemBlue 0.20.
- **6.5 Recording dot**: 4pt #FF3B30 at right shoulder y6, unconditional.
- **6.6 Priority**: under-notch line: HUD > now-playing > focus. Wings: media owns both; focus yields to dot. AirDrop progress = thin blue under-notch line when nothing else.

## 7. SWIFTUI / APPKIT IMPLEMENTATION NOTES

### 7.1 Panel resize discipline (the core mechanic)
Pre-grow the NSPanel ONCE per expand to the per-session max hull (**628×236**), let the black shape animate inside the static transparent panel; post-shrink after collapse settles. **≤2 panel resizes per expand/collapse cycle** — module morphs cause ZERO panel resizes, so the spurious-mouseExited storm can't fire while the pointer is inside.

### 7.2 Click-through honesty
`NSView.hitTest` override returns `nil` outside the current black hull (clicks fall through to menu bar/desktop); hull rect updated on state settle, not per frame. In idle/minimal/compact the big panel margins are dead (`ignoresMouseEvents` on margins via hitTest); the large frame is only live while expanded.

### 7.3 Shape vs matchedGeometry — both, separated
The hull is a custom `Shape: Animatable` (`AnimatablePair(width, AnimatablePair(height, bottomRadius))`) — crisp bezel seam at every frame. MGE only for traveling content (art, ring, rail dot). MGE on the container would double-spring against the shape.

### 7.4 Hit-test constraints
`.contentShape(IslandHull(state))` on the root; dead zone overlays `.allowsHitTesting(false)`; rail icons `.contentShape(Rectangle())` on 28×28.

### 7.5 Spurious mouseExited
Keep the pointer-position guard + 250ms grace; discard exits whose `NSEvent.mouseLocation` is still inside the hull.

## 8. TYPE & SPACING TOKENS

```
space:  xs 4 · sm 8 · md 12 · lg 14 (outer H) · xl 20 · railGap 6
radius: notch 10 · compact 16 · expanded 20 (Cam 22) · tile 6 · chip 11 · topFlare 8
type:   marquee 11/Med · hud 12/Semi · title 14/Semi · body 13/Reg ·
        caption 11/Reg · countdown 12/Semi mono · clip 12/Reg SF Mono · railIcon 20pt
white:  primary .95 · secondary .62 · tertiary .40 · railInactive .45 ·
        surfaceRaised .06 · hairline .06 · dropDash .25
accent: focus #FF8A1E · drop systemBlue · record #FF3B30 · active white 1.0
target: min 28×28 · transport 28pt · EQ bars 3w/3gap/4–16h
cells:  base 76pt · file tile 64×64 · shortcut capsule 100×40 · status chip 28×28
shadow: black .35, r18, y8
```

---

## Impact on the modules plan (`2026-06-05-perch-v2-modules.md`)

1. **Task 0.2 (icon-only chips) is superseded** by the rail (§3) — bigger task, do it as "Task 0.2': island state machine + hull shape + rail" before Phase 1 modules.
2. **Focus tab removal** folds into Task 1.1 (Today) — Today gains the "Start Focus" button and the session live surface.
3. **Task 2.1 (now-playing wings)** is now spec'd exactly (§6.1) — geometry `collapsedRect(wings:)` per state machine sizes.
4. **Bar** moves off the rail: long-press/right-click on the notch opens it (panel still uses the expanded hull).
5. Panel mechanics rewrite (§7.1–7.2) lands together with the state machine task.
