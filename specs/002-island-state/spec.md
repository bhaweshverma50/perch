# Feature Specification: Island State, Window and Layout

**Feature Branch**: `002-island-state`
**Created**: 2026-07-01
**Status**: Documented (as-built, v0.5.0)
**Input**: Brownfield reverse-spec of shipped behavior.

> Brownfield spec — documents the shipped implementation as of v0.5.0, not a proposal.

This subsystem is the heart of Perch: the four-state presentation machine (idle / minimal / compact / expanded), the borderless floating panel that hosts it over the notch, the pure geometry that sizes every state to the hardware notch, and the notch-fused SwiftUI hull that animates between them. Everything else (media, clipboard, weather, calendar, the companion face, audio-reactive visuals) plugs into this shell as a resting surface or an expanded module body.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Glanceable now-playing / activity without interacting (Priority: P1)

When music is playing or a background activity is live (a focus session, a volume/brightness key press, a charge event), the island wakes on its own into a small, glanceable surface flanking the notch — no hover, no click. When nothing is happening it is completely invisible, fused to the bezel, and never paints over the windows or menu bar beneath it.

**Why this priority**: This is the app's core value — a Dynamic-Island for the Mac notch. The resting presentation must be correct and unobtrusive before any interaction matters. It is also the most-used state (the island is idle/compact the vast majority of the time).

**Independent Test**: Play music → compact wings appear beside the notch with album art + EQ. Stop music → after a 3-second linger the island settles back to idle (invisible on a real notch). Start a focus session with nothing playing → a thin minimal glow lip peeks below the notch. Press a volume key → a compact HUD pill wakes even with no music.

**Acceptance Scenarios**:

