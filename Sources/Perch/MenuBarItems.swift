import AppKit
import ApplicationServices
import ScreenCaptureKit

// MARK: - Pure classification (unit-tested)

/// One status-item window as reported by the window server, in CG (top-left-origin)
/// global coordinates.
struct MenuBarItemRecord: Equatable {
    let windowID: CGWindowID
    let frame: CGRect
    let ownerPID: Int32
    let ownerName: String
    let name: String?
    let isOnscreen: Bool
}

enum MenuBarItemClass { case visible, hidden, ignore }

enum MenuBarItemClassifier {
    /// Status-level windows fall into three buckets:
    /// - on this screen's menu-bar row and actually displayed → visible item
    /// - on this row but not displayed → hidden item. macOS either parks these far
    ///   offscreen (x ≈ -4000, behind the overflow chevron) or — with the overflow
    ///   expanded — positions them INSIDE the notch span and suppresses them. The
    ///   window server's onscreen flag is the one signal that covers both.
    /// - everything else (our own windows, the ~5000pt host strip, other displays'
    ///   rows) → ignore
    /// `ownFrames` (CG coords) is required because in modern macOS EVERY status-item
    /// window is owned by Control Centre — our own capsule can't be excluded by pid
    /// or window ID, only by where it sits.
    static func classify(_ rec: MenuBarItemRecord, screenCG: CGRect, ownPID: Int32,
                         ownFrames: [CGRect] = []) -> MenuBarItemClass {
        if rec.ownerPID == ownPID { return .ignore }
        if ownFrames.contains(where: {
            abs($0.minX - rec.frame.minX) <= 6 && abs($0.minY - rec.frame.minY) <= 6
        }) { return .ignore }                                   // our own capsule
        if rec.frame.width >= 500 { return .ignore }            // menu bar host strip
        if abs(rec.frame.minY - screenCG.minY) > 4 { return .ignore }  // another display's row
        return rec.isOnscreen ? .visible : .hidden
    }
}

// MARK: - Live model

struct BarItem: Identifiable {
    let id: CGWindowID
    let frame: CGRect          // CG top-left global coords
    let isHidden: Bool         // parked offscreen by macOS (notch / overflow chevron)
    let ownerPID: Int32        // owning app — synthetic clicks are tagged with it
    let ownerName: String
    let name: String?
    var image: CGImage?
}

/// Mirrors the menu-bar status items into the island: enumerates the status-level
/// windows, captures each one's live pixels via ScreenCaptureKit (works even for
/// items macOS parked offscreen), and forwards clicks back to the real items.
@MainActor
final class MenuBarItemsModel: ObservableObject {
    @Published private(set) var visible: [BarItem] = []
    @Published private(set) var hidden: [BarItem] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var needsScreenRecording = false
    @Published private(set) var needsAccessibility = false
    @Published private(set) var note: String?

    /// Wired by IslandState: collapse the island before forwarding synthetic clicks —
    /// the expanded panel floats over the menu bar and would eat them otherwise.
    var collapseIsland: (() -> Void)?

    private var screenCG: CGRect = .zero
    private var lastGeometry: NotchGeometry?
    /// SCK can't screenshot windows the server isn't compositing (parked items), but
    /// any item captured while revealed keeps its last-known pixels here — so hidden
    /// chips show real icons once the overflow has been open even once.
    private var imageCache: [CGWindowID: CGImage] = [:]

    /// The screen's menu-bar row in CG (top-left-origin) global coordinates.
    private static func cgRect(of appKitScreen: CGRect) -> CGRect {
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? appKitScreen.maxY
        return CGRect(x: appKitScreen.minX, y: primaryMaxY - appKitScreen.maxY,
                      width: appKitScreen.width, height: appKitScreen.height)
    }

