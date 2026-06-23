# Perch Settings + Notch Redesign — Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Rebuild Perch's settings into a 10-section sidebar app and bring the notch UI (idle face, music-aware HUD, multi-module home, clipboard, menu-bar mirror, shelf) up to the approved designs — with every feature user-configurable.

**Architecture:** A configuration-first build. Phase 0 expands `AppSettings` into the single source of truth for ~45 keys; every later phase reads/gates off it. UI is built on a small reusable control kit (toggle/picker/slider/segmented rows) + a live notch preview. The notch itself keeps the existing `IslandState`/`IslandPhase` engine and `IslandTab` modules — we refine views and add gating, we do **not** rewrite the animation/hull system.

**Tech Stack:** Swift / SwiftUI / AppKit, SwiftData (clipboard), Combine, Accelerate (vDSP for spectrum), Core Audio (optional output tap), ServiceManagement (launch-at-login). Bare SPM executable; real app via `bash scripts/run.sh`.

**Visual specs (the source of truth for every screen):**
- 🐦 Onboarding — https://claude.ai/code/artifact/09a4ae04-ca29-4dc5-bb9e-9c28a0224bf5
- ⚙️ Settings — https://claude.ai/code/artifact/1ab71b8c-5a74-45c5-bab7-4394db759565
- 🎵 Notch states — https://claude.ai/code/artifact/803b851e-1ae5-4fac-a848-812717dc5ccc

---

## Conventions (read once)

- **Branch:** `feat/settings-notch-redesign` (already cut from `feat/feature-up-overhaul`).
- **Build/logic test:** `swift build` and `swift test` (baseline ~113 tests must stay green).
- **Run the real app (visual check):** `bash scripts/run.sh` — builds the release `.app`, signs it, relaunches. Compare on-screen against the artifact for the task.
- **Commit cadence:** one commit per task, conventional-commit message. End every commit body with the Co-Authored-By trailer.
- **TDD where logic is pure** (settings round-trips, enums, gesture math, FFT binning, layout order, mode→value mappings). SwiftUI views are verified by build + run + eyeballing against the artifact — note that as the verification step, don't fake a unit test for pixels.
- **Tokens:** everything draws from `Island` in `Sources/Perch/Theme.swift` (accent `Island.focus` = `#FF8A1E`). No ad-hoc colors/sizes.
- **No new deps without a rung-check** (stdlib/AppKit/SwiftUI first). Sparkle (updates) and any audio-tap work are explicitly gated/optional.

---

## Phase 0 — Settings model foundation

The backbone. Every toggle in the ⚙️ artifact maps to a key here so the user can configure idle state, battery, HUD, gestures, mirror, etc. Default values preserve today's behavior.

### Task 0.1 — Settings enums

**Files:**
- Create: `Sources/Perch/SettingsEnums.swift`
- Test: `Tests/PerchTests/SettingsEnumsTests.swift`

**Step 1 — Write the file.** Each enum is `String`-backed + `CaseIterable` + carries a `label` for the picker UI.

```swift
import Foundation

enum NotchHeightMode: String, CaseIterable, Identifiable {
    case matchReal, matchMenuBar, large
    var id: String { rawValue }
    var label: String {
        switch self {
        case .matchReal: return "Match real notch"
        case .matchMenuBar: return "Match menu bar"
        case .large: return "Large"
        }
    }
}

enum SliderColour: String, CaseIterable, Identifiable {
    case albumArt, white, accent
    var id: String { rawValue }
    var label: String { self == .albumArt ? "Album art" : self == .white ? "White" : "Accent" }
}

enum MirrorShape: String, CaseIterable, Identifiable {
    case circle, square
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum SneakPeekStyle: String, CaseIterable, Identifiable {
    case `default`, minimal, inline
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum HUDProgressStyle: String, CaseIterable, Identifiable {
    case hierarchical, solid, segmented
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum HUDClosedStyle: String, CaseIterable, Identifiable {
    case `default`, compact, minimal
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum OptionKeyBehavior: String, CaseIterable, Identifiable {
    case openSystemSettings, fineAdjust, none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .openSystemSettings: return "Open System Settings"
        case .fineAdjust: return "Fine adjust"
        case .none: return "Do nothing"
        }
    }
}

enum GestureSensitivity: String, CaseIterable, Identifiable {
    case low, medium, high
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    /// Scroll-delta threshold (points) before a swipe registers.
    var threshold: Double { self == .low ? 60 : self == .medium ? 40 : 24 }
}

enum AccentChoice: String, CaseIterable, Identifiable {
    case system, perch, custom
    var id: String { rawValue }
    var label: String { self == .perch ? "Perch" : rawValue.capitalized }
}

enum QuickShareService: String, CaseIterable, Identifiable {
    case airdrop, messages, mail
    var id: String { rawValue }
    var label: String { self == .airdrop ? "AirDrop" : rawValue.capitalized }
}

enum FullScreenBehavior: String, CaseIterable, Identifiable {
    case always, hideForMediaApp, never
    var id: String { rawValue }
    var label: String {
        switch self {
        case .always: return "Always show"
        case .hideForMediaApp: return "Hide for media app"
        case .never: return "Never show"
        }
    }
}
```

