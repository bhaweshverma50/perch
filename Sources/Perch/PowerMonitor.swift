import Foundation
import Combine
import IOKit.ps

/// A glanceable power moment: plugged in / unplugged / battery running low.
struct ChargeEvent: Equatable {
    let percent: Int
    let charging: Bool
    let low: Bool
}

/// The current battery state for the persistent rail indicator (nil on desktop Macs).
struct BatteryLevel: Equatable {
    let percent: Int
    let charging: Bool
}

/// Battery + charging awareness via the public, supported IOKit power-source API.
/// Event-driven (`IOPSNotificationCreateRunLoopSource`), zero polling: plugging or
/// unplugging the charger surfaces a transient pill under the notch; crossing the
/// low-battery floor (10%, discharging) warns once per discharge cycle.
@MainActor
final class PowerMonitor: ObservableObject {
    @Published private(set) var event: ChargeEvent?
    /// Live battery level for the rail indicator — updated whenever the power source
    /// changes (which includes level changes). nil on batteryless Macs.
    @Published private(set) var battery: BatteryLevel?

    private var source: CFRunLoopSource?
    private var dismissWork: DispatchWorkItem?
    private var lastCharging: Bool?
    private var warnedLow = false
    private static let lowFloor = 10

    func start() {
        guard source == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(ctx).takeUnretainedValue()
            // IOKit invokes us on the run loop we attached to (main).
            MainActor.assumeIsolated { monitor.powerChanged() }
        }, context)?.takeRetainedValue() else { return }
        source = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        // Seed silently — launching plugged-in is not an event.
        let now = Self.read()
        lastCharging = now?.charging
        battery = now.map { BatteryLevel(percent: $0.percent, charging: $0.charging) }
    }

    private func powerChanged() {
        guard let now = Self.read() else { return }
        defer { lastCharging = now.charging }
        battery = BatteryLevel(percent: now.percent, charging: now.charging)

        if now.charging { warnedLow = false }

        if let last = lastCharging, last != now.charging {
            show(ChargeEvent(percent: now.percent, charging: now.charging, low: false))
            return
        }
        if !now.charging, now.percent <= Self.lowFloor, !warnedLow {
            warnedLow = true
            show(ChargeEvent(percent: now.percent, charging: false, low: true))
        }
    }

    private func show(_ e: ChargeEvent) {
        guard AppSettings.shared.chargeEventsEnabled else { return }
        event = e
        dismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.event = nil }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    /// Current battery snapshot, nil on desktop Macs (no battery → no events).
    nonisolated static func read() -> (percent: Int, charging: Bool)? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(snapshot, source)?
                    .takeUnretainedValue() as? [String: Any],
                  let capacity = info[kIOPSCurrentCapacityKey] as? Int,
                  let max = info[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let percent = Int((Double(capacity) / Double(max) * 100).rounded())
            let charging = (info[kIOPSIsChargingKey] as? Bool) ?? false
            return (percent, charging)
        }
        return nil
    }
}
