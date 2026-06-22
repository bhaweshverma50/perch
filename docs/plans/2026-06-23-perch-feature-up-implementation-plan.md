# Perch Feature-Up Overhaul — Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Polish Perch to boring.notch quality and add the system-UI features the user wants — suppress the native volume HUD and show it in the notch, make menu-bar-item interaction instant and correct, give the clipboard image/screenshot support with a clean UI — then layer on animation/onboarding polish and optional features, all by reimplementing techniques (never copying GPL source).

**Architecture:** Keep Perch's existing structure (bare SPM executable, AppKit + SwiftUI, `IslandState` central observable, scoped invalidation). Each workstream lands in existing files or adds small new ones. Pure logic is TDD'd in `Tests/PerchTests`; OS-integration glue (event taps, AX, CoreAudio writes, views) is implemented then manually verified against a checklist. Notifications dropped; brightness HUD deferred.

**Tech Stack:** Swift 5.9, macOS 14+, AppKit + SwiftUI, Combine, CoreAudio, ScreenCaptureKit, Accessibility (AXUIElement), CGEvent/CGEventTap, SwiftData (clipboard), Lottie (SPM, Phase 2). Build: `swift build`. Test: `swift test`. Run real app: `scripts/run.sh`.

---

## Conventions (read once)

- **Build:** `swift build` (debug, fast). **Full app:** `bash scripts/run.sh` (release `.app` bundle — needed to exercise TCC/event-tap/ScreenCaptureKit, which require a signed bundle).
- **Test:** `swift test`. Single: `swift test --filter PerchTests/<TestClass>/<testMethod>`.
- **Test style:** match existing `Tests/PerchTests/PerchTests.swift` — XCTest over **pure, `nonisolated static`** functions (see `MenuBarItemClassifier.classify`, `ClipboardHistory.shouldRecord`, `IslandState.resting`). Don't try to unit-test event taps / AX / live CoreAudio — those get a manual checklist.
- **TDD loop per logic unit:** write failing test → run, confirm fail → minimal impl → run, confirm pass → commit.
- **Commits:** frequent, one per task. Conventional prefixes (`feat:`/`fix:`/`refactor:`/`test:`). End every commit body with the `Co-Authored-By` trailer.
- **Branch:** there are 27 staged-but-uncommitted files from the prior overhaul on `main`. **Before executing: commit or stash that pile, then create a branch** (e.g. `git switch -c feat/feature-up-overhaul`). Do not sweep unrelated files into task commits — `git add` explicit paths only.
- **License discipline:** every technique below is a clean reimplementation. Do NOT paste boring.notch (GPLv3) or Maccy source. Where a file mirrors a known approach, cite the *idea* in a comment, not copied code.

---

# PHASE 1 — Fix the stated complaints

## W1 · Volume HUD → notch (suppress native, show own)

Extend `HUDMonitor` from detect-only to **intercept + suppress + self-apply**. Approach B: swallow volume keys at `.cghidEventTap`, set volume via CoreAudio, let the existing pill render.

### Task W1.1: Pure media-key decoder

**Files:**
- Create: `Sources/Perch/MediaKey.swift`
- Test: `Tests/PerchTests/MediaKeyTests.swift`

**Step 1 — failing test:**
```swift
import XCTest
@testable import Perch

final class MediaKeyTests: XCTestCase {
    func testDecodeSoundKeys() {
        // data1 layout for NX_SYSDEFINED subtype 8: (keyCode << 16) | (keyState << 8) | repeat
        XCTAssertEqual(MediaKey.decode(data1: (0 << 16) | (0x0A << 8)), .soundUp)    // NX_KEYTYPE_SOUND_UP=0, keyDown
        XCTAssertEqual(MediaKey.decode(data1: (1 << 16) | (0x0A << 8)), .soundDown)  // NX_KEYTYPE_SOUND_DOWN=1
        XCTAssertEqual(MediaKey.decode(data1: (7 << 16) | (0x0A << 8)), .mute)       // NX_KEYTYPE_MUTE=7
        XCTAssertNil(MediaKey.decode(data1: (0 << 16) | (0x0B << 8)))                // keyUp (state 0xB) → ignore
        XCTAssertNil(MediaKey.decode(data1: (16 << 16) | (0x0A << 8)))               // unrelated key
    }
}
```

**Step 2 — run, expect fail:** `swift test --filter PerchTests/MediaKeyTests` → FAIL (no type `MediaKey`).

