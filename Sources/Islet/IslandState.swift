import AppKit
import Combine

enum IslandTab: String, CaseIterable, Identifiable {
    case shelf, media, pomodoro, clipboard, bar
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .shelf: return "tray.full"
        case .media: return "play.circle"
        case .pomodoro: return "timer"
        case .clipboard: return "doc.on.clipboard"
        case .bar: return "menubar.rectangle"
        }
    }
    var title: String {
        switch self {
        case .shelf: return "Shelf"
        case .media: return "Media"
        case .pomodoro: return "Focus"
        case .clipboard: return "Clips"
        case .bar: return "Bar"
        }
    }
}

/// Central observable state for the island: expansion, active tab, and the models
/// that must outlive any one SwiftUI view (shelf items, clipboard history, pomodoro).
@MainActor
final class IslandState: ObservableObject {
    @Published var isExpanded = false
    @Published var tab: IslandTab = .shelf
    @Published var shelf: [URL] = []

    let pomodoro = PomodoroModel()
    let clipboard = ClipboardHistory()
    let stats = SystemStats()
    let media = MediaBridge()
    let menuBar = MenuBarItemsModel()

    init() {
        // Forwarded clicks must not land on our own floating panel.
        menuBar.collapseIsland = { [weak self] in
            guard let self, self.isExpanded else { return }
            self.cancelCollapse()
            self.isExpanded = false
            self.onExpansionChange?(false)
        }
    }

    /// Collapse with a grace period so brief mouse exits (e.g. crossing to a tab) don't
    /// slam the island shut. Re-entering cancels the pending collapse.
    private var collapseWork: DispatchWorkItem?

    /// Wired by the window controller: is the pointer REALLY inside the panel? Resizing
    /// the panel rebuilds tracking areas, which fires a spurious mouseExited even when
    /// the cursor never moved — so the pending collapse re-checks reality before firing.
    var isPointerInside: (() -> Bool)?

    func scheduleCollapse(after delay: TimeInterval = 0.45) {
        collapseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.isPointerInside?() == true { return }   // spurious exit — stay open
            self.isExpanded = false
            self.onExpansionChange?(false)
        }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func cancelCollapse() {
        collapseWork?.cancel()
        collapseWork = nil
    }

    func expand() {
        cancelCollapse()
        guard !isExpanded else { return }
        isExpanded = true
        onExpansionChange?(true)
    }

    /// Wired by the window controller: resizes the panel before/after animation.
    var onExpansionChange: ((Bool) -> Void)?

    func addToShelf(_ urls: [URL]) {
        for url in urls where !shelf.contains(url) {
            shelf.append(url)
        }
    }
}
