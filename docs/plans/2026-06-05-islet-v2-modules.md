# Perch v2 Modules Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans (or subagent-driven-development in-session) to implement this plan task-by-task.

**Goal:** Grow the Perch POC into a competitive notch companion: calendar peek, AirDrop send, Shortcuts launcher, webcam mirror (Phase 1); collapsed-notch now-playing wings, HUD pills, swipe gestures (Phase 2); MediaRemote + lock-screen research spikes (Phase 3).

**Architecture:** Same shape as today — pure logic structs/models (unit-tested, AppKit-free) + thin SwiftUI module views in the island, wired through `IslandState`. Every feature that talks to a system service gets a model with an injectable seam so tests never touch TCC-gated APIs. Tab row goes icon-only to fit 8 modules.

**Tech Stack:** Swift 5.9 SPM executable, SwiftUI, EventKit, AVFoundation, NSSharingService, `shortcuts` CLI, CoreAudio property listeners, CGEvent/AX (existing). No new dependencies.

**Verification discipline:** every feature is verified LIVE on the real notch (hover → screenshot → read back) before its commit, same as v1.

---

## Phase 0 — Prerequisites

### Task 0.1: Embed Info.plist in the bare binary

EventKit and AVFoundation **abort the process** if the binary has no usage strings. A bare SPM executable has no Info.plist — embed one in the `__TEXT,__info_plist` section.

**Files:**
- Create: `Sources/Perch/Resources/Info.plist` (CFBundleIdentifier `com.perch.poc`, NSCalendarsFullAccessUsageDescription, NSCameraUsageDescription, NSAppleEventsUsageDescription)
- Modify: `Package.swift` — executable target gains:
  ```swift
  linkerSettings: [.unsafeFlags([
      "-Xlinker", "-sectcreate",
      "-Xlinker", "__TEXT",
      "-Xlinker", "__info_plist",
      "-Xlinker", "Sources/Perch/Resources/Info.plist",
  ])]
  ```

**Steps:**
1. Write plist + Package.swift change.
2. `swift build` then verify: `otool -s __TEXT __info_plist .build/debug/Perch | head -3` shows the section; `launchctl plist __TEXT,__info_plist .build/debug/Perch | grep -A1 Camera` echoes the usage string.
3. Run app, confirm island still appears (smoke).
4. Commit: `build: embed Info.plist (usage strings) into the bare executable`.

### Task 0.2: Icon-only tab row

8 modules won't fit with labels (580pt island).

**Files:**
- Modify: `Sources/Perch/Views/ExpandedContent.swift` (`TabChip`)

**Steps:**
1. `TabChip`: icon-only (`labelStyle(.iconOnly)`, 13pt), active chip keeps its title (`Label` full) — matches Dynamic Island affordance; add `.help(tab.title)`.
2. Build, hover, screenshot: all chips visible, active labeled.
3. Commit: `ui: icon-only tab chips, active tab keeps its label`.

---

## Phase 1 — Easy wins

### Task 1.1: Today module (calendar peek)

**Files:**
- Create: `Sources/Perch/TodayModel.swift`
- Modify: `IslandState.swift` (tab case `today`, icon `calendar`; `let today = TodayModel()`)
- Modify: `Views/ExpandedContent.swift` (switch case), `Views/Modules.swift` (`TodayView`)
- Test: `Tests/PerchTests/PerchTests.swift`

**Design:** `TodayModel` wraps `EKEventStore` behind a seam:

```swift
struct TodayEvent: Equatable { let title: String; let start: Date; let end: Date; let isAllDay: Bool }

@MainActor final class TodayModel: ObservableObject {
    @Published private(set) var events: [TodayEvent] = []
    @Published private(set) var accessDenied = false
    // pure + tested:
    static func rows(for events: [TodayEvent], now: Date, limit: Int = 4) -> [TodayEvent]
    static func countdown(to event: TodayEvent, from now: Date) -> String  // "in 25m", "now", "2h left"
}
```

