# Feature Specification: Weather

**Feature Branch**: `004-weather`
**Created**: 2026-07-01
**Status**: Documented (as-built, v0.5.0)
**Input**: Brownfield reverse-spec of shipped behavior.

> Brownfield spec — documents the shipped implementation as of v0.5.0, not a proposal.

The Weather subsystem gives Perch a glanceable, at-the-notch weather reading plus an
animated precipitation backdrop over the open island. Current conditions are fetched
from Open-Meteo (free, no API key, no auth), located either automatically via
CoreLocation or from a manually-typed city geocoded through Open-Meteo's geocoding
endpoint. A pure WMO-code → condition mapping drives both an SF-Symbol/label readout in
the media-tab "Weather" tile and a canvas particle backdrop (rain / snow / thunder) that
plays over the expanded island, edge-masked so it stays out of the way of content.

Everything is fail-quiet: no reading, no permission, no city, or a network error each
resolve to a specific placeholder state rather than a crash or an error dialog.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Glanceable local weather in the island (Priority: P1)

A user turns on "Show weather" and, on the media-tab dashboard, sees a compact weather
column: their location name, the current condition glyph beside a large temperature, the
condition label, a high/low + wind footnote, and a short next-few-hours strip — in their
chosen unit (°C / °F).

**Why this priority**: This is the core value of the subsystem — a readable current
reading at a glance without opening a separate app. Everything else (animation, preview)
is decoration on top of this.

**Independent Test**: Enable weather with automatic location, grant Location permission,
open the island's media tab; a real temperature and condition appear once the fetch
lands.

**Acceptance Scenarios**:

1. **Given** weather is enabled, location is `.auto`, and Location is authorized, **When** the media dashboard is shown, **Then** the weather column shows a skeleton until the first reading lands, then the location name, condition glyph, temperature, label, H/L + wind footnote, and up to four upcoming-hour cells.
2. **Given** a fetched reading in Celsius, **When** the user switches Units to Fahrenheit, **Then** a re-fetch is scheduled and the temperature, high/low, and hourly cells re-render in °F with the °F symbol.
3. **Given** a reading is already on screen, **When** a background re-fetch (20-minute timer, or a settings change) is in flight or fails, **Then** the existing reading stays visible (it is never wiped mid-refresh).
4. **Given** weather is enabled but the display is too narrow to also host the weather column alongside media/calendar/mirror, **When** the dashboard lays out, **Then** the weather column is dropped gracefully (columns are trimmed mirror → weather → calendar) rather than overflowing the hull.

### User Story 2 - Location without permission: manual city fallback (Priority: P1)

A user who does not want to grant Location (or is on a machine where CoreLocation never
returns a fix) types a city name and still gets local weather.

**Why this priority**: Without a working fallback the feature is dead for anyone who
declines the permission or hits a cold-start location stall — a very common case.

**Independent Test**: Set Location to "Manual city", type "Bangalore", and confirm a
reading for that city appears; then set Location to "Automatic" with permission denied
and confirm it still uses the typed city.

**Acceptance Scenarios**:

1. **Given** Location mode is `.manual` and a city is typed, **When** a refresh runs, **Then** the city is geocoded via Open-Meteo geocoding (first result) and weather is fetched for those coordinates, with the resolved place name shown.
2. **Given** Location mode is `.auto` but authorization is denied/restricted, **When** a refresh runs and a manual city is set, **Then** the system silently falls back to the manual city path.
3. **Given** Location mode is `.auto`, permission is granted, but CoreLocation delivers no fix within 15 seconds, **When** the timeout fires and a manual city is set, **Then** it falls back to the manual city; if no city is set and nothing is shown yet, the status becomes `.denied`.
4. **Given** Location mode is `.auto`, permission is denied, and no manual city is set, **When** a refresh runs, **Then** the tile shows the "Enable Location or set a city" hint (status `.denied`).
5. **Given** a manual city that geocoding cannot resolve, **When** the fetch fails and no reading is shown, **Then** the tile shows "Weather unavailable" (status `.error`).

### User Story 3 - Animated weather backdrop over the open island (Priority: P2)

