# Perch Feature-Up Overhaul — Design

> Decided after a verified API-feasibility pass + a source study of boring.notch (GPLv3, 9.6k★),
> TheBoringWorker-HUD, Maccy, and Ice, diffed against Perch's current source. Goal: get
> boring.notch-level polish and the system-UI features the user wants, **without** rebasing
> (Perch keeps its menu-bar mirror, its already-good notch engine, its lean deps, and full
> license freedom). Supersedes nothing in `2026-06-10-perch-overhaul-design.md`; extends it.

## Strategy & key decisions

| Decision | Choice | Why |
|---|---|---|
| Rebase onto boring.notch? | **No — feature-up Perch** | boring.notch has no menu-bar mirror and no clipboard history; its notch/animation engine is equal-or-worse than Perch's (Perch's scoped invalidation beats boring.notch's global 1Hz tick). Rebasing would discard Perch's differentiation and re-implement it from zero. |
| License posture | **Reimplement techniques; never copy GPL code** | boring.notch is **GPLv3**. Copying its `.swift` files (porting OR rebasing) makes Perch GPLv3, killing any future closed/paid option. Ideas, API choices, spring values, and third-party libs (Lottie/Sparkle = MIT/Apache) are free to use; their source is not. **All ports below are clean reimplementations.** |
| Notifications | **Dropped** | No stable macOS path to read/suppress other apps' notifications (verified). boring.notch doesn't do it either. |
| W1 HUD suppression | **Surgical event-tap (B)** | `CGEventTap` at `.cghidEventTap` swallowing volume keys + self-applying — only touches volume keys, survives macOS 26 Tahoe. Beats `killall -STOP OSDUIHelper` (which nukes all OSDs and must be restored on quit). |
| W3 clipboard persistence | **SwiftData** | Maccy's proven multi-type model; cascade delete, on-demand reconstruction, searchable. |

## Phase 1 — Fix the stated complaints (highest value)

### W1 · Volume HUD → notch (suppress native, show own)
**Now:** `HUDMonitor.swift` only *detects* volume/mute via CoreAudio listeners and shows a pill; the native gray OSD still fires alongside it.

**Design:** Add a media-key interceptor and volume-write path to `HUDMonitor` (or a new `MediaKeyInterceptor`).
- `CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: 1 << NX_SYSDEFINED)`. In the callback decode `NSEvent(cgEvent:)` subtype 8 → `NX_KEYTYPE_SOUND_UP/DOWN/MUTE`. **Return `nil`** for the keys we own → the system OSD never fires (suppression is the swallow, and only at HID level — `.cgSessionEventTap` is too late).
- Self-apply: `AudioObjectSetPropertyData` on `kAudioDevicePropertyVolumeScalar` (±1/16 step) / `kAudioDevicePropertyMute`. `HUDMonitor`'s existing listener then publishes the `HUDEvent` pill (existing suppress/dedup logic covers the self-induced change).
- **Tap-health watchdog (mandatory):** tap is silently disabled on `.tapDisabledByTimeout` / `.tapDisabledByUserInput` / secure-input fields / sleep-wake / re-sign. Re-enable in the callback; poll `CGEventTapIsEnabled` ~every 5s and recreate. (Ref: danielraffel "silent-disable race".)
- **Safety fallback:** if the volume level didn't actually change after a swallow (BT device we can't drive, 0%/100% rail), re-enable the native HUD for that event so keys never feel dead.
- Permission: Accessibility (already held for `AXPress`). Verify Perch runs `.accessory` (it does — `main.swift:17`), required for the tap to install.

**Pitfalls:** non-key-driven OSD (auto-brightness, ambient) can't be swallowed; some 3rd-party keyboards send media keys as raw keyDown — handle both subtypes.

### W2 · Fix laggy/buggy menu-bar interaction
**Now:** `MenuBarItems.activate()` is the lag/bug source: a fixed `450ms` `Task.sleep` before synthetic clicks, a `20 × 100ms` poll (up to 2s) for the chevron dance, clicks posted at `.cghidEventTap` with a `nil` source and **no PID tag** (routed blind by cursor position → wrong app eats the click = the "buggy"), and no verification/retry.

