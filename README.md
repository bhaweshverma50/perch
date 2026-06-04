<div align="center">

# Islet

### A Dynamic-Island-style notch companion for macOS — proof of concept

Hover your MacBook's notch and it springs open into a little island:
system glance, file shelf, media controls, a pomodoro, and clipboard history.

<br/>

<img src="docs/assets/island.gif" width="600" alt="The notch expanding on hover into the island: shelf, clipboard history, and a running focus timer">

*Hover → island. Leave → notch. State (like a running focus timer) glows beneath the collapsed notch.*

</div>

---

## What it does

| Module | |
|---|---|
| **Glance** | Clock + date, battery % (charging-aware), live CPU and RAM — always visible while open |
| **Shelf** | Drag files onto the notch to stash them (the island auto-opens on drag-over); drag them out later, right-click to reveal |
| **Media** | Now-playing + play/pause/next for Music or Spotify (AppleScript; macOS asks for Automation permission on first use) |
| **Focus** | 25-minute pomodoro — the **collapsed notch shows an orange progress glow** while it runs |
| **Clips** | Rolling history of the last 15 text copies; click any to put it back on the pasteboard |

<div align="center">
<img src="docs/assets/focus.png" width="420" alt="Focus timer running">&nbsp;<img src="docs/assets/glow.png" width="260" alt="Collapsed notch with progress glow">
</div>

## Run it

```bash
swift run
```

That's it — no bundle needed for the POC. A `capsule` status-bar item provides **Quit**
(and a manual island toggle). Works on:

- **Notched MacBooks** — the island fuses with the hardware notch (detected via
  `safeAreaInsets` + auxiliary top areas)
- **Any other display** — falls back to a synthetic notch pill at the top-center, so
  you can develop on an external monitor

## How it works (the interesting bits)

- **The window**: a borderless, non-activating `NSPanel` at `.statusBar` level with
  `.canJoinAllSpaces` — it floats over the menu-bar strip on every Space without ever
  stealing focus from your frontmost app.
- **Click-through honesty**: the panel is sized to the *collapsed* notch normally and
  only grows to the full island rect while open — so the transparent corners of a big
  window never eat clicks meant for the menu bar.
- **The spurious-exit trap**: resizing the panel rebuilds AppKit tracking areas, which
  fires a phantom `mouseExited` even when the cursor hasn't moved — the island used to
  collapse under a stationary pointer. The pending collapse now re-checks
  `NSEvent.mouseLocation` against the live panel frame before firing.
- **Notch math is pure**: `NotchGeometry` takes screen metrics in and returns window
  rects out, so the placement logic is unit-tested (including negative-origin
  multi-display setups) without touching AppKit.
- **The visible lip**: the hardware notch occludes everything inside its own bounds —
  the collapsed shape extends 6pt below it so collapsed-state UI (the pomodoro glow,
  drop highlight) has somewhere to live.

## Tests

```bash
swift test   # geometry, pomodoro (injectable clock), clipboard ring
```

## Status

Proof of concept — built in an evening to explore notch UX. No persistence, no
preferences, single fixed island size. Fun directions from here: shelf persistence,
AirDrop targets, calendar peek, per-app now-playing artwork.