When it is actually raining/snowing/storming, the open island shows animated
precipitation drifting behind the content — denser at the left/right edges, thin in the
centre — with rain slanted along the wind, splashes at the bottom edge, and lightning
flashes for thunderstorms.

**Why this priority**: This is the signature visual flourish, but it is purely decorative
— the reading (Stories 1–2) is useful without any animation, and the animation is
off/degraded for many users (Reduce Motion, "Off" level).

**Independent Test**: Force a rain preview condition with animation level "Lively", open
the island, and observe slanted rain + splashes; enable Reduce Motion and confirm it
freezes to a static frame.

**Acceptance Scenarios**:

1. **Given** weather is enabled, animation level is Calm or Lively, and the current condition is rain, **When** the island is expanded, **Then** a two-layer (parallax) precipitation canvas animates over the content, masked dense at the edges and faint in the centre.
2. **Given** the condition is thunder, **When** the backdrop plays, **Then** rain is drawn plus a periodic lightning flash over the whole area.
3. **Given** the condition is snow, **When** the backdrop plays, **Then** drifting swaying flakes are drawn (no splashes/lightning).
4. **Given** the condition is clear / partly-cloudy / cloudy / fog, **When** the island is expanded, **Then** the precipitation backdrop draws nothing (those conditions carry no particle overlay).
5. **Given** the user has Reduce Motion enabled, **When** the backdrop would animate, **Then** it renders a single static frame instead of the 60fps timeline.
6. **Given** animation level is "Off", **When** the island is expanded, **Then** no backdrop is rendered at all.

### User Story 4 - Preview a condition to test the look (Priority: P3)

A user (or developer) picks a "Preview condition" in Settings to force a specific
effect/condition regardless of the live weather, so they can see the animation without
waiting for that real weather.

**Why this priority**: A testing/tuning affordance, not an end-user daily-driver feature;
labelled as a testing override in code.

**Independent Test**: Set "Preview condition" to Thunder and confirm the island backdrop
plays a thunderstorm with a default wind slant even without a live reading; set it back to
"Auto (live)" and confirm the backdrop follows real weather again.

**Acceptance Scenarios**:

1. **Given** "Preview condition" is set to a specific value (e.g. Snow), **When** the island is expanded and animation is on, **Then** the backdrop plays that forced effect using the preview's strength and a default day/wind (isDay true, 24 km/h from 250°), even if no live reading exists.
2. **Given** "Preview condition" is `.auto`, **When** the island is expanded, **Then** the backdrop follows the live condition's effect/strength/wind.

### Edge Cases

- **CoreLocation never calls back** (cold start, no cached fix): a 15-second timeout task falls back to manual (or surfaces `.denied`) so the tile never sits on the loading skeleton forever.
- **Authorization changes at runtime**: `locationManagerDidChangeAuthorization` re-enters the auto path only when weather is enabled and mode is `.auto`.
- **Refresh coalescing**: each `scheduleRefresh()` cancels the prior in-flight task; rapid setting changes debounce (manual-city text debounced 1s) and never stack requests.
- **Unknown WMO code**: any code not in the switch maps to `.cloudy`.
- **Night-clear**: `.clear` at night maps to the `.clouds` effect (calm drift) rather than a sun effect; the tile glyph uses `moon.stars.fill`.
- **Missing daily high/low**: the H/L footnote segment is omitted rather than showing partial/empty values; the tile is still shown.
- **Hourly strip empty or short**: the divider + strip are only drawn when `hourly` is non-empty; up to 4 cells are shown (parsing collects up to 5).
- **Weather disabled while a reading is shown**: `scheduleRefresh()` clears `current`, `locationName`, and resets status to `.idle`, and the dashboard column reflows out.

## Requirements *(mandatory)*

### Functional Requirements

**Condition model & mapping (pure, testable)**

- **FR-001**: The system MUST map Open-Meteo WMO weather-interpretation codes to a coarse `WeatherCondition` (clear, partlyCloudy, cloudy, fog, drizzle, rain, snow, thunder), with any unrecognized code mapping to `cloudy`.
  - Implemented by: `Sources/Perch/WeatherModel.swift:17` (`WeatherCondition.from(wmo:)`)