**Step 3 — minimal impl:**
```swift
import Foundation

/// The volume keys Perch owns. Decoded from an NX_SYSDEFINED (type 14) subtype-8 event's
/// data1 field: high word = NX_KEYTYPE_*, next byte = key state (0xA down / 0xB up).
enum MediaKey: Equatable {
    case soundUp, soundDown, mute

    static func decode(data1: Int) -> MediaKey? {
        let keyCode = (data1 & 0xFFFF0000) >> 16
        let keyState = (data1 & 0x0000FF00) >> 8
        guard keyState == 0x0A else { return nil }  // act on key-DOWN only
        switch keyCode {
        case 0:  return .soundUp     // NX_KEYTYPE_SOUND_UP
        case 1:  return .soundDown   // NX_KEYTYPE_SOUND_DOWN
        case 7:  return .mute        // NX_KEYTYPE_MUTE
        default: return nil
        }
    }
}
```

**Step 4 — run, expect pass.** **Step 5 — commit:** `git add Sources/Perch/MediaKey.swift Tests/PerchTests/MediaKeyTests.swift && git commit -m "feat: pure media-key decoder for volume HUD interception"`

### Task W1.2: Pure volume-step math

**Files:** Create `Sources/Perch/VolumeMath.swift`; Test `Tests/PerchTests/VolumeMathTests.swift`

**Step 1 — failing test:** step is 1/16; clamps to [0,1]; rounds to nearest 1/16 so it lands on the same notches the system uses.
```swift
func testStep() {
    XCTAssertEqual(VolumeMath.stepped(0.5, .up),   0.5625, accuracy: 0.0001)  // +1/16
    XCTAssertEqual(VolumeMath.stepped(0.5, .down),  0.4375, accuracy: 0.0001)
    XCTAssertEqual(VolumeMath.stepped(1.0, .up),    1.0)                       // clamp high
    XCTAssertEqual(VolumeMath.stepped(0.0, .down),  0.0)                       // clamp low
}
```
**Step 3 — impl:**
```swift
enum VolumeMath {
    enum Direction { case up, down }
    static let step: Float = 1.0 / 16.0
    static func stepped(_ current: Float, _ dir: Direction) -> Float {
        let delta = dir == .up ? step : -step
        return min(1, max(0, (current + delta)))
    }
}
```
**Steps 4–5:** pass, commit `feat: volume step math (1/16 increments, clamped)`.

### Task W1.3: Volume read/write on HUDMonitor

**Files:** Modify `Sources/Perch/HUDMonitor.swift`.

Add `setVolume(_:)`, `currentVolume() -> Float`, `toggleMute()` using `AudioObjectSetPropertyData`/`GetPropertyData` on the existing `deviceID`/`volumeAddress`/`muteAddress` (already declared, lines 18–35). Reuse the per-channel element-1 fallback already in `attach()`. No public-API test (live device) — verify in W1.6.

```swift
func currentVolume() -> Float {
    guard deviceID != kAudioObjectUnknown else { return 0 }
    var level: Float32 = 0; var size = UInt32(MemoryLayout<Float32>.size)
    AudioObjectGetPropertyData(deviceID, &volumeAddress, 0, nil, &size, &level)
    return level
}

/// Returns true if the device actually accepted the write (drives W1's safety fallback).
@discardableResult
func setVolume(_ level: Float) -> Bool {
    guard deviceID != kAudioObjectUnknown,
          AudioObjectHasProperty(deviceID, &volumeAddress) else { return false }
    var v = Float32(min(1, max(0, level)))
    let err = AudioObjectSetPropertyData(deviceID, &volumeAddress, 0, nil,
                                         UInt32(MemoryLayout<Float32>.size), &v)
    return err == noErr
}

@discardableResult
func toggleMute() -> Bool {
    guard deviceID != kAudioObjectUnknown,
          AudioObjectHasProperty(deviceID, &muteAddress) else { return false }
    var cur: UInt32 = 0; var size = UInt32(MemoryLayout<UInt32>.size)
    AudioObjectGetPropertyData(deviceID, &muteAddress, 0, nil, &size, &cur)
    var next: UInt32 = cur == 0 ? 1 : 0
    return AudioObjectSetPropertyData(deviceID, &muteAddress, 0, nil, size, &next) == noErr
}
```
**Commit:** `feat: HUDMonitor volume read/write/mute`.

