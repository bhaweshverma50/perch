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
