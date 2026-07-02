# Feature Specification: Media / Now-Playing

**Feature Branch**: `001-media-nowplaying`
**Created**: 2026-07-01
**Status**: Documented (as-built, v0.5.0)
**Input**: Brownfield reverse-spec of shipped behavior.

> Brownfield spec — documents the shipped implementation as of v0.5.0, not a proposal.

This document describes the Media / Now-Playing subsystem exactly as it behaves today: how Perch discovers what's playing on the Mac, how it renders the compact "wings" and the expanded media dashboard, how it drives transport controls, how it fetches and renders synced lyrics, and the artwork/ambient-glow pipeline. Every requirement cites the real code that implements it.

Scope note: the *volume/brightness HID key interception* (`MediaKey.swift`, `MediaKeyInterceptor.swift`) is a separate subsystem (the HUD/OSD suppression path) and is **out of scope** here except where the compact under-notch slot shares screen space with it. The audio-reactive EQ visualizer's DSP (`AudioDSP`, `AudioLevelMonitor`) is documented as a consumer that drives the compact EQ bars, but its capture/FFT internals belong to the Audio subsystem.

---

## User Scenarios & Testing *(mandatory)*

### User Story 1 - See what's playing, from any app, at a glance (Priority: P1)

A user is listening to music (Spotify, Apple Music, or audio in Safari/YouTube/Podcasts/IINA). Without opening anything or hovering, the collapsed notch grows a small pair of "wings": album art hugging the left shoulder of the camera cutout, a live EQ visualizer on the right, and — briefly after each track change — the track title/artist scrolling in a marquee under the notch. The instant a new track starts (from *any* app), the display updates.

**Why this priority**: This is the reason the subsystem exists — an always-on, app-agnostic now-playing readout is the core Dynamic-Island value proposition. It works with zero interaction.

**Independent Test**: Start playback in Spotify, then switch a track in Safari's YouTube tab; the compact wings appear and the art/title update within a beat without touching Perch.

**Acceptance Scenarios**:

