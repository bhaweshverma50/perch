import AppKit
import CoreGraphics
import os

/// Owns a CGEventTap that intercepts the system-defined media keys at the HID level
/// and swallows the volume keys so the native macOS volume HUD never fires — Perch
/// shows its own pill instead.
///
/// Why `.cghidEventTap` + `.defaultTap`: the OSD (the native HUD) is driven by an
/// XPC service that observes events at the session level. A `.cgSessionEventTap` is
/// already too late — the OSD has fired. We must sit at the lowest layer
/// (`.cghidEventTap`) and we must be a `.defaultTap` (not `.listenOnly`) so we can
/// return `nil` to consume the event.
///
/// Concurrency: the C callback runs OFF the main actor on the tap's run-loop thread.
/// It CANNOT capture `self` (it's a bare C function pointer), so we recover an
/// `InterceptorCore` through the `userInfo` refcon. The swallow decision
/// (`shouldSwallow`) runs synchronously on that thread and must be cheap +
/// thread-safe — the core guards it (and the tap port, for re-enable) behind locks.
/// Only the apply action (`onKey`) hops to main.
@MainActor
final class MediaKeyInterceptor {
    /// Called SYNCHRONOUSLY from the tap thread — must be cheap + thread-safe.
    /// Return true to swallow the key (consume it + apply our own action).
    var shouldSwallow: ((MediaKey) -> Bool)? {
        get { core.getShouldSwallow() }
        set { core.setShouldSwallow(newValue) }
    }
    /// Called on the MAIN actor to apply the volume change after a swallow.
    var onKey: ((MediaKey) -> Void)? {
        get { core.getOnKey() }
        set { core.setOnKey(newValue) }
    }

    /// The thread-safe heart of the interceptor — what the C callback talks to.
    private let core = InterceptorCore()

    private var runLoopSource: CFRunLoopSource?
    private var watchdog: Timer?

    func start() {
        guard core.tapPort == nil else { return }
        attachTap()  // may no-op (logs) if Accessibility isn't granted yet
        startWatchdog()
    }

    func stop() {
        watchdog?.invalidate()
        watchdog = nil
        teardownTap()
    }

    // MARK: - Tap lifecycle

    private func attachTap() {
        guard let port = core.createTap() else {
            // Accessibility not granted, or another tap owns these events — fail
            // gracefully. The watchdog will retry so a later grant heals it.
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func teardownTap() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
        runLoopSource = nil
        core.releaseTap()
    }

    // MARK: - Watchdog

    /// macOS can silently disable a tap on re-sign / sleep-wake / secure input.
    /// Re-enable-in-callback handles the timeout case; this covers the rest, and
    /// also retries creation if Accessibility wasn't granted at first `start()`.
    private func startWatchdog() {
        guard watchdog == nil else { return }
        let timer = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkTap() }
        }
        timer.tolerance = 1.0
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func checkTap() {
        guard let port = core.tapPort else {
            attachTap()  // never came up (e.g. permission was denied) — try again
            return
        }
        if !CGEvent.tapIsEnabled(tap: port) {
            teardownTap()
            attachTap()
        }
    }
}

/// Thread-safe core touched by the C callback. NOT main-actor isolated by design:
/// the tap thread reads `shouldSwallow` and re-enables the tap port synchronously.
/// Mutable closures live behind a lock; the tap port is set once at creation (on
/// main) and read on the tap thread — both protected by the same lock.
final class InterceptorCore: @unchecked Sendable {
    fileprivate static let log = Logger(subsystem: "com.perch.app", category: "MediaKeyInterceptor")

    private let lock = OSAllocatedUnfairLock<State>(initialState: State())
    private struct State: @unchecked Sendable {
        var shouldSwallow: ((MediaKey) -> Bool)?
        var onKey: ((MediaKey) -> Void)?
        var port: CFMachPort?
        /// Bit pattern of the `Unmanaged.passRetained(self)` pointer handed to the
        /// tap as its refcon. Held alongside `port` so teardown can balance the
        /// retain with exactly one `release()` — see `createTap`/`releaseTap`.
        /// Stored as `UInt` (not a raw pointer) so it crosses the lock's
        /// `@Sendable` closure boundary; 0 means "no live refcon".
        var refcon: UInt = 0
    }