### Task W1.4: MediaKeyInterceptor (event tap + watchdog)

**Files:** Create `Sources/Perch/MediaKeyInterceptor.swift`.

A `@MainActor final class` that owns the CGEventTap. Not unit-tested (OS integration); verified in W1.6. Key requirements baked in as comments so the executor doesn't regress them:
- `CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: CGEventMask(1 << NX_SYSDEFINED))`. `NX_SYSDEFINED = 14`.
- Callback: only handle `NSEvent(cgEvent:)?.subtype.rawValue == 8`; `MediaKey.decode(data1:)`; on a match call the owner's handler and **return `nil`** (swallow); else pass through.
- Handler (in HUDMonitor): apply the change (`setVolume(VolumeMath.stepped(currentVolume(), …))` / `toggleMute()`). **Safety fallback:** if `setVolume` returns `false` (device can't be driven), do NOT swallow — return the event unchanged so the native HUD still works.
- **Watchdog:** in the callback handle `.tapDisabledByTimeout`/`.tapDisabledByUserInput` by calling `CGEvent.tapEnable(tap:, enable: true)`. Also a `Timer` (~5s, with tolerance) checking `CGEventTapIsEnabled` and recreating the tap if dead. (Ref: the "silent-disable race" — re-sign/LaunchServices/sleep-wake can leave a non-nil but inert tap.)
- `start()`/`stop()`; on `stop()` invalidate the run-loop source and timer.

**Commit:** `feat: media-key interceptor (cghidEventTap swallow + health watchdog)`.

### Task W1.5: Wire interceptor into HUDMonitor + AppSettings toggle

**Files:** Modify `HUDMonitor.swift` (own a `MediaKeyInterceptor`, start/stop with the monitor, implement the handler), `AppSettings.swift` (add `suppressVolumeHUD` toggle, default `true`), `IslandState.swift` (gate start on the toggle, like `privacyDotsEnabled` at lines 139–143), `Views/SettingsView.swift` (toggle row).

`AppSettings` addition (mirror existing pattern, lines 22–25 + init 48–51):
```swift
@Published var suppressVolumeHUD: Bool { didSet { save(suppressVolumeHUD, "suppressVolumeHUD") } }
// init:
suppressVolumeHUD = defaults.object(forKey: "suppressVolumeHUD") as? Bool ?? true
```
**Commit:** `feat: wire volume-HUD suppression behind a setting (default on)`.

### Task W1.6: Manual verification (real app)

Run `bash scripts/run.sh`. Grant Accessibility if prompted. Verify, and record results in the PR/commit:
- [ ] Volume up/down/mute keys change volume AND the native gray OSD does **not** appear; Perch's pill shows instead.
- [ ] Bluetooth/AirPods output: keys still work (fallback re-enables native HUD if device can't be driven — no dead keys).
- [ ] 0% and 100% rails: no stuck/dead key.
- [ ] Toggle `suppressVolumeHUD` off → native HUD returns.
- [ ] Sleep/wake, then volume key → still suppressed (watchdog re-enabled the tap).
- [ ] Type in a password field (secure input) then resume → keys recover.

**Commit:** `docs: W1 manual-verification results` (if notes added).

---

## W2 · Fix laggy/buggy menu-bar interaction

Rewrite the synthetic-click path in `MenuBarItems.activate()`. Keep the AX-press-first path (it's good). Extract a testable `BarActivation`.

### Task W2.1: Extract BarActivation outcome + fallback logic (pure)

**Files:** Create `Sources/Perch/BarActivation.swift`; Test `Tests/PerchTests/BarActivationTests.swift`.

Model the decision logic as pure so it's testable without the OS: given an item (`isHidden`, has-AX-match) and an attempt result, decide the next action. Test the fallback ladder (AX → visible synthetic → chevron dance) and the retry budget.
```swift
enum BarAction: Equatable { case axPress, syntheticClick, chevronDance, giveUp }

enum BarActivation {
    /// First action for an item, given whether an AX element matched its frame.
    static func firstAction(isHidden: Bool, hasAXMatch: Bool) -> BarAction {
        if hasAXMatch { return .axPress }
        return isHidden ? .chevronDance : .syntheticClick
    }
    /// Next action after a failed attempt within the retry budget.
    static func nextAction(after failed: BarAction, attempt: Int, maxAttempts: Int) -> BarAction {
        guard attempt < maxAttempts else { return .giveUp }
        switch failed {
        case .axPress:        return .syntheticClick   // AX reported success-but-nothing; fall back
        case .syntheticClick: return .syntheticClick   // retry (with wake-up) up to budget
        case .chevronDance:   return .chevronDance
        case .giveUp:         return .giveUp
        }
    }
}
```
Write tests covering: AX-match→axPress; hidden no-match→chevronDance; visible no-match→syntheticClick; budget exhaustion→giveUp. TDD loop, commit `feat: testable BarActivation fallback ladder`.

### Task W2.2: Tagged synthetic click via session tap + verification

**Files:** Modify `Sources/Perch/MenuBarItems.swift` (the `click(at:)` static, lines 309–317, and `activate`, lines 198–247).

Replace blind `.cghidEventTap` posting with Ice's reimplemented pattern (cite idea, not code):
- `CGEventSource(stateID: .hidSystemState)`.
- Set `.eventTargetUnixProcessID` = item owner PID, `.mouseEventWindowUnderMousePointer` and `.windowID` = item window id.
- Post mouse-down/up at `.cgSessionEventTap`.
- **Verify with a `.listenOnly` tap + 50ms timeout** that the event passed (compare integer fields); on timeout, throw → caller retries via `BarActivation.nextAction`.
- Hide cursor (`NSCursor.hide()` + warp save/restore, `defer` restore) around the post.

No unit test (OS); verified in W2.5. **Commit:** `feat: PID/window-tagged session-tap click with receipt verification`.

### Task W2.3: Replace fixed sleeps + 20×100ms poll with bounded waits

**Files:** Modify `MenuBarItems.swift` `activate()` (lines 215–247).
- Delete the `450ms` `Task.sleep` before synthetic clicks; instead, after `collapseIsland?()`, **wait for the hull to actually shrink** (poll `isPointerInside`/frame at 10ms inside a bounded `Task` with ~300ms cap) before clicking.
- Replace the `for _ in 0..<20 { sleep(100ms) }` chevron-reveal loop with a single bounded `Task(timeout: .milliseconds(700))` polling `currentFrame`/`isOnscreen` at 10ms; return the instant the item slides on-screen.
**Commit:** `fix: remove fixed sleeps + 2s poll from menu-bar activation (event-driven waits)`.

### Task W2.4: Retry + wake-up

**Files:** Modify `MenuBarItems.swift` `activate()`.
Wrap activation in a loop driven by `BarActivation.nextAction` (≤3 attempts). On a failed synthetic click, post a no-op "wake" click to the target before retrying. Only set `note = "macOS won't reveal that item right now"` after the budget is exhausted.
**Commit:** `feat: retry-with-wake-up for menu-bar activation`.

### Task W2.5: Manual verification

`bash scripts/run.sh`, grant Accessibility + Screen Recording. Verify:
- [ ] Clicking a **visible** mirrored item opens the right app's menu within ~1 frame (no ~0.5s lag).
- [ ] Clicking a **hidden/under-notch** item reveals + activates it quickly (no 2s wait), opens the **correct** app (no neighbour/wrong-app bug).
- [ ] Cursor does not visibly jump during synthetic clicks.
- [ ] Rapid repeated clicks don't wedge; a busy app recovers via retry.
- [ ] Re-test on macOS 26 Tahoe with "Displays have separate Spaces" ON and OFF, and across an external-monitor hotplug.
**Commit:** `docs: W2 verification results`.

---

## W3 · Clipboard: images/screenshots + clean UI (SwiftData)

Replace text-only `ClipboardHistory` with a multi-rep, image-capable, persistent store, keeping `ClipboardHistory` as an `ObservableObject` facade so `IslandState`'s wiring (`clipboard.$items.map(\.isEmpty)`, line 123) and `copyBack` keep working.

### Task W3.1: SwiftData models

**Files:** Create `Sources/Perch/ClipboardModels.swift`.
```swift
import Foundation
import SwiftData

@Model final class ClipEntry {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var pinned: Bool
    var title: String?                 // text preview OR OCR text (searchable)
    @Relationship(deleteRule: .cascade, inverse: \ClipContent.entry) var contents: [ClipContent]
    init(id: UUID = UUID(), createdAt: Date = .now, pinned: Bool = false, title: String? = nil) {
        self.id = id; self.createdAt = createdAt; self.pinned = pinned; self.title = title
    }
}

@Model final class ClipContent {
    var type: String                   // NSPasteboard.PasteboardType.rawValue
    var value: Data?
    var entry: ClipEntry?
    init(type: String, value: Data?) { self.type = type; self.value = value }
}
```
**Pitfall:** if the `@Model` macro misbehaves in a bare SPM executable, fall back to a file-blob store (`Application Support/Perch/clips/` + a small JSON index) — same API surface. Decide within this task; note which path was taken. **Commit:** `feat: SwiftData clipboard models (multi-rep, cascade)`.

### Task W3.2: Pure multi-rep extraction + extended concealed guard

**Files:** Create `Sources/Perch/ClipboardCapture.swift`; Test `Tests/PerchTests/ClipboardCaptureTests.swift`.
Pure functions (testable without a live pasteboard): which types to keep, the concealed guard (keep existing `excludedTypes`), and image detection.
```swift
enum ClipboardCapture {
    static let storableTypes: Set<String> = [
        "public.utf8-plain-text", "public.rtf", "public.html",
        "public.png", "public.tiff", "public.jpeg", "public.heic", "public.file-url",
    ]
    static let excludedTypes = ClipboardHistory.excludedTypes
    static func shouldRecord(types: Set<String>) -> Bool { excludedTypes.isDisjoint(with: types) }
    static func keep(types: Set<String>) -> Set<String> { types.intersection(storableTypes) }
    static func isImage(types: Set<String>) -> Bool {
        !types.isDisjoint(with: ["public.png","public.tiff","public.jpeg","public.heic"])
    }
}
```
Tests: concealed → don't record; keep() filters to storable; isImage true for png/tiff. TDD loop. **Commit:** `test: clipboard multi-rep capture + concealed guard`.

### Task W3.3: ThumbnailService actor

**Files:** Create `Sources/Perch/ThumbnailService.swift`.
`actor` with `cache: [String: NSImage]` + `pending: [String: Task<NSImage?, Never>]`, wrapping `QLThumbnailGenerator` in a `CheckedContinuation`; key = `"\(path)_\(w)x\(h)"`. Dedup concurrent identical requests. (Reimplemented; idea from boring.notch's Shelf `ThumbnailService`.) No unit test (QL is OS); verify via the view. **Commit:** `feat: actor-isolated QuickLook thumbnail cache`.

### Task W3.4: Rework ClipboardHistory over SwiftData

**Files:** Modify `Sources/Perch/ClipboardHistory.swift`.
- Keep `@MainActor ObservableObject`, keep `@Published private(set) var items` (now `[ClipEntry]`), keep `startPolling/stopPolling/poll/clear`, keep `shouldRecord` delegating to `ClipboardCapture`.
- `poll()`: on changeCount change, if `shouldRecord`, iterate `NSPasteboard.general.pasteboardItems`, build `ClipEntry` + `ClipContent`s for `keep(types:)`, set `title` (text preview or — Task W3.6 — OCR), insert into the `ModelContext`, refresh `items` (newest first, capacity-capped, dedupe by content equality).
- `copyBack(_ entry:)`: `clearContents()`, write each content (`writeObjects` for fileURLs, `setData(_:forType:)` for images/text), then `lastChangeCount = pb.changeCount` (preserve the self-write guard; do NOT reintroduce `ignoreNextChange`).
- Own a `ModelContainer`/`ModelContext` (or inject).
**Commit:** `feat: ClipboardHistory stores images/files via SwiftData (facade preserved)`.

### Task W3.5: Notch clipboard view

**Files:** Modify the Clips view in `Sources/Perch/Views/Modules.swift` / `ExpandedContent.swift` (find the current `.clipboard` tab body).
Grid/list: text items show preview; image/file items show the `ThumbnailService` thumbnail; search field filters on `title`; per-item pin + delete; click restores (`copyBack`). Use the W5 UI kit (`EmptyState`) for the empty case. Verify visually with `scripts/run.sh`. **Commit:** `feat: notch clipboard UI with image thumbnails + search`.

### Task W3.6 (optional, YAGNI): Vision OCR for image search

**Files:** Modify `ClipboardHistory.swift`.
On image capture, async `VNRecognizeTextRequest` (`.fast`) → join `topCandidates(1)` → `entry.title`. Only build if "search screenshots by their text" is wanted. **Commit:** `feat: OCR image clips for search`.

### Task W3.7: Migration + settings

**Files:** `ClipboardHistory.swift`, `AppSettings.swift`.
Old text-only history can be dropped (ephemeral) — no migration needed. Confirm `clipboardEnabled` still gates polling and capacity comes from settings. **Commit:** `chore: clipboard capacity/enable settings + drop legacy text store`.

---

# PHASE 2 — Polish to boring.notch level
> **Expand each task below to bite-sized TDD steps before executing** (after Phase 1 lands; details may shift).

## W4 · Animation/UX verification (low)
- Confirm every phase/tab transition routes through `withAnimation(Motion.*)` in `IslandState` (already true at `setPhase`/`selectTab`); grep Views for stray `.animation(value:)` on hull children and remove.
- Confirm `CompactNowPlaying`/`ExpandedContent` don't self-animate on state change (let the hull spring own motion).
- Verify `Motion.closeSettle` (0.60s) ≥ close-spring settle; if any bezel overshoot observed, bump close `dampingFraction` toward 1.05.
- Acceptance: no reflow/overshoot/jank on open/close/tab-switch; confirm visually.

## W5 · Lottie + reusable UI kit (low-med)
- Add Lottie to `Package.swift`: `.package(url: "https://github.com/airbnb/lottie-spm.git", from: "4.5.0")` + target dep `"Lottie"`. Verify `swift build` resolves.
- Create `Sources/Perch/Views/Kit/` with clean `HoverButton`, `EmptyState`, `ProgressIndicator` (reimplemented).
- Add a `LottieView` wrapper (NSViewRepresentable) and one or two JSON assets (empty-state / loading). Acceptance: kit used in clipboard + settings; `scripts/run.sh` shows Lottie rendering.

## W6 · Onboarding + WhatsNew (med)
- Create `Sources/Perch/Views/Onboarding/` — a first-run flow explaining + requesting Accessibility and Screen Recording (and noting the macOS 15+ monthly Screen-Recording re-prompt). Gate on a `didOnboard` default.
- Create a `WhatsNewView` shown on version bump (compare a stored `lastSeenVersion`).
- Acceptance: fresh-defaults launch shows onboarding; permissions requested in-flow; WhatsNew shows once per version.

---

# PHASE 3 — New / optional (YAGNI checkpoints)
> **Confirm appetite + expand to bite-sized before executing.**

## W7 · Shelf (drag-drop file tray) — med-high
Reimplement boring.notch's Shelf concept: drop zone in the notch holding files/images, QuickLook thumbnails (reuse `ThumbnailService`), drag-out, quick-share, temporary persistence. `IslandTab.shelf` already exists. **Gate: confirm the user wants this before building.**

## W8 · Hide menu-bar icons (wide-separator) — low-med
Add a Perch-owned `NSStatusItem` whose length inflates (~10000) to push originals off-edge / under the notch (pairs with the existing mirror so they live in the notch). Public API, no new permission. Notes: dies on macOS 27 beta; complements macOS 26 native hiding. Build after W2 so forwarding is solid. Add a settings toggle. Acceptance: toggling collapses/reveals the real bar; hidden items remain clickable via the notch mirror.

## W9 · Modularity (opportunistic — not a standalone phase) — med
As files are touched in Phases 1–2:
- `PillCoordinator` — dedup + prioritize volume/charge/privacy pills (one onscreen; owns dismiss timer). Pure priority logic unit-tested. (`IslandState.resting` already encodes priority — fold in.)
- `MediaControllerProtocol` + `AppleScriptController`/`MediaRemoteController` factory — preserve the existing fallback chain in `MediaBridge`/`MediaRemoteStream`.
- Split `IslandState` → phase logic vs `IslandCoordinator` (collapse/dwell/linger timers).
- Add unit tests for each extracted unit.

---

# Deferred (not in this plan)
- **Brightness HUD** — needs private `DisplayServices` + ideally a privileged XPC helper (boring.notch's `BoringNotchXPCHelper` model). Revisit after W1 proves the key-intercept pattern; built-in display only.
- **Notifications** — dropped (no stable API).

# Cross-cutting acceptance
- License: no GPL source copied; technique-citing comments only.
- Permissions: Accessibility + Screen Recording only (no Full Disk Access). W6 owns the request UX.
- macOS 26 Tahoe: W2 + mirror tested with separate-Spaces ON/OFF + monitor hotplug; app ships as a signed `.app` bundle (required for the Screen Recording TCC list on 26.1+).
- All `swift test` green; `bash scripts/run.sh` launches and each workstream's manual checklist passes.