- **FR-002**: The system MUST provide a day/night-aware SF Symbol and a human label for each condition.
  - Implemented by: `Sources/Perch/WeatherModel.swift:32` (`symbol(isDay:)`), `Sources/Perch/WeatherModel.swift:45` (`label`)
- **FR-003**: The system MUST map each condition to a backdrop `WeatherEffect` (sun, clouds, rain, snow, fog, thunder), treating night-clear as `clouds` (calm), and MUST expose a per-condition precipitation strength (0…1).
  - Implemented by: `Sources/Perch/WeatherModel.swift:70` (`effect(isDay:)`), `Sources/Perch/WeatherModel.swift:59` (`precipStrength`), `Sources/Perch/WeatherModel.swift:9` (`WeatherEffect`)

**Fetch & decode (Open-Meteo)**

- **FR-004**: The system MUST fetch current weather from Open-Meteo's forecast API (`https://api.open-meteo.com/v1/forecast`) with no API key/auth, requesting current temperature, weather code, is_day, wind speed (km/h) and direction, hourly temperature/code/is_day, and daily max/min, with `timezone=auto` and `forecast_days=2`, honoring the user's unit as the `temperature_unit` query value.
  - Implemented by: `Sources/Perch/WeatherModel.swift:210` (`fetch(lat:lon:unit:)`), `Sources/Perch/SettingsEnums.swift:26` (`WeatherUnit.apiValue`)
- **FR-005**: The system MUST decode the response into a `WeatherNow` snapshot (temperature, optional daily high/low, condition, isDay, wind speed & direction, and up to 5 upcoming hours), using a 12-second request timeout.
  - Implemented by: `Sources/Perch/WeatherModel.swift:225` (timeout), `Sources/Perch/WeatherModel.swift:229` (`WeatherNow` construction), `Sources/Perch/WeatherModel.swift:294` (`OMResponse`)
- **FR-006**: The system MUST derive the upcoming-hours strip by finding the entry after the API-reported `current.time` (avoiding timezone math), parsing local ISO timestamps with a POSIX `en_US_POSIX` `DateFormatter`, and capping at a limit (default 5).
  - Implemented by: `Sources/Perch/WeatherModel.swift:246` (`parseHourly(_:after:limit:)`)
- **FR-007**: On any network/decode failure, the system MUST fail quiet: log the error and return `nil` (never throw to the UI), leaving any already-shown reading intact.
  - Implemented by: `Sources/Perch/WeatherModel.swift:238` (catch → log + nil), `Sources/Perch/WeatherModel.swift:199` (`load(...)` keeps `current` when fetch is nil)

**Location resolution**