**Steps (TDD):**
1. Failing tests: `rows` sorts by start, drops events already ended, keeps in-progress, caps at limit; `countdown` formats "in 25m" / "now · 40m left" / all-day.
2. Run → RED. Implement pure statics → GREEN.
3. EKEventStore plumbing: `requestFullAccessToEvents`, fetch today's window, map to `TodayEvent`, refresh on tab-appear (same pattern as `MenuBarItemsModel.refresh`).
4. `TodayView`: rows (time column + title), empty state "Nothing left today", denied state with Settings hint.
5. Live verify: open Today tab — first run shows the TCC prompt, grant, events render. Screenshot.
6. Commit: `feat: Today module — calendar peek with countdowns`.

### Task 1.2: AirDrop from shelf

**Files:**
- Modify: `Views/Modules.swift` (`ShelfItem` context menu + `ShelfView` toolbar)

**Steps:**
1. Context-menu item "Send via AirDrop": `NSSharingService(named: .sendViaAirDrop)?.perform(withItems: [url])`. Add "AirDrop All" button to shelf header when `shelf.count > 1`.
2. AirDrop panel must not fight the island's auto-collapse: call `state.cancelCollapse()` before perform, and don't schedule collapse while the AirDrop sheet is up (track `isSharing` flag on IslandState, checked in `scheduleCollapse`).
3. Live verify: drop a file on the notch, right-click → AirDrop, panel appears. Screenshot.
4. Commit: `feat: AirDrop send from the shelf`.

### Task 1.3: Do module (Shortcuts launcher)

**Files:**
- Create: `Sources/Perch/ShortcutsModel.swift`
- Modify: `IslandState.swift` (tab `shortcuts`, icon `bolt.circle`), `ExpandedContent.swift`, `Modules.swift` (`DoView`)
- Test: parsing

**Design:** `Process` running `/usr/bin/shortcuts list` (one name per line) → `@Published var names: [String]`; `run(_ name:)` spawns `shortcuts run <name>` detached, flashes a ✓/✗ per exit code. Parsing (`static func parse(listOutput:) -> [String]` — trims, drops empties) is the tested seam.

**Steps:**
1. Failing test for `parse` (trailing newline, CRLF, empty output) → implement → GREEN.
2. Model: async list on tab-appear (Process off main), run with 10s timeout, `@Published var lastResult: (name: String, ok: Bool)?`.
3. `DoView`: wrapping grid of capsule buttons, running spinner, empty state ("No Shortcuts yet — make one in the Shortcuts app").
4. Live verify: tab lists real shortcuts; run a harmless one; ✓ flash. Screenshot.
5. Commit: `feat: Do module — run Apple Shortcuts from the island`.

### Task 1.4: Cam module (webcam mirror)

**Files:**
- Create: `Sources/Perch/Views/CamView.swift` (incl. `CameraPreview: NSViewRepresentable` wrapping `AVCaptureVideoPreviewLayer`)
- Modify: `IslandState.swift` (tab `cam`, icon `web.camera`), `ExpandedContent.swift`

**Design:** `AVCaptureSession` (`.medium` preset) built lazily on tab-appear, torn down on disappear/collapse — never keep the camera (and its green dot) running while hidden. Mirrored (`isVideoMirrored = true`), rounded-rect clipped.

**Steps:**
1. Authorization: `AVCaptureDevice.requestAccess(for: .video)`; denied state text.
2. Session lifecycle in `onAppear`/`onDisappear` (the existing stats start/stop pattern).
3. Live verify: open Cam tab → TCC prompt → mirror renders; switch tab → green dot goes out (check via screenshot of menu bar region).
4. Commit: `feat: Cam module — quick webcam mirror`.

---

## Phase 2 — Medium

### Task 2.1: Now-playing wings on the collapsed notch

The flagship look: artwork thumb left of the notch + animated EQ bars right of it while media plays, fused with the bezel.