    func getShouldSwallow() -> ((MediaKey) -> Bool)? { lock.withLock { $0.shouldSwallow } }
    func setShouldSwallow(_ value: ((MediaKey) -> Bool)?) { lock.withLock { $0.shouldSwallow = value } }
    func getOnKey() -> ((MediaKey) -> Void)? { lock.withLock { $0.onKey } }
    func setOnKey(_ value: ((MediaKey) -> Void)?) { lock.withLock { $0.onKey = value } }

    /// The live tap port (nil until created / after release). Read on main + tap thread.
    var tapPort: CFMachPort? { lock.withLock { $0.port } }

    /// Build the tap (on main, from `MediaKeyInterceptor`). Hands the tap a
    /// RETAINED reference to `self` as its refcon so the core is guaranteed to
    /// outlive any active tap — the tap thread can dereference it safely even if
    /// the owning `MediaKeyInterceptor` is gone. The retain is balanced by exactly
    /// one `release()` in `releaseTap()`.
    func createTap() -> CFMachPort? {
        // 1 << 14 == NX_SYSDEFINED (kCGEventSystemDefined isn't surfaced in Swift).
        let mask = CGEventMask(1 << 14)
        let refcon = Unmanaged.passRetained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: mediaKeyTapCallback,
            userInfo: refcon
        ) else {
            // Tap creation failed — balance the retain we just took so it doesn't leak.
            Unmanaged<InterceptorCore>.fromOpaque(refcon).release()
            Self.log.error("CGEvent.tapCreate returned nil — media-key suppression inactive (will retry)")
            return nil
        }
        // Compute the bit pattern outside the closure so only a Sendable UInt
        // crosses the lock's @Sendable boundary (not the raw pointer itself).
        let refconBits = UInt(bitPattern: refcon)
        lock.withLock {
            $0.port = port
            $0.refcon = refconBits
        }
        return port
    }

    func releaseTap() {
        // Capture the refcon bit pattern under the lock, clear state, then balance
        // the retain OUTSIDE the lock (release() must not run with the lock held).
        let refconBits: UInt = lock.withLock {
            if let port = $0.port { CGEvent.tapEnable(tap: port, enable: false) }
            $0.port = nil
            let bits = $0.refcon
            $0.refcon = 0
            return bits
        }
        if let refcon = UnsafeMutableRawPointer(bitPattern: refconBits) {
            Unmanaged<InterceptorCore>.fromOpaque(refcon).release()
        }
    }

    /// Re-enable from the callback after a timeout / secure-input disable.
    func reenableTap() {
        if let port = tapPort { CGEvent.tapEnable(tap: port, enable: true) }
    }

    /// `kCGEventSystemDefined` (== NX_SYSDEFINED, 14) — not surfaced as a Swift case.
    private static let systemDefined = CGEventType(rawValue: 14)!

    /// Decide swallow-vs-passthrough SYNCHRONOUSLY on the tap thread.
    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard type == Self.systemDefined else { return Unmanaged.passUnretained(event) }
        // subtype 8 == NX_SUBTYPE_AUX_CONTROL_BUTTONS (the media-key subtype).
        guard let nsEvent = NSEvent(cgEvent: event), nsEvent.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }
        guard let key = MediaKey.decode(data1: nsEvent.data1) else {
            return Unmanaged.passUnretained(event)
        }
        // shouldSwallow is thread-safe. If we can't drive the device it returns
        // false → pass the event through so the native HUD still works (no dead
        // keys — the safety fallback).
        guard getShouldSwallow()?(key) == true else {
            return Unmanaged.passUnretained(event)
        }
        if let apply = getOnKey() {
            DispatchQueue.main.async { apply(key) }
        }
        return nil  // consume — the native HUD never sees it
    }
}

/// Bare C function pointer (`CGEventTapCallBack`) — cannot capture context, so it
/// recovers the core from `refcon` and dispatches into it.
private func mediaKeyTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let core = Unmanaged<InterceptorCore>.fromOpaque(refcon).takeUnretainedValue()

    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        core.reenableTap()
        return Unmanaged.passUnretained(event)
    }

    return core.handle(type: type, event: event)
}