    func refresh(geometry: NotchGeometry) async {
        guard !isRefreshing else { return }
        guard CGPreflightScreenCaptureAccess() else {
            needsScreenRecording = true
            return
        }
        needsScreenRecording = false
        isRefreshing = true
        defer { isRefreshing = false }

        lastGeometry = geometry
        screenCG = Self.cgRect(of: geometry.screen)
        let records = Self.statusItemRecords()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // Our own windows' frames, flipped into CG (top-left) coordinates — the only
        // way to recognise our capsule among the CC-owned status windows.
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        let ownFrames = NSApp.windows.map { w -> CGRect in
            let f = w.frame
            return CGRect(x: f.minX, y: primaryMaxY - f.maxY, width: f.width, height: f.height)
        }

        var vis: [BarItem] = [], hid: [BarItem] = []
        for rec in records {
            switch MenuBarItemClassifier.classify(rec, screenCG: screenCG, ownPID: ownPID,
                                                  ownFrames: ownFrames) {
            case .visible:
                vis.append(BarItem(id: rec.windowID, frame: rec.frame, isHidden: false,
                                   ownerPID: rec.ownerPID, ownerName: rec.ownerName,
                                   name: rec.name, image: nil))
            case .hidden:
                hid.append(BarItem(id: rec.windowID, frame: rec.frame, isHidden: true,
                                   ownerPID: rec.ownerPID, ownerName: rec.ownerName,
                                   name: rec.name, image: nil))
            case .ignore:
                break
            }
        }
        vis.sort { $0.frame.minX < $1.frame.minX }
        hid.sort { $0.frame.minX < $1.frame.minX }

        // Publish IMMEDIATELY with cached pixels — the Bar must open in one beat,
        // not after N sequential captures. Fresh captures then trickle in below.
        for i in vis.indices { vis[i].image = imageCache[vis[i].id] }
        for i in hid.indices { hid[i].image = imageCache[hid[i].id] }
        visible = vis
        hidden = hid

        // The cache only stays useful while bounded: drop windows that no longer exist.
        let liveIDs = Set(vis.map(\.id)).union(hid.map(\.id))
        imageCache = imageCache.filter { liveIDs.contains($0.key) }

        // Capture live pixels for every item CONCURRENTLY — desktop-independent
        // capture reads the window's own backing store, so even parked-offscreen
        // items render. Sequential awaits made opening the Bar take seconds.
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            let byID = Dictionary(uniqueKeysWithValues: content.windows.map { ($0.windowID, $0) })
            let captured = await withTaskGroup(of: (CGWindowID, CGImage?).self) { group in
                for id in liveIDs {
                    group.addTask { (id, await Self.capture(byID[id])) }
                }
                var results: [CGWindowID: CGImage] = [:]
                for await (id, image) in group {
                    if let image { results[id] = image }
                }
                return results
            }
            for (id, image) in captured { imageCache[id] = image }
            for i in vis.indices { vis[i].image = imageCache[vis[i].id] }
            for i in hid.indices { hid[i].image = imageCache[hid[i].id] }
        } catch {
            note = "Couldn't capture the menu bar (\(error.localizedDescription))"
        }