**Files:**
- Modify: `NotchGeometry.swift` — `func collapsedRect(wings: CGFloat) -> CGRect` (panel widens symmetrically: `notchWidth + 2*wings`, wings ≈ 38; `glowRect` builds on it)
- Modify: `IslandWindow.swift` — `desiredCollapsedRect` consults `state.media.isPlaying` (and pomodoro, as today)
- Modify: `MediaBridge.swift` — low-rate collapsed polling (3s, only while Music/Spotify running — `NSRunningApplication` check is free); fetch artwork: Music via `artwork 1 of current track` raw data, Spotify via `artwork url` + `URLSession`
- Modify: `Views/IslandRootView.swift` — collapsed overlay: `HStack { artwork • spacer(notch) • EQBars }`
- Test: geometry (wings rect symmetric, top-anchored, contains plain collapsedRect)

**Steps:** geometry test RED→GREEN → MediaBridge artwork + gated polling → collapsed overlay UI → spurious-mouseExited re-check (panel now resizes on play/pause — the existing pointer guard must keep passing) → live verify with Music playing (screenshot collapsed wings, hover-expand still works) → commit.

**Risk:** wing area click-honesty — the wings ARE interactive (they're ours), but keep them inside `collapsedRect(wings:)` only while media plays so idle Perch stays notch-exact.

### Task 2.2: HUD pills (volume/brightness in the notch)

**v1 scope: show our pill alongside the system HUD** (suppression = killing OSDUIHelper, out of scope).

**Files:**
- Create: `Sources/Perch/HUDMonitor.swift` — CoreAudio default-output volume listener (`AudioObjectAddPropertyListenerBlock` on `kAudioDevicePropertyVolumeScalar` / mute) and brightness poll (1s, `DisplayServicesGetBrightness` via dlopen, fallback: skip brightness)
- Modify: `IslandRootView.swift` — transient collapsed overlay: icon + level bar in the lip area (reuses glow plumbing: `glowRect` while HUD visible, auto-hide after 1.2s)
- Test: HUD state machine (show on change, coalesce rapid changes, auto-hide timing with injectable clock)

**Steps:** state-machine tests → CoreAudio listener → overlay → live verify (volume keys → pill under notch) → commit.

### Task 2.3: Swipe gestures

**Files:**
- Modify: `IslandWindow.swift` / `IslandRootView.swift`

**Design:** local `scrollWheel` monitor while pointer is in the panel: swipe down opens, swipe up collapses (cancels grace timer), horizontal two-finger swipe cycles tabs while open. Threshold ±20 deltaY accumulated; reset on phase end.

**Steps:** accumulate/threshold logic as pure tested struct (`SwipeAccumulator`) → wire monitor → live verify → commit.

---

## Phase 3 — Hard (research spikes, timeboxed)

### Task 3.1: MediaRemote spike (2h timebox)

Universal now-playing (Safari/YouTube/any app) + artwork without AppleScript. macOS 15.4+ gates `MRMediaRemoteGetNowPlayingInfo` behind an entitlement; known workaround is a helper that borrows a media-entitled host (the `MediaRemoteAdapter`/`mediaremote-adapter` approach using `/usr/bin/perl` + framework injection).

**Deliverable:** `docs/notes/mediaremote-spike.md` — does the adapter approach still work on macOS 26? If yes: `MediaSource` protocol, `AppleScriptMediaSource` (existing) + `MediaRemoteSource`, runtime pick. If no: stay AppleScript, close the spike.

### Task 3.2: Lock-screen presence spike (2h timebox)

Alcove ships it, no public recipe. Probe ladder, screenshot each: panel level ≥ `.screenSaver` + `.canJoinAllSpaces` visible on lock screen? → `CGShieldingWindowLevel()`? → if neither, document as "not feasible without private SPI" and close.

**Deliverable:** `docs/notes/lockscreen-spike.md` + go/no-go.

---

## Sequencing & checkpoints

```
0.1 → 0.2 → 1.1 → 1.2 → 1.3 → 1.4  (each: TDD, live-verify, commit)
        ↓ checkpoint: README + gif refresh, maybe GitHub push
2.1 → 2.2 → 2.3
        ↓ checkpoint: README, screenshots
3.1, 3.2 (independent spikes, any order)
```

Definition of done per task: tests green (`swift test`), live verification screenshot read back, committed. No task starts while the previous one has open issues.
