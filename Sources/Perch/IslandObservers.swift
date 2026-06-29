import Combine
import SwiftUI
import os

private let log = Logger(subsystem: "com.perch.app", category: "IslandObservers")

/// Coordinates all the Combine pipelines that bridge settings changes, model edge
/// events, and timer-driven refreshes into `IslandState` hull/phase updates.
///
/// Extracted from `IslandState.init()` to keep the state object focused on phase
/// logic and hull sizing. Owns its `Set<AnyCancellable>` lifetime — once deallocated,
/// all pipelines tear down.
@MainActor
final class IslandObservers {
    private var bag = Set<AnyCancellable>()

    /// Wire every pipeline. Call once from `IslandState.init()`.
    func bind(
        state: IslandState,
        settings: AppSettings,
        media: MediaBridge,
        audio: AudioLevelMonitor,
        pomodoro: PomodoroModel,
        clipboard: ClipboardHistory,
        hud: HUDMonitor,
        brightness: BrightnessController,
        power: PowerMonitor,
        today: TodayModel,
        weather: WeatherModel,
        lyrics: LyricsService,
        menuBar: MenuBarItemsModel
    ) {
        // Forwarded clicks must not land on our own floating panel.
        menuBar.collapseIsland = { [weak state] in state?.collapseNow() }

        // Hull-relevant EDGES only (each sink re-derives the resting phase and/or
        // re-publishes for hull sizing). Continuous values stay with leaf views.
        pomodoro.$isRunning.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in state?.restingChanged() }
            .store(in: &bag)
        // Focus session ends (running → stopped) → a relief beat as the face reappears.
        pomodoro.$isRunning.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] running in if !running { state?.emitFaceEvent(.focusEnded) } }
            .store(in: &bag)
        // Something copied (clip count grows) → a quick "noticed" glance while idle.
        clipboard.$items.map(\.count)
            .scan((prev: -1, cur: 0)) { ($0.cur, $1) }
            .receive(on: DispatchQueue.main)
            .sink { [weak state] pair in
                if pair.prev >= 0 && pair.cur > pair.prev { state?.emitFaceEvent(.copied) }
            }
            .store(in: &bag)
        media.$isPlaying.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] playing in state?.mediaPlayingChanged(playing) }
            .store(in: &bag)
        // Audio-reactive capture runs ONLY while opted-in AND music is actually playing.
        // Debounced so a quick pause/skip doesn't tear down + rebuild the SCStream.
        Publishers.CombineLatest(settings.$audioReactiveEnabled, media.$isPlaying)
            .map { $0 && $1 }
            .removeDuplicates()
            .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
            .sink { [weak audio] shouldRun in shouldRun ? audio?.start() : audio?.stop() }
            .store(in: &bag)
        // A track change flashes the title as a sneak peek, then it settles back to
        // art + EQ. dropFirst so the initial title on launch doesn't fire one.
        media.$trackTitle.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in state?.flashSneakPeek() }
            .store(in: &bag)
        // Fetch lyrics on every track change (no dropFirst — the first track counts).
        media.$trackTitle.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in state?.refreshLyrics() }
            .store(in: &bag)
        settings.$showLyrics.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in state?.refreshLyrics() }
            .store(in: &bag)
        hud.$event.map { $0 != nil }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in state?.restingChanged() }
            .store(in: &bag)
        brightness.$event.map { $0 != nil }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in state?.restingChanged() }
            .store(in: &bag)
        power.$event.map { $0 != nil }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in state?.restingChanged() }
            .store(in: &bag)
        // Counts that feed hull sizing (content-hugging heights/widths).
        menuBar.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in state?.objectWillChange.send() }
            .store(in: &bag)
        clipboard.$items.map(\.isEmpty).removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in state?.objectWillChange.send() }
            .store(in: &bag)
        // The media-tab "Home" dashboard gates feed the hull width — reflow the open
        // island (with the morph spring) when the mirror is toggled or Today is
        // enabled/disabled, so the calendar/mirror column appears/leaves smoothly.
        settings.$mirrorEnabled.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in withAnimation(Motion.tabMorph) { state?.objectWillChange.send() } }
            .store(in: &bag)
        settings.$enabledTabs.map { $0.contains(.today) }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in withAnimation(Motion.tabMorph) { state?.objectWillChange.send() } }
            .store(in: &bag)
        // Toggling the idle face flips the idle hull (chin appears/leaves) — re-fire
        // the resting path so the panel resizes and the view rebuilds immediately,
        // not just on the next unrelated phase change.
        settings.$idleFaceEnabled.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in state?.restingChanged() }
            .store(in: &bag)
        // Module toggles can remove the active tab out from under us.
        settings.$enabledTabs
            .receive(on: DispatchQueue.main)
            .sink { [weak state] tabs in
                guard let state, state.tab != .bar, !tabs.contains(state.tab) else { return }
                state.tab = state.railTabs.first ?? .media
            }
            .store(in: &bag)

        // Keep the calendar fresh WITHOUT needing the Today tab opened — the home
        // dashboard column reads `today.events`, so pull now, on a timer, and whenever
        // a calendar filter changes.
        today.scheduleRefresh()
        Timer.publish(every: 90, on: .main, in: .common).autoconnect()
            .sink { [weak today] _ in today?.scheduleRefresh() }
            .store(in: &bag)
        Publishers.MergeMany(
            settings.$enabledCalendars.map { _ in () }.eraseToAnyPublisher(),
            settings.$hideAllDayEvents.map { _ in () }.eraseToAnyPublisher(),
            settings.$remindersEnabled.map { _ in () }.eraseToAnyPublisher(),
            settings.$hideCompletedReminders.map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak today] in today?.scheduleRefresh() }
        .store(in: &bag)
        // The Show-Calendar toggle flips `dashWantsCalendar` (which lives here) — reflow
        // the open island so the dashboard column animates in/out.
        settings.$showCalendar.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in withAnimation(Motion.tabMorph) { state?.objectWillChange.send() } }
            .store(in: &bag)

        // Weather: pull now, every 20 min, and whenever a weather setting changes.
        weather.scheduleRefresh()
        Timer.publish(every: 1200, on: .main, in: .common).autoconnect()
            .sink { [weak weather] _ in weather?.scheduleRefresh() }
            .store(in: &bag)
        Publishers.MergeMany(
            settings.$weatherEnabled.map { _ in () }.eraseToAnyPublisher(),
            settings.$weatherUnit.map { _ in () }.eraseToAnyPublisher(),
            settings.$weatherLocationMode.map { _ in () }.eraseToAnyPublisher(),
            settings.$weatherManualCity.debounce(for: .seconds(1), scheduler: DispatchQueue.main).map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak weather] in weather?.scheduleRefresh() }   // coalesced (cancels prior)
        .store(in: &bag)
        // weatherEnabled flips `dashWantsWeather` (lives here) — reflow the hull.
        settings.$weatherEnabled.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in withAnimation(Motion.tabMorph) { state?.objectWillChange.send() } }
            .store(in: &bag)

        log.info("IslandObservers bound — \(self.bag.count) pipelines active")
    }

    /// Wire the HUD suppression tap and brightness bridge. Separated because
    /// the tap predicates need the brightness reference wired in IslandState.
    func bindSuppression(
        state: IslandState,
        settings: AppSettings,
        hud: HUDMonitor,
        brightness: BrightnessController
    ) {
        hud.brightnessShouldSwallow = { [weak brightness] _ in brightness?.canControlNow() ?? false }
        hud.brightnessApply = { [weak brightness] key in brightness?.apply(key) }

        hud.setVolumeSuppression(settings.suppressVolumeHUD)
        if settings.suppressVolumeHUD || settings.suppressBrightnessHUD { hud.startSuppression() }
        settings.$suppressVolumeHUD
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] on in
                guard let state else { return }
                state.hud.setVolumeSuppression(on)
                state.refreshSuppressionTap()
            }
            .store(in: &bag)
        settings.$suppressBrightnessHUD
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] on in
                guard let state else { return }
                state.brightness.setEnabled(on)
                state.refreshSuppressionTap()
            }
            .store(in: &bag)
    }
}
