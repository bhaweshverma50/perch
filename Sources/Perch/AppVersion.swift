import Foundation

/// The app's version and the WhatsNew gate.
///
/// A bare SPM executable has no reliably-populated `Bundle.main.infoDictionary`
/// (the plist is embedded via `-sectcreate __TEXT __info_plist`, which is enough
/// to satisfy TCC but does NOT surface in `infoDictionary` unless we're running
/// from a real `.app` bundle). So we read `CFBundleShortVersionString` when it's
/// there and fall back to a constant that tracks `Resources/Info.plist`.
enum AppVersion {
    /// Tracks `CFBundleShortVersionString` in `Sources/Perch/Resources/Info.plist`.
    /// Bump both together on a release.
    static let fallback = "0.5.0"

    /// The marketing version. Bundle when packaged as an `.app`, constant otherwise.
    static var current: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        // Empty/whitespace strings happen in odd bundle states — treat as missing.
        if let v, !v.trimmingCharacters(in: .whitespaces).isEmpty { return v }
        return fallback
    }

    /// Whether to show the WhatsNew note on this launch.
    ///
    /// - A fresh install (`lastSeen == nil`) does NOT show WhatsNew — onboarding
    ///   covers the first run, so we don't double-pop. The caller stamps
    ///   `lastSeenVersion = current` after onboarding instead.
    /// - On an upgrade (stored version older than `current`) it shows.
    /// - Same or newer stored version: nothing to announce.
    ///
    /// Comparison is dotted-numeric (semver-ish): `0.3.0` < `0.3.1` < `0.10.0`,
    /// with a lexical tiebreak for any non-numeric suffix.
    static func shouldShowWhatsNew(current: String, lastSeen: String?) -> Bool {
        guard let lastSeen else { return false }       // first run → onboarding owns it
        return compare(current, lastSeen) == .orderedDescending
    }

    /// Dotted-numeric version compare. `1.2` and `1.2.0` are equal; numeric
    /// components beat lexical so `0.10` > `0.9`.
    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let lhs = components(a)
        let rhs = components(b)
        for i in 0..<max(lhs.count, rhs.count) {
            let l = i < lhs.count ? lhs[i] : .number(0)
            let r = i < rhs.count ? rhs[i] : .number(0)
            let c = l.compare(to: r)
            if c != .orderedSame { return c }
        }
        return .orderedSame
    }

    private enum Component {
        case number(Int)
        case text(String)

        func compare(to other: Component) -> ComparisonResult {
            switch (self, other) {
            case let (.number(l), .number(r)):
                return l == r ? .orderedSame : (l < r ? .orderedAscending : .orderedDescending)
            case let (.text(l), .text(r)):
                return l == r ? .orderedSame : (l < r ? .orderedAscending : .orderedDescending)
            // A pure number outranks a textual component (1.0 > 1.0-beta).
            case (.number, .text): return .orderedDescending
            case (.text, .number): return .orderedAscending
            }
        }
    }

    private static func components(_ version: String) -> [Component] {
        version.split(separator: ".").map { part in
            if let n = Int(part) { return .number(n) }
            return .text(String(part))
        }
    }
}