**Step 2 — Test the contract** (label non-empty, round-trips through rawValue, `GestureSensitivity.threshold` ordering):

```swift
import XCTest
@testable import Perch

final class SettingsEnumsTests: XCTestCase {
    func testAllEnumsRoundTripAndLabel() {
        XCTAssertEqual(NotchHeightMode(rawValue: "matchReal"), .matchReal)
        for c in MirrorShape.allCases { XCTAssertFalse(c.label.isEmpty) }
        XCTAssertTrue(GestureSensitivity.high.threshold < GestureSensitivity.low.threshold)
    }
}
```

**Step 3 — Run:** `swift test --filter SettingsEnumsTests` → PASS. **Commit:** `feat: settings enums for the redesign`.

### Task 0.2 — Expand `AppSettings`

**Files:**
- Modify: `Sources/Perch/AppSettings.swift`
- Test: `Tests/PerchTests/AppSettingsTests.swift` (new)

**Step 1 — Write a persistence round-trip test FIRST** (drive an isolated `UserDefaults` so it's hermetic — matches the `init(defaults:)` seam that already exists):

```swift
import XCTest
@testable import Perch

@MainActor
final class AppSettingsTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let d = UserDefaults(suiteName: "perch.test.\(UUID().uuidString)")!
        return d
    }

    func testNewKeysDefaultsAndPersist() {
        let d = freshDefaults()
        let s = AppSettings(defaults: d)
        // Defaults preserve current behavior.
        XCTAssertTrue(s.idleFaceEnabled)
        XCTAssertEqual(s.mirrorShape, .circle)
        XCTAssertFalse(s.gesturesEnabled)
        XCTAssertTrue(s.batteryIndicator)
        // Mutating persists; a second instance on the same defaults reads it back.
        s.idleFaceEnabled = false
        s.mirrorShape = .square
        s.mediaControlsOrder = ["playPause", "next"]
        let s2 = AppSettings(defaults: d)
        XCTAssertFalse(s2.idleFaceEnabled)
        XCTAssertEqual(s2.mirrorShape, .square)
        XCTAssertEqual(s2.mediaControlsOrder, ["playPause", "next"])
    }
}
```

**Step 2 — Run:** `swift test --filter AppSettingsTests` → FAIL (keys don't exist).

**Step 3 — Add the keys.** Follow the existing `@Published var x { didSet { save(x, "x") } }` pattern. Add an enum-save helper. Full additions (grouped to match the ⚙️ artifact sections):

```swift
// MARK: - General
@Published var showMenuBarIcon: Bool { didSet { save(showMenuBarIcon, "showMenuBarIcon") } }
@Published var showOnAllDisplays: Bool { didSet { save(showOnAllDisplays, "showOnAllDisplays") } }
@Published var preferredDisplay: String { didSet { save(preferredDisplay, "preferredDisplay") } } // "" = automatic
@Published var autoSwitchDisplays: Bool { didSet { save(autoSwitchDisplays, "autoSwitchDisplays") } }
@Published var notchHeightNotch: NotchHeightMode { didSet { save(notchHeightNotch.rawValue, "notchHeightNotch") } }
@Published var notchHeightNonNotch: NotchHeightMode { didSet { save(notchHeightNonNotch.rawValue, "notchHeightNonNotch") } }
@Published var openOnHover: Bool { didSet { save(openOnHover, "openOnHover") } }
@Published var rememberLastTab: Bool { didSet { save(rememberLastTab, "rememberLastTab") } }
@Published var gesturesEnabled: Bool { didSet { save(gesturesEnabled, "gesturesEnabled") } }
@Published var gestureHorizontalMedia: Bool { didSet { save(gestureHorizontalMedia, "gestureHorizontalMedia") } }
@Published var gestureCloseEnabled: Bool { didSet { save(gestureCloseEnabled, "gestureCloseEnabled") } }
@Published var gestureSensitivity: GestureSensitivity { didSet { save(gestureSensitivity.rawValue, "gestureSensitivity") } }

// MARK: - Appearance
@Published var alwaysShowTabs: Bool { didSet { save(alwaysShowTabs, "alwaysShowTabs") } }
@Published var showSettingsIconInNotch: Bool { didSet { save(showSettingsIconInNotch, "showSettingsIconInNotch") } }
@Published var colouredSpectrogram: Bool { didSet { save(colouredSpectrogram, "colouredSpectrogram") } }
@Published var playerTinting: Bool { didSet { save(playerTinting, "playerTinting") } }
@Published var blurBehindArt: Bool { didSet { save(blurBehindArt, "blurBehindArt") } }
@Published var sliderColour: SliderColour { didSet { save(sliderColour.rawValue, "sliderColour") } }
@Published var mirrorEnabled: Bool { didSet { save(mirrorEnabled, "mirrorEnabled") } }
@Published var mirrorShape: MirrorShape { didSet { save(mirrorShape.rawValue, "mirrorShape") } }
@Published var idleFaceEnabled: Bool { didSet { save(idleFaceEnabled, "idleFaceEnabled") } }

// MARK: - Media
@Published var showMusicLiveActivity: Bool { didSet { save(showMusicLiveActivity, "showMusicLiveActivity") } }
@Published var sneakPeekEnabled: Bool { didSet { save(sneakPeekEnabled, "sneakPeekEnabled") } }
@Published var sneakPeekStyle: SneakPeekStyle { didSet { save(sneakPeekStyle.rawValue, "sneakPeekStyle") } }
@Published var mediaInactivityTimeout: Int { didSet { save(mediaInactivityTimeout, "mediaInactivityTimeout") } }
@Published var fullScreenBehavior: FullScreenBehavior { didSet { save(fullScreenBehavior.rawValue, "fullScreenBehavior") } }
@Published var mediaControlsOrder: [String] { didSet { save(mediaControlsOrder, "mediaControlsOrder") } }
@Published var showLyrics: Bool { didSet { save(showLyrics, "showLyrics") } }

// MARK: - Calendar (+ Reminders)
@Published var showCalendar: Bool { didSet { save(showCalendar, "showCalendar") } }
@Published var hideCompletedReminders: Bool { didSet { save(hideCompletedReminders, "hideCompletedReminders") } }
@Published var hideAllDayEvents: Bool { didSet { save(hideAllDayEvents, "hideAllDayEvents") } }
@Published var autoScrollToNextEvent: Bool { didSet { save(autoScrollToNextEvent, "autoScrollToNextEvent") } }
@Published var alwaysShowFullEventTitles: Bool { didSet { save(alwaysShowFullEventTitles, "alwaysShowFullEventTitles") } }
@Published var enabledCalendars: Set<String> { didSet { save(Array(enabledCalendars), "enabledCalendars") } } // empty = all
@Published var remindersEnabled: Bool { didSet { save(remindersEnabled, "remindersEnabled") } }

// MARK: - HUDs
@Published var hudOptionKeyBehavior: OptionKeyBehavior { didSet { save(hudOptionKeyBehavior.rawValue, "hudOptionKeyBehavior") } }
@Published var hudProgressStyle: HUDProgressStyle { didSet { save(hudProgressStyle.rawValue, "hudProgressStyle") } }
@Published var hudGlow: Bool { didSet { save(hudGlow, "hudGlow") } }
@Published var hudTintAccent: Bool { didSet { save(hudTintAccent, "hudTintAccent") } }
@Published var hudShowInOpenNotch: Bool { didSet { save(hudShowInOpenNotch, "hudShowInOpenNotch") } }
@Published var hudOpenNotchPercent: Bool { didSet { save(hudOpenNotchPercent, "hudOpenNotchPercent") } }
@Published var hudClosedStyle: HUDClosedStyle { didSet { save(hudClosedStyle.rawValue, "hudClosedStyle") } }
@Published var hudClosedPercent: Bool { didSet { save(hudClosedPercent, "hudClosedPercent") } }

// MARK: - Battery
@Published var batteryIndicator: Bool { didSet { save(batteryIndicator, "batteryIndicator") } }
@Published var powerStatusNotifications: Bool { didSet { save(powerStatusNotifications, "powerStatusNotifications") } }
@Published var batteryPercentage: Bool { didSet { save(batteryPercentage, "batteryPercentage") } }
@Published var powerStatusIcons: Bool { didSet { save(powerStatusIcons, "powerStatusIcons") } }

// MARK: - Shelf
@Published var shelfEnabled: Bool { didSet { save(shelfEnabled, "shelfEnabled") } }
@Published var shelfOpenByDefault: Bool { didSet { save(shelfOpenByDefault, "shelfOpenByDefault") } }
@Published var shelfExpandedDragArea: Bool { didSet { save(shelfExpandedDragArea, "shelfExpandedDragArea") } }
@Published var shelfCopyOnDrag: Bool { didSet { save(shelfCopyOnDrag, "shelfCopyOnDrag") } }
@Published var shelfRemoveAfterDrag: Bool { didSet { save(shelfRemoveAfterDrag, "shelfRemoveAfterDrag") } }
@Published var quickShareService: QuickShareService { didSet { save(quickShareService.rawValue, "quickShareService") } }

// MARK: - Advanced
@Published var accentChoice: AccentChoice { didSet { save(accentChoice.rawValue, "accentChoice") } }
@Published var accentCustomHex: String { didSet { save(accentCustomHex, "accentCustomHex") } } // "#RRGGBB"
@Published var windowShadow: Bool { didSet { save(windowShadow, "windowShadow") } }
@Published var cornerRadiusScaling: Bool { didSet { save(cornerRadiusScaling, "cornerRadiusScaling") } }
@Published var extendHoverArea: Bool { didSet { save(extendHoverArea, "extendHoverArea") } }
@Published var hideTitleBar: Bool { didSet { save(hideTitleBar, "hideTitleBar") } }
@Published var showNotchOnLockScreen: Bool { didSet { save(showNotchOnLockScreen, "showNotchOnLockScreen") } }
@Published var hideFromScreenRecording: Bool { didSet { save(hideFromScreenRecording, "hideFromScreenRecording") } }

// MARK: - About / updates
@Published var autoCheckUpdates: Bool { didSet { save(autoCheckUpdates, "autoCheckUpdates") } }
@Published var autoDownloadUpdates: Bool { didSet { save(autoDownloadUpdates, "autoDownloadUpdates") } }
```

Add to `init` the matching reads (default to current behavior — note `idleFaceEnabled`, `mirrorEnabled`, `batteryIndicator`, `showMusicLiveActivity` etc. default `true`; all `[Beta]`/gesture keys default `false`; `mediaControlsOrder` defaults `["shuffle","previous","playPause","next","favorite"]`; `mediaInactivityTimeout` = 3; enums default to the artifact's shown value). Add a generic enum read helper:

```swift
private func readEnum<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
    (defaults.string(forKey: key).flatMap(T.init(rawValue:))) ?? fallback
}
```

Add the `[String]` save overload if not present:
```swift
private func save(_ value: [String], _ key: String) { defaults.set(value, forKey: key) }
```

**Step 4 — Run:** `swift test --filter AppSettingsTests` → PASS. Then full `swift test` → ~113 still green.

**Step 5 — Commit:** `feat: expand AppSettings with redesign config keys`.

> **Configurability map (the answer to "make sure everything is configurable"):** every row in the ⚙️ artifact now has a backing key above. Idle face = `idleFaceEnabled`. Battery = `batteryIndicator`/`batteryPercentage`/`powerStatusIcons`/`powerStatusNotifications`. Each later phase's UI binds directly to these; each feature view early-returns when its gate is off.

---

## Phase 1 — Accent + theme plumbing

### Task 1.1 — Resolved accent color

**Files:** Modify `Sources/Perch/Theme.swift`; Test `Tests/PerchTests/ThemeTests.swift`.

`Island.focus` is currently a constant. Make the *resolved* accent come from settings so `AccentChoice.custom` works, without touching the ~50 call sites.

**Step 1 — Test the hex parser** (pure):
```swift
func testHexParse() {
    XCTAssertEqual(Color(hex: "#FF8A1E"), Color(red: 1.0, green: 0.541, blue: 0.118), accuracy: 0.01)
    XCTAssertNil(Color(hexOrNil: "nope"))
}
```
**Step 2–3 — Add `Color(hex:)` + a resolver:**
```swift
extension Island {
    /// The live accent: system blue, Perch orange, or the user's custom hex.
    @MainActor static var accent: Color {
        switch AppSettings.shared.accentChoice {
        case .system: return Color(nsColor: .controlAccentColor)
        case .perch:  return focus
        case .custom: return Color(hexOrNil: AppSettings.shared.accentCustomHex) ?? focus
        }
    }
}
```
Keep `focus` as the brand constant. New UI uses `Island.accent`; leave existing notch code on `focus` for now (orange is the brand) — migrate opportunistically.
**Step 4–5 — Test pass, commit:** `feat: resolved accent color from settings`.

---

## Phase 2 — Settings window rewrite (⚙️ artifact)

Replace the 3-section `Form` in `SettingsView.swift` with the sidebar + detail design. Build a control kit first, then panels as data. **Verification for all of Phase 2 is visual:** `bash scripts/run.sh`, open Settings from the status menu, compare each panel to the artifact.

### Task 2.1 — Settings control kit

**Files:** Create `Sources/Perch/Views/Settings/SettingsKit.swift`.

Reusable rows that bind to `AppSettings`, styled from `Island` tokens (dark card, hairline separators, orange toggle). Provide:
- `SettingsSection<Content>` — uppercase header (+ optional `Tag` like "Beta"/"New"/"Soon") wrapping a rounded card.
- `ToggleRow(_ title:, subtitle:, isOn: Binding<Bool>)` — custom orange switch.
- `PickerRow<T: CaseIterable & Identifiable>(_ title:, selection:)` — pill + menu of `.label`s.
- `SliderRow(_ title:, value:, in:, format:)`.
- `SegmentedRow` (accent System/Perch/Custom).
- `KeybindRow` (display + record).
- `NoteText`.

Match spacing/typography to the artifact (row min-height ~46, 13px titles, 11.5px subtitles, card radius 11). **Verify:** build only (`swift build`). **Commit:** `feat: settings control kit`.

### Task 2.2 — Settings shell (sidebar + detail + window)

**Files:** Rewrite `Sources/Perch/Views/SettingsView.swift`; keep `SettingsWindowController` (widen window to ~900×600).

Sidebar = `IslandTab`-independent list of the 10 sections (General/Appearance/Media/Calendar/HUDs/Battery/Shelf/Shortcuts/Advanced/About) with SF Symbol icons and orange selection. Detail = `ScrollView` of the selected section's sections. Header row with section title + "Quit app" (`NSApp.terminate`).

**Verify:** run, sidebar switches panels, window matches artifact chrome. **Commit:** `feat: settings sidebar shell`.

### Task 2.3–2.12 — One task per panel

For each panel, bind every control to its `AppSettings` key (Phase 0). Custom blocks: Calendar's calendar list (from `today`/EventKit sources, see Phase 7), Media's controls drag-layout (Phase 8.2), Advanced's accent segmented + app-icon placeholder, About's version/updates/GitHub.

- **2.3 General** — menu-bar icon, launch-at-login, displays, notch sizing, hover (`openOnHover`+`hoverDwell`), haptics, remember-last-tab, gestures (Beta).
- **2.4 Appearance** — tabs, settings-icon, spectrogram/tinting/blur, slider colour, **mirror enable/shape**, **idle face** toggle.
- **2.5 Media** — source, live-activity, sneak-peek (+style), inactivity timeout, full-screen (Beta), controls layout placeholder (wired in 8.2), lyrics (Beta).
- **2.6 Calendar** — five toggles + calendars list + reminders.
- **2.7 HUDs** — replace-system-HUD master, option-key, progress style, glow, tint, open-notch (Beta), closed-notch.
- **2.8 Battery** — indicator, notifications, percentage, status icons.
- **2.9 Shelf** — five toggles + quick-share service.
- **2.10 Shortcuts** — sneak-peek + notch-open keybinds (Phase 8.3).
- **2.11 Advanced** — accent segmented, window shadow/corner-radius, app-icon (Soon), window behavior (4 toggles).
- **2.12 About** — release name + version (`AppVersion`), auto-update toggles, GitHub button, credit.

Each task: build + run + compare panel to artifact + **commit** `feat(settings): <panel> panel`.

### Task 2.13 — Live notch preview (the "better than boring.notch" hook)

**Files:** Create `Sources/Perch/Views/Settings/SettingsNotchPreview.swift`.

A compact non-interactive notch pinned atop each panel, showing that section's state (media player / HUD pill / today / shelf / idle face), reflecting key toggles live. Reuse leaf views where cheap; otherwise a lightweight mock. Ship it on Media/HUDs/Appearance/Calendar first; idle elsewhere. **Verify:** run, toggle a setting (e.g. HUD percentage), preview updates. **Commit:** `feat(settings): live notch preview per panel`.

---

## Phase 3 — Onboarding paged flow (🐦 artifact)

### Task 3.1 — New permission cases

**Files:** Modify `Sources/Perch/Views/Onboarding/OnboardingPermissions.swift`; Modify `Sources/Perch/TodayModel.swift` (add reminders access); Test `Tests/PerchTests/OnboardingPermissionsTests.swift`.

Add `.camera`, `.calendar`, `.reminders` to `OnboardingPermission` with `title`/`symbol`/`why`/`note`/`isGranted`/`request`:
- `.camera` → `AVCaptureDevice.authorizationStatus(for: .video)` / `requestAccess`.
- `.calendar` → `EKEventStore` full access to events.
- `.reminders` → `EKEventStore` full access to reminders (also wire `TodayModel.requestAccess` to request reminders when `remindersEnabled`).

**Step 1 — Test** `allCases` order + non-empty `why` for each. **Step 4 — Run** `swift test --filter OnboardingPermissions`. **Commit:** `feat: camera/calendar/reminders onboarding permissions`.

### Task 3.2 — Paged onboarding view

**Files:** Rewrite `Sources/Perch/Views/Onboarding/OnboardingView.swift` (keep `OnboardingWindowController`).

Multi-screen flow (Welcome → Accessibility → Screen Recording → Camera → Today[Calendar+Reminders] → Done) with a live simulated notch demoing each feature, inline grant + auto-advance, step dots, Back/Skip. Pure black, `Island` tokens — match 🐦 artifact. "Today" screen grants calendar **and** reminders in one tap. **Verify:** run (re-trigger onboarding from status menu), click through. **Commit:** `feat: paged onboarding flow`.

---

## Phase 4 — Notch: animated idle face

### Task 4.1 — IdleFace view (gated by `idleFaceEnabled`)

**Files:** Create `Sources/Perch/Views/IdleFace.swift`; wire into the idle/minimal resting surface in `Sources/Perch/Views/IslandRootView.swift`.

A `TimelineView(.animation)`-driven face: two eyes + smile drawn with shapes. Behaviors (each respects `Motion.reduceMotion`):
- **Blink** — periodic eye-height squash (~every 3s, phase from the timeline date).
- **Cursor-follow** — pupils/eyes offset toward the pointer; feed pointer via the existing `IslandState.isPointerInside` plumbing or an `NSTrackingArea`/global mouse location clamped to ±a few pt.
- **Hover** — wider smile when pointer is in the hull.
- **Click/tap** — wink + small bounce (`.onTapGesture`).
Gate the whole view on `settings.idleFaceEnabled`; when off, the idle surface is the plain bar.

**Step — Test the pure bits** (`IdleFace.blinkPhase(at:)`, `eyeOffset(for:in:)` clamping) in `IdleFaceTests`. **Verify:** run, idle notch blinks/follows cursor/reacts; toggle `idleFaceEnabled` in Settings → face disappears. **Commit:** `feat: animated idle face (configurable)`.

---

## Phase 5 — Notch: music-aware HUD + audio-reactive waveform

### Task 5.1 — Spectrum provider (simulated first)

**Files:** Create `Sources/Perch/Spectrum.swift`; Test `Tests/PerchTests/SpectrumTests.swift`.

Protocol + two implementations behind a flag:
```swift
protocol SpectrumProvider { var bars: [CGFloat] { get } } // 0...1, count == 5
```
- `SimulatedSpectrum` — animates while `media.isPlaying`, freezes (decays to 0) when paused. Smoothed random walk. Ships now (no permission). Matches the mockup.
- `TapSpectrum` (behind `#available(macOS 14.4, *)` + a hidden default) — Core Audio output process tap → PCM → `vDSP` FFT magnitudes → log-spaced bins → smoothed bars. Needs the audio-capture entitlement; **do not block the phase on it.**

**Step 1 — TDD the pure FFT→bars binning** (`Spectrum.bins(fromMagnitudes:count:)`): given a synthetic magnitude array, assert monotonic log-bin mapping + 0...1 clamp + smoothing factor. **Commit:** `feat: spectrum provider (simulated) + FFT binning`.

### Task 5.2 — Music-aware HUD pill

**Files:** Modify the HUD pill view (in `Sources/Perch/Views/CompactNowPlaying.swift` / wherever the HUD compact pill renders; confirm via `grep` for the volume pill). 

Rules from the 🎵 artifact:
- **No music** (`!media.isPlaying`): `icon · bar · %` only — **no album art, no waveform**.
- **Music playing:** `art · icon · bar · % · waveform`, waveform driven by the `SpectrumProvider`.
Honor `hudGlow`, `hudTintAccent` (bar color), `hudProgressStyle`, `hudClosedPercent`/`hudOpenNotchPercent`. **Verify:** run, change volume with/without music; art+waveform appear only when playing. **Commit:** `feat: music-aware HUD with reactive waveform`.

---

## Phase 6 — Notch: expanded layouts + sneak peek refinements

### Task 6.1 — Home multi-module expanded layout

**Files:** Modify `Sources/Perch/Views/ExpandedContent.swift`, `Sources/Perch/Views/Modules.swift`; sizing in `IslandMetrics.swift`.

The 🎵 "Home" state shows media + (calendar if `today` enabled + has events) + (mirror if `mirrorEnabled`) side-by-side with hairline dividers, instead of one tab at a time. Decision: keep the rail/tab model, but make the **media tab** compose adjacent modules when hull width allows and they're enabled. Width-driven: drop side modules gracefully on narrow displays. **Verify:** run, expanded media shows the dashboard; disabling mirror/calendar in Settings removes the column. **Commit:** `feat: multi-module home layout`.

### Task 6.2 — Sneak peek styles + gating

**Files:** the sneak-peek/compact view + `IslandState` (it already lingers media). Gate on `sneakPeekEnabled`; switch layout on `sneakPeekStyle`; respect `mediaInactivityTimeout` for the linger window (replace the hardcoded `3`). **Commit:** `feat: configurable sneak peek`.

### Task 6.3 — Menu-bar mirror + clipboard + shelf polish

**Files:** `Modules.swift` (clipboard rows already image-aware via `ThumbnailService`), `MenuBarItems.swift` (the Bar strip), shelf drop view. Align spacing/icons to the artifact; gate clipboard on `clipboardEnabled`, shelf on `shelfEnabled`, and apply shelf behavior toggles. **Commit:** `feat: notch module visual polish + gating`.

---

## Phase 7 — New feature wiring

### Task 7.1 — Battery module + settings

**Files:** `PowerMonitor.swift` (exists), a battery indicator view, `IslandState`. Gate the charge/low pills on `batteryIndicator`+`powerStatusNotifications`; show `%` per `batteryPercentage`; status icons per `powerStatusIcons`. **Test** the percentage-format/threshold logic. **Commit:** `feat: configurable battery module`.

### Task 7.2 — Mirror (cam) shape + idle face + enable

**Files:** `Sources/Perch/Views/CamView.swift`. Apply `mirrorShape` (circle/square clip), show the idle face placeholder when inactive (reuse Phase 4), gate the tab on `mirrorEnabled`. **Commit:** `feat: mirror shape + idle placeholder`.

### Task 7.3 — Calendar + Reminders in Today

**Files:** `TodayModel.swift`, `TodayView.swift`. Add reminders fetch (gated `remindersEnabled`), apply `hideCompletedReminders`/`hideAllDayEvents`/`autoScrollToNextEvent`/`alwaysShowFullEventTitles`/`enabledCalendars`. **Test** the event/reminder filter + sort logic (pure, with fixed dates — matches the existing `TodayEvent` value-type design). **Commit:** `feat: reminders + calendar filters in Today`.

### Task 7.4 — Gesture control

**Files:** Create `Sources/Perch/GestureMonitor.swift`; wire into `IslandWindow`/`IslandState`. Two-finger swipe on the notch: down → open, up → close (`gestureCloseEnabled`), horizontal → prev/next track (`gestureHorizontalMedia`) via `IslandState.cycleTab`/media. Threshold from `gestureSensitivity.threshold`. All gated on `gesturesEnabled` (default off, Beta). **Test** the pure swipe-classifier (`Gesture.classify(dx:dy:threshold:)` → `.open/.close/.prev/.next/.none`). **Commit:** `feat: notch gesture control (beta)`.

---

## Phase 8 — Remaining settings wiring

### Task 8.1 — Display + window behavior

`showOnAllDisplays`/`preferredDisplay`/`autoSwitchDisplays` → `IslandWindow` screen selection (it already repositions on `didChangeScreenParameters`). `notchHeight*` → `NotchGeometry`/`IslandMetrics`. `windowShadow`/`cornerRadiusScaling`/`hideTitleBar`/`extendHoverArea`/`hideFromScreenRecording` (`NSWindow.sharingType = .none`)/`showNotchOnLockScreen` (gate the existing `screenLocked`). **Commit:** `feat: display + window-behavior settings`.

### Task 8.2 — Media controls drag layout

`mediaControlsOrder` drives which transport buttons render and their order in the media view; Settings panel gets a drag-to-reorder palette (the artifact's Layout Preview). **Test** the reorder/persist logic. **Commit:** `feat: customizable media controls`.

### Task 8.3 — Configurable shortcuts

Make `HotKey` bindings come from settings: toggle-notch-open (default ⌃⌥Space) + toggle-sneak-peek. Recorder UI in the Shortcuts panel. **Commit:** `feat: configurable shortcuts`.

### Task 8.4 — Appearance knobs

`colouredSpectrogram`/`playerTinting`/`blurBehindArt`/`sliderColour`/`alwaysShowTabs`/`showSettingsIconInNotch` applied in the media + rail views. **Commit:** `feat: appearance knobs wired`.

---

## Phase 9 — About / updates / app icon (lower priority)

### Task 9.1 — Updates
`autoCheckUpdates`/`autoDownloadUpdates` need an updater. Rung-check: **Sparkle** is the standard; adding it is justified (don't hand-roll an updater). If out of scope now, render the toggles disabled with a "Coming soon" tag (matches artifact convention) and file a follow-up. **Decision needed from Bhawesh** — flagged below.
### Task 9.2 — App icon picker — ship as `[Soon]` placeholder (artifact already shows this).

---

## Phase 10 — Finish

### Task 10.1 — WhatsNew refresh
Update `WhatsNewView` highlights for this release; bump `AppVersion.fallback`.
### Task 10.2 — Full verification
`swift build` clean, `swift test` all green (baseline ~113 + new logic tests), `bash scripts/run.sh`, walk every settings panel and notch state against the three artifacts. Use superpowers:verification-before-completion. **Commit:** `chore: redesign verification pass`.

---

## Open decisions (resolve before/while executing)

1. **Home layout**: multi-module dashboard (artifact) vs keep strict one-tab-at-a-time. Plan assumes composable media-tab; confirm.
2. **Audio-reactive waveform**: ship `SimulatedSpectrum` now, add Core Audio `TapSpectrum` later (needs audio-capture entitlement)? Plan assumes yes.
3. **Updates (Phase 9.1)**: add Sparkle now, or stub the toggles as "Soon"?
4. **Scope/sequencing**: Phases 0–2 (config + settings) deliver the most visible win; 3 (onboarding) is self-contained; 4–8 (notch + features) are the long tail. Confirm phase order / what to cut for a first milestone.

---

## Execution

Per writing-plans: pick an execution mode after review (subagent-driven in this session, or a parallel session with executing-plans).
