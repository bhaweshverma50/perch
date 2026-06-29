import Foundation
import CoreGraphics

/// A companion is the in-notch EYES, rendered parametrically (SwiftUI Shapes). Pure
/// data; built-ins are static literals (user customs later are the same struct as JSON
/// in UserDefaults — no SwiftData/#Predicate). Distinctness comes from eye SHAPE +
/// SIZE + colour, not shape alone (a capsule and a circle both read as a dot on a
/// square box — that's why "Perch" and "Pip" looked identical; fixed here).

/// The resolved expression for one frame.
enum FaceState: String, Codable, CaseIterable, Sendable {
    case idle, happy, sleepy, asleep, boop, pet
    /// Externally driven (not from mood/interaction): mic/cam live, and tap-spam.
    case aware, irritated
    /// One-shot beats: relief when a focus session ends; a glance when something's copied.
    case celebrate, noticed
}

/// Parametric eye silhouette.
enum EyeShapeKind: String, Codable, CaseIterable, Sendable {
    case capsule, round, rect
}

/// User colour override for the idle face. `.character` keeps each one's own palette.
enum IdleFaceColor: String, Codable, CaseIterable, Identifiable, Sendable {
    case character, white, accent, blue, green, gold, pink, red
    var id: String { rawValue }
    var label: String {
        switch self {
        case .character: return "Character"
        case .white: return "White"; case .accent: return "Accent"
        case .blue: return "Blue"; case .green: return "Green"; case .gold: return "Gold"
        case .pink: return "Pink"; case .red: return "Red"
        }
    }
    var hex: String? {
        switch self {
        case .character, .accent: return nil
        case .white: return "#FFFFFF"; case .blue: return "#5AA9FF"; case .green: return "#34D058"
        case .gold: return "#FFD479"; case .pink: return "#FF8AD0"; case .red: return "#FF5A5A"
        }
    }
}

struct Character: Codable, Identifiable, Sendable {
    var id: String
    var name: String
    var eyeShape: EyeShapeKind = .capsule
    /// Eye size in points — the aspect ratio is what makes shapes read differently
    /// (tall pill vs big round vs squat robot).
    var eyeW: Double = 10
    var eyeH: Double = 12
    var tint: String? = nil
    var moodTint: [String: String] = [:]
    var isBuiltIn: Bool = false

    /// Hex colour for a state: per-mood override, else base tint, else nil (= white).
    func colorHex(for state: FaceState) -> String? {
        moodTint[state.rawValue] ?? tint
    }
}

extension Character {
    /// Soft tall pills — the calm default.
    static let perch = Character(id: "perch", name: "Perch", eyeShape: .capsule,
                                 eyeW: 9, eyeH: 13, isBuiltIn: true)
    /// Big round warm eyes — wide-eyed and cute.
    static let nova = Character(id: "nova", name: "Nova", eyeShape: .round,
                               eyeW: 13, eyeH: 13, tint: "#FFC24D",
                               moodTint: ["asleep": "#C8923A"], isBuiltIn: true)
    /// Squat square "robot" eyes, cool blue.
    static let bolt = Character(id: "bolt", name: "Bolt", eyeShape: .rect,
                               eyeW: 12, eyeH: 9, tint: "#7FD7FF",
                               moodTint: ["asleep": "#3A6FA8"], isBuiltIn: true)

    static let builtIns: [Character] = [perch, nova, bolt]

    /// Plain-Swift lookup by id — never a #Predicate (which silently no-ops here).
    static func builtIn(_ id: String) -> Character? { builtIns.first { $0.id == id } }
}

extension IdleFace {
    /// Resolve the current expression. Interaction beats mood: a tap (boop) wins, then
    /// petting, then plain hover; otherwise the idle mood drift.
    nonisolated static func faceState(mood: Mood, hovering: Bool, boop: Bool, petting: Bool) -> FaceState {
        if boop { return .boop }
        if petting { return .pet }
        if hovering { return .happy }
        switch mood {
        case .asleep:          return .asleep
        case .dozing:          return .sleepy
        case .alert, .relaxed: return .idle
        }
    }
}
