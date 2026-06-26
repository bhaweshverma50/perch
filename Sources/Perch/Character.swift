import Foundation

/// A companion character is pure DATA — one engine renders any of them. Built-ins are
/// static literals; user customs (later) are the same struct as JSON in UserDefaults
/// (no SwiftData/#Predicate). Two render engines coexist behind `engine`:
/// • `.parametric` — drawn SwiftUI eye Shapes (smooth blink/glance), tunable eye shape.
/// • `.text` — a kaomoji string per `FaceState` (frame-swap); face AND arms as glyphs.

/// The resolved expression for one frame — shared by both engines.
enum FaceState: String, Codable, CaseIterable, Sendable {
    case idle, happy, sleepy, asleep, boop, pet
}

enum FaceEngine: String, Codable, Sendable { case parametric, text }

/// User colour override for the idle face. `.character` keeps each character's own
/// palette (including its per-mood tints); the others force one colour for all states.
enum IdleFaceColor: String, Codable, CaseIterable, Identifiable, Sendable {
    case character, white, accent, blue, green, gold, pink, red
    var id: String { rawValue }
    var label: String {
        switch self {
        case .character: return "Character"
        case .white: return "White"
        case .accent: return "Accent"
        case .blue: return "Blue"
        case .green: return "Green"
        case .gold: return "Gold"
        case .pink: return "Pink"
        case .red: return "Red"
        }
    }
    /// Fixed hex for the plain colours; nil for `.character` (use the character's own)
    /// and `.accent` (resolved live from the theme).
    var hex: String? {
        switch self {
        case .character, .accent: return nil
        case .white: return "#FFFFFF"
        case .blue:  return "#5AA9FF"
        case .green: return "#34D058"
        case .gold:  return "#FFD479"
        case .pink:  return "#FF8AD0"
        case .red:   return "#FF5A5A"
        }
    }
}

/// Parametric eye silhouette.
enum EyeShapeKind: String, Codable, CaseIterable, Sendable {
    case capsule, round, rect
}

struct Character: Codable, Identifiable, Sendable {
    var id: String
    var name: String
    var engine: FaceEngine = .parametric
    /// Parametric only — the base eye silhouette.
    var eyeShape: EyeShapeKind = .capsule
    /// Text only — `FaceState.rawValue` → kaomoji. `idle` is the fallback for any
    /// missing state; an empty map renders a safe default.
    var faces: [String: String] = [:]
    /// Base colour (hex); nil = white.
    var tint: String? = nil
    /// Per-mood colour overrides, `FaceState.rawValue` → hex.
    var moodTint: [String: String] = [:]
    var isBuiltIn: Bool = false

    /// The kaomoji for a state — falls back to `idle`, then a safe non-empty default.
    func frame(for state: FaceState) -> String {
        faces[state.rawValue] ?? faces[FaceState.idle.rawValue] ?? "• •"
    }

    /// Hex colour for a state: per-mood override, else base tint, else nil (= white).
    func colorHex(for state: FaceState) -> String? {
        moodTint[state.rawValue] ?? tint
    }
}

extension IdleFace {
    /// Resolve the current expression both engines render. Interaction beats mood:
    /// a tap (boop) wins, then petting, then plain hover; otherwise the idle mood drift.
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

// MARK: - Built-in roster

extension Character {
    /// The current parametric face — keeps Phase 0 behaviour identical when selected.
    static let perch = Character(id: "perch", name: "Perch", engine: .parametric, eyeShape: .capsule)
    static let pip   = Character(id: "pip",   name: "Pip",   engine: .parametric, eyeShape: .round)
    static let bolt  = Character(id: "bolt",  name: "Bolt",  engine: .parametric, eyeShape: .rect,
                                 tint: "#7FD7FF", moodTint: ["asleep": "#3A6FA8"])

    static let neko = Character(id: "neko", name: "Neko", engine: .text, faces: [
        "idle": "(=^･ω･^=)", "happy": "(=^‿^=)", "sleepy": "(=˘ω˘=)",
        "asleep": "(= _ =)…zzz", "boop": "(=•ᴥ•=)!", "pet": "(=^‿‿^=)♡",
    ])
    static let hugo = Character(id: "hugo", name: "Hugo", engine: .text, faces: [
        "idle": "ヽ(ˆ▽ˆ)ノ", "happy": "ヽ(^▽^)ノ", "sleepy": "(￣▽￣)ﾉ",
        "asleep": "( ˘ω˘ )…zzz", "boop": "ヽ(°o°)ノ", "pet": "(づ◕‿◕)づ",
    ])
    static let flex = Character(id: "flex", name: "Flex", engine: .text, faces: [
        "idle": "ᕦ(ò_óˇ)ᕤ", "happy": "ᕦ(•̀ᴗ•́)ᕤ", "sleepy": "ᕦ(￣ω￣)ᕤ",
        "asleep": "ᕦ(-_-)ᕤ…zzz", "boop": "ᕦ(°o°)ᕤ", "pet": "ᕦ(˘‿˘)ᕤ",
    ], tint: "#FFD479")
    static let shrug = Character(id: "shrug", name: "Shrug", engine: .text, faces: [
        "idle": "¯\\_(ツ)_/¯", "happy": "¯\\_(^‿^)_/¯", "sleepy": "¯\\_(￣ω￣)_/¯",
        "asleep": "¯\\_(-_-)_/¯", "boop": "¯\\_(°o°)_/¯", "pet": "¯\\_(˘‿˘)_/¯",
    ])
    static let bear = Character(id: "bear", name: "Bear", engine: .text, faces: [
        "idle": "ʕ•ᴥ•ʔ", "happy": "ʕ^‿^ʔ", "sleepy": "ʕ￣ω￣ʔ",
        "asleep": "ʕ-ᴥ-ʔ…zzz", "boop": "ʕ°ᴥ°ʔ", "pet": "ʕっ•ᴥ•ʔっ",
    ], tint: "#C8A06A")
    static let stare = Character(id: "stare", name: "Stare", engine: .text, faces: [
        "idle": "ಠ_ಠ", "happy": "ಠ‿ಠ", "sleepy": "ಠ.ಠ",
        "asleep": "(-_-)…zzz", "boop": "ಠoಠ", "pet": "ಠ‿ಠ",
    ])

    static let builtIns: [Character] = [perch, pip, bolt, neko, hugo, flex, shrug, bear, stare]

    /// Plain-Swift lookup by id — never a #Predicate (which silently no-ops here).
    static func builtIn(_ id: String) -> Character? { builtIns.first { $0.id == id } }
}
