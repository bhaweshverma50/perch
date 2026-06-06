# Spike 3.2 — Lock-screen presence (the "Alcove moat")

**Verdict: GO — public API suffices.** Verified on this machine (macOS 26,
2026-06-05) with a live probe and a human looking at the actual lock screen.

## Probe

Three borderless `NSPanel`s, each with `canBecomeVisibleWithoutLogin = true` and
`.canJoinAllSpaces + .stationary + .fullScreenAuxiliary`, at different levels:

| Banner | Level | Visible on lock screen? |
|---|---|---|
| A | `CGShieldingWindowLevel()` (2147483628) | **YES** |
| B | `.screenSaverWindow + 1` | no |
| C | `.statusWindow` (Perch's normal level, control) | no |

So the recipe is exactly two lines of public API:

```swift
panel.canBecomeVisibleWithoutLogin = true
panel.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
```

## Caveats that shape the integration

1. **Shielding level is above EVERYTHING** — menus, dialogs, screenshots-in-
   progress. The island must NOT live there during normal use. Elevate on lock,
   restore `.statusBar` on unlock:
   ```swift
   DistributedNotificationCenter.default().addObserver(
       forName: .init("com.apple.screenIsLocked"), …)   // elevate
   DistributedNotificationCenter.default().addObserver(
       forName: .init("com.apple.screenIsUnlocked"), …) // restore
   ```
2. **Display-only on the lock screen.** Interactivity (clicks on transport
   buttons while locked) was NOT probed and is presumably constrained — scope
   lock-screen mode to the compact now-playing wings + focus glow.
3. The probe banners were plain panels; the island's pre-grown transparent
   panel + hitTest pass-through should behave identically (same window class).

## Integration sketch

- `IslandWindowController` listens for lock/unlock; on lock: raise the panel to
  shielding level and force the resting phase (compact wings if music, minimal
  glow if focus, else hide entirely — a black idle island over the lock screen
  clock placement needs design care); on unlock: restore level and behavior.
- Pairs perfectly with spike 3.1: MediaRemote `stream` keeps now-playing fresh
  while locked without any AppleScript (which may be unavailable mid-lock).
