import Foundation

enum NotchHeightMode: String, CaseIterable, Identifiable {
    case matchReal, matchMenuBar, large
    var id: String { rawValue }
    var label: String {
        switch self {
        case .matchReal: return "Match real notch"
        case .matchMenuBar: return "Match menu bar"
        case .large: return "Large"
        }
    }
}

enum WeatherLocationMode: String, CaseIterable, Identifiable {
    case auto, manual
    var id: String { rawValue }
    var label: String { self == .auto ? "Automatic" : "Manual city" }
}

enum WeatherUnit: String, CaseIterable, Identifiable {
    case celsius, fahrenheit
    var id: String { rawValue }
    var label: String { self == .celsius ? "Celsius (°C)" : "Fahrenheit (°F)" }
    /// Open-Meteo's `temperature_unit` query value.
    var apiValue: String { self == .celsius ? "celsius" : "fahrenheit" }
    var symbol: String { self == .celsius ? "°C" : "°F" }
}

/// A forced weather effect for TESTING the backdrop (so you can preview rain/snow/etc.
/// without waiting for that real weather). `.auto` = use the live condition.
enum WeatherPreviewCondition: String, CaseIterable, Identifiable {
    case auto, clear, clouds, drizzle, rain, snow, thunder, fog
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto:    return "Auto (live)"
        case .clear:   return "Clear / Sun"
        case .clouds:  return "Cloudy"
        case .drizzle: return "Drizzle"
        case .rain:    return "Rain"
        case .snow:    return "Snow"
        case .thunder: return "Thunder"
        case .fog:     return "Fog"
        }
    }
    /// The forced effect, or nil to use the live weather.
    var effect: WeatherEffect? {
        switch self {
        case .auto:              return nil
        case .clear:             return .sun
        case .clouds:            return .clouds
        case .drizzle, .rain:    return .rain
        case .snow:              return .snow
        case .thunder:           return .thunder
        case .fog:               return .fog
        }
    }
    /// Precipitation heaviness for the forced effect (drizzle light, thunder heavy).
    var strength: Double {
        switch self {
        case .drizzle: return 0.3
        case .rain:    return 0.7
        case .thunder: return 0.95
        case .snow:    return 0.55
        default:       return 0.7
        }
    }
    /// The condition to paint the sky with (nil = use live weather).
    var condition: WeatherCondition? {
        switch self {
        case .auto:    return nil
        case .clear:   return .clear
        case .clouds:  return .cloudy
        case .drizzle: return .drizzle
        case .rain:    return .rain
        case .snow:    return .snow
        case .thunder: return .thunder
        case .fog:     return .fog
        }
    }
}

/// Weather animation richness — also the master on/off (`.off`).
enum WeatherAnimationLevel: String, CaseIterable, Identifiable {
    case off, calm, lively
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    /// Particle-count / opacity multiplier the effects scale against.
    var intensity: Double {
        switch self {
        case .off: return 0
        case .calm: return 0.55
        case .lively: return 1.0
        }
    }
}

enum SliderColour: String, CaseIterable, Identifiable {
    case albumArt, white, accent
    var id: String { rawValue }
    var label: String { self == .albumArt ? "Album art" : self == .white ? "White" : "Accent" }
}

enum MirrorShape: String, CaseIterable, Identifiable {
    case circle, square
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum SneakPeekStyle: String, CaseIterable, Identifiable {
    case `default`, minimal, inline
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum HUDProgressStyle: String, CaseIterable, Identifiable {
    case hierarchical, solid, segmented
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum HUDClosedStyle: String, CaseIterable, Identifiable {
    case `default`, compact, minimal
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum OptionKeyBehavior: String, CaseIterable, Identifiable {
    case openSystemSettings, fineAdjust, none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .openSystemSettings: return "Open System Settings"
        case .fineAdjust: return "Fine adjust"
        case .none: return "Do nothing"
        }
    }
}

enum GestureSensitivity: String, CaseIterable, Identifiable {
    case low, medium, high
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    /// Scroll-delta threshold (points) before a swipe registers.
    var threshold: Double { self == .low ? 60 : self == .medium ? 40 : 24 }
}

enum AccentChoice: String, CaseIterable, Identifiable {
    case system, perch, custom
    var id: String { rawValue }
    var label: String { self == .perch ? "Perch" : rawValue.capitalized }
}

enum QuickShareService: String, CaseIterable, Identifiable {
    case airdrop, messages, mail
    var id: String { rawValue }
    var label: String { self == .airdrop ? "AirDrop" : rawValue.capitalized }
}

enum FullScreenBehavior: String, CaseIterable, Identifiable {
    case always, hideForMediaApp, never
    var id: String { rawValue }
    var label: String {
        switch self {
        case .always: return "Always show"
        case .hideForMediaApp: return "Hide for media app"
        case .never: return "Never show"
        }
    }
}
