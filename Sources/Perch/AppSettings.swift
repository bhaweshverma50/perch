import Foundation
import Combine
import ServiceManagement

/// User-tunable behavior, UserDefaults-backed. Everything that was a magic number
/// scattered through the code — plus the declutter switches (Cam and Do ship
/// disabled; the code stays, the rail noise goes).
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    /// Rail order is fixed (design §3.4); membership is the user's call.
    nonisolated static let railOrder: [IslandTab] = [.media, .shelf, .clipboard, .today, .shortcuts, .cam]
    nonisolated static let defaultTabs: [IslandTab] = [.media, .shelf, .clipboard, .today]

    @Published var enabledTabs: Set<IslandTab> {
        didSet { save(Array(enabledTabs.map(\.rawValue)), "enabledTabs") }
    }
    /// Hover dwell before expanding, seconds (a pointer passing through the menu
    /// bar shouldn't pop the island).
    @Published var hoverDwell: Double { didSet { save(hoverDwell, "hoverDwell") } }
    @Published var clipboardEnabled: Bool { didSet { save(clipboardEnabled, "clipboardEnabled") } }
    @Published var chargeEventsEnabled: Bool { didSet { save(chargeEventsEnabled, "chargeEventsEnabled") } }
    @Published var privacyDotsEnabled: Bool { didSet { save(privacyDotsEnabled, "privacyDotsEnabled") } }
    @Published var suppressVolumeHUD: Bool { didSet { save(suppressVolumeHUD, "suppressVolumeHUD") } }
    @Published var suppressBrightnessHUD: Bool { didSet { save(suppressBrightnessHUD, "suppressBrightnessHUD") } }
    @Published var hapticsEnabled: Bool { didSet { save(hapticsEnabled, "hapticsEnabled") } }
    @Published var launchAtLogin: Bool {
        didSet {
            save(launchAtLogin, "launchAtLogin")
            try? launchAtLogin ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        }
    }

    /// First-run gate: false until the user finishes (or skips) onboarding.
    @Published var didOnboard: Bool { didSet { save(didOnboard, "didOnboard") } }
    /// The newest app version whose WhatsNew the user has already seen. `nil` on a
    /// fresh install (onboarding covers that launch — WhatsNew never double-pops).
    @Published var lastSeenVersion: String? { didSet { save(lastSeenVersion, "lastSeenVersion") } }

    var railTabs: [IslandTab] {
        let tabs = Self.railOrder.filter(enabledTabs.contains)
        return tabs.isEmpty ? [.media] : tabs
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.array(forKey: "enabledTabs") as? [String] {
            enabledTabs = Set(raw.compactMap(IslandTab.init(rawValue:)))
        } else {
            enabledTabs = Set(Self.defaultTabs)
        }
        hoverDwell = defaults.object(forKey: "hoverDwell") as? Double ?? 0.06
        clipboardEnabled = defaults.object(forKey: "clipboardEnabled") as? Bool ?? true
        chargeEventsEnabled = defaults.object(forKey: "chargeEventsEnabled") as? Bool ?? true
        privacyDotsEnabled = defaults.object(forKey: "privacyDotsEnabled") as? Bool ?? true
        suppressVolumeHUD = defaults.object(forKey: "suppressVolumeHUD") as? Bool ?? true
        suppressBrightnessHUD = defaults.object(forKey: "suppressBrightnessHUD") as? Bool ?? true
        hapticsEnabled = defaults.object(forKey: "hapticsEnabled") as? Bool ?? true
        launchAtLogin = SMAppService.mainApp.status == .enabled
        didOnboard = defaults.object(forKey: "didOnboard") as? Bool ?? false
        lastSeenVersion = defaults.string(forKey: "lastSeenVersion")
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
    }

    /// Optional overload: a `nil` clears the key rather than storing `NSNull`.
    private func save(_ value: String?, _ key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}
