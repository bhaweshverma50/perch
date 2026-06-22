import AppKit
import CoreGraphics
import os

/// Drives the BUILT-IN display's brightness so the brightness keys show Perch's pill
/// instead of the native macOS HUD. Mirrors HUDMonitor's volume path: a thread-safe
/// "can we drive it right now?" snapshot the interceptor reads on the tap thread, and
/// a main-actor `apply`/`event` that flashes the pill.
///
/// Brightness has no public API, so we resolve two PRIVATE DisplayServices symbols by
/// path. The framework is Apple-signed, so a notarized non-sandboxed app loads it with
/// no entitlement. If the symbols don't resolve (or the main display is external) we
/// stay uncontrollable → the keys pass through to the system HUD (no dead keys).
@MainActor
final class BrightnessController: ObservableObject {
    /// 0…1 transient level for the pill; nil when no recent keypress.
    @Published private(set) var event: Float?

    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private var get: GetFn?
    private var set: SetFn?
    private var dismiss: DispatchWorkItem?

    private static let log = Logger(subsystem: "com.perch.app", category: "BrightnessController")

    /// Thread-safe snapshot the interceptor's `shouldSwallow` reads on the TAP THREAD.
    /// It ANDs three things: symbols resolved, built-in main display, AND the user's
    /// `suppressBrightnessHUD` setting. Folding the setting in here keeps the tap-thread
    /// predicate a single lock read — it never touches `@MainActor` state.
    private struct Gate { var capable = false; var enabled = true }
    private let gate = OSAllocatedUnfairLock(initialState: Gate())

    /// The one thing the tap thread calls — pure lock read, no `self`, no main actor.
    nonisolated func canControlNow() -> Bool {
        gate.withLock { $0.capable && $0.enabled }
    }

    func start() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW) else {
            Self.log.error("dlopen(DisplayServices) failed — brightness keys pass through to system HUD")
            return
        }
        if let s = dlsym(h, "DisplayServicesGetBrightness") { get = unsafeBitCast(s, to: GetFn.self) }
        if let s = dlsym(h, "DisplayServicesSetBrightness") { set = unsafeBitCast(s, to: SetFn.self) }
        refreshCapability()
    }

    /// Built-in display + both symbols resolved → controllable. External main display
    /// (or missing symbols) → not (keys pass through to the system HUD).
    func refreshCapability() {
        let ok = get != nil && set != nil && CGDisplayIsBuiltin(CGMainDisplayID()) != 0
        gate.withLock { $0.capable = ok }
    }

    /// Fold the user's `suppressBrightnessHUD` setting into the tap-thread gate so the
    /// interceptor predicate stays `{ canControlNow() }` and reads no main-actor state.
    func setEnabled(_ enabled: Bool) {
        gate.withLock { $0.enabled = enabled }
    }

    func current() -> Float {
        guard let get else { return 0 }
        var v: Float = 0; _ = get(CGMainDisplayID(), &v); return v
    }

    /// Apply a brightness key, show the pill. Tahoe safety: if a "successful" set
    /// doesn't actually move the value, mark uncontrollable so subsequent keys pass
    /// through to the system HUD instead of dying silently.
    func apply(_ key: MediaKey) {
        guard let set else { return }
        let before = current()
        let target = VolumeMath.stepped(before, key == .brightnessUp ? .up : .down)  // reuse 1/16 step
        _ = set(CGMainDisplayID(), target)
        let after = current()
        if abs(after - before) < 0.001 && abs(target - before) > 0.001 {
            gate.withLock { $0.capable = false }   // swallow-but-no-change (Tahoe) → stop owning the keys
            Self.log.error("brightness set didn't move the value — disabling suppression (keys now pass through)")
        }
        show(after)
    }

    private func show(_ level: Float) {
        event = level
        dismiss?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.event = nil }
        dismiss = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: w)
    }
}
