import AppKit
import Combine
import SwiftUI

enum IslandTab: String, CaseIterable, Identifiable {
    case shelf, media, clipboard, today, shortcuts, cam, bar
    var id: String { rawValue }

    /// Rail order (spec §3.4). Bar is a right-click/long-press secondary surface,
    /// not a tab — it mirrors the menu bar; it's a utility overlay, not a
    /// destination. Focus (pomodoro) lives inside Today as a session row.
    static let railTabs: [IslandTab] = [.media, .shelf, .clipboard, .today, .shortcuts, .cam]
    var icon: String {
        switch self {
        case .shelf: return "tray.full"
        case .media: return "play.circle"
        case .clipboard: return "doc.on.clipboard"
        case .today: return "calendar"
        case .shortcuts: return "bolt.circle"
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
@MainActor
final class IslandState: ObservableObject {
    @Published private(set) var phase: IslandPhase = .idle
    @Published var tab: IslandTab = .media
    @Published var shelf: [URL] = []

    var isExpanded: Bool { phase == .expanded }

    let pomodoro = PomodoroModel()
    let clipboard = ClipboardHistory()
    let media = MediaBridge()
    let menuBar = MenuBarItemsModel()
    let today = TodayModel()
    let shortcuts = ShortcutsModel()
    let hud = HUDMonitor()

    /// Wired by the window controller: is the pointer REALLY inside the island hull?
    /// Resizing the panel rebuilds tracking areas, which fires a spurious mouseExited
    /// even when the cursor never moved — pending collapses re-check reality first.
    var isPointerInside: (() -> Bool)?

    /// Wired by the window controller: pre-grows/shrinks the panel around animations.
    var onPhaseChange: ((IslandPhase) -> Void)?

    /// Wired by the window controller: the island's LIVE animated frame (SwiftUI
    /// window coords, top-left origin) — drives the click-through hit rect so it
    /// tracks the springing shape instead of snapping to the destination.
    var hullFrameChanged: ((CGRect) -> Void)?

    private var collapseWork: DispatchWorkItem?
    private var dwellWork: DispatchWorkItem?
    private var bag = Set<AnyCancellable>()

    init() {
        // Forwarded clicks must not land on our own floating panel.
        menuBar.collapseIsland = { [weak self] in self?.collapseNow() }
        // A running focus session is a background activity → minimal phase.
        pomodoro.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.syncRestingPhase() }
            }
            .store(in: &bag)
        // Nested ObservableObjects don't propagate — but Bar item counts feed the
        // hull size, so the island must re-lay-out when the menu-bar mirror refreshes.
        // (today/shortcuts/clipboard are deliberately NOT forwarded: nothing outside
        // their own views reads them — add a forward here if hull sizing ever does.)
        menuBar.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &bag)
        // Music starting/stopping moves the island between idle/minimal and the
        // compact now-playing wings.
        media.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.syncRestingPhase()
                    self?.objectWillChange.send()
                }
            }
            .store(in: &bag)
        media.startAmbientPolling()
        // Volume keys flash a pill under the notch, briefly waking the compact hull.
        hud.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.syncRestingPhase()
                    self?.objectWillChange.send()
                }
            }
            .store(in: &bag)
        hud.start()
    }

    /// What the island shows when nobody is interacting — pure so the priority
    /// (HUD pill > now-playing wings > focus glow > invisible) is unit-tested.
    nonisolated static func resting(hudActive: Bool = false, mediaPlaying: Bool,
                                    focusActive: Bool) -> IslandPhase {
        if hudActive || mediaPlaying { return .compact }
        if focusActive { return .minimal }
        return .idle
    }

    private var restingPhase: IslandPhase {
        Self.resting(hudActive: hud.event != nil,
                     mediaPlaying: media.isPlaying,
                     focusActive: pomodoro.isActive)
    }

    private func setPhase(_ p: IslandPhase) {
        guard phase != p else { return }
        phase = p
        onPhaseChange?(p)
    }

    /// Re-derive the resting presentation when a background activity starts or
    /// stops. Never interrupts an expanded (interacting) island.
    private func syncRestingPhase() {
        guard phase != .expanded else { return }
        setPhase(restingPhase)
    }

    /// Hover intent: 60ms dwell before expanding (a pointer passing through the menu
    /// bar shouldn't pop the island), 250ms grace on the way out.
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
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
        if let newTab { tab = newTab }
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

    /// Swipe navigation: step through the rail (wrapping). A non-rail surface
    /// (Bar) re-enters the rail at its first tab.
    func cycleTab(by step: Int) {
        guard isExpanded else { return }
        let tabs = IslandTab.railTabs
        guard let idx = tabs.firstIndex(of: tab) else {
            withAnimation(.easeOut(duration: 0.18)) { tab = tabs[0] }
            return
        }
        let next = (idx + step + tabs.count) % tabs.count
        withAnimation(.easeOut(duration: 0.18)) { tab = tabs[next] }
    }

    func addToShelf(_ urls: [URL]) {
        for url in urls where !shelf.contains(url) {
            shelf.append(url)
        }
    }
}