- **FR-008**: The system MUST support two location modes — automatic (CoreLocation) and manual (a typed city geocoded via Open-Meteo's geocoding endpoint, using the first result) — selected by `weatherLocationMode`.
  - Implemented by: `Sources/Perch/WeatherModel.swift:136` (mode branch in `scheduleRefresh`), `Sources/Perch/WeatherModel.swift:266` (`geocodeCity`), `Sources/Perch/SettingsEnums.swift:15` (`WeatherLocationMode`)
- **FR-009**: In automatic mode, the system MUST request When-In-Use authorization when undetermined, request a single location when authorized, and fall back to manual (or `.denied`) when denied/restricted; location accuracy MUST be coarse (`kCLLocationAccuracyKilometer`, since weather needs no precision).
  - Implemented by: `Sources/Perch/WeatherModel.swift:145` (`requestAutoLocation`), `Sources/Perch/WeatherModel.swift:125` (desired accuracy)
- **FR-010**: The system MUST enforce a 15-second location timeout that, if CoreLocation has produced neither a fix nor a shown reading, falls back to the manual city (or surfaces `.denied`); the timeout MUST be cancelled on any real location callback.
  - Implemented by: `Sources/Perch/WeatherModel.swift:160` (`startLocationTimeout`), `Sources/Perch/WeatherModel.swift:337` (cancel on `didUpdateLocations`), `Sources/Perch/WeatherModel.swift:343` (cancel on `didFailWithError`)
- **FR-011**: The system MUST reverse-geocode an auto-located fix to a display name via `CLGeocoder` (locality, else administrative area), defaulting to "Current Location" when reverse geocoding yields nothing.
  - Implemented by: `Sources/Perch/WeatherModel.swift:289` (`reverseGeocode`), `Sources/Perch/WeatherModel.swift:184` (default name)
- **FR-012**: The system MUST re-enter the auto-location path when authorization changes (only while weather is enabled and mode is `.auto`), safely hopping CoreLocation's callbacks onto the main actor.
  - Implemented by: `Sources/Perch/WeatherModel.swift:327` (`locationManagerDidChangeAuthorization`), `Sources/Perch/WeatherModel.swift:334` (`didUpdateLocations`)

**Status & refresh lifecycle**

- **FR-013**: The system MUST expose a five-state status (`idle`, `loading`, `ok`, `denied`, `error`) and published `current` / `locationName`, driven by a coalesced `scheduleRefresh()` that cancels any prior refresh task and only shows `loading` when no reading exists yet.
  - Implemented by: `Sources/Perch/WeatherModel.swift:110` (`Status`), `Sources/Perch/WeatherModel.swift:112` (published), `Sources/Perch/WeatherModel.swift:129` (`scheduleRefresh`)
- **FR-014**: When weather is disabled, `scheduleRefresh()` MUST cancel outstanding work and reset `current`, `locationName`, and status to idle.
  - Implemented by: `Sources/Perch/WeatherModel.swift:130` (disabled branch)
- **FR-015**: The system MUST refresh weather on first appearance, on a 20-minute (1200s) timer, and whenever a weather setting changes (enabled / unit / location mode / manual city, the city debounced 1s), all coalesced through `scheduleRefresh()`.
  - Implemented by: `Sources/Perch/IslandObservers.swift:154` (initial + timer), `Sources/Perch/IslandObservers.swift:158` (settings merge + debounce), `Sources/Perch/Views/WeatherView.swift:25` (`.task { weather.scheduleRefresh() }`)
- **FR-016**: The `WeatherModel` MUST be a single instance owned by `IslandState`, shared between the tile and the backdrop.
  - Implemented by: `Sources/Perch/IslandState.swift:76` (`let weather = WeatherModel()`)

**Weather tile (media-tab dashboard column)**

- **FR-017**: The system MUST render a compact weather column in the media-tab dashboard — location header, hero glyph + big temperature, condition label, an H/L + wind footnote, and a next-few-hours strip — in the user's chosen unit symbol, and MUST kick a refresh the first time it appears.
  - Implemented by: `Sources/Perch/Views/WeatherView.swift:11` (`WeatherTile`), `Sources/Perch/Views/WeatherView.swift:62` (`reading`), `Sources/Perch/Views/WeatherView.swift:97` (`hourlyStrip`, `prefix(4)`)
- **FR-018**: The tile MUST route on state: show the reading whenever one exists (even during a background re-fetch), a redacted placeholder skeleton for loading/idle/ok-without-reading, an "Enable Location or set a city" hint for `.denied`, and a "Weather unavailable" hint for `.error`. (The skeleton is a static `.redacted(reason: .placeholder)` over dim bars — it does NOT shimmer, so there is no Reduce-Motion special-casing; the `reduceMotion` env value on the view and the "drops the shimmer" code comment at `WeatherView.swift:143` are vestigial and unused. Original claim "shimmering skeleton … honors Reduce Motion by dropping the shimmer" was not supported by the code.)
  - Implemented by: `Sources/Perch/Views/WeatherView.swift:39` (state router), `Sources/Perch/Views/WeatherView.swift:144` (`skeleton`, static `.redacted`), `Sources/Perch/Views/WeatherView.swift:169` (`caption`)
- **FR-019**: The tile MUST omit the H/L footnote segment gracefully when daily high/low are missing, and MUST only draw the hourly strip (with divider) when hourly data exists.
  - Implemented by: `Sources/Perch/Views/WeatherView.swift:117` (`footnote` compactMap), `Sources/Perch/Views/WeatherView.swift:88` (hourly gated on non-empty)
- **FR-020**: The dashboard MUST include the weather column only when weather is enabled AND the display is wide enough; when it cannot fit, columns MUST be trimmed in the order mirror → weather → calendar, and the fixed column width MUST match the hull math so nothing clips.
  - Implemented by: `Sources/Perch/IslandState.swift:99` (`dashWantsWeather`), `Sources/Perch/IslandMetrics.swift:72` (`mediaDashboard` trim order), `Sources/Perch/IslandMetrics.swift:59` (`dashWeatherWidth = 168`), `Sources/Perch/Views/ExpandedContent.swift:144` (column wiring)

**Precipitation backdrop**

- **FR-021**: The system MUST render an animated precipitation backdrop over the expanded island only when weather is enabled, animation level ≠ Off, and either a live reading exists or a preview condition is forced; clear/cloudy/fog produce no particles.
  - Implemented by: `Sources/Perch/Views/ExpandedContent.swift:88` (`ExpandedWeatherBackdrop` gating), `Sources/Perch/Views/WeatherEffects.swift:33` (only rain/snow/thunder draw), `Sources/Perch/Views/ExpandedContent.swift:42` (`.overlay` wiring)
- **FR-022**: The backdrop MUST scale particle count and opacity by both precipitation strength and the user's animation intensity (Off 0 / Calm 0.55 / Lively 1.0), and MUST draw a two-layer parallax (a blurred far layer behind a sharp near layer).
  - Implemented by: `Sources/Perch/Views/WeatherEffects.swift:65` (`count`), `Sources/Perch/Views/WeatherEffects.swift:88` (far layer, blurred) + `:91` (near layer, sharp) inside the `TimelineView` at `:84`, `Sources/Perch/SettingsEnums.swift:90` (`WeatherAnimationLevel.intensity`)
- **FR-023**: Rain MUST fall slanted along the wind direction (drift computed from wind-from degrees and speed) and splash off the bottom edge; thunder MUST additionally draw a periodic lightning flash; snow MUST drift/sway with no splashes or lightning.
  - Implemented by: `Sources/Perch/Views/WeatherEffects.swift:72` (`slantFraction`), `Sources/Perch/Views/WeatherEffects.swift:139` (rain splash branch), `Sources/Perch/Views/WeatherEffects.swift:97` (`flashOpacity`), `Sources/Perch/Views/WeatherEffects.swift:154` (snow sway; snow branch begins at `:151`)
- **FR-024**: The backdrop animation MUST be deterministic (hash-based particle noise, no stored RNG or `Date` in state) and MUST honor Reduce Motion by rendering a single static frame instead of the 60fps `TimelineView`.
  - Implemented by: `Sources/Perch/Views/WeatherEffects.swift:45` (`hash01`), `Sources/Perch/Views/WeatherEffects.swift:78` (reduce-motion static frame)
- **FR-025**: The backdrop MUST be edge-masked (dense at left/right, faint in the centre where cards/text live) and non-interactive (no hit testing).
  - Implemented by: `Sources/Perch/Views/ExpandedContent.swift:73` (`WeatherEdgeMask`), `Sources/Perch/Views/WeatherEffects.swift:28` (`allowsHitTesting(false)`)

**Settings & preview**

- **FR-026**: The system MUST persist and expose weather settings: enabled (default off), unit (default Celsius), location mode (default auto), manual city (default empty), animation level (default Calm), and preview condition (default Auto), each saved to `UserDefaults` on change.
  - Implemented by: `Sources/Perch/AppSettings.swift:88` (published + save), `Sources/Perch/AppSettings.swift:207` (defaults load)
- **FR-027**: The Settings UI MUST present Show-weather, Units, Location (revealing a City text field only in manual mode), a Weather-animation level, and a Preview-condition picker with an explanatory note.
  - Implemented by: `Sources/Perch/Views/Settings/WeatherPanel.swift:8` (weather group + conditional city field), `Sources/Perch/Views/Settings/WeatherPanel.swift:24` (animations group + note)
- **FR-028**: A forced preview condition MUST override the live condition for the backdrop, supplying its own effect and precipitation strength, with a hard-coded default day/wind (isDay true, 24 km/h from 250°) so the effect reads even without live data; `.auto` MUST follow the live condition.
  - Implemented by: `Sources/Perch/SettingsEnums.swift:48` (`WeatherPreviewCondition.effect`), `Sources/Perch/SettingsEnums.swift:60` (`.strength`), `Sources/Perch/Views/ExpandedContent.swift:94` (forced-vs-live branch; the default day/wind literals are at `ExpandedContent.swift:99`)
  - NOTE: `WeatherPreviewCondition` also exposes a `condition` property (`SettingsEnums.swift:70`), but it is **dead code** — never read anywhere (it was a vestige of the removed sky's `condition → sky palette` path). The backdrop consumes only `.effect` and `.strength`.

## Key Entities *(include if feature involves data)*

- **WeatherCondition** (enum, `WeatherModel.swift:13`): coarse condition (clear/partlyCloudy/cloudy/fog/drizzle/rain/snow/thunder). Owns the pure, testable mappings — WMO code → condition, condition → SF Symbol / label / precip strength / backdrop effect.
- **WeatherEffect** (enum, `WeatherModel.swift:9`): the animated backdrop family (sun, clouds, rain, snow, fog, thunder). Only rain/snow/thunder draw particles.
- **WeatherNow** (struct, `WeatherModel.swift:83`): a resolved current-weather snapshot in the chosen unit — temperature, optional high/low, condition, isDay, wind speed & from-direction, and an `hourly` array. `Equatable`.
- **HourForecast** (struct, `WeatherModel.swift:97`): one upcoming hour (date, temperature, condition, isDay) for the tile's forecast strip. `Identifiable` by timestamp.
- **WeatherModel** (`@MainActor` class, `WeatherModel.swift:109`): the subsystem controller — an `NSObject`/`ObservableObject`/`CLLocationManagerDelegate`. Owns the `CLLocationManager`, the refresh + timeout tasks, and the published `current`/`locationName`/`status`. Holds the nonisolated pure statics `fetch`, `parseHourly`, `geocodeCity`, `reverseGeocode` and the private `OMResponse`/`GeoResponse` Decodables.
- **WeatherModel.Status** (enum, `WeatherModel.swift:110`): `idle`, `loading`, `ok`, `denied`, `error` — drives the tile's state router.
- **WeatherUnit** (enum, `SettingsEnums.swift:21`): celsius / fahrenheit, with the Open-Meteo `apiValue` and the display `symbol`.
- **WeatherLocationMode** (enum, `SettingsEnums.swift:15`): auto / manual.
- **WeatherAnimationLevel** (enum, `SettingsEnums.swift:85`): off / calm / lively; also the master on/off, exposing the `intensity` multiplier (0 / 0.55 / 1.0).
- **WeatherPreviewCondition** (enum, `SettingsEnums.swift:32`): a testing override (auto + one per effect) exposing the forced `effect` and `strength` (both consumed by the backdrop). It also carries a `condition` property (`SettingsEnums.swift:70`) that is currently dead code — nothing reads it (a leftover from the reverted sky).
- **WeatherBackdrop** (View, `WeatherEffects.swift:9`): the animated overlay; delegates to the private `PrecipitationCanvas` for rain/snow/thunder, draws nothing for sun/clouds/fog.
- **PrecipitationCanvas** (private View, `WeatherEffects.swift:54`): the deterministic, depth-layered particle renderer (count, slant, fall/sway, splash, lightning flash).
- **WeatherTile** (View, `WeatherView.swift:11`): the media-tab dashboard column and its state router (reading / skeleton / caption).
- **ExpandedWeatherBackdrop** / **WeatherEdgeMask** (private Views, `ExpandedContent.swift:88` / `:73`): the gate that observes model+settings to decide whether/what to render, and the edge gradient mask.
- **WeatherPanel** (View, `Views/Settings/WeatherPanel.swift:5`): the Settings screen.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: With weather enabled and a valid location (auto-authorized or a resolvable manual city), a real temperature + condition appear in the tile after a single fetch (12s request timeout; 15s location timeout ceiling for the auto path).
- **SC-002**: Every failure mode (denied permission, unresolvable city, network/decode error, location stall) resolves to a specific placeholder state (skeleton / "Enable Location or set a city" / "Weather unavailable") with no crash and no error dialog.
- **SC-003**: A reading already on screen is never blanked by a background re-fetch or a failed refresh.
- **SC-004**: The weather column never overflows the island hull — it is dropped on displays too narrow to host it.
- **SC-005**: With Reduce Motion on, or animation level Off, the backdrop performs no continuous animation.
- **SC-006**: Weather makes zero authenticated/keyed network calls — only Open-Meteo forecast + geocoding over HTTPS.

## Constraints, rationale and landmines

- **No-key, fail-quiet data source by design.** Open-Meteo was chosen "(free, no key, no auth — like LRCLIB)" so there is no secret to ship and nothing to expire; the whole model is deliberately fail-quiet (`WeatherModel.swift:105`). This mirrors the app's other zero-config integrations.
- **Location is a TCC permission.** The app ships `NSLocationUsageDescription` and `NSLocationWhenInUseUsageDescription` ("Perch uses your location to show local weather in the island.") in `Sources/Perch/Resources/Info.plist:27-30`. Because Perch is a bare SPM executable with no natural Info.plist, the plist is force-linked via `-Xlinker __info_plist` in `Package.swift:20-21` — without that link the usage strings (and thus the permission prompt) would be missing.
- **Coarse location on purpose.** `kCLLocationAccuracyKilometer` (`WeatherModel.swift:125`) — weather needs no precision, and coarser accuracy is faster and less invasive.
- **CoreLocation can silently never call back** (cold start / no cached fix). The 15-second timeout (`WeatherModel.swift:160`) exists specifically so the tile does not sit on the loading skeleton forever; without it the UI would hang. It is cancelled on any real delegate callback to avoid a spurious fallback.
- **Main-actor hop from CoreLocation delegates.** The manager is created on the main runloop, so the `nonisolated` delegate methods use `MainActor.assumeIsolated` (`WeatherModel.swift:328`, `:336`, `:343`) rather than dispatching — a deliberate concurrency choice tied to where the manager was constructed.
- **Pure core split for testability.** The condition mapping (WMO → condition → symbol/label/effect/strength) and networking are `nonisolated`/`static` and free of network/location state, "so they're unit-testable without any network/location" (`WeatherModel.swift:11`).
- **Deterministic particle animation.** The backdrop uses hash-based noise with no stored RNG and no `Date` in state (`WeatherEffects.swift:43-48`) so frames are reproducible/seek-safe and cheap; this matches the project's broader "deterministic render" discipline.
- **Backdrop scope was deliberately narrowed.** Sky rendering (sun/clouds/fog) was removed from the backdrop: "Sun, clouds, and fog are the sky's job now (WeatherSky)" (comment at `WeatherEffects.swift:32`) and the sky-colour island background "washed out the content, so it's reverted" (`ExpandedContent.swift:34`). In v0.5.0 there is **no `WeatherSky` type** — only the precipitation overlay ships; the `WeatherSky` comment is a leftover reference to removed code. VERIFIED via git history: a full sky was in fact **shipped and then reverted** on the `feat/weather` branch — commit `8ac3cee` ("feat(weather): condition+time sky background, edge-masked precip") added `struct WeatherSky` (a View), plus the pure/unit-tested `WeatherSkyPalette` and `enum TimeOfDay` and an `ExpandedWeatherSky` gate; commit `b569aa1` ("revert(weather): drop the sky-colour background; keep precip + tile") deleted all of it. Both commits are ancestors of `main`, so the type genuinely existed but is absent in the v0.5.0 tree — it was tried and deliberately backed out (it "washed out the content"), not merely planned.
- **Edge-masked, non-interactive overlay.** The backdrop is masked dense-at-edges/faint-centre (`ExpandedContent.swift:73`) and `allowsHitTesting(false)` (`WeatherEffects.swift:28`) so precipitation frames the content without obscuring text or intercepting clicks.
- **Not in the shipped design doc.** The v0.4.0 overhaul design (`docs/plans/2026-06-23-perch-feature-up-overhaul-design.md`) has no weather section; weather landed later on the `feat/weather` branch (referenced by `docs/plans/2026-06-29-audio-reactive-design.md:4`). The README (as of this snapshot) does not describe the weather module, though v0.5.0's What's New lists "Live weather with animated conditions" (`Views/Onboarding/WhatsNewView.swift:18`). Rationale here is drawn from in-code comments rather than a dedicated design doc.
- **No sandbox/entitlement gotchas beyond Location.** No event taps, private APIs, or camera/mic surfaces are involved in this subsystem; the only privileged capability is CoreLocation (TCC).

## Test coverage

Unit tests live in `Tests/PerchTests/WeatherTests.swift` and cover the pure core only (no
network/location):

- `testWMOMapping` — WMO code → `WeatherCondition`, including showers → rain and the unknown-code → cloudy fallback (`WeatherTests.swift:5`).
- `testEffectMapping` — condition → `WeatherEffect`, including night-clear → clouds (`WeatherTests.swift:18`).
- `testDayNightSymbolDiffers` — day vs night glyph differs for clear (`WeatherTests.swift:26`).
- `testAnimationIntensity` — `WeatherAnimationLevel` intensity ordering (off = 0, lively > calm) (`WeatherTests.swift:31`).

Not covered by tests: `fetch`/`parseHourly`/`geocodeCity`/`reverseGeocode` (network + date
parsing), the location state machine and timeout, the tile/backdrop views, and the
strength/slant/count math in `PrecipitationCanvas`.

## Known gaps / future

- **`WeatherPreviewCondition` is a testing affordance shipped in the release UI.** It is labelled a "Testing override" / "for TESTING the backdrop" in code (`AppSettings.swift:93`, `SettingsEnums.swift:30`) yet ships as a user-visible Settings picker (`WeatherPanel.swift:27`) whose adjacent note frames it as an end-user feature ("Preview forces a condition so you can test the look — set it back to Auto to follow live weather", `WeatherPanel.swift:29`). The code intent is contradictory — the property comments say "testing" but the shipped UI presents it as a normal, documented control with no dev-only gating. Whether it is *intended* to remain end-user-facing cannot be resolved from the code alone (no feature flag, no debug-build guard); it is genuinely ambiguous and needs a product decision. [UNRESOLVED — needs author/product intent, not answerable from code.]
- **`WeatherSky` referenced but absent.** A comment references a `WeatherSky` (sky rendering for sun/clouds/fog) that does not exist in the v0.5.0 tree; sun/clouds/fog therefore have no animated backdrop at all — only the tile glyph conveys them. RESOLVED: `WeatherSky` (and `WeatherSkyPalette`/`TimeOfDay`) were shipped on `feat/weather` (commit `8ac3cee`) and then reverted (commit `b569aa1`) before v0.5.0 because the sky-colour background washed out the UI text. No code evidence marks it as a *planned* follow-up — it was an abandoned direction, not a to-do. The dangling comment at `WeatherEffects.swift:32` is the only remaining trace.
- **No caching / offline persistence.** Readings are held only in memory (`current`); there is no on-disk cache, so a cold launch always shows the skeleton until the first successful fetch, and there is no last-known reading offline.
- **`reverseGeocode` uses `CLGeocoder`, not Open-Meteo.** Auto-location display names come from Apple's geocoder (`WeatherModel.swift:289`), which is rate-limited and network-dependent; a failure just yields "Current Location" (acceptable, but not a fallback to Open-Meteo reverse geocoding).
- **Single geocoding result, no disambiguation.** Manual-city geocoding always takes the first Open-Meteo result (`WeatherModel.swift:278`); ambiguous city names (e.g. multiple "Springfield") are not disambiguated by the user.
- **Fixed 20-minute refresh cadence** (`IslandObservers.swift:155`) — not user-configurable and not condition-aware.
- **Wind-from-direction may be absent.** `wind_direction_10m` is decoded as optional and defaults to `0` (`WeatherModel.swift:236`), which would make rain fall vertically if the API omits it.

## Assumptions

- The user has network connectivity at fetch time; there is no offline mode or cache.
- Open-Meteo's free, unauthenticated forecast and geocoding endpoints remain available and rate-tolerant at Perch's low request cadence.
- CoreLocation authorization and reverse geocoding behave as documented on macOS 14+; the 15-second timeout is the safety net for when they do not.
- The media-tab dashboard is the only surface for the readable tile; the backdrop is the only surface for the animation (both live in the expanded island).