        visible = vis
        hidden = hid
    }

    private static func statusItemRecords() -> [MenuBarItemRecord] {
        let info = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 25,   // NSStatusWindowLevel
                  let num = w[kCGWindowNumber as String] as? CGWindowID,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
            return MenuBarItemRecord(
                windowID: num,
                frame: CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0,
                              width: b["Width"] ?? 0, height: b["Height"] ?? 0),
                ownerPID: Int32(w[kCGWindowOwnerPID as String] as? Int ?? 0),
                ownerName: w[kCGWindowOwnerName as String] as? String ?? "?",
                name: w[kCGWindowName as String] as? String,
                isOnscreen: (w[kCGWindowIsOnscreen as String] as? Bool) ?? false)
        }
    }

    private static func capture(_ window: SCWindow?) async -> CGImage? {
        guard let window else { return nil }
        let cfg = SCStreamConfiguration()
        cfg.width = max(2, Int(window.frame.width) * 2)     // 2x for Retina chips
        cfg.height = max(2, Int(window.frame.height) * 2)
        cfg.showsCursor = false
        cfg.backgroundColor = .clear
        cfg.ignoreShadowsSingleWindow = true
        let filter = SCContentFilter(desktopIndependentWindow: window)
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
    }

    // MARK: Activation

    /// Open a status item. Preferred path is a positionless AXPress on the item's
    /// AX element — it works even for items the notch suppresses, never moves the
    /// user's cursor, and the opened menu draws above the island. Synthetic clicks
    /// are the fallback, and require collapsing the island first (the expanded panel
    /// floats over the menu bar and would swallow them).
    func activate(_ item: BarItem) async {
        guard AXIsProcessTrustedWithOptions(
            [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) else {
            needsAccessibility = true
            return
        }
        needsAccessibility = false

        // Drive the fallback ladder (BarActivation) through a bounded retry budget.
        // Each rung returns whether it actually fired the item; on failure we ask the
        // ladder for the next rung — degrading AX → synthetic click → give up, or
        // retrying clicks/dances — and only surface a user-facing note once the budget
        // is spent. AX is positionless so it needs no island collapse; the synthetic
        // paths do (the expanded panel floats over the bar and would eat the click).
        let maxAttempts = 3
        let frame = item.frame
        let hasAX = await Task.detached { Self.axPressExtra(matching: frame) }.value
        // axPressExtra both detects AND presses; if it matched, the press already
        // happened, so a true return means success on attempt 1.
        if hasAX {
            scheduleRefresh()
            return
        }

        var action = BarActivation.firstAction(isHidden: item.isHidden, hasAXMatch: false)
        var attempt = 1
        while attempt <= maxAttempts {
            let succeeded: Bool
            switch action {
            case .axPress:
                // The AX rung already ran above; a degraded ladder shouldn't re-enter it.
                succeeded = false
            case .syntheticClick:
                succeeded = await syntheticClick(item, isRetry: attempt > 1)
            case .chevronDance:
                succeeded = await chevronDance(toReveal: item)
            case .giveUp:
                succeeded = false
            }
            if succeeded {
                scheduleRefresh()
                return
            }
            action = BarActivation.nextAction(after: action, attempt: attempt, maxAttempts: maxAttempts)
            if action == .giveUp { break }
            attempt += 1
        }

        note = "macOS won't reveal that item right now"
        scheduleRefresh()
    }

    /// Forward a real click to a visible item's position. Collapses the island, waits
    /// for the hull to actually clear the item (bounded, no fixed delay), then posts a
    /// PID-tagged session-level click. On a retry, a tiny wake nudge is posted first.
    private func syntheticClick(_ item: BarItem, isRetry: Bool) async -> Bool {
        collapseIsland?()
        await waitForIslandToClear(item)
        let point = CGPoint(x: item.frame.midX, y: item.frame.midY)
        if isRetry {
            // Some apps' status windows ignore the first event after a relayout; a
            // throwaway "wake" click toward the target nudges the server before the
            // real one (clean reimplementation of Ice's MenuBarItemManager wake step).
            await Self.wake(at: point, pid: item.ownerPID, windowID: item.id)
        }
        await Self.click(at: point, pid: item.ownerPID, windowID: item.id)
        return true
    }

    /// The overflow-chevron dance for a parked item with no AX identity: collapse,
    /// click the chevron, then wait (bounded, polling) for macOS to slide the item
    /// on-screen and click it the instant it lands. Returns false on timeout.
    private func chevronDance(toReveal item: BarItem) async -> Bool {
        guard let chevron = visible.first else { return false }
        note = "Revealing…"
        defer { note = nil }
        collapseIsland?()
        await waitForIslandToClear(chevron)
        await Self.click(at: CGPoint(x: chevron.frame.midX, y: chevron.frame.midY),
                         pid: chevron.ownerPID, windowID: chevron.id)
        guard let f = await waitForItemOnscreen(item) else { return false }
        await Self.click(at: CGPoint(x: f.midX, y: f.midY), pid: item.ownerPID, windowID: item.id)
        return true
    }

    /// Replaces the fixed 450ms shrink delay: poll until the island hull no longer
    /// covers the target item, capped at ~300ms at ~10ms granularity, returning as
    /// soon as it's clear (or the cap elapses — clicking is still worth a shot).
    private func waitForIslandToClear(_ item: BarItem) async {
        let deadline = Date().addingTimeInterval(0.3)
        let target = CGPoint(x: item.frame.midX, y: item.frame.midY)
        while Date() < deadline {
            if !Self.islandHullCovers(target) { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Replaces the 20×100ms chevron poll: poll the parked item's live frame at ~10ms
    /// up to a ~700ms cap, returning its frame the instant it slides fully on-screen,
    /// or nil on timeout.
    private func waitForItemOnscreen(_ item: BarItem) async -> CGRect? {
        let deadline = Date().addingTimeInterval(0.7)
        while Date() < deadline {
            if let f = Self.currentFrame(of: item.id), Self.isOnscreen(item.id),
               f.minX >= screenCG.minX, f.maxX <= screenCG.maxX {
                return f
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }

    /// Does any of our own (island) windows currently cover this CG point? Used to
    /// know when the collapsing panel has stopped overlapping the bar item.
    @MainActor
    private static func islandHullCovers(_ pointCG: CGPoint) -> Bool {
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        for w in NSApp.windows where w.isVisible {
            let f = w.frame
            let cg = CGRect(x: f.minX, y: primaryMaxY - f.maxY, width: f.width, height: f.height)
            if cg.contains(pointCG) { return true }
        }
        return false
    }

    /// Scan every running app's AXExtrasMenuBar for the element matching the given
    /// window frame, and press it. Suppressed items keep their real under-notch
    /// positions in AX, which is what makes this work at all.
    ///
    /// Adjacent status items sit edge-to-edge, so loose containment matches the
    /// NEIGHBOUR's element too (Cursor's chip was opening Zoom's menu). Collect every
    /// candidate and press only the globally CLOSEST one to the item's origin.
    nonisolated private static func axPressExtra(matching frame: CGRect) -> Bool {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var best: (element: AXUIElement, distance: CGFloat)?
        for app in NSWorkspace.shared.runningApplications where app.processIdentifier != ownPID {
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(ax, 0.3)   // don't hang on busy apps
            var barRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(ax, "AXExtrasMenuBar" as CFString, &barRef) == .success,
                  let bar = barRef, CFGetTypeID(bar) == AXUIElementGetTypeID() else { continue }
            var kidsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kidsRef) == .success,
                  let kids = kidsRef as? [AXUIElement] else { continue }
            for kid in kids {
                var posRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(kid, kAXPositionAttribute as CFString, &posRef) == .success,
                      let pv = posRef, CFGetTypeID(pv) == AXValueGetTypeID() else { continue }
                var pos = CGPoint.zero
                AXValueGetValue(pv as! AXValue, .cgPoint, &pos)
                let distance = abs(pos.x - frame.minX) + abs(pos.y - frame.minY)
                if distance <= 10, distance < (best?.distance ?? .infinity) {
                    best = (kid, distance)
                }
            }
        }
        guard let best else { return false }
        // AXPress blocks while the menu tracks and often reports cannot-complete
        // even though the menu opened — fire and trust it.
        AXUIElementSetMessagingTimeout(best.element, 0.3)
        AXUIElementPerformAction(best.element, kAXPressAction as CFString)
        return true
    }

    /// Re-mirror the bar shortly after forwarding a click — revealed items get
    /// captured (feeding the image cache) and the visible/hidden split stays honest.
    private func scheduleRefresh() {
        guard let geometry = lastGeometry else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            await self?.refresh(geometry: geometry)
        }
    }

    private static func isOnscreen(_ windowID: CGWindowID) -> Bool {
        guard let info = CGWindowListCreateDescriptionFromArray([windowID] as CFArray) as? [[String: Any]] else { return false }
        return (info.first?[kCGWindowIsOnscreen as String] as? Bool) ?? false
    }

    private static func currentFrame(of windowID: CGWindowID) -> CGRect? {
        guard let info = CGWindowListCreateDescriptionFromArray([windowID] as CFArray) as? [[String: Any]],
              let b = info.first?[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
        return CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
    }

    /// Post a synthetic left-click to a *specific* status item, tagged with the owning
    /// app's PID and the target window so the session tap routes it to that item rather
    /// than whatever happens to sit under the cursor position.
    ///
    /// Clean reimplementation of the routing trick in jordanbaird/Ice's
    /// `MenuBarItemManager` — the idea is: build the event from a `.hidSystemState`
    /// source, stamp `.eventTargetUnixProcessID` + the window-under-pointer / window id
    /// fields, and post at `.cgSessionEventTap` (NOT the HID tap). The old `nil`-source
    /// HID post was routed purely by cursor position and would land in the wrong app
    /// whenever the bar relayered. We hide the cursor and warp it back to where the
    /// user left it afterwards, so the click never shows a visible pointer jump.
    private static func click(at point: CGPoint, pid: Int32, windowID: CGWindowID) async {
        let src = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown,
                                 mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp,
                               mouseCursorPosition: point, mouseButton: .left) else { return }
        for event in [down, up] {
            event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(pid))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(windowID))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent,
                                       value: Int64(windowID))
        }
        await withHiddenCursor {
            down.post(tap: .cgSessionEventTap)
            try? await Task.sleep(for: .milliseconds(40))
            up.post(tap: .cgSessionEventTap)
        }
    }

    /// A throwaway move toward the target — same tagging as `click` but used to "wake"
    /// a status window that ignored the first event after a relayout, before the real
    /// retry click.
    private static func wake(at point: CGPoint, pid: Int32, windowID: CGWindowID) async {
        let src = CGEventSource(stateID: .hidSystemState)
        guard let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved,
                                 mouseCursorPosition: point, mouseButton: .left) else { return }
        move.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(pid))
        move.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(windowID))
        await withHiddenCursor { move.post(tap: .cgSessionEventTap) }
    }

    /// Run a cursor-warping body with the pointer hidden, then snap the system cursor
    /// back to where the user left it so synthetic posts never flash a pointer jump on
    /// the menu bar. (`NSCursor.hide`/`unhide` is balanced; the warp restores position.)
    private static func withHiddenCursor(_ body: () async -> Void) async {
        let saved = await MainActor.run { NSEvent.mouseLocation }   // AppKit (bottom-left) coords
        let primaryMaxY = await MainActor.run { NSScreen.screens.first?.frame.maxY ?? 0 }
        await MainActor.run { NSCursor.hide() }
        await body()
        // NSEvent.mouseLocation is bottom-left-origin; CGWarp wants top-left-origin.
        CGWarpMouseCursorPosition(CGPoint(x: saved.x, y: primaryMaxY - saved.y))
        CGAssociateMouseAndMouseCursorPosition(1)   // re-link HW cursor after the warp
        await MainActor.run { NSCursor.unhide() }
    }

    func requestScreenRecording() {
        CGRequestScreenCaptureAccess()
    }
}
