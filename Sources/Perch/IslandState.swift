import AppKit
import Combine
import SwiftUI

enum IslandTab: String, CaseIterable, Identifiable {
    case shelf, media, clipboard, today, shortcuts, cam, bar
    var id: String { rawValue }

    /// Bar is a right-click/long-press secondary surface, not a tab — it mirrors
    /// the menu bar; a utility overlay, not a destination. Focus (pomodoro) lives
    /// inside Today as a session row. Rail membership comes from AppSettings.
    var icon: String {
        switch self {
        case .shelf: return "tray"
        case .media: return "house"               // the media tab IS the home dashboard
        case .clipboard: return "doc.on.clipboard"
        case .today: return "calendar"
        case .shortcuts: return "bolt"
        case .cam: return "web.camera"
        case .bar: return "menubar.rectangle"
        }
    }
    var title: String {
        switch self {
        case .shelf: return "Shelf"
        case .media: return "Media"
        case .clipboard: return "Clips"
        case .today: return "Today"
        case .shortcuts: return "Do"
        case .cam: return "Cam"
        case .bar: return "Bar"
        }
    }
}

/// Central observable state for the island: phase, active tab, and the models that
/// must outlive any one SwiftUI view (shelf items, clipboard history, pomodoro).
///
/// Invalidation is SCOPED: this object republishes only what changes the HULL
/// (phase, tab, counts that drive sizing). Continuous streams — the 1Hz media
/// position, EQ time, HUD levels — are observed by the leaf views that draw them,
/// so a position tick never re-renders the whole island.
/// A transient one-shot the idle face plays as a brief beat (relief when a focus session
/// ends; a "noticed" glance when something's copied). Auto-clears after ~2s.
enum FaceEvent: Equatable { case none, focusEnded, copied }

@MainActor
final class IslandState: ObservableObject {
    @Published private(set) var phase: IslandPhase = .idle
    @Published var tab: IslandTab = .media
    @Published var shelf: [URL] = []
    /// A brief "sneak peek" window after a track change: the compact flashes the title,
    /// then settles back to just art + EQ. Drives both the compact content and its hull
    /// height (the title needs the under-notch slot; steady compact doesn't).
    @Published private(set) var sneaking = false
    /// One-shot for the idle face (focus-end relief / clipboard "noticed"); auto-clears.
    @Published private(set) var faceEvent: FaceEvent = .none
    private var faceEventWork: DispatchWorkItem?

    var isExpanded: Bool { phase == .expanded }

    let settings = AppSettings.shared
    let pomodoro = PomodoroModel()
    let clipboard = ClipboardHistory()
    let media = MediaBridge()
    let menuBar = MenuBarItemsModel()
    let today = TodayModel()
    let shortcuts = ShortcutsModel()
    let hud = HUDMonitor()
    let brightness = BrightnessController()
    let power = PowerMonitor()
    let lyrics = LyricsService()
    let weather = WeatherModel()
    /// Mic/cam in-use (privacy awareness) — drives the idle face's "aware" look.
    let av = AVActivityMonitor()

    /// Rail membership honors the user's module toggles. The mirror lives in the media
    /// dashboard now, so the `.cam` tab is dropped from the top bar; the shelf drops
    /// out too when disabled.
    var railTabs: [IslandTab] {
        settings.railTabs.filter { $0 != .cam && ($0 != .shelf || settings.shelfEnabled) }
    }

    /// Media-tab "Home" dashboard gates (resolved once so the hull math and the
    /// view compose against the same answer):
    /// • calendar column — the "Show calendar" setting, full stop. It is INDEPENDENT of
    ///   the Today rail tab (you can hide the tab and still want the home calendar) and
    ///   shows even with no events (the week strip + an empty-state line are useful).
    /// • mirror column — the mirror is enabled.
    /// Whether they actually FIT is decided downstream against the screen width.
    var dashWantsCalendar: Bool { settings.showCalendar }
    var dashWantsMirror: Bool { settings.mirrorEnabled }
    /// • weather column — the weather setting is on.
    var dashWantsWeather: Bool { settings.weatherEnabled }

