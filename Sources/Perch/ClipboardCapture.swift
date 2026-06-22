import AppKit

/// Pure, testable rules for deciding what off a copy is worth persisting and in which
/// representations. No live `NSPasteboard` is touched here — callers pass in the set of
/// type identifiers so every rule stays unit-testable.
enum ClipboardCapture {
    /// Pasteboard types worth persisting (text variants, image variants, file URLs).
    static let storableTypes: Set<String> = [
        "public.utf8-plain-text", "public.rtf", "public.html",
        "public.png", "public.tiff", "public.jpeg", "public.heic", "public.file-url",
    ]

    /// Reuse the existing password-manager guard rather than duplicating the markers.
    static let excludedTypes = ClipboardHistory.excludedTypes

    /// Skip anything a well-behaved password manager or snippet tool has flagged.
    static func shouldRecord(types: Set<String>) -> Bool {
        excludedTypes.isDisjoint(with: types)
    }

    /// Narrow a copy's representations down to only the ones we store.
    static func keep(types: Set<String>) -> Set<String> {
        types.intersection(storableTypes)
    }

    /// Whether the copy carries any image representation.
    static func isImage(types: Set<String>) -> Bool {
        !types.isDisjoint(with: ["public.png", "public.tiff", "public.jpeg", "public.heic"])
    }
}