**Design (adopt Ice's `MenuBarItemManager` patterns, reimplemented):**
- Replace fixed sleeps with **event-tap verification**: post the synthetic event, set up a `.listenOnly` tap at the destination, wait for the same event to pass (compare integer fields) with a **50ms timeout**; return on confirmation, else throw → retry.
- **Tag the event:** `CGEventSource(stateID: .hidSystemState)`, set `.eventTargetUnixProcessID` = owner PID and `.mouseEventWindowUnderMousePointer` / `.windowID` = the item's window. Post via **`.cgSessionEventTap`** (PID-routed, respects focus) not `.cghidEventTap`.
- Hide the cursor around synthetic clicks (`NSCursor`/CGWarp save+restore with `defer`).
- Replace the `20×100ms` loop with a **bounded `Task(timeout:)`** polling at 10ms that returns the instant the frame appears.
- **Retry (≤3–5) with wake-up:** on failure post a dummy click to wake the target app, then retry. Keep the AX-press-first path (it's good); only the synthetic fallback changes.
- Extract this into a testable `BarActivation` type (two methods: `axPress`, `syntheticClick`, returning an outcome) so it's unit-testable and decoupled from UI callbacks.

**Pitfalls:** island-collapse duration isn't a constant (depends on `Motion` spring) — wait for frame-change, not a fixed time; stale `windowID` if an app crashes mid-flight (retry+wake detects); avoid nested-tap deadlock by keeping verification taps `.listenOnly`.

### W3 · Clipboard: images/screenshots + clean UI (SwiftData)
**Now:** `ClipboardHistory.swift` is text-only, messy; has a concealed-type guard (`shouldRecord`) and a `ignoreNextChange` bug per the prior design doc.

**Design (Maccy's model, reimplemented):**
- SwiftData `@Model HistoryItem { contents: [HistoryItemContent] }` with `@Relationship(deleteRule: .cascade)`; `HistoryItemContent { type: String, value: Data? }`. On copy, iterate `NSPasteboard.pasteboardItems`, store every useful rep (`.string/.rtf/.html/.png/.tiff/.heic/.jpeg/.fileURL`).
- **Keep + extend the concealed-type guard** (`.concealed/.transient/.autoGenerated` + user list) — check types *before* reading data so passwords are never stored. Fix the `ignoreNextChange` bug (don't eat the user's next real copy).
- Thumbnails: an **actor `ThumbnailService`** with a `[key: NSImage]` cache + `pendingRequests: [key: Task]` dedup, wrapping `QLThumbnailGenerator` in a `CheckedContinuation`. Key = `path_WxH`.
- Optional **Vision OCR** (`VNRecognizeTextRequest`, `.fast`) on image items → fills a searchable `title`. (YAGNI flag — include only if search-by-screenshot-text is wanted.)
- New notch clipboard view: grid/list with text previews + image thumbnails, search, pin/delete, restore-on-click (`writeObjects` for fileURLs, `setData` for images/text).
- Migration: existing text history can be dropped or migrated; capacity/retention from `AppSettings`.

## Phase 2 — Polish to boring.notch level

### W4 · Animation/UX verification (low — mostly already done)
Study verdict: `perch-already-better`. `Theme.swift` already has the right springs (open 0.42/0.80, close 0.45/1.0); `IslandRootView` already masks content with `.transaction { $0.animation = nil }` (no reflow); scoped invalidation is superior. **Tasks:** confirm all phase transitions route through `withAnimation(Motion.*)` (no loose `.animation(value:)` on children); confirm `CompactNowPlaying`/`ExpandedContent` don't self-animate on state change; verify `Motion.closeSettle` matches the close-spring settle time (bump damping to ~1.05 if any overshoot observed).

### W5 · Lottie + reusable UI kit (low-med)
- Add **Lottie** via SPM (`airbnb/lottie-spm`, Apache-2.0) for richer transitions / empty states / a Perch "face". Lottie JSON assets are ours.
- Build a small Perch UI kit (clean reimplementations): `HoverButton`, `EmptyState`, `ProgressIndicator` — used across clipboard, settings, onboarding.

### W6 · Onboarding + WhatsNew (med)
- First-run flow that **explains and requests the stacked TCC prompts** (Accessibility, Screen Recording — and Input Monitoring if surfaced). High value: Perch now needs several permissions; a guided flow lifts grant rate. macOS 15+ re-prompts Screen Recording monthly — surface that expectation.
- WhatsNew sheet on version bump. Both reimplemented.

## Phase 3 — New / optional (YAGNI checkpoints)

### W7 · Shelf (drag-drop file tray) — med-high
Reimplement boring.notch's Shelf concept: a drop zone in the notch holding files/images with QuickLook thumbnails (reuse the W3 `ThumbnailService`), drag-out, quick-share, temporary persistence. **Confirm appetite before building.**

### W8 · Hide menu-bar icons (wide-separator) — low-med
Your own wide `NSStatusItem` (length ~10000) shoves originals off-edge / under the notch; pairs with the existing mirror so hidden icons live in the notch. Public API, no new permission. Note: dies on the macOS 27 beta (separator trick); pairs with macOS 26 native hiding. Build after W2 so forwarding is solid.

### W9 · Modularity (opportunistic, not a standalone phase) — med
As code is touched: `PillCoordinator` (dedup + prioritize volume/charge/privacy pills — one pill onscreen, owns the dismiss timer); `MediaControllerProtocol` + concrete `AppleScriptController`/`MediaRemoteController` factory (extensibility + testability, preserve the existing fallback chain); split `IslandState` → `IslandState` (phase logic) + `IslandCoordinator` (collapse/dwell/linger timers, transient events). Add unit tests for each.

## Deferred
- **Brightness HUD** — needs private `DisplayServices` and, ideally, a privileged **XPC helper** (boring.notch uses `BoringNotchXPCHelper` exactly for root brightness/keyboard-light via `DisplayServices`/IOKit). Revisit once W1 proves the key-intercept pattern; built-in display only, pass external-display keys through.
- **Notifications** — dropped (no stable API).
- **AirPods card / Now Playing widget / menu-bar clock** — not suppressible; out.

## Cross-cutting

- **License discipline:** every "port" is a clean reimplementation from Perch's own code + public APIs + MIT/Apache libs. Do **not** paste boring.notch / Maccy (Maccy is also MIT — usable, but reimplement to keep one style) / GPL source. Keep a note in any file that mirrors a known technique citing the *idea*, not copied code.
- **Permissions/TCC:** Accessibility (have), Screen Recording (have, monthly re-prompt on 15+), no Full Disk Access needed (notifications dropped). Onboarding (W6) owns the request UX.
- **macOS 26 Tahoe testing:** the menu-bar/Control-Center redesign is the live risk. Test W2 + the mirror with "Displays have separate Spaces" ON and OFF and across monitor hotplug; Perch already ships a signed `.app` bundle (required for the Screen Recording TCC list on 26.1+).
- **Distribution:** non-sandboxed, Developer-ID + notarized + Hardened Runtime; Apple-signed private frameworks (MediaRemote, and later DisplayServices/OSD) need **no** `disable-library-validation`. Mac App Store remains out.

## Testing strategy
- Unit: `BarActivation` (AX/synthetic fallback + outcomes), clipboard concealed-type guard + multi-rep store, `PillCoordinator` priority, `IslandState`/coordinator phase logic, existing geometry tests kept.
- Manual/integration: W1 across built-in + Bluetooth/USB audio + 0%/100% rails + sleep-wake (tap re-enable); W2 across slow machine / many windows / under-notch items; clipboard with screenshots, large images, fileURLs, password managers.

## Sequencing
Phase 1 (W1 → W2 → W3) first, then Phase 2 (W4 → W5 → W6), then Phase 3 (W8 → W7 → W9) with YAGNI checks. W9 done opportunistically throughout. Brightness HUD after W1 lands.