    /// Wired by the window controller: is the pointer REALLY inside the island hull?
    /// Resizing the panel rebuilds tracking areas, which fires a spurious mouseExited
    /// even when the cursor never moved — pending collapses re-check reality first.
    var isPointerInside: (() -> Bool)?

    /// Wired by the window controller: pre-grows/shrinks the panel around animations.
    var onPhaseChange: ((IslandPhase) -> Void)?

    /// Wired by the app delegate: open the Settings window (rail gear / shortcuts).
    var openSettings: (() -> Void)?

    /// Wired by the window controller: the island's LIVE animated frame (SwiftUI
    /// window coords, top-left origin) — drives the click-through hit rect so it
    /// tracks the springing shape instead of snapping to the destination.
    var hullFrameChanged: ((CGRect) -> Void)?

    private var collapseWork: DispatchWorkItem?
    private var dwellWork: DispatchWorkItem?
    private var lingerWork: DispatchWorkItem?
    /// Media-end linger (spec §1.1): wings hold for 3s after playback stops so
    /// track gaps and quick pauses don't slam the island shut and reopen it.
    private var lingerUntil: Date = .distantPast
    private var bag = Set<AnyCancellable>()

    init() {
        // Forwarded clicks must not land on our own floating panel.
        menuBar.collapseIsland = { [weak self] in self?.collapseNow() }

        // Hull-relevant EDGES only (each sink re-derives the resting phase and/or
        // re-publishes for hull sizing). Continuous values stay with leaf views.
        pomodoro.$isRunning.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.restingChanged() }
            .store(in: &bag)
        // Focus session ends (running → stopped) → a relief beat as the face reappears.
        pomodoro.$isRunning.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] running in if !running { self?.emitFaceEvent(.focusEnded) } }
            .store(in: &bag)
        // Something copied (clip count grows) → a quick "noticed" glance while idle.
        clipboard.$items.map(\.count)
            .scan((prev: -1, cur: 0)) { ($0.cur, $1) }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] pair in
                if pair.prev >= 0 && pair.cur > pair.prev { self?.emitFaceEvent(.copied) }
            }
            .store(in: &bag)
        media.$isPlaying.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] playing in self?.mediaPlayingChanged(playing) }
            .store(in: &bag)
        // A track change flashes the title as a sneak peek, then it settles back to
        // art + EQ. dropFirst so the initial title on launch doesn't fire one.
        media.$trackTitle.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.flashSneakPeek() }
            .store(in: &bag)
        // Fetch lyrics on every track change (no dropFirst — the first track counts).
        media.$trackTitle.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshLyrics() }
            .store(in: &bag)
        settings.$showLyrics.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshLyrics() }
            .store(in: &bag)
        hud.$event.map { $0 != nil }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.restingChanged() }
            .store(in: &bag)
        brightness.$event.map { $0 != nil }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.restingChanged() }
            .store(in: &bag)
        power.$event.map { $0 != nil }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.restingChanged() }
            .store(in: &bag)
        // Counts that feed hull sizing (content-hugging heights/widths).
        menuBar.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &bag)
        clipboard.$items.map(\.isEmpty).removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &bag)
        // The media-tab "Home" dashboard gates feed the hull width — reflow the open
        // island (with the morph spring) when the mirror is toggled or Today is
        // enabled/disabled, so the calendar/mirror column appears/leaves smoothly.
        settings.$mirrorEnabled.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in withAnimation(Motion.tabMorph) { self?.objectWillChange.send() } }
            .store(in: &bag)
        settings.$enabledTabs.map { $0.contains(.today) }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in withAnimation(Motion.tabMorph) { self?.objectWillChange.send() } }
            .store(in: &bag)
        // Toggling the idle face flips the idle hull (chin appears/leaves) — re-fire
        // the resting path so the panel resizes and the view rebuilds immediately,
        // not just on the next unrelated phase change.
        settings.$idleFaceEnabled.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.restingChanged() }
            .store(in: &bag)
        // Module toggles can remove the active tab out from under us.
        settings.$enabledTabs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tabs in
                guard let self, self.tab != .bar, !tabs.contains(self.tab) else { return }
                self.tab = self.railTabs.first ?? .media
            }
            .store(in: &bag)

        media.startAmbientPolling()
        hud.start()
        power.start()
        av.start()
        // Brightness rides the SAME media-key tap as volume (one interceptor). The
        // tap-thread predicate must NOT read @MainActor state: brightnessShouldSwallow
        // is just a lock read via canControlNow(), which already folds in capability
        // AND the suppressBrightnessHUD setting (kept current by setEnabled below).
        brightness.start()
        brightness.setEnabled(settings.suppressBrightnessHUD)
        // Docking/undocking to an external main display changes whether the built-in
        // display is controllable; recompute so brightness keys don't stay dead (or
        // stay swallowed) until restart. IslandWindow already repositions on this.
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.brightness.refreshCapability() }
            .store(in: &bag)
        hud.brightnessShouldSwallow = { [weak brightness = brightness] _ in brightness?.canControlNow() ?? false }
        hud.brightnessApply = { [weak brightness = brightness] key in brightness?.apply(key) }

        // The tap runs when EITHER source wants it; the per-key shouldSwallow decides
        // which keys to consume. Keep HUDMonitor's volume flag in sync so volume keys
        // pass through when only brightness suppression is on (and vice-versa).
        hud.setVolumeSuppression(settings.suppressVolumeHUD)
        if settings.suppressVolumeHUD || settings.suppressBrightnessHUD { hud.startSuppression() }
        // @Published fires the current value on subscribe; .dropFirst() so the explicit
        // wiring above isn't doubled — the sinks handle SUBSEQUENT toggles. Both sinks
        // re-evaluate the "either on?" gate so toggling one never strands the tap.
        settings.$suppressVolumeHUD
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in
                guard let self else { return }
                self.hud.setVolumeSuppression(on)
                self.refreshSuppressionTap()
            }
            .store(in: &bag)
        settings.$suppressBrightnessHUD
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in
                guard let self else { return }
                self.brightness.setEnabled(on)
                self.refreshSuppressionTap()
            }
            .store(in: &bag)

        // Keep the calendar fresh WITHOUT needing the Today tab opened — the home
        // dashboard column reads `today.events`, so pull now, on a timer, and whenever
        // a calendar filter changes. (This is why the column was invisible before: the
        // only fetch lived in the Today tab's .task.)
        today.scheduleRefresh()
        Timer.publish(every: 90, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.today.scheduleRefresh() }
            .store(in: &bag)
        Publishers.MergeMany(
            settings.$enabledCalendars.map { _ in () }.eraseToAnyPublisher(),
            settings.$hideAllDayEvents.map { _ in () }.eraseToAnyPublisher(),
            settings.$remindersEnabled.map { _ in () }.eraseToAnyPublisher(),
            settings.$hideCompletedReminders.map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.today.scheduleRefresh() }
        .store(in: &bag)
        // The Show-Calendar toggle flips `dashWantsCalendar` (which lives here) — reflow
        // the open island so the dashboard column animates in/out. (Column CONTENT
        // updates on its own: the view observes `today` directly.)
        settings.$showCalendar.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in withAnimation(Motion.tabMorph) { self?.objectWillChange.send() } }
            .store(in: &bag)

        // Weather: pull now, every 20 min, and whenever a weather setting changes.
        weather.scheduleRefresh()
        Timer.publish(every: 1200, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.weather.scheduleRefresh() }
            .store(in: &bag)
        Publishers.MergeMany(
            settings.$weatherEnabled.map { _ in () }.eraseToAnyPublisher(),
            settings.$weatherUnit.map { _ in () }.eraseToAnyPublisher(),
            settings.$weatherLocationMode.map { _ in () }.eraseToAnyPublisher(),
            settings.$weatherManualCity.debounce(for: .seconds(1), scheduler: DispatchQueue.main).map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.weather.scheduleRefresh() }   // coalesced (cancels prior)
        .store(in: &bag)
        // weatherEnabled flips `dashWantsWeather` (lives here) — reflow the hull.
        settings.$weatherEnabled.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in withAnimation(Motion.tabMorph) { self?.objectWillChange.send() } }
            .store(in: &bag)

        // Restore the last-used tab when the user opts in; otherwise the @Published
        // default (.media) stands. Only honor a still-valid rail tab so a saved tab
        // from a now-disabled module doesn't strand us off-rail.
        if settings.rememberLastTab,
           let raw = UserDefaults.standard.string(forKey: "lastTab"),
           let saved = IslandTab(rawValue: raw),
           railTabs.contains(saved) {
            tab = saved
        }
    }

    /// Run the media-key tap iff EITHER suppression source is on. Idempotent:
    /// startSuppression()/stop() guard internally, and starting re-wires the
    /// per-key predicates from the latest flags.
    private func refreshSuppressionTap() {
        if settings.suppressVolumeHUD || settings.suppressBrightnessHUD {
            hud.startSuppression()
        } else {
            hud.stopSuppression()
        }
    }

    /// What the island shows when nobody is interacting — pure so the priority
    /// (transient pill > now-playing wings > background activity > invisible)
    /// is unit-tested.
    nonisolated static func resting(hudActive: Bool = false, chargeActive: Bool = false,
                                    mediaPlaying: Bool, focusActive: Bool) -> IslandPhase {
        if hudActive || chargeActive || mediaPlaying { return .compact }
        if focusActive { return .minimal }
        return .idle
    }

    /// Live media presence for hull purposes: playing, or inside the stop linger.
    /// The music live-activity master switch gates this entirely — with it off,
    /// playing media never drives the resting/compact phase or sneak peek.
    var mediaPresent: Bool {
        settings.showMusicLiveActivity && (media.isPlaying || Date() < lingerUntil)
    }

    /// Does the compact need its under-notch slot? Only when something lives there: a
    /// transient HUD/charge pill, or a sneak-peek title. Steady music is art + EQ only,
    /// so the compact hull stays short.
    var compactNeedsSlot: Bool {
        sneaking || hud.event != nil || brightness.event != nil
            || (settings.powerStatusNotifications && power.event != nil)
    }

    private var sneakWork: DispatchWorkItem?

    /// Flash the title for `mediaInactivityTimeout` seconds, then settle back to art +
    /// EQ. No-op while expanded (the title is already on screen) or paused.
    private func flashSneakPeek() {
        guard settings.showMusicLiveActivity, settings.sneakPeekEnabled,
              media.isPlaying, phase != .expanded else { return }
        sneakWork?.cancel()
        setSneaking(true)
        let work = DispatchWorkItem { [weak self] in self?.setSneaking(false) }
        sneakWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(max(1, settings.mediaInactivityTimeout)),
                                      execute: work)
    }

    /// Fire a one-shot face beat; auto-clears so the next appearance doesn't replay it.
    private func emitFaceEvent(_ e: FaceEvent) {
        faceEvent = e
        faceEventWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.faceEvent = .none }
        faceEventWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }

    private func refreshLyrics() {
        lyrics.update(title: media.trackTitle, artist: media.trackArtist,
                      album: media.trackAlbum, duration: media.durationSeconds)
    }

    private func setSneaking(_ on: Bool) {
        guard sneaking != on else { return }
        withAnimation(Motion.restingMorph) { sneaking = on }
        onPhaseChange?(phase)   // grow/shrink the compact hull for the title slot
    }

    private var restingPhase: IslandPhase {
        Self.resting(hudActive: hud.event != nil || brightness.event != nil,
                     chargeActive: settings.powerStatusNotifications && power.event != nil,
                     mediaPlaying: mediaPresent,
                     focusActive: pomodoro.isActive)
    }

    private func setPhase(_ p: IslandPhase) {
        guard phase != p else { return }
        let from = phase
        withAnimation(Motion.phase(from: from, to: p)) {
            phase = p
        }
        onPhaseChange?(p)
        if p == .expanded || from == .expanded { Haptics.snap() }
    }

    /// Re-derive the resting presentation when a background activity starts or
    /// stops. Never interrupts an expanded (interacting) island. Re-fires the
    /// phase hook even without a phase change: the resting HULL can grow within
    /// a phase (HUD-only compact → media compact) and the panel must keep up.
    private func restingChanged() {
        withAnimation(Motion.restingMorph) { objectWillChange.send() }
        guard phase != .expanded else { return }
        setPhase(restingPhase)
        onPhaseChange?(phase)
    }

    private func mediaPlayingChanged(_ playing: Bool) {
        lingerWork?.cancel()
        lingerWork = nil
        if !playing {
            lingerUntil = Date().addingTimeInterval(3)
            let work = DispatchWorkItem { [weak self] in self?.restingChanged() }
            lingerWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.05, execute: work)
        } else {
            lingerUntil = .distantPast
        }
        restingChanged()
    }

    /// Hover intent: a short dwell before expanding (a pointer passing through the
    /// menu bar shouldn't pop the island), 250ms grace on the way out.
    func hoverChanged(inside: Bool) {
        if inside {
            cancelCollapse()
            guard phase != .expanded, dwellWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                self?.dwellWork = nil
                // A held button means a press/drag is in progress — the long-press
                // (→ Bar) or the drop delegate owns this interaction, not hover.
                guard NSEvent.pressedMouseButtons == 0 else { return }
                self?.expand()
            }
            dwellWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + settings.hoverDwell, execute: work)
        } else {
            dwellWork?.cancel()
            dwellWork = nil
            scheduleCollapse()
        }
    }

    /// Lock screen = display-only: the resting surfaces (wings, glow) stay
    /// visible, but the island never expands into its interactive form.
    private(set) var isScreenLocked = false

    func screenLocked(_ locked: Bool) {
        isScreenLocked = locked
        if locked { collapseNow() }
    }

    func expand(showing newTab: IslandTab? = nil) {
        guard !isScreenLocked else { return }
        cancelCollapse()
        if let newTab {
            tab = newTab
        } else if tab == .cam || tab == .bar || !railTabs.contains(tab) {
            // Hover/hotkey restore must never silently re-light the camera, and
            // Bar/disabled tabs aren't resting destinations.
            tab = railTabs.first ?? .media
        }
        setPhase(.expanded)
    }

    func scheduleCollapse(after delay: TimeInterval = 0.25) {
        collapseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.isPointerInside?() == true { return }   // spurious exit — stay open
            self.setPhase(self.restingPhase)
        }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func cancelCollapse() {
        collapseWork?.cancel()
        collapseWork = nil
    }

    /// Immediate collapse — e.g. before forwarding a synthetic menu-bar click.
    func collapseNow() {
        cancelCollapse()
        dwellWork?.cancel()
        dwellWork = nil
        setPhase(restingPhase)
    }

    func toggleIsland() {
        isExpanded ? collapseNow() : expand()
    }

    /// Tab selection with the island's one morph animation — rail clicks and
    /// swipes both come through here so motion policy lives in one place.
    func selectTab(_ newTab: IslandTab) {
        guard tab != newTab else { return }
        withAnimation(Motion.tabMorph) { tab = newTab }
        // Persist for next launch when the user opts in (restored in init).
        if settings.rememberLastTab {
            UserDefaults.standard.set(newTab.rawValue, forKey: "lastTab")
        }
    }

    /// Swipe navigation: step through the rail (wrapping). A non-rail surface
    /// (Bar) re-enters the rail at its first tab.
    func cycleTab(by step: Int) {
        guard isExpanded else { return }
        let tabs = railTabs
        guard let idx = tabs.firstIndex(of: tab) else {
            selectTab(tabs[0])
            return
        }
        let next = (idx + step + tabs.count) % tabs.count
        guard next != idx else { return }
        Haptics.snap()
        selectTab(tabs[next])
    }

    func addToShelf(_ urls: [URL]) {
        for url in urls where !shelf.contains(url) {
            shelf.append(url)
        }
    }
}