1. **Given** nothing is playing and no activity is live on a notched Mac, **When** the island rests, **Then** it occupies exactly the hardware notch rect (fully bezel-occluded, invisible) and never shows a lip over the windows below.
2. **Given** media begins playing, **When** the resting phase is re-derived, **Then** the island enters `compact` (wings flank the notch) with the highest priority among active signals.
3. **Given** media stops, **When** playback ends, **Then** the wings hold for a 3-second linger (so track gaps / quick pauses don't slam it shut) and only then settle to the next-highest resting phase.
4. **Given** a focus (pomodoro) session is running and nothing is playing, **When** the resting phase is re-derived, **Then** the island enters `minimal` (a glow lip below the notch), which outranks idle but yields to compact.
5. **Given** a volume, brightness, or charge event fires, **When** it is a transient pill with no music, **Then** the island wakes into `compact` with an under-notch slot for the pill and drops back when the event clears.

### User Story 2 - Hover / click / swipe to open the interactive island (Priority: P1)

Moving the pointer onto the notch (after a short dwell) expands the island into its interactive form: an icon rail flanking the notch on the top row and the active module's body below. Leaving the pointer collapses it back to the correct resting surface after a short grace period. Clicks, vertical swipes, a global hotkey, and file drags all open it too.

**Why this priority**: Interaction is the second half of the product. The open/close choreography must be smooth (no overshoot at the bezel, no content ghosting when opened and closed rapidly) or the app feels broken.

**Independent Test**: Hover the notch → after the dwell it expands. Move the pointer away → after ~250ms it collapses. Rapidly hover in/out → it never smears content mid-transition. Scroll-down on the collapsed notch → it opens. Drag a file over the notch → it opens onto the Shelf.

**Acceptance Scenarios**:

1. **Given** the island is resting, **When** the pointer enters the hull and dwells for the configured `hoverDwell`, **Then** it expands — unless a mouse button is held (a press/drag owns the interaction).
2. **Given** the island is expanded, **When** the pointer leaves the hull, **Then** a collapse is scheduled after a 0.25s grace, and it is cancelled if the pointer is still really inside (guarding against spurious `mouseExited` from a panel resize).
3. **Given** the island is resting, **When** the user scrolls down decisively on the collapsed notch, **Then** it expands; a single physical flick advances exactly one step (momentum tail is latched out).
4. **Given** the island is expanded on the rail row, **When** the user swipes horizontally, **Then** it cycles to the next/previous rail module; a swipe-up on the rail collapses it.
5. **Given** a file is dragged over the collapsed notch, **When** the drag enters, **Then** the island expands onto the Shelf tab; an aborted drag schedules a collapse (pointer events don't fire during drag).
6. **Given** `openOnHover` is off in Settings, **When** the pointer enters the notch, **Then** it does NOT expand on hover (click / swipe / hotkey still open it), but an already-open island still collapses on leave.

### User Story 3 - Content-hugging, non-resizing expanded layout (Priority: P2)

The expanded island is "wide and short" and content-hugging: every module shares one uniform expanded size, so switching tabs never jumps the window sideways or taller. The media tab can compose a "Home" dashboard (media + optional calendar / weather / mirror columns) that grows the hull only as far as the screen can host, dropping columns gracefully on a narrow display. The central strip physically occluded by the notch stays clear of content at every animation frame.

**Why this priority**: Layout stability is what separates this from a jittery hack. The pre-grow-once discipline is load-bearing for the whole animation system.

**Independent Test**: Open each tab → the window footprint is identical. Enable calendar + mirror on a wide Mac → the media dashboard grows wider. Force a narrow screen → the mirror drops first, then weather, then calendar. Check that no reachable hull exceeds the pre-grown panel.

**Acceptance Scenarios**:

1. **Given** the island is expanded, **When** the user switches between any two rail tabs, **Then** the window frame does not resize — only the SwiftUI shape morphs inside the already-grown panel.
2. **Given** the media tab with calendar + mirror enabled on a wide screen, **When** the dashboard composes, **Then** the hull widens to exactly fit the columns and never exceeds `maxHull.width` or `screenWidth - 48`.
3. **Given** a screen too narrow to fit all columns, **When** the dashboard is sized, **Then** it sheds mirror first, then weather, then calendar, rather than overflowing.
4. **Given** any expanded module, **When** it renders, **Then** the icon rail keeps the notch dead-zone (notch width + 24pt on hardware notches) untouchable and content-free.

### User Story 4 - Lock screen and display changes are handled safely (Priority: P2)

The island survives the lock screen (its resting surfaces stay visible above the shield) but becomes display-only — it never expands while locked. When displays are added/removed or the notch moves (clamshell, monitor plug/unplug), the window rebuilds onto the fresh geometry instead of stranding at stale coordinates.

**Why this priority**: These are the environment edges that, mishandled, leave the panel stuck above every dialog or floating in the wrong place. Correctness here prevents catastrophic "can't dismiss it" failures.

**Independent Test**: Lock the screen → resting surfaces stay, expand does nothing. Unlock → expand works again. Unplug an external display / open the lid → the island reappears centered on the built-in notch.

**Acceptance Scenarios**:

1. **Given** the screen locks, **When** the lock notification fires, **Then** the panel elevates to the shielding window level, collapses to resting, and refuses to expand until unlock.
2. **Given** the screen is locked and the unlock notification is dropped (undocumented API), **When** the 15-second watchdog re-checks ground truth, **Then** it restores the normal level once the session is truly unlocked.
3. **Given** the display layout changes such that the detected notch geometry differs from the current one, **When** the debounced handler fires (0.5s), **Then** the controller tears down and a fresh one is built on the new screen.

### Edge Cases

- **Fast open/close/open**: A phase change during a settling to/from-expanded spring is held; only the LATEST intent commits when the settle lock lifts (prevents mid-fade content smearing). A forced collapse (lock, pre-click) bypasses the lock.
- **Spurious `mouseExited`**: Resizing the panel rebuilds tracking areas and fires a phantom exit even when the cursor never moved; the scheduled collapse re-checks the real global pointer vs the hull before collapsing.
- **Notch off-center**: The true notch center is measured from the gap between the two auxiliary menu-bar areas, not `screen.midX` — the camera housing can sit a hair off geometric center.
- **No hardware notch**: A synthetic menu-bar-height pill (220pt wide) stands in; minimal/idle activity renders INSIDE the visible pill (no lip / chin is added).
- **Idle face on a real notch**: The idle face's chin hangs below the notch; expansion is moved OFF the hull onto the notch strip alone, so poking the face never opens the island.
- **Screen too narrow for the rail**: Every expanded hull is floored to `railFloor` (430pt) so the icon rail always fits without invading the dead zone.
- **Reduce Motion**: Every hull transaction (phase, tab morph, resting swap, expanded fade) degrades to a quick cross-fade; the audio-reactive glow is held at zero.

## Requirements *(mandatory)*

### Functional Requirements

**Phase state machine**

- **FR-001**: The system MUST model exactly four presentation phases — `idle`, `minimal`, `compact`, `expanded`. Implemented by: `Sources/Perch/IslandMetrics.swift:6` (`enum IslandPhase`).
- **FR-002**: The system MUST derive the resting phase purely from active signals by priority: a transient pill (HUD/brightness) or charge event or playing media → `compact`; else an active focus session → `minimal`; else → `idle`. Implemented by: `Sources/Perch/IslandState.swift:184` (`resting(...)`) and `Sources/Perch/IslandState.swift:241` (`restingPhase`).
- **FR-003**: The system MUST treat playing media (or the 3-second stop linger) as media-present ONLY when the music live-activity master switch is on. Implemented by: `Sources/Perch/IslandState.swift:194` (`mediaPresent`).
- **FR-004**: The system MUST hold the wings for a 3-second linger after playback stops before re-deriving the resting phase, so track gaps and quick pauses don't slam the island shut. Implemented by: `Sources/Perch/IslandState.swift:300` (`mediaPlayingChanged`) and `Sources/Perch/IslandState.swift:120`.
- **FR-005**: The system MUST NOT interrupt an expanded (interacting) island when a background activity starts or stops; resting re-derivation is guarded on `phase != .expanded`. Implemented by: `Sources/Perch/IslandState.swift:293` (`restingChanged`).
- **FR-006**: While a to/from-expanded spring is still settling, the system MUST hold any new phase change and commit only the latest intent when the settle window elapses, to prevent content ghosting from interrupted transitions. Implemented by: `Sources/Perch/IslandState.swift:255` (`setPhase`), `Sources/Perch/IslandState.swift:252` (`phaseSettleWork`/`settlingUntil`), armed at `Sources/Perch/IslandState.swift:285`.
- **FR-007**: The system MUST provide a forced phase path (lock, pre-click) that bypasses the settle lock and commits immediately. Implemented by: `Sources/Perch/IslandState.swift:269` (`forcePhase`), used by `collapseNow` at `Sources/Perch/IslandState.swift:376`.
- **FR-008**: On any transition into or out of `expanded`, the system MUST fire an alignment haptic and arm the settle lock for `Motion.closeSettle`. Implemented by: `Sources/Perch/IslandState.swift:283`.

**Hover, dwell, collapse and other open triggers**

- **FR-009**: On pointer-enter the system MUST cancel any pending collapse and, after the configured `hoverDwell`, expand — unless the island is already expanded or a mouse button is held. Implemented by: `Sources/Perch/IslandState.swift:316` (`hoverChanged`).
- **FR-010**: On pointer-leave the system MUST schedule a collapse after a 0.25s grace, and the scheduled work MUST re-check the real global pointer position against the hull before collapsing (spurious-exit guard). Implemented by: `Sources/Perch/IslandState.swift:358` (`scheduleCollapse`), guard wired at `Sources/Perch/IslandState.swift:104` and `Sources/Perch/IslandWindow.swift:153`.
- **FR-011**: When `openOnHover` is off, hover MUST NOT expand, but entry MUST still cancel a pending collapse and exit MUST still follow the normal collapse-on-leave path. Implemented by: `Sources/Perch/Views/IslandRootView.swift:302` (`hoverChanged`).
- **FR-012**: A tap on the collapsed notch MUST expand immediately (separate from the hover dwell, which yields to pressed buttons). Implemented by: `Sources/Perch/Views/IslandRootView.swift:182`.
- **FR-013**: A long-press (0.35s) on the collapsed notch, OR a right-click on the collapsed island / on the open rail row, MUST open the Bar secondary surface. Implemented by: `Sources/Perch/Views/IslandRootView.swift:188` and `Sources/Perch/IslandWindow.swift:177` (right-click monitor).
- **FR-014**: A decisive vertical scroll/swipe on the collapsed notch MUST expand it (direction-agnostic so natural-scrolling preferences can't strand the gesture). Implemented by: `Sources/Perch/IslandWindow.swift:320`.
- **FR-015**: While expanded, a horizontal swipe on the rail row MUST cycle rail tabs (wrapping) and a downward swipe on the rail MUST collapse; body-area scrolls MUST pass through to modules that own their own scrolling (Shelf/Bar horizontal; Clips/Do/Bar vertical) only when they actually have content. Implemented by: `Sources/Perch/IslandWindow.swift:303` (`handleScroll`); one step per gesture via `swipeLatched` at `Sources/Perch/IslandWindow.swift:295`.
- **FR-016**: Dragging a file onto the collapsed notch MUST expand onto the Shelf, add the dropped URLs, and (on an aborted drag) schedule a collapse since pointer events don't fire during a drag session. Implemented by: `Sources/Perch/Views/IslandRootView.swift:471` (`NotchDropDelegate`), shelf add at `Sources/Perch/IslandState.swift:413`.
- **FR-017**: A global hotkey MUST toggle the island (expand if resting, force-collapse if expanded). Implemented by: `Sources/Perch/IslandState.swift:383` (`toggleIsland`), wired at `Sources/Perch/main.swift:36`.
- **FR-018**: `expand(showing:)` MUST refuse while the screen is locked, and MUST never silently re-light the Cam tab or land on a disabled/non-rail tab — falling back to the first rail tab. Implemented by: `Sources/Perch/IslandState.swift:345`.

**Tab selection and rail membership**

- **FR-019**: The system MUST expose seven tab identities (shelf, media, clipboard, today, shortcuts, cam, bar) with SF-Symbol icons and titles; Bar is a right-click/long-press secondary surface, not a rail destination. Implemented by: `Sources/Perch/IslandState.swift:8` (`enum IslandTab`).
- **FR-020**: Rail membership MUST honor the user's module toggles, always excluding Cam (its mirror lives in the media dashboard) and excluding Shelf when disabled. Implemented by: `Sources/Perch/IslandState.swift:85` (`railTabs`).
- **FR-021**: Tab selection MUST run inside the single `Motion.tabMorph` transaction, and MUST persist the last tab when `rememberLastTab` is on (restored at launch only if still a valid rail tab). Implemented by: `Sources/Perch/IslandState.swift:389` (`selectTab`), restore at `Sources/Perch/IslandState.swift:161`.
- **FR-022**: Swipe cycling MUST step through the rail with wrapping, re-entering the rail at its first tab from a non-rail surface (Bar), and fire a haptic on each step. Implemented by: `Sources/Perch/IslandState.swift:400` (`cycleTab`).
- **FR-023**: A module toggle that removes the active tab MUST move the island to the first available rail tab (never stranding off-rail). Implemented by: `Sources/Perch/IslandObservers.swift:122`.

**Window / panel behavior**

- **FR-024**: The host window MUST be a borderless, non-activating `NSPanel` at `.statusBar` level, transparent, shadowless, joining all spaces and full-screen-auxiliary, that can become key (for text-free interactions) but never main (never stealing focus). Implemented by: `Sources/Perch/IslandWindow.swift:9` (`IslandPanel`).
- **FR-025**: The panel MUST override `constrainFrameRect` to pin its own hand-placed frame, so AppKit does not nudge the notch-centered pre-grown panel back onto the screen (which would shift the hull off-center). Implemented by: `Sources/Perch/IslandWindow.swift:37`.
- **FR-026**: The transparent margin of the pre-grown panel MUST be click-through: hit-testing MUST succeed only inside the live animated hull rect (plus a small slack, widened by `extendHoverArea`). Implemented by: `Sources/Perch/IslandWindow.swift:58` (`HullHitTestView.hitTest`, class at `:46`), inset at `Sources/Perch/IslandWindow.swift:61`.
- **FR-027**: The click-through hit rect MUST track the LIVE springing hull frame (reported from SwiftUI in flipped window coordinates), not the model target, so it follows the animation frame-by-frame. Implemented by: `Sources/Perch/IslandWindow.swift:164` (`hullFrameChanged`), reported at `Sources/Perch/Views/IslandRootView.swift:136`.
- **FR-028**: The panel MUST pre-grow to `maxPanelRect` exactly ONCE on expansion so module-to-module morphs never resize the window (which would rebuild tracking areas and trigger a spurious-`mouseExited` storm). Implemented by: `Sources/Perch/IslandWindow.swift:383` (`resizePanel`), `Sources/Perch/NotchGeometry.swift:73` (`maxPanelRect`).
- **FR-029**: All resting phases MUST share one pre-grown resting panel rect (covering the idle-face chin, compact + its slot, and minimal) so idle↔compact↔sneak transitions never resize the window. Implemented by: `Sources/Perch/IslandWindow.swift:97` (`restingPanelRect`).
- **FR-030**: The panel MUST grow immediately when the target is larger (the spring needs room to draw into) but shrink only after `Motion.closeSettle` has elapsed (and only if still in that phase). Implemented by: `Sources/Perch/IslandWindow.swift:390`.
- **FR-031**: The panel MUST be excluded from screen capture when `hideFromScreenRecording` is on (`sharingType = .none`, else `.readOnly`), updated live. Implemented by: `Sources/Perch/IslandWindow.swift:136`.
- **FR-032**: On lock the panel MUST elevate to the shielding window level and set `canBecomeVisibleWithoutLogin`; on unlock it MUST restore `.statusBar`; a 15-second watchdog MUST re-check the real session-locked state to recover from a dropped (undocumented) unlock notification. Implemented by: `Sources/Perch/IslandWindow.swift:267` (`setLocked`), lock detection `Sources/Perch/IslandWindow.swift:287` (`sessionIsLocked`), and lock notifications at `Sources/Perch/IslandWindow.swift:205`.
- **FR-033**: On a screen-parameters change that alters the detected notch geometry, the controller MUST (debounced 0.5s) tear itself down and let the app delegate build a fresh controller on the new geometry, releasing all process-global monitors/observers/timers. Implemented by: `Sources/Perch/IslandWindow.swift:235` (`screenParametersChanged`), `Sources/Perch/IslandWindow.swift:248` (`teardown`), rebuild wired at `Sources/Perch/main.swift:69`.
- **FR-034**: The screen the island lives on MUST prefer the built-in notched display and fall back to the main screen. Implemented by: `Sources/Perch/NotchGeometry.swift:112` (`preferredScreen`).

**Geometry (pure, unit-tested)**

- **FR-035**: The system MUST compute the collapsed rect to hug the hardware notch exactly (top-anchored, centered on the measured notch center), so idle Perch is fully bezel-occluded and never paints over windows below the bar. Implemented by: `Sources/Perch/NotchGeometry.swift:35` (`collapsedRect`).
- **FR-036**: The system MUST detect the hardware notch from the gap between the two auxiliary top menu-bar areas and center on that measured midpoint (not `screen.midX`); on displays without a notch it MUST fall back to a synthetic 220pt menu-bar-height pill. Implemented by: `Sources/Perch/NotchGeometry.swift:89` (`detect`).
- **FR-037**: The system MUST turn any hull size into a top-anchored, notch-centered window rect via `panelRect(forHull:)`, respecting screens with negative origins. Implemented by: `Sources/Perch/NotchGeometry.swift:59`.
- **FR-038**: The pre-grow rect MUST add a 40pt gutter on the sides and bottom (top stays fused to the bezel) so spring overshoot and the expanded shadow have pixels to draw into. Implemented by: `Sources/Perch/NotchGeometry.swift:69` (`panelGutter`), `Sources/Perch/NotchGeometry.swift:73` (`maxPanelRect`).
- **FR-039**: On a hardware notch the expanded content dead-zone MUST be at least notch width + 24pt (and zero on a synthetic pill), keeping content out of the physically occluded strip. Implemented by: `Sources/Perch/NotchGeometry.swift:56` (`contentDeadZoneWidth`).

**Hull sizing (pure, unit-tested)**

- **FR-040**: The idle hull MUST equal the notch on a real notch (invisible); with the idle face on (real notch only) it MUST add a 28pt visible chin below the notch. Implemented by: `Sources/Perch/IslandMetrics.swift:123` (idle case), `idleFaceLip` at `Sources/Perch/IslandMetrics.swift:40`.
- **FR-041**: The minimal hull MUST grow DOWN only (notch height + 6pt lip), never sideways; on a synthetic pill it renders inside the pill with no lip. Implemented by: `Sources/Perch/IslandMetrics.swift:130` (minimal case), `NotchGeometry.lip` at `Sources/Perch/NotchGeometry.swift:31`.
- **FR-042**: The compact hull MUST hug the notch — wings flanking it plus (only when a transient pill or sneak-peek title needs it) a minimal under-notch slot; steady music stays short (art + EQ only). Implemented by: `Sources/Perch/IslandMetrics.swift:136` (compact case), slot gate `Sources/Perch/IslandState.swift:201` (`compactNeedsSlot`).
- **FR-043**: Every expanded module MUST share ONE uniform expanded size — the media (home) width and a single `expandedHeight` (228pt) — floored to `railFloor` (430pt) and clamped to `maxHull`, so switching tabs never resizes the island. Implemented by: `Sources/Perch/IslandMetrics.swift:175` (`expandedHull`), `railFloor` at `Sources/Perch/IslandMetrics.swift:165`, `expandedHeight` at `Sources/Perch/IslandMetrics.swift:170`.
- **FR-044**: Every reachable hull MUST fit inside the pre-grown `maxHull` (1060×236). Implemented by: `Sources/Perch/IslandMetrics.swift:34` (`maxHull`), enforced by `clamped(...)` at `Sources/Perch/IslandMetrics.swift:180`.
- **FR-045**: The media-tab "Home" dashboard MUST decide its column set and total width from one pure function shared by the hull math and the render path, adding columns greedily (calendar, then weather, then mirror) only while the hull stays within both `maxHull.width` and `screenWidth - 48`, and dropping cheapest-to-lose first (mirror, then weather, then calendar) when they don't all fit. Implemented by: `Sources/Perch/IslandMetrics.swift:72` (`mediaDashboard`), consumed by render at `Sources/Perch/Views/ExpandedContent.swift:122`.
- **FR-046**: The bottom corner radius MUST scale by phase: idle 10 / minimal 12 / compact 16 / expanded 20. Implemented by: `Sources/Perch/IslandMetrics.swift:102` (`bottomRadius`).

**Hull rendering and choreography**

- **FR-047**: The expanded hull MUST be rendered as ONE layer (black background + content) laid out at its DESTINATION footprint with animation stripped, revealed by a TOP-ANCHORED mask whose silhouette is the animating `IslandShape` — so growth reveals top-down (never blooms from center) and content never reflows mid-spring. Implemented by: `Sources/Perch/Views/IslandRootView.swift:63` (`island`), mask at `Sources/Perch/Views/IslandRootView.swift:111`.
- **FR-048**: On a shrink the black box footprint MUST be HELD at the larger size through the close spring (via `heldHull`) so black + hairline + mask collapse together, then settle small once the spring has finished. Implemented by: `Sources/Perch/Views/IslandRootView.swift:26` (`heldHull`), update logic at `Sources/Perch/Views/IslandRootView.swift:200`.
- **FR-049**: Resting surfaces (compact wings / minimal lip / idle face) MUST render as their own clipped hulls OUTSIDE the expand grow-mask (which would erase their small boxes), appearing with a fade on collapse and vanishing instantly on expand. Implemented by: `Sources/Perch/Views/IslandRootView.swift:231` (`restingHull`), content switch at `Sources/Perch/Views/IslandRootView.swift:263`.
- **FR-050**: The island MUST carry no `.animation(value:)` of its own; all phase / tab / resting transitions run inside `withAnimation` transactions issued by `IslandState`, sourced from one `Motion` spring family (open bounces slightly, close is critically damped to zero overshoot at the bezel). Implemented by: `Sources/Perch/Theme.swift:7` (`enum Motion`), `phase(from:to:)` at `Sources/Perch/Theme.swift:39`.
- **FR-051**: Under Reduce Motion every hull transaction MUST degrade to a quick cross-fade (`Motion.reduced`) and the audio-reactive glow MUST hold at zero. Implemented by: `Sources/Perch/Theme.swift:49` (`reduced`), `tabMorph`/`restingMorph`/`expandIn`/`expandOut` at `Sources/Perch/Theme.swift:31-55`; glow gate at `Sources/Perch/Views/IslandRootView.swift:344`.
- **FR-052**: The hull silhouette MUST be a notch-fused shape: a full-width square top meeting the bezel, concave shoulder scoops flaring outward at the top, and continuous-curvature (cubic-smoothed) bottom corners; radius and flare animate with the spring. Implemented by: `Sources/Perch/Views/IslandRootView.swift:364` (`IslandShape`), path builder at `Sources/Perch/Views/IslandRootView.swift:380`.
- **FR-053**: The hull MUST draw an edge hairline (sides + bottom only, no bezel seam) that is hidden in bare idle but returns the moment the idle face is on or any non-idle phase is active. Implemented by: `Sources/Perch/Views/IslandRootView.swift:417` (`EdgeHairline`), visibility at `Sources/Perch/Views/IslandRootView.swift:78`.
- **FR-054**: The drop shadow opacity MUST scale by phase (idle 0 / minimal 0.12 / compact 0.20 / expanded 0.35) and be fully suppressed when the `windowShadow` setting is off. Implemented by: `Sources/Perch/Views/IslandRootView.swift:310` (`shadowOpacity`).
- **FR-055**: An ambient album-art glow MUST render as its own overlay (observing the audio monitor directly so its ~60fps re-renders never touch the hull's sizing layer), appearing only while music plays with live audio, on a visible phase, never under Reduce Motion. Implemented by: `Sources/Perch/Views/IslandRootView.swift:336` (`HullGlow`).

**Expanded interior layout**

- **FR-056**: The expanded interior MUST place the icon rail on the top notch row (tabs clustered left, utilities right, the notch dead-zone as the flexible gap between) then the active module body below with 14pt horizontal / 12pt bottom padding and a 4pt rail-to-body gap. Implemented by: `Sources/Perch/Views/ExpandedContent.swift:7` (`ExpandedIsland`), rail at `Sources/Perch/Views/ExpandedContent.swift:213` (`RailRow`), chrome constants at `Sources/Perch/IslandMetrics.swift:22`.
- **FR-057**: Tab-body switches MUST overlap outgoing and incoming bodies in a ZStack and cross-fade on the morph spring's clock (no VStack-sibling squash). Implemented by: `Sources/Perch/Views/ExpandedContent.swift:16`.
- **FR-058**: The media tab MUST compose its dashboard columns from the same `mediaDashboard` decision the hull uses, with the media column flexing to absorb any hull-vs-content slack and side columns fixed-width and hairline-divided. Implemented by: `Sources/Perch/Views/ExpandedContent.swift:116` (`MediaDashboard`).
- **FR-059**: The dashboard mirror column MUST NOT auto-light the camera on expand (a privacy surface): a tap-to-mirror placeholder shows by default, and collapsing the island reverts it so the next expand never silently re-lights the camera. Implemented by: `Sources/Perch/Views/ExpandedContent.swift:167` (`MirrorColumn`).
- **FR-060**: While expanded, volume/brightness feedback MUST float as a transient chip just under the notch (the compact HUD pill never renders in expanded), gated by `hudShowInOpenNotch`. Implemented by: `Sources/Perch/Views/ExpandedContent.swift:300` (`ExpandedHUDChip`), gate at `Sources/Perch/Views/ExpandedContent.swift:26`.

**Reactive wiring (scoped invalidation)**

- **FR-061**: `IslandState` MUST re-publish only what changes the HULL (phase, tab, counts that drive sizing); continuous streams (1Hz media position, EQ time, HUD levels) MUST be observed by leaf views so a position tick never re-renders the whole island. Implemented by: `Sources/Perch/IslandState.swift:39` (doc), `Sources/Perch/IslandObservers.swift:36` (edge-only sinks).
- **FR-062**: The observer coordinator MUST bridge hull-relevant edges (focus start/stop, media play/stop, HUD/brightness/charge event presence, track change, menu-bar/clip counts, dashboard gate toggles, idle-face toggle) into `restingChanged`/`objectWillChange` and re-fire the phase hook, reflowing the open island on the morph spring. Implemented by: `Sources/Perch/IslandObservers.swift:18` (`bind`).
- **FR-063**: A track change MUST flash a sneak-peek title for `mediaInactivityTimeout` seconds then settle back to art + EQ, gated on the sneak-peek + music-live-activity settings and no-op while expanded/paused; the sneak grows/shrinks the compact hull for the title slot. Implemented by: `Sources/Perch/IslandState.swift:210` (`flashSneakPeek`), `setSneaking` at `Sources/Perch/IslandState.swift:235`.

### Key Entities

- **IslandPhase** (enum): the four presentation states — idle, minimal, compact, expanded. `Sources/Perch/IslandMetrics.swift:6`.
- **IslandTab** (enum): the seven module identities and their icons/titles; drives rail membership and the expanded body. `Sources/Perch/IslandState.swift:8`.
- **IslandState** (`@MainActor` `ObservableObject`): the central state object — owns `phase`, `tab`, the long-lived models (media, clipboard, pomodoro, today, weather, menuBar, hud, brightness, power, lyrics, audio, av), the resting-phase derivation, the settle lock, and all open/close/collapse/tab methods. God node (63 graph edges). `Sources/Perch/IslandState.swift:50`.
- **IslandObservers** (`@MainActor` class): owns the Combine pipelines bridging settings/model/timer edges into `IslandState`, extracted to keep the state object focused. `Sources/Perch/IslandObservers.swift:14`.
- **IslandMetrics** (struct): pure per-phase hull sizing (content-hugging), the media dashboard column decision, radius-per-phase, and the shared chrome constants. Unit-tested. `Sources/Perch/IslandMetrics.swift:13`.
- **NotchGeometry** (`Equatable` struct): pure window geometry — collapsed/glow/panel/max-panel rects, notch detection (measured center + synthetic fallback), dead-zone width, preferred screen. Unit-tested. `Sources/Perch/NotchGeometry.swift:5`.
- **IslandPanel** (`NSPanel` subclass): borderless non-activating floating panel with the frame-constraint override. `Sources/Perch/IslandWindow.swift:9`.
- **HullHitTestView** (`NSView` subclass, flipped): click-through hit-testing gated to the live hull rect. `Sources/Perch/IslandWindow.swift:46`.
- **IslandWindowController** (`@MainActor` class): builds and owns the panel + hosting view, wires the state's callbacks (pointer-inside, phase-change resize, live hull frame), the event monitors (right-click, scroll), the lock/unlock and screen-parameter observers, and the resize discipline. `Sources/Perch/IslandWindow.swift:66`.
- **IslandRootView** (SwiftUI View): the notch-fused hull — the one animating layer (black + content + top-down grow-mask), the held-hull anti-bloom logic, resting surfaces, the idle-face notch strip, hover/tap/long-press/drop gestures, and the HullGlow overlay. `Sources/Perch/Views/IslandRootView.swift:15`.
- **IslandShape / EdgeHairline** (Shapes): the notch-fused silhouette (animatable radius + shoulder flare) and its seam-less stroke variant. `Sources/Perch/Views/IslandRootView.swift:364` / `:417`.
- **HullGlow** (SwiftUI View): the audio-reactive ambient album glow overlay. `Sources/Perch/Views/IslandRootView.swift:336`.
- **ExpandedIsland / RailRow / MediaDashboard / MirrorColumn / ExpandedHUDChip** (Views): the expanded interior — rail + module body, the home dashboard composition, and transient HUD chip. `Sources/Perch/Views/ExpandedContent.swift`.
- **Motion** (enum): the single spring family + choreography timings + Reduce-Motion fallbacks. `Sources/Perch/Theme.swift:7`.
- **Island / Haptics** (enums): the type/color token scale (incl. resolved accent) and the alignment-tick haptic. `Sources/Perch/Theme.swift:75` (`Island`) / `:64` (`Haptics`).
- **NotchDropDelegate** (`DropDelegate`): file-drop-onto-notch → expand-to-Shelf. `Sources/Perch/Views/IslandRootView.swift:471`.
- **FaceEvent** (enum): one-shot idle-face beat (focusEnded / copied). `Sources/Perch/IslandState.swift:48`.

## Constraints, rationale and landmines

**Design rationale (from `docs/plans/2026-06-05-islet-v2-uiux-design.md`)**

- The four-state machine is modeled on Apple HIG Live Activities (minimal / compact / expanded) plus an invisible idle, and calibrated against reference apps (NotchNook, BoringNotch, Alcove, MediaMate). The design principle is "design FROM the black notch outward" — every state is the notch plus flanking or downward growth, one spring family, one shape (§0, §1).
- **Content-hugging, wide-and-short** expanded geometry replaced v1's fixed 580×230 panel — "that wasted-space panel is the core v1 problem." The hull takes only the space its occupant needs (§0, §2).
- **Panel resize discipline (pre-grow once, shape animates)** is explicitly called out as a design principle (graph community "v2 UI/UX Design Spec"): resizing the window rebuilds tracking areas and fires spurious `mouseExited` events, so the panel grows once to `maxHull` and only the SwiftUI shape springs inside it. This is why the expanded hull is uniform across tabs and every reachable hull must fit `maxHull`.
- **One spring family, close never overshoots**: "The single most-hated behavior in this app category is overshoot on CLOSE" — open gets a touch of bounce (damping 0.80, `Sources/Perch/Theme.swift:9`), close is critically damped (damping 1.0, `Sources/Perch/Theme.swift:11`) so it settles flush against the bezel.
- **Scoped invalidation** (graph community "Overhaul Audit & Motion") was a deliberate move off blanket `objectWillChange` — the release build fixed a laggy debug build, and continuous streams were pushed to leaf views.
- Focus/pomodoro was merged into the Today tab as a live activity; a running session surfaces as the minimal glow line (or a compact ring/dot), not its own dead tab (§6.x).
- Bar was demoted to a right-click/long-press secondary surface; Cam is opt-in and never a rail resting destination.

**Platform gotchas / landmines**

- **Lock-screen presence (verified spike, `docs/notes/lockscreen-spike.md`)**: `canBecomeVisibleWithoutLogin = true` + elevating to `CGShieldingWindowLevel()` keeps the resting surfaces visible above the lock shield. The lock/unlock notifications (`com.apple.screenIsLocked` / `...Unlocked`) are **undocumented** and can be dropped — a dropped unlock would strand the panel above every dialog/screenshot forever, so a 15s watchdog re-checks `CGSessionCopyCurrentDictionary()["CGSSessionScreenIsLocked"]`. The island is state-gated to display-only while locked.
- **`constrainFrameRect` override**: without it, AppKit nudges a top-anchored / near-edge window back onto the screen, shifting the pre-grown panel sideways and throwing the hull off the notch center. The transparent gutter living past the screen edge is harmless because it's click-through.
- **Spurious `mouseExited` storm**: any panel resize rebuilds tracking areas and fires a phantom exit even when the cursor never moved — the entire pre-grow-once discipline plus the `isPointerInside` re-check on scheduled collapse exists to defeat this.
- **Screen capture exclusion**: `NSPanel.sharingType = .none` (opt-in via `hideFromScreenRecording`) hides the island from recordings/screenshots; default is `.readOnly`. The notch dead-zone rationale is that screenshots DO show the physically-occluded strip even though eyes don't.
- **Off-center notch**: the true notch center is measured from `auxiliaryTopLeftArea.maxX … auxiliaryTopRightArea.minX`, not `screen.midX`.
- **Idle-face anti-open**: with the face on (real notch), the whole-hull hover/tap gesture is masked to subviews and expansion moves to a notch-strip overlay only, so poking the eyes/chin never opens the island.
- **Reduce Motion**: read from `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`; degrades every transaction to a cross-fade and zeroes the glow.
- **Natural-scrolling normalization**: swipe deltas are sign-normalized via `event.isDirectionInvertedFromDevice`; the collapsed open gesture is direction-agnostic so a user's natural-scrolling preference can't strand it.
- **TCC / entitlements touching this subsystem**: `hideFromScreenRecording` and the Bar mirror rely on Screen Recording permission; the Cam mirror on Camera permission (deferred to tap, never auto-lit). This spec's own logic is permission-free, but it composes surfaces that are gated.

## Test coverage

The pure cores of this subsystem are unit-tested in `Tests/PerchTests/PerchTests.swift`:

- **NotchGeometry** (`NotchGeometryTests`, `Sources/.../PerchTests.swift:4-41`): collapsed rect hugs the notch exactly (no lip over windows), glow lip added on hardware only, dead-zone covers the notch on hardware only, secondary-screen negative origins respected.
- **IslandMetrics** (`IslandMetricsTests`, `:43-212`): per-phase sizes (idle == notch, minimal grows down only, compact hugs and never a 360 slab), synthetic-pill minimal needs no lip, expanded size uniform across all tabs, every reachable hull fits `maxHull`, expanded hulls wide enough for the real rail layout (derived from layout constants), bottom radius per phase, panel rect top-anchored + centered and the pre-grow gutter, resting-phase priority (media > focus; pill/charge wake compact), compact hugs without media, and the media dashboard grows with columns / drops columns / falls back to the 430 floor on a tiny screen.
- **Resting-phase priority** (`testRestingPhasePriority`, `testRestingPhaseNewSignals`, `:133`, `:149`): the pure `IslandState.resting(...)` static is exercised for all signal combinations.
- **Lock screen** (`LockScreenTests`, `:263`): a locked island refuses to expand (display-only) and resumes expanding on unlock.
- **SwipeAccumulator** (`SwipeAccumulatorTests`, `:276`): threshold crossing, opposing-delta cancellation, and reset dropping leftovers — the primitive behind one-step-per-gesture swipe latching.

The AppKit-heavy pieces (the panel, hit-testing, event monitors, the SwiftUI hull animation) are not directly unit-tested; they are exercised manually and via the pure geometry/metrics they consume.

## Known gaps / future

- **Design/code drift in comments vs. shipped numbers**: the design doc (§1) lists compact as `360×40` and the minimal wing max as `~265×40`; the shipped `IslandMetrics` deliberately hugs tighter (compact `max(notch+96, 248)` wide, floor 54 tall with slot; minimal grows down only by `NotchGeometry.lip` = 6pt). The as-built numbers above are authoritative; the doc predates the tighter tuning.
- **Hover dwell / grace values**: the design doc mentions a 60ms dwell debounce and 120ms compact grace; the shipped code uses a user-configurable `settings.hoverDwell` (default 0.2s, Settings range 0...3s — `Sources/Perch/AppSettings.swift:157`, `Sources/Perch/Views/SettingsView.swift:253`) for the dwell and a fixed 0.25s collapse grace.
- **Mic/cam privacy markers in the minimal lip were removed** — `MinimalLip` now only shows the pomodoro glow bar (comment at `Sources/Perch/Views/IslandRootView.swift:433`). AV in-use awareness moved to the idle face.
- **Weather sky-colour expanded background was reverted** (washed out content); only precipitation particles remain as an edge-masked overlay (comment at `Sources/Perch/Views/ExpandedContent.swift:34`).
- **Notification mirroring was dropped** (no stable API) per the overhaul audit (graph community "Overhaul Audit & Motion") — it is not part of the resting/expanded surfaces.
- **Multi-display / gestures / Sparkle** are noted as disabled-pending in prior project memory; the screen-change path here rebuilds on the *preferred* (built-in notched) screen only — the island does not currently follow the pointer to an arbitrary external display.
- **`AirDrop progress` as a minimal activity** is described in the design doc's transition graph but is not a distinct resting signal in the shipped `resting(...)` (only HUD/charge/media/focus drive it).
