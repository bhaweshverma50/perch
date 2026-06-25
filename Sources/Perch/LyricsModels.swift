import Foundation

/// One timed lyric line — `time` is seconds from the start of the track.
struct LyricLine: Equatable {
    let time: TimeInterval
    let text: String
}

/// A 3-line karaoke window: the line just sung, the one being sung now, and the next.
/// Any slot may be nil at the start/end of the track.
struct LyricWindow: Equatable {
    let previous: String?
    let current: String?
    let next: String?
}

/// Resolved lyrics for the current track. The compact card only ever shows a line for
/// `.synced`; every other case renders nothing (fail-quiet).
enum LyricsState: Equatable {
    case idle           // nothing fetched yet (or lyrics off)
    case loading
    case synced([LyricLine])   // time-stamped, sorted ascending
    case plain(String)         // text only, no timing — can't sync a single line
    case instrumental
    case none                  // looked up, nothing found
    case offline               // network / decode error
}

/// Parses LRCLIB's `syncedLyrics` LRC text into timed lines.
enum LRCParser {
    /// Pure: `[mm:ss.xx]` (centiseconds) or `[mm:ss.xxx]` (ms) tags, one or more per
    /// line. Blank-text lines are KEPT (they mark gaps). Honors an optional
    /// `[offset:±ms]` tag (positive shifts lyrics later). Output is sorted by time.
    static func parse(_ lrc: String) -> [LyricLine] {
        guard let tagRegex = try? NSRegularExpression(
            pattern: #"\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]"#) else { return [] }
        let offsetRegex = try? NSRegularExpression(pattern: #"\[offset:\s*([+-]?\d+)\]"#)

        var offset: TimeInterval = 0
        var lines: [LyricLine] = []

        for raw in lrc.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            let ns = line as NSString
            let full = NSRange(location: 0, length: ns.length)

            if let offsetRegex,
               let m = offsetRegex.firstMatch(in: line, range: full),
               let ms = Int(ns.substring(with: m.range(at: 1))) {
                offset = Double(ms) / 1000.0
                continue
            }

            let tags = tagRegex.matches(in: line, range: full)
            guard !tags.isEmpty else { continue }
            let lastEnd = tags.map { $0.range.location + $0.range.length }.max() ?? 0
            let text = ns.substring(from: lastEnd).trimmingCharacters(in: .whitespaces)

            for m in tags {
                let mm = Int(ns.substring(with: m.range(at: 1))) ?? 0
                let ss = Int(ns.substring(with: m.range(at: 2))) ?? 0
                var frac = 0.0
                if m.range(at: 3).location != NSNotFound {
                    let f = ns.substring(with: m.range(at: 3))
                    frac = (Double(f) ?? 0) / pow(10.0, Double(f.count))   // 2 digits → cs, 3 → ms
                }
                let t = Double(mm) * 60 + Double(ss) + frac - offset
                lines.append(LyricLine(time: max(0, t), text: text))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }
}
