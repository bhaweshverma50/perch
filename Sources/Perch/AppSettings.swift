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

    // MARK: - General
    @Published var showMenuBarIcon: Bool { didSet { save(showMenuBarIcon, "showMenuBarIcon") } }
    @Published var showOnAllDisplays: Bool { didSet { save(showOnAllDisplays, "showOnAllDisplays") } }
    @Published var preferredDisplay: String { didSet { save(preferredDisplay, "preferredDisplay") } }
    @Published var autoSwitchDisplays: Bool { didSet { save(autoSwitchDisplays, "autoSwitchDisplays") } }
    @Published var notchHeightNotch: NotchHeightMode { didSet { save(notchHeightNotch.rawValue, "notchHeightNotch") } }
    @Published var notchHeightNonNotch: NotchHeightMode { didSet { save(notchHeightNonNotch.rawValue, "notchHeightNonNotch") } }
    @Published var openOnHover: Bool { didSet { save(openOnHover, "openOnHover") } }
    @Published var rememberLastTab: Bool { didSet { save(rememberLastTab, "rememberLastTab") } }
    @Published var gesturesEnabled: Bool { didSet { save(gesturesEnabled, "gesturesEnabled") } }
    @Published var gestureHorizontalMedia: Bool { didSet { save(gestureHorizontalMedia, "gestureHorizontalMedia") } }
    @Published var gestureCloseEnabled: Bool { didSet { save(gestureCloseEnabled, "gestureCloseEnabled") } }
    @Published var gestureSensitivity: GestureSensitivity { didSet { save(gestureSensitivity.rawValue, "gestureSensitivity") } }

    // MARK: - Appearance
    @Published var alwaysShowTabs: Bool { didSet { save(alwaysShowTabs, "alwaysShowTabs") } }
    @Published var showSettingsIconInNotch: Bool { didSet { save(showSettingsIconInNotch, "showSettingsIconInNotch") } }
    @Published var colouredSpectrogram: Bool { didSet { save(colouredSpectrogram, "colouredSpectrogram") } }
    @Published var playerTinting: Bool { didSet { save(playerTinting, "playerTinting") } }
    @Published var blurBehindArt: Bool { didSet { save(blurBehindArt, "blurBehindArt") } }
    @Published var sliderColour: SliderColour { didSet { save(sliderColour.rawValue, "sliderColour") } }
    @Published var mirrorEnabled: Bool { didSet { save(mirrorEnabled, "mirrorEnabled") } }
    @Published var mirrorShape: MirrorShape { didSet { save(mirrorShape.rawValue, "mirrorShape") } }
    @Published var idleFaceEnabled: Bool { didSet { save(idleFaceEnabled, "idleFaceEnabled") } }
    /// Gap (pt) between the idle face's two eyes — "bring eyes closer". Default 56
    /// reads as one face; the old wide-framing look was 78.
    @Published var idleFaceEyeGap: Double { didSet { save(idleFaceEyeGap, "idleFaceEyeGap") } }
    /// Which companion character is shown (built-in id; user customs come later).
    @Published var activeCharacterID: String { didSet { save(activeCharacterID, "activeCharacterID") } }
    /// User colour override for the idle face. `.character` keeps each one's own palette.
    @Published var idleFaceColor: IdleFaceColor { didSet { save(idleFaceColor.rawValue, "idleFaceColor") } }
    /// Roaming pixel pet that walks the menu bar (separate overlay window). Beta.
    @Published var petEnabled: Bool { didSet { save(petEnabled, "petEnabled") } }

    /// The resolved active character (falls back to Perch). Plain lookup, no #Predicate.
    var activeCharacter: Character { Character.builtIn(activeCharacterID) ?? .perch }

    /// The in-notch eyes show only when enabled AND the roaming pet isn't taking over
    /// the notch — the pet replaces the face, so the two never appear together.
    var notchFaceActive: Bool { idleFaceEnabled && !petEnabled }

    // MARK: - Media
    @Published var showMusicLiveActivity: Bool { didSet { save(showMusicLiveActivity, "showMusicLiveActivity") } }
    @Published var sneakPeekEnabled: Bool { didSet { save(sneakPeekEnabled, "sneakPeekEnabled") } }
    @Published var sneakPeekStyle: SneakPeekStyle { didSet { save(sneakPeekStyle.rawValue, "sneakPeekStyle") } }
    @Published var mediaInactivityTimeout: Int { didSet { save(mediaInactivityTimeout, "mediaInactivityTimeout") } }
    @Published var fullScreenBehavior: FullScreenBehavior { didSet { save(fullScreenBehavior.rawValue, "fullScreenBehavior") } }
    @Published var mediaControlsOrder: [String] { didSet { save(mediaControlsOrder, "mediaControlsOrder") } }
    @Published var showLyrics: Bool { didSet { save(showLyrics, "showLyrics") } }

    // MARK: - Weather
    @Published var weatherEnabled: Bool { didSet { save(weatherEnabled, "weatherEnabled") } }
    @Published var weatherUnit: WeatherUnit { didSet { save(weatherUnit.rawValue, "weatherUnit") } }
    @Published var weatherLocationMode: WeatherLocationMode { didSet { save(weatherLocationMode.rawValue, "weatherLocationMode") } }
    @Published var weatherManualCity: String { didSet { save(weatherManualCity, "weatherManualCity") } }
    @Published var weatherAnimation: WeatherAnimationLevel { didSet { save(weatherAnimation.rawValue, "weatherAnimation") } }
    /// Testing override: force a weather effect for the backdrop (.auto = live).
    @Published var weatherPreviewCondition: WeatherPreviewCondition { didSet { save(weatherPreviewCondition.rawValue, "weatherPreviewCondition") } }

    // MARK: - Calendar
    @Published var showCalendar: Bool { didSet { save(showCalendar, "showCalendar") } }
    @Published var hideCompletedReminders: Bool { didSet { save(hideCompletedReminders, "hideCompletedReminders") } }
    @Published var hideAllDayEvents: Bool { didSet { save(hideAllDayEvents, "hideAllDayEvents") } }
    @Published var autoScrollToNextEvent: Bool { didSet { save(autoScrollToNextEvent, "autoScrollToNextEvent") } }
    @Published var alwaysShowFullEventTitles: Bool { didSet { save(alwaysShowFullEventTitles, "alwaysShowFullEventTitles") } }
    @Published var enabledCalendars: Set<String> { didSet { save(Array(enabledCalendars), "enabledCalendars") } }
    @Published var remindersEnabled: Bool { didSet { save(remindersEnabled, "remindersEnabled") } }

    // MARK: - HUDs
    @Published var hudOptionKeyBehavior: OptionKeyBehavior { didSet { save(hudOptionKeyBehavior.rawValue, "hudOptionKeyBehavior") } }
    @Published var hudProgressStyle: HUDProgressStyle { didSet { save(hudProgressStyle.rawValue, "hudProgressStyle") } }
    @Published var hudGlow: Bool { didSet { save(hudGlow, "hudGlow") } }
    @Published var hudTintAccent: Bool { didSet { save(hudTintAccent, "hudTintAccent") } }
    @Published var hudShowInOpenNotch: Bool { didSet { save(hudShowInOpenNotch, "hudShowInOpenNotch") } }
    @Published var hudOpenNotchPercent: Bool { didSet { save(hudOpenNotchPercent, "hudOpenNotchPercent") } }
    @Published var hudClosedStyle: HUDClosedStyle { didSet { save(hudClosedStyle.rawValue, "hudClosedStyle") } }
    @Published var hudClosedPercent: Bool { didSet { save(hudClosedPercent, "hudClosedPercent") } }

    // MARK: - Battery
    @Published var batteryIndicator: Bool { didSet { save(batteryIndicator, "batteryIndicator") } }
    @Published var powerStatusNotifications: Bool { didSet { save(powerStatusNotifications, "powerStatusNotifications") } }
    @Published var batteryPercentage: Bool { didSet { save(batteryPercentage, "batteryPercentage") } }
    @Published var powerStatusIcons: Bool { didSet { save(powerStatusIcons, "powerStatusIcons") } }

    // MARK: - Shelf
    @Published var shelfEnabled: Bool { didSet { save(shelfEnabled, "shelfEnabled") } }
    @Published var shelfOpenByDefault: Bool { didSet { save(shelfOpenByDefault, "shelfOpenByDefault") } }
    @Published var shelfExpandedDragArea: Bool { didSet { save(shelfExpandedDragArea, "shelfExpandedDragArea") } }
    @Published var shelfCopyOnDrag: Bool { didSet { save(shelfCopyOnDrag, "shelfCopyOnDrag") } }
    @Published var shelfRemoveAfterDrag: Bool { didSet { save(shelfRemoveAfterDrag, "shelfRemoveAfterDrag") } }
    @Published var quickShareService: QuickShareService { didSet { save(quickShareService.rawValue, "quickShareService") } }

    // MARK: - Advanced
    @Published var accentChoice: AccentChoice { didSet { save(accentChoice.rawValue, "accentChoice") } }
    @Published var accentCustomHex: String { didSet { save(accentCustomHex, "accentCustomHex") } }
    @Published var windowShadow: Bool { didSet { save(windowShadow, "windowShadow") } }
    @Published var cornerRadiusScaling: Bool { didSet { save(cornerRadiusScaling, "cornerRadiusScaling") } }
    @Published var extendHoverArea: Bool { didSet { save(extendHoverArea, "extendHoverArea") } }
    @Published var hideTitleBar: Bool { didSet { save(hideTitleBar, "hideTitleBar") } }
    @Published var showNotchOnLockScreen: Bool { didSet { save(showNotchOnLockScreen, "showNotchOnLockScreen") } }
    @Published var hideFromScreenRecording: Bool { didSet { save(hideFromScreenRecording, "hideFromScreenRecording") } }

    // MARK: - About
    @Published var autoCheckUpdates: Bool { didSet { save(autoCheckUpdates, "autoCheckUpdates") } }
    @Published var autoDownloadUpdates: Bool { didSet { save(autoDownloadUpdates, "autoDownloadUpdates") } }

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

        // General
        showMenuBarIcon = defaults.object(forKey: "showMenuBarIcon") as? Bool ?? true
        showOnAllDisplays = defaults.object(forKey: "showOnAllDisplays") as? Bool ?? false
        preferredDisplay = defaults.string(forKey: "preferredDisplay") ?? ""
        autoSwitchDisplays = defaults.object(forKey: "autoSwitchDisplays") as? Bool ?? true
        notchHeightNotch = Self.readEnum(defaults, "notchHeightNotch", .matchReal)
        notchHeightNonNotch = Self.readEnum(defaults, "notchHeightNonNotch", .matchMenuBar)
        openOnHover = defaults.object(forKey: "openOnHover") as? Bool ?? true
        rememberLastTab = defaults.object(forKey: "rememberLastTab") as? Bool ?? false
        gesturesEnabled = defaults.object(forKey: "gesturesEnabled") as? Bool ?? false
        gestureHorizontalMedia = defaults.object(forKey: "gestureHorizontalMedia") as? Bool ?? false
        gestureCloseEnabled = defaults.object(forKey: "gestureCloseEnabled") as? Bool ?? true
        gestureSensitivity = Self.readEnum(defaults, "gestureSensitivity", .medium)

        // Appearance
        alwaysShowTabs = defaults.object(forKey: "alwaysShowTabs") as? Bool ?? true
        showSettingsIconInNotch = defaults.object(forKey: "showSettingsIconInNotch") as? Bool ?? true
        colouredSpectrogram = defaults.object(forKey: "colouredSpectrogram") as? Bool ?? true
        playerTinting = defaults.object(forKey: "playerTinting") as? Bool ?? true
        blurBehindArt = defaults.object(forKey: "blurBehindArt") as? Bool ?? true
        sliderColour = Self.readEnum(defaults, "sliderColour", .albumArt)
        mirrorEnabled = defaults.object(forKey: "mirrorEnabled") as? Bool ?? true
        mirrorShape = Self.readEnum(defaults, "mirrorShape", .circle)
        idleFaceEnabled = defaults.object(forKey: "idleFaceEnabled") as? Bool ?? true
        idleFaceEyeGap = defaults.object(forKey: "idleFaceEyeGap") as? Double ?? 56
        activeCharacterID = defaults.string(forKey: "activeCharacterID") ?? "perch"
        idleFaceColor = Self.readEnum(defaults, "idleFaceColor", .character)
        petEnabled = defaults.object(forKey: "petEnabled") as? Bool ?? true   // beta: on so it's seen; flip before release

        // Media
        showMusicLiveActivity = defaults.object(forKey: "showMusicLiveActivity") as? Bool ?? true
        sneakPeekEnabled = defaults.object(forKey: "sneakPeekEnabled") as? Bool ?? true
        sneakPeekStyle = Self.readEnum(defaults, "sneakPeekStyle", .default)
        mediaInactivityTimeout = defaults.object(forKey: "mediaInactivityTimeout") as? Int ?? 3
        fullScreenBehavior = Self.readEnum(defaults, "fullScreenBehavior", .hideForMediaApp)
        mediaControlsOrder = defaults.array(forKey: "mediaControlsOrder") as? [String] ?? ["shuffle", "previous", "playPause", "next", "favorite"]
        showLyrics = defaults.object(forKey: "showLyrics") as? Bool ?? true

        // Weather (off by default so first run doesn't prompt for location unasked)
        weatherEnabled = defaults.object(forKey: "weatherEnabled") as? Bool ?? false
        weatherUnit = Self.readEnum(defaults, "weatherUnit", .celsius)
        weatherLocationMode = Self.readEnum(defaults, "weatherLocationMode", .auto)
        weatherManualCity = defaults.string(forKey: "weatherManualCity") ?? ""
        weatherAnimation = Self.readEnum(defaults, "weatherAnimation", .calm)
        weatherPreviewCondition = Self.readEnum(defaults, "weatherPreviewCondition", .auto)

        // Calendar
        showCalendar = defaults.object(forKey: "showCalendar") as? Bool ?? true
        hideCompletedReminders = defaults.object(forKey: "hideCompletedReminders") as? Bool ?? true
        hideAllDayEvents = defaults.object(forKey: "hideAllDayEvents") as? Bool ?? false
        autoScrollToNextEvent = defaults.object(forKey: "autoScrollToNextEvent") as? Bool ?? true
        alwaysShowFullEventTitles = defaults.object(forKey: "alwaysShowFullEventTitles") as? Bool ?? false
        enabledCalendars = Set(defaults.array(forKey: "enabledCalendars") as? [String] ?? [])
        remindersEnabled = defaults.object(forKey: "remindersEnabled") as? Bool ?? true

        // HUDs
        hudOptionKeyBehavior = Self.readEnum(defaults, "hudOptionKeyBehavior", .openSystemSettings)
        hudProgressStyle = Self.readEnum(defaults, "hudProgressStyle", .hierarchical)
        hudGlow = defaults.object(forKey: "hudGlow") as? Bool ?? true
        hudTintAccent = defaults.object(forKey: "hudTintAccent") as? Bool ?? false
        hudShowInOpenNotch = defaults.object(forKey: "hudShowInOpenNotch") as? Bool ?? true
        hudOpenNotchPercent = defaults.object(forKey: "hudOpenNotchPercent") as? Bool ?? true
        hudClosedStyle = Self.readEnum(defaults, "hudClosedStyle", .default)
        hudClosedPercent = defaults.object(forKey: "hudClosedPercent") as? Bool ?? true

        // Battery
        batteryIndicator = defaults.object(forKey: "batteryIndicator") as? Bool ?? true
        powerStatusNotifications = defaults.object(forKey: "powerStatusNotifications") as? Bool ?? true
        batteryPercentage = defaults.object(forKey: "batteryPercentage") as? Bool ?? true
        powerStatusIcons = defaults.object(forKey: "powerStatusIcons") as? Bool ?? true

        // Shelf
        shelfEnabled = defaults.object(forKey: "shelfEnabled") as? Bool ?? true
        shelfOpenByDefault = defaults.object(forKey: "shelfOpenByDefault") as? Bool ?? true
        shelfExpandedDragArea = defaults.object(forKey: "shelfExpandedDragArea") as? Bool ?? true
        shelfCopyOnDrag = defaults.object(forKey: "shelfCopyOnDrag") as? Bool ?? false
        shelfRemoveAfterDrag = defaults.object(forKey: "shelfRemoveAfterDrag") as? Bool ?? false
        quickShareService = Self.readEnum(defaults, "quickShareService", .airdrop)

        // Advanced
        accentChoice = Self.readEnum(defaults, "accentChoice", .perch)
        accentCustomHex = defaults.string(forKey: "accentCustomHex") ?? "#FF8A1E"
        windowShadow = defaults.object(forKey: "windowShadow") as? Bool ?? true
        cornerRadiusScaling = defaults.object(forKey: "cornerRadiusScaling") as? Bool ?? true
        extendHoverArea = defaults.object(forKey: "extendHoverArea") as? Bool ?? false
        hideTitleBar = defaults.object(forKey: "hideTitleBar") as? Bool ?? true
        showNotchOnLockScreen = defaults.object(forKey: "showNotchOnLockScreen") as? Bool ?? true
        hideFromScreenRecording = defaults.object(forKey: "hideFromScreenRecording") as? Bool ?? false

        // About
        autoCheckUpdates = defaults.object(forKey: "autoCheckUpdates") as? Bool ?? true
        autoDownloadUpdates = defaults.object(forKey: "autoDownloadUpdates") as? Bool ?? false
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
    }

    /// Optional overload: a `nil` clears the key rather than storing `NSNull`.
    private func save(_ value: String?, _ key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    private func save(_ value: [String], _ key: String) {
        defaults.set(value, forKey: key)
    }

    /// Static so it can run during `init` (before stored properties exist); `defaults`
    /// is passed in rather than read off `self`.
    private static func readEnum<T: RawRepresentable>(_ defaults: UserDefaults, _ key: String, _ fallback: T) -> T where T.RawValue == String {
        (defaults.string(forKey: key).flatMap(T.init(rawValue:))) ?? fallback
    }
}
