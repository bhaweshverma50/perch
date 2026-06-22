import Foundation
import SwiftData

/// A single clipboard entry. One copy can carry several representations (plain text,
/// RTF, PNG, …) — each is a `ClipContent`, stored together so a paste-back can offer
/// the richest form the destination accepts.
@Model final class ClipEntry {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var pinned: Bool
    var title: String?                 // text preview OR (later) OCR text — searchable
    @Relationship(deleteRule: .cascade, inverse: \ClipContent.entry) var contents: [ClipContent]

    init(id: UUID = UUID(), createdAt: Date = .now, pinned: Bool = false, title: String? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.pinned = pinned
        self.title = title
        self.contents = []
    }
}

/// One pasteboard representation of a `ClipEntry`.
@Model final class ClipContent {
    var type: String                   // NSPasteboard.PasteboardType.rawValue
    var value: Data?
    var entry: ClipEntry?

    init(type: String, value: Data?) {
        self.type = type
        self.value = value
    }
}