1. **Given** the MediaRemote stream is entitled and music is playing in any app, **When** the track changes, **Then** the title, artist, album, artwork, and elapsed/duration update from a pushed JSON diff (no polling).
2. **Given** music is playing, **When** the user does nothing, **Then** the collapsed island shows album art + animated EQ bars flanking the notch, and the marquee title only during the brief post-track-change "sneak peek."
3. **Given** playback stops, **When** 3 seconds elapse without resuming, **Then** the wings linger for that window (so track gaps / quick pauses don't slam the island shut) and only then collapse.
4. **Given** the current track carries no artwork, **When** an authoritative payload arrives, **Then** the previous cover is cleared rather than lingering.

---

### User Story 2 - Control playback from the notch (Priority: P1)

A user expands the island to the Media tab and sees the full now-playing card: large artwork, title/artist, a scrubbable progress bar with time labels, and a transport row (shuffle · previous · play/pause · next · like). Tapping play/pause, skipping tracks, dragging the scrubber, toggling shuffle or "loved" all act on whatever app is the now-playing source.

**Why this priority**: Reading now-playing is table stakes; *controlling* it without leaving the current app is the primary interactive payoff.

**Independent Test**: Expand the Media tab while a song plays, drag the scrubber to 50%, press next, press play/pause — playback in the source app responds each time.

**Acceptance Scenarios**:

1. **Given** the stream is active, **When** the user presses play/pause, **Then** a `togglePlayPause` command is sent and the local ticker flips optimistically (confirmed/corrected by the next diff).
2. **Given** the stream is active, **When** the user drags the scrubber and releases at fraction *f*, **Then** the source seeks to *f × duration* (adapter seek takes microseconds) and the local anchor jumps optimistically.
3. **Given** the source is Spotify or Apple Music, **When** the user toggles shuffle, **Then** shuffle is flipped via AppleScript (MediaRemote has no shuffle send); for browsers/other players it is a no-op.
4. **Given** the source is Apple Music, **When** the user toggles "like," **Then** the current track's `loved` flag is flipped via AppleScript; for Spotify/other sources it is a no-op (the heart fill is a local optimistic hint).
5. **Given** the MediaRemote stream is unavailable, **When** the user presses a transport control, **Then** the command routes through AppleScript (`playpause` / `next track` / `previous track` / `set player position`) on the running Spotify/Music app.

---

### User Story 3 - Follow the lyrics, karaoke-style (Priority: P2)

With lyrics enabled, the expanded media card shows a 3-line karaoke window under the artist — the line just sung (dim), the line being sung now (bright, may wrap), and the next line (dim) — advancing in time with playback. If no synced lyrics exist for the track (or it's instrumental, plain-text-only, a network miss, or lyrics are off), the card simply stays clean.

**Why this priority**: A delightful, differentiated feature, but strictly additive — it degrades to nothing and never blocks now-playing.

**Independent Test**: Enable lyrics, play a well-known song present on LRCLIB; a skeleton appears, then three lyric lines that advance with the scrubber.

**Acceptance Scenarios**:

1. **Given** lyrics are enabled and a track changes, **When** the metadata is non-empty, **Then** Perch fetches synced lyrics from LRCLIB (exact match by cleaned title+artist+duration, then fuzzy search fallback), keyed and cached once per track.
2. **Given** synced lyrics resolved, **When** playback advances, **Then** the karaoke window shows previous/current/next by binary-searching the sorted timed lines against the current position.
3. **Given** the fetch returns nothing, is instrumental, is plain-text-only, or the network fails, **When** the card renders, **Then** it shows nothing (fail-quiet) — a skeleton only shows while `.loading`.
4. **Given** a transient network failure, **When** the same track plays again, **Then** the fetch retries (only genuine answers and genuine misses are cached, never `.offline`).

---

### User Story 4 - Now-playing while the Mac is locked (Priority: P3)

While the screen is locked, the compact now-playing wings can remain visible above the lock screen (display-only), kept fresh by the push stream without AppleScript.

**Why this priority**: A "moat" nicety proven feasible by a spike; display-only, interactivity intentionally not attempted.

**Independent Test**: Lock the Mac with music playing; the wings stay visible and update on track change; transport taps are not expected to work.

**Acceptance Scenarios**:

1. **Given** music is playing and the screen locks, **When** a track changes, **Then** the wings update from the stream (no AppleScript dependency mid-lock).
2. **Given** the island is locked, **When** the user attempts to interact, **Then** the locked island is display-only — `expand()` is a no-op while locked and locking collapses any open island (`IslandState.swift:346`/`:342`; asserted by `LockScreenTests.testLockedIslandIsDisplayOnly`).

---

### Edge Cases

- **Track-change scrubber jank**: On a track change, the adapter often re-sends the new title in a diff still carrying the *previous* track's `elapsed`/`timestamp` and a momentarily stale/zero `duration`. Applying that verbatim jumps the bar forward then snaps to zero. `resolveTiming` guards this: on a change it trusts the snapshot only when the timestamp is fresh (<4s) AND elapsed fits the duration; otherwise it restarts at 0 keeping the last good duration (never collapsing to a 1s stub). Same-track diffs pass straight through. (`Sources/Perch/MediaBridge.swift:206`)
- **Pipe in metadata (AppleScript path)**: The `state|title|artist|position|duration` payload is parsed anchored from the END so a `|` inside the artist survives; a `|` inside the title still bleeds (accepted — no escaping). (`Sources/Perch/MediaBridge.swift:421`)
- **Spotify vs Music duration units**: Spotify reports duration in milliseconds, Apple Music in seconds; the parser divides by 1000 only for Spotify. (`Sources/Perch/MediaBridge.swift:421`)
- **Artwork flicker**: The MediaRemote framework often unloads then reloads artwork; the adapter carries the old artwork forward across a same-identity diff so the cover doesn't blink. (`vendor/mediaremote-adapter/src/adapter/stream.m:326`)
- **Oversized artwork**: Artwork payloads ≥ 10 MB are dropped (both stream base64 and the Spotify CDN fetch). (`Sources/Perch/MediaRemoteStream.swift:196`, `Sources/Perch/MediaBridge.swift:460`)
- **"Peculiar media" (TIDAL)**: Some players (only TIDAL known) update artist after title, momentarily mislabeling a track; the adapter has an opt-in debounce for `com.tidal.desktop` — **not wired on by Perch's Swift caller** (Perch streams plain `stream` with no options). (`vendor/mediaremote-adapter/src/adapter/stream.m:176`)
- **Bare `swift run`**: With no `.app` bundle there is no adapter script/framework in Resources → probe returns false → AppleScript fallback. (`Sources/Perch/MediaRemoteStream.swift:51`)
- **Stream host dies**: The perl host quitting (player quit / system pressure) triggers respawn with capped exponential backoff; >5 rapid respawns gives up and falls back to AppleScript rather than fork-bombing perl. (`Sources/Perch/MediaRemoteStream.swift:107`)
- **Empty title / "Nothing playing"**: A payload with no `title` key means nothing is playing; the bridge clears all fields. (`Sources/Perch/MediaRemoteStream.swift:200`, `Sources/Perch/MediaBridge.swift:147`)
- **LRC fractional seconds**: `[mm:ss.xx]` is centiseconds, `[mm:ss.xxx]` is milliseconds; the parser scales by digit count. Blank-text lines are kept (gap markers). An `[offset:±ms]` tag shifts all lines — the offset ms are SUBTRACTED from each line's time, so a **positive** offset makes lines fire **earlier** in playback (verified by `LyricsTests.testLRCParserTimesSortsKeepsBlanksAndOffset`: `[offset:+500]` maps a 9.5 s line to 9.0 s). Note the in-code comment says "positive shifts later," which is inverted relative to the actual math/test. (`Sources/Perch/LyricsModels.swift:34`, `:67`)

---

## Requirements *(mandatory)*

### Functional Requirements

#### Source discovery & stream lifecycle

- **FR-001**: The system MUST prefer a real-time, push-based, app-agnostic now-playing source (the vendored MediaRemote adapter driven through `/usr/bin/perl`) over AppleScript polling whenever the adapter is present and entitled.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:93` (`startAmbientPolling`), `Sources/Perch/MediaRemoteStream.swift:78` (`start`/`spawn`).

- **FR-002**: The system MUST verify entitlement before attaching by running the adapter's own `test` self-check (exit 0 = mediaremoted will talk to us) off the main actor, and MUST fall back to AppleScript polling when the probe fails or the adapter resources are missing.
  *Implemented by:* `Sources/Perch/MediaRemoteStream.swift:62` (`probe`), `Sources/Perch/MediaRemoteStream.swift:51` (`locateResources`), `Sources/Perch/MediaBridge.swift:95`.

- **FR-003**: The system MUST guard against double-attach during the async probe window (a re-entrant `startAmbientPolling` must not spawn a second stream) using a synchronously-set `isAttaching` flag.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:53`, `Sources/Perch/MediaBridge.swift:94`.

- **FR-004**: The system MUST line-buffer the perl process's stdout, parse each JSON line, and treat full payloads as REPLACE (an empty one = "nothing playing") and diffs as an overlay where a JSON `null` value means the key was REMOVED.
  *Implemented by:* `Sources/Perch/MediaRemoteStream.swift:155` (`consume`), `:171` (`parseLine`), `:180` (`merge`).

- **FR-005**: The system MUST respawn the stream on unexpected host exit with capped exponential backoff (base 3s, ×2, cap 60s), reset the respawn counter after a run longer than 30s, and give up after 5 rapid respawns — firing `onUnavailable` so the owner drops to AppleScript instead of going dark.
  *Implemented by:* `Sources/Perch/MediaRemoteStream.swift:107` (`terminationHandler`), give-up-after-5 at `:118`, backoff formula (`min(3 · 2^n, 60)`) at `:124`, 30 s reset at `:117`.

- **FR-006**: The system MUST tear down the long-lived perl stream synchronously at app termination so the child never survives as an orphan.
  *Implemented by:* `Sources/Perch/MediaRemoteStream.swift:85` (`stop`, `queue.sync` by design), `Sources/Perch/MediaBridge.swift:140` (`shutdown`).

- **FR-007**: When the stream is active, the system MUST NOT run AppleScript polling; an in-flight AppleScript readback that completes after the stream attaches MUST NOT clobber the pushed data.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:78`, `:285`, `:329`.

#### Now-playing snapshot & scrubber timing

- **FR-008**: The system MUST publish title, artist, album, isPlaying, artwork, elapsed/duration, source display name, and source bundle id from the merged stream payload; the "honest" source name MUST be the parent application bundle id when a browser/helper player reports one.
  *Implemented by:* `Sources/Perch/MediaRemoteStream.swift:190` (`snapshot`), `Sources/Perch/MediaBridge.swift:147` (`apply`), `:181`.

- **FR-009**: The system MUST advance the scrubber position between stream diffs with a local 1 Hz ticker computing `elapsed + (now − anchorAt)` while playing, clamped to `[0, duration]`, with no IPC.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:124` (ticker), `:189` (`tickPosition`).

- **FR-010**: The system MUST resolve scrubber timing through a track-change guard so a stale title-only diff cannot drag the bar with the previous track's timing: on a real track change, trust the snapshot only when its timestamp is fresh (<4s) AND elapsed ≤ duration+1; otherwise restart at 0 keeping the last good duration.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:206` (`resolveTiming`), keyed on `title|artist|album` (`:167`).

- **FR-011**: The system MUST replace artwork (even with nil) only on authoritative payloads (a full payload, or a diff that carried `artworkData`); art-less diffs MUST keep the currently displayed cover.
  *Implemented by:* `Sources/Perch/MediaRemoteStream.swift:162` (`artworkChanged`), `:190`, `Sources/Perch/MediaBridge.swift:178`.

- **FR-012**: The system MUST reject artwork payloads of 10 MB or larger.
  *Implemented by:* `Sources/Perch/MediaRemoteStream.swift:196`.

#### Transport & seek

- **FR-013**: The system MUST send transport commands (play/pause, next, previous) as short-lived `send <id>` perl invocations when the stream is active, using command ids `togglePlayPause=2 / nextTrack=4 / previousTrack=5` (matching the adapter's `MRACommand`), and MUST route the same actions through AppleScript when the stream is inactive.
  *Implemented by:* `Sources/Perch/MediaRemoteStream.swift:225` (`Command` enum: `togglePlayPause=2`/`nextTrack=4`/`previousTrack=5` at `:226`–`:228`), `:231` (`send`), `Sources/Perch/MediaBridge.swift:221`–`240`; adapter `MRACommand` enum `vendor/mediaremote-adapter/include/MediaRemoteAdapter.h:75`–`93` (`kMRATogglePlayPause=2` at `:78`).

- **FR-014**: On play/pause the system MUST optimistically flip the local playing state and re-anchor the ticker so the scrubber pauses immediately, then let the next diff confirm/correct.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:221`.

- **FR-015**: The system MUST support seeking to a fraction of the track: on the stream path via the adapter's `seek` (converting seconds → MICROSECONDS) with an optimistic anchor; on the AppleScript path via `set player position`. Seek MUST be a no-op when duration ≤ 0.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:269` (`seek`), `Sources/Perch/MediaRemoteStream.swift:236` (`seek(toSeconds:)`), adapter `vendor/mediaremote-adapter/src/adapter/seek.m:14`.

- **FR-016**: The system MUST toggle shuffle via AppleScript on Spotify or Apple Music only (MediaRemote exposes no shuffle send in this integration), and be a silent no-op for browsers/other players.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:245` (`toggleShuffle`).

- **FR-017**: The system MUST toggle the "loved" flag via AppleScript on Apple Music only (Spotify exposes no such scripting), best-effort; the heart's fill is a local optimistic hint.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:257` (`toggleLike`, Music-only guard at `:258`), heart optimistic fill + toggle `Sources/Perch/Views/Modules.swift:310`–`313`.

#### AppleScript fallback path

- **FR-018**: When no stream is active, the system MUST poll the running Spotify/Music app via an `osascript` subprocess run off-main (never `NSAppleScript` on the MainActor, which hitches the island springs), at a slow ambient gear (~3s when the stream never attached; 2s default via `startPolling`) and a faster gear while the Media tab is open, with only one poll in flight at a time.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:284` (`refresh`), `:348` (`runOsascript`), `:77` (`startPolling`), `:320` (`refreshInFlight`).

- **FR-019**: The system MUST detect the active player by checking `NSWorkspace` running apps for Spotify (`com.spotify.client`) or Apple Music (`com.apple.Music`) — a free check — and only issue an AppleScript round-trip when one is running; otherwise show a "Nothing playing / Open Music or Spotify" state.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:70` (`activePlayer`), `:286`.

- **FR-020**: The system MUST parse the AppleScript payload `state|title|artist|position|duration` anchored from the end (so a pipe in the artist survives) and convert duration from milliseconds only for Spotify.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:421` (`parseNowPlaying`).

- **FR-021**: On the AppleScript path the system MUST fetch artwork only on track change and off-main: Spotify via its `artwork url` (HTTPS-only, capped) fetched over URLSession; Apple Music by hex-decoding the raw `«data …»` descriptor bytes returned by osascript. Stale/superseded fetches MUST be dropped.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:443` (`fetchArtworkIfTrackChanged`), `:481` (`decodeDescriptorHex`).

- **FR-022**: The system MUST escape backslashes and double quotes before interpolating any string into an AppleScript double-quoted literal.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:19` (`escapeAS`).

#### Artwork tint / ambient glow

- **FR-023**: The system MUST derive a saturation-boosted, brightness-floored average colour ("tint") from the current artwork to drive the hull's ambient glow, computing the heavy `CIAreaAverage` off the main actor and passing only Sendable data across the actor boundary; `nil` when there is no art.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:376` (`updateTint`), `:385` (`averageRGB`), `:402` (`boosted`).

#### Compact wings (collapsed live activity)

- **FR-024**: The system MUST render the collapsed live activity as album art hugging the notch's left shoulder and an EQ visualizer on the right, appearing automatically when music plays (no hover), sized to clear the hull's rounded corners.
  *Implemented by:* `Sources/Perch/Views/CompactNowPlaying.swift:28`, `:261` (`CompactArtwork`), `:310` (`EQBars`).

- **FR-025**: The system MUST treat the under-notch line as a single slot with a strict priority — brightness/volume HUD pill > charge pill > sneak-peek marquee title — keeping the marquee mounted underneath transient pills so its scroll position survives a volume tap, and rendering the slot only when something occupies it.
  *Implemented by:* `Sources/Perch/Views/CompactNowPlaying.swift:55`, `:89` (`transientPill`).

- **FR-026**: The system MUST briefly "sneak peek" the track title (marquee) after a track change, then settle back to art + EQ only; the sneak is gated on the live-activity and sneak-peek settings, playback, and not being expanded.
  *Implemented by:* `Sources/Perch/IslandState.swift:55`, `:210` (sneak trigger), `Sources/Perch/Views/CompactNowPlaying.swift:55`.

- **FR-027**: The system MUST keep the compact wings present for a 3-second linger after playback stops so track gaps/quick pauses don't collapse and reopen the island (`mediaPresent` = live-activity setting AND (playing OR within linger)).
  *Implemented by:* `Sources/Perch/IslandState.swift:122` (`lingerUntil`), the 3 s window set at `:304` (`lingerUntil = Date().addingTimeInterval(3)`), `:194` (`mediaPresent`).

- **FR-028**: The marquee MUST scroll a single direction (30 pt/s, 24 pt gap, 2 s lead hold) with faded edges only when the text overflows, centering statically when it fits, and MUST fall back to a static centered label under Reduce Motion.
  *Implemented by:* `Sources/Perch/Views/CompactNowPlaying.swift:384` (`MarqueeText`).

- **FR-029**: The EQ bars MUST animate four bars while playing and settle to a low rest when paused, driven by live FFT bands (log-spaced indices `[1,3,4,6]`) when live audio is available and by a deterministic 30fps sine simulation otherwise, and MUST render static staggered bars under Reduce Motion (no reaction to audio).
  *Implemented by:* `Sources/Perch/Views/CompactNowPlaying.swift:310` (`EQBars`), `:327` (`bandIndices`), `:352` (`liveHeight`), `:372` (`barHeight`).

- **FR-030**: The compact artwork MUST show a blurred/dimmed "lighting bloom" copy behind the thumb only when there is real artwork AND playback is active, gently scale up on play, and hold static under Reduce Motion.
  *Implemented by:* `Sources/Perch/Views/CompactNowPlaying.swift:261` (`CompactArtwork`).

#### Expanded media dashboard

- **FR-031**: The expanded Media tab MUST present the full now-playing card (artwork, title/artist, scrubbable progress bar with `m:ss` time labels, and a transport row); the card (`MediaView`) is the always-present member of the `MediaDashboard` layout, which may also add optional calendar/weather/mirror side columns.
  *Implemented by:* `Sources/Perch/Views/ExpandedContent.swift:61` (tab → `MediaDashboard`), `:116` (`MediaDashboard`), `:136` (`MediaView` always present), the card body `Sources/Perch/Views/Modules.swift:143` (`MediaView`), `:273` (`MediaTransport`), scrubber `Sources/Perch/Views/Modules.swift:425` (`ScrubBar`).

- **FR-032**: The scrubber MUST be draggable (drag updates a local fraction and thickens the bar; release seeks to that fraction), show the dragged time while dragging, and be disabled when duration ≤ 0.
  *Implemented by:* `Sources/Perch/Views/Modules.swift:425` (`ScrubBar`), drag/thicken/release at `:452`–`:465`, `disabled` at `:474`.

- **FR-033**: The transport row MUST render buttons in the user's configured order (`shuffle · previous · playPause · next · favorite`), skipping unknown keys and falling back to the canonical order when empty, with play/pause the largest.
  *Implemented by:* `Sources/Perch/Views/Modules.swift:273` (`MediaTransport`), `:280` (`defaultOrder`), `:293` (`resolvedOrder`).

- **FR-034**: The system MUST format playback times as `m:ss`.
  *Implemented by:* `Sources/Perch/MediaBridge.swift:436` (`timeString`).

#### Lyrics

- **FR-035**: The system MUST fetch synced lyrics from LRCLIB (`lrclib.net`, no key/rate limit) keyed once per track by lowercased `title|artist|rounded-duration`, no-op on repeats, gated behind the `showLyrics` setting and non-empty title/artist.
  *Implemented by:* `Sources/Perch/LyricsService.swift:46` (`update`), `Sources/Perch/IslandState.swift:230` (`refreshLyrics`).

- **FR-036**: Lyrics fetch MUST try an exact `/api/get` match first (cleaned title + artist + duration; album intentionally OMITTED because Spotify album names rarely match), then a fuzzy `/api/search` fallback that, among candidates carrying synced lyrics, picks the one whose duration is closest to the track; failing any synced candidate it falls back to the first result with plain lyrics, else the first result of any kind, else `.none`.
  *Implemented by:* `Sources/Perch/LyricsService.swift:92` (`fetch`), `:105` (`get`), `:130` (`search`), fallback chain `:143`–`146`.

- **FR-037**: The system MUST clean match-breaking suffixes from the title/artist before lookup — `(…)`/`[…]` groups, `- From …`, `feat./ft./featuring …`.
  *Implemented by:* `Sources/Perch/LyricsService.swift:169` (`clean`).

- **FR-038**: The system MUST cache real answers (including genuine misses) but NOT transient network/decode failures (`.offline`), so a failed lookup retries next time the track plays; cache is capped at 200 entries.
  *Implemented by:* `Sources/Perch/LyricsService.swift:66`, `:21` (`countLimit`).

- **FR-039**: The system MUST parse LRC into timed lines sorted ascending, keeping blank gap lines, interpreting `[mm:ss.xx]` as centiseconds and `[mm:ss.xxx]` as milliseconds, and honoring an `[offset:±ms]` tag (the offset is SUBTRACTED from each line time, so a positive offset shifts lines *earlier* — the in-code comment's "positive = later" is inverted; the test `LyricsTests.testLRCParserTimesSortsKeepsBlanksAndOffset` confirms `[offset:+500]` → −0.5 s).
  *Implemented by:* `Sources/Perch/LyricsModels.swift:34` (`LRCParser.parse`), subtraction at `:67`.

- **FR-040**: The system MUST expose a 3-line karaoke window (previous/current/next) at a given playback position via binary search over the sorted lines, skipping blank lines, with `current` nil before the first line (first line shown as `next`).
  *Implemented by:* `Sources/Perch/LyricsService.swift:32` (`window(at:)`), `:24` (`displayLines`).

- **FR-041**: The lyrics view MUST render the karaoke window only for `.synced` state (current line bright and may wrap to 2 lines; neighbors dim), a skeleton only while `.loading`, and NOTHING for every other state (`.idle`/`.plain`/`.instrumental`/`.none`/`.offline`) — fully fail-quiet.
  *Implemented by:* `Sources/Perch/Views/Modules.swift:216` (`LyricsView`), `Sources/Perch/LyricsModels.swift:19` (`LyricsState`).

- **FR-042**: The lyrics HTTP request MUST use a 15 s timeout and a descriptive `User-Agent` (`Perch/<version> (macOS notch app)`).
  *Implemented by:* `Sources/Perch/LyricsService.swift:160` (`request`).

#### Lock screen

- **FR-043**: The locked island MUST be display-only for now-playing (no interactive transport while locked): the runtime guard is that `expand()` short-circuits when `isScreenLocked`, and entering the locked state collapses any open island; the window level is raised to the shielding-window level so the wings stay visible above the lock screen.
  *Implemented by:* `Sources/Perch/IslandState.swift:346` (`expand()` guard `!isScreenLocked`), `:340`–`:343` (`screenLocked(_:)` sets `isScreenLocked` + `collapseNow()`), `:338` (`isScreenLocked`); OS lock notification forwarded at `Sources/Perch/IslandWindow.swift:268` (`setLocked` → `state.screenLocked`) with the shield level set at `:270`; verified by `Tests/PerchTests/PerchTests.swift:265` (`LockScreenTests.testLockedIslandIsDisplayOnly`); design rationale in `docs/notes/lockscreen-spike.md`. (VERIFIED — the lock/display-only wiring lives in `IslandState`, forwarded by `IslandWindow`; there is no separate expandable interactive path while locked.)

---

### Key Entities

- **MediaBridge** (`@MainActor` `ObservableObject`, `Sources/Perch/MediaBridge.swift`): the single published now-playing surface for the UI (title/artist/album/isPlaying/artwork/artworkTint/position/duration/source). Owns source selection (stream vs AppleScript), the position ticker + timing guard, transport/seek, artwork fetch, and tint derivation. God node (49 edges in the graph report).
- **MediaRemoteStream** (`Sources/Perch/MediaRemoteStream.swift`): manages the long-lived `/usr/bin/perl stream` process — spawn/respawn/stop, line-buffering, JSON parse/merge, and `Snapshot` publication on the main queue; also the static `send`/`seek`/`probe` helpers.
- **MediaRemoteStream.Snapshot** (struct): value snapshot delivered to the bridge — has-item, title/artist/album, playing, elapsed+elapsedAt, duration, app/parent bundle id, artwork + `artworkAuthoritative`.
- **MediaBridge.Timing** (struct) & **MediaBridge.NowPlaying** (struct): the pure timing-resolution result and the parsed AppleScript payload, both unit-tested.
- **LyricsService** (`@MainActor` `ObservableObject`, `Sources/Perch/LyricsService.swift`): fetches/caches LRCLIB lyrics, publishes `LyricsState`, and exposes `window(at:)`.
- **LyricsState** (enum): `idle / loading / synced([LyricLine]) / plain(String) / instrumental / none / offline`.
- **LyricLine** / **LyricWindow** (structs, `Sources/Perch/LyricsModels.swift`): a timed line, and the previous/current/next karaoke triple.
- **LRCParser** (enum, pure static, `Sources/Perch/LyricsModels.swift`): LRC text → sorted `[LyricLine]`.
- **CompactNowPlaying / CompactArtwork / EQBars / MarqueeText** (SwiftUI views, `Sources/Perch/Views/CompactNowPlaying.swift`): the collapsed wings.
- **MediaDashboard / MediaTransport / LyricsView** + the scrubber (SwiftUI, `Sources/Perch/Views/ExpandedContent.swift`, `Sources/Perch/Views/Modules.swift`): the expanded card.
- **mediaremote-adapter** (vendored ObjC + perl, BSD-3-Clause, `vendor/mediaremote-adapter/`): `mediaremote-adapter.pl` loads `MediaRemoteAdapter.framework` via `DynaLoader`; `adapter_stream`/`adapter_get`/`adapter_send`/`adapter_seek`/`adapter_test` call the private MediaRemote API and emit JSON. Key units: `now_playing.m` (payload conversion), `keys.m` (payload keys + mandatory/identifying key sets), `stream.m` (notifications → diff lines, same-identity artwork carry-forward, peculiar-media debounce), `Debounce.m`.

---

## Constraints, rationale and landmines

**Why the perl bridge (WHY, from `docs/notes/mediaremote-spike.md` + `README.md`):** After macOS 15.4, Apple gated the private MediaRemote framework behind an entitlement. `ungive/mediaremote-adapter` sidesteps this without SIP changes or entitlement spoofing: `/usr/bin/perl` is an Apple platform binary whose bundle id `com.apple.perl` passes mediaremoted's entitlement check, so a perl process that `DynaLoader`-loads the small adapter framework can call the private API legitimately. This beats the AppleScript bridge on four axes: **any app** (Safari/YouTube, Podcasts, IINA — not just Spotify/Music), **push not poll** (instant track changes, no 3s osascript churn), **inline artwork** (`artworkData` base64, no CDN/descriptor dance), and **richer state** (elapsed/duration/playbackRate every payload). Verified GO on macOS 26 / Tahoe (2026-06-05).

**Private API by proxy — the canary.** Apple could close the perl loophole in any release. The adapter's `test` command is the canary (`probe()`); the AppleScript fallback stays fully wired and is auto-selected on a non-zero exit. Rapid stream respawn failures also fall back rather than fork-bombing perl.

**Bundle/build coupling.** The adapter framework is compiled with bare `clang` (no cmake) and, together with the perl script + LICENSE, staged into `Perch.app/Contents/Resources/` by `scripts/run.sh`. `MediaRemoteStream.locateResources()` looks for them under `Bundle.main.resourcePath`; a bare `swift run` has no bundle → nil → AppleScript fallback. (`scripts/run.sh:46`–`49` stage the perl script + framework into Resources; launch via signed `.app` + `open` at `:53`/`:59`; `Sources/Perch/MediaRemoteStream.swift:51`)

**TCC / Automation permissions.** The AppleScript fallback controls Spotify/Music via Apple Events; first use prompts for Automation consent per app. Perch is launched as a signed `.app` (via `open`) precisely so it is its own TCC "responsible process" and those prompts actually appear (shell-launched/ad-hoc-signed binaries get silently denied and TCC grants reset each build). Apple Events from the `osascript` subprocess attribute to Perch (the responsible parent) and are covered by the same grant. (`scripts/run.sh:1`, `Sources/Perch/MediaBridge.swift:263`, `:348`)

**MainActor / spring-hitch discipline.** `NSAppleScript` on the MainActor stalled the island springs (~100ms per track change), so *all* AppleScript work (poll, controls, both players' artwork) runs through an off-main `osascript` subprocess; the heavy `CIAreaAverage` tint also runs off-actor with only Sendable values crossing back. Only one poll is allowed in flight.

**Orphan-process hazard.** `MediaRemoteStream.stop()` is synchronous by design (`queue.sync`) — an async hop lost the race against process exit at app termination and left an orphaned perl child (observed live). (`Sources/Perch/MediaRemoteStream.swift:85`)

**Timing semantics.** The adapter computes live elapsed as `elapsedTime + (now − timestamp) × playbackRate`; Perch instead consumes raw `elapsedTime`/`timestamp` and re-derives locally through `resolveTiming` + the 1 Hz ticker to defeat the track-change jank. Adapter seek takes MICROSECONDS; the send command ids are the adapter's `MRACommand` numbering. (`vendor/mediaremote-adapter/src/adapter/now_playing.m:26`, `vendor/mediaremote-adapter/src/adapter/seek.m:14`)

**License discipline.** The adapter is BSD-3-Clause; attribution is required and the LICENSE ships in Resources. Perch reimplements-never-copies-GPL as a project rule (per the graph report). (`vendor/mediaremote-adapter/VENDOR.md`, `scripts/run.sh:47`)

**Lock-screen presence (from `docs/notes/lockscreen-spike.md`).** Shielding-window level (`CGShieldingWindowLevel()`, `IslandWindow.swift:270`) + `canBecomeVisibleWithoutLogin` (`IslandWindow.swift:204`) puts the wings above the lock screen; display-only is *enforced* in code (not merely presumed): `IslandState.expand()` returns early while `isScreenLocked`, and locking calls `collapseNow()`. Pairs with the stream so now-playing stays fresh without AppleScript mid-lock.

---

## Test coverage

Pure/deterministic cores are unit-tested in `Tests/PerchTests/`; the process/UI/network layers are not (they require a live perl host, running players, or the network):

- **MediaRemoteStream pure logic** (`PerchTests.swift:213`, `MediaRemoteStreamTests`): `parseLine` (accepts `type:"data"`, ignores others/garbage), `merge` (full=replace, diff=overlay, `null`=key removal), `snapshot` mapping incl. empty payload → no item.
- **MediaBridge payload parsing** (`PerchTests.swift:301`, `MediaParseTests`): Spotify ms→s conversion, Music seconds, pipe-in-artist survival, malformed→nil, `timeString`.
- **MediaBridge timing guard** (`PerchTests.swift:334`): same-track pass-through, track-change with stale timing restarts at 0 keeping last duration, track-change with fresh/consistent timing trusted.
- **Artwork descriptor decode** (`PerchTests.swift:618`, `DescriptorHexTests`): valid `«data tdta…»` → bytes; malformed / odd-length / no-descriptor → nil.
- **Lyrics** (`PerchTests.swift:776`, `LyricsTests`): `LRCParser` sort/blank-keep/offset/centisecond parsing, ignores untagged lines; `LyricsService.clean` strips match-breaking suffixes and leaves clean titles untouched.
- **Lock screen** (`PerchTests.swift:264`, `LockScreenTests.testLockedIslandIsDisplayOnly`).
- **Media-key decoder** (`Tests/PerchTests/MediaKeyTests.swift`): the *adjacent* volume/brightness HID decoder — out of this subsystem's scope but shares the compact under-notch slot.

Not unit-tested (integration/manual only): perl spawn/respawn/backoff, the entitlement probe, live stream JSON round-trips, AppleScript control/artwork round-trips, LRCLIB network fetch, `averageRGB`/`boosted` tint math, and all SwiftUI rendering.

---

## Known gaps / future

- **Peculiar-media debounce not enabled.** The adapter supports an opt-in `--experimental-peculiar-debounce:com.tidal.desktop` (and a `--debounce=N`) to fix players (only TIDAL known) that update artist after title, but Perch's Swift caller spawns plain `stream` with no options, so a TIDAL track change can momentarily show a mismatched artist. The adapter also carries a `FIXME` to generalize this to any bundle id (`stream.m:174`), plus a separate longer-standing `FIXME` block on the peculiar-media problem itself near the file tail (`:519`). (`Sources/Perch/MediaRemoteStream.swift:98`, `vendor/mediaremote-adapter/src/adapter/stream.m:174`, `:519`)
- **No shuffle/like via MediaRemote.** Shuffle and like route only through AppleScript (Spotify: shuffle only; Music: shuffle + loved), so they are no-ops for browser/other sources even though those work for play/pause/skip via the stream. The adapter *does* expose `shuffle`/`repeat`/`speed`/`toggleShuffle` commands that Perch does not wire. The adapter's `send.m` also carries a TODO to implement like/unlike by reading track/station identifiers. (`Sources/Perch/MediaBridge.swift:245`, `vendor/mediaremote-adapter/src/adapter/send.m:33`)
- **Title-pipe bleed (AppleScript path only).** A `|` inside a track *title* still corrupts parsing on the AppleScript fallback (fields are unescaped; only the artist is protected by end-anchoring). Acceptable per the code comment. (`Sources/Perch/MediaBridge.swift:417`)
- **Plain-text lyrics unused.** LRCLIB `plainLyrics`-only results resolve to `.plain` but the card renders nothing for that state (can't sync a single line); plain-lyric display is not implemented. (`Sources/Perch/LyricsModels.swift:22`, `Sources/Perch/Views/Modules.swift:225`)
- **Rich metadata ignored.** The adapter emits many extra fields (genre, composer, queue/track/disc counts, isLiked/isBanned, chapter data, mediaType); Perch consumes only title/artist/album/playing/elapsed/duration/artwork/bundle ids. (`vendor/mediaremote-adapter/src/adapter/keys.m`, `Sources/Perch/MediaRemoteStream.swift:190`)
- **Album omitted from lyrics exact match** by design (Spotify album-name mismatch) — a deliberate accuracy trade-off, not a bug. (`Sources/Perch/LyricsService.swift:110`)
