# Perch Overhaul — Audit Synthesis & Design

> Driven by a 65-finding verified audit (6-dimension review + adversarial verification),
> source-level study of boring.notch (9.6k★), DynamicLake Pro and NotchNook, and an honest
> API-feasibility pass for notifications/calls. Complaint being fixed: "cheap, laggy,
> transitions not smooth, not native, buggy, cluttered, weird."

## Why it feels cheap and laggy — root causes (verified)

1. **Debug build.** `scripts/run.sh` runs `swift build` with no `-c release`. Every spring,
   shape interpolation, and SwiftUI diff runs under `-Onone`. This alone explains a large
   share of "laggy".
2. **The animation spec was never implemented.** The v2 design (§5) specifies a per-transition
   spring family, drawer morphs (width leads, height staggers), content stagger, matched-
   geometry artwork travel, hairline rim stroke. The code uses ONE generic spring
   (`response 0.38, damping 0.82`) for open, close, and module morphs, and plain opacity
   cross-fades for content. Collapse overshoots at the bezel — exactly the behavior that
   produced boring.notch's most-reacted complaint cluster (their fix: critically-damped close).
3. **Content re-lays-out inside the animating hull.** Module bodies are laid out in the
   springing frame, so text/labels reflow during every morph (the "squashy text" look).
   Tab switches stack outgoing+incoming bodies as VStack siblings mid-fade.
4. **Main-thread stalls.** NSAppleScript runs synchronously on the MainActor for transport
   fallback and artwork (every track change); Bar does N sequential ScreenCaptureKit
   captures before showing anything; 1Hz position ticker re-renders the whole island tree
   forever via blanket `objectWillChange` forwarding.
5. **A pile of wedges/bugs**: right-click monitor eats all context menus; no display-
   reconfiguration handling; finished pomodoro wedges the island in minimal forever;
   drag-enter expands with no drag-exit; hover-restore can silently re-light the camera;
   clipboard records password-manager copies; `ignoreNextChange` eats the user's next real copy.

## Decisions (honest, not forced)

| Capability | Verdict | Why |
|---|---|---|
| Notification mirroring | **NO (documented for later)** | Only path is Full Disk Access + private usernoted SQLite DB (poll, schema breaks across macOS releases) or AX scraping that broke on 15.2 and 26. DynamicLake can afford the churn; a POC can't. Revisit as an explicit opt-in experiment. |
| Incoming-call alerts (CallKit-style) | **NO** | CallKit doesn't exist on macOS. Caller-identity ring detection = notification hacks above. Not sustainably buildable. |
| "In a call / recording" awareness | **YES** | Mic/camera in-use via CoreAudio/CoreMediaIO `IsRunningSomewhere` (the privacy-dot signals). Ships as the spec's never-built §6.5 recording dot: orange mic dot / green cam dot on the collapsed surface. |
| Battery & charging | **YES** | `IOPSNotificationCreateRunLoopSource` is public + supported. Charging plug/unplug → transient compact event (icon + %); low-battery warning at 10%. Resurrects dead SystemStats battery code as `PowerMonitor`. |
| AirPods battery | **Later** | IORegistry private keys, flaky per exelban/Stats. Not worth it this round. |

## Declutter

- Rail default shrinks to **Media · Shelf · Clips · Today**. Cam and Do remain fully built but
  default-off, re-enabled in Settings (Cam additionally never auto-restores on hover — privacy).
- Bar stays a right-click/long-press secondary surface (now actually reachable — the
  right-click monitor only fires on the collapsed/compact hull).
- One type scale (11/12/13 + 9 captions), one opacity palette, one chip style (kills the
  Aqua `.bordered` buttons), unified empty states, locale-aware times.
- New **Settings window** (status-item menu → Settings…): module toggles, hover delay,
  clipboard privacy/capacity, launch at login (SMAppService), global hotkey ⌃⌥Space.

## Motion system (the native feel)

Central `Motion` constants, grounded in boring.notch's shipped values + the v2 spec:

- **Open** (idle/compact → expanded): `spring(response 0.42, damping 0.80)` — slight bounce.
- **Close** (expanded → resting): `spring(response 0.45, damping 1.0)` — critically damped,
  zero overshoot at the bezel.
- **Module morph**: width `spring(0.34, 0.84)`, height `spring(0.40, 0.84)` 30ms behind —
  drawer feel; hull only, panel never resizes.
- **Compact in/out**: `spring(0.34, 0.80)` / media-end **3s linger** before collapse.
- **Content choreography**: bodies are laid out at destination size and masked by the
  animating hull (no mid-spring reflow); content fades/slides in after the hull leads
  (rail +0.10s, body +0.04s stagger); tab switches overlap in a ZStack (out 0.12s,
  in +0.08s, 6pt rise). Artwork travels compact↔expanded via `matchedGeometryEffect`.
- **Haptics**: `NSHapticFeedbackManager` alignment on expand/collapse/tab snap.
- **Shape**: continuous-curvature corners (squircle, like the hardware notch), hairline
  inner stroke `white 0.06 @ 0.5pt`, shadow scales with elevation instead of popping.
- **Reduce Motion**: springs degrade to opacity cross-fades.

## Performance plan

- Release build in run.sh (`swift build -c release`).
- All AppleScript → `osascript` subprocess off-main (transport, artwork incl. Music bytes via base64).
- Scoped invalidation: views observe `MediaBridge`/`HUDMonitor` directly; `IslandState`
  subscribes only to phase-relevant edges (isPlaying, hud active, focus active) — the 1Hz
  position tick re-renders only the scrubber.
- Bar: show records instantly with cached icons; capture concurrently (TaskGroup, cap 4);
  bound the image cache; AX probe in parallel.
- Timers get `tolerance`; EQ animates per-frame (cheap math) instead of 11fps steps;
  marquee becomes a TimelineView-driven single-direction loop with end holds that
  survives HUD events.

## Out of scope (this round)

Notification mirroring, AirPods battery, Lottie visualizers, lyrics, multi-display
simultaneous panels (geometry now *recovers* on display change; one island at a time),
brightness-key HUD (needs private DisplayServices), notarized distribution.
