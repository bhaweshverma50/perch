import Foundation
import Combine
import os

private let log = Logger(subsystem: "com.perch.app", category: "Lyrics")

/// Fetches synced lyrics from LRCLIB (lrclib.net) — free, no key, no rate limit — by the
/// now-playing metadata, parses the LRC, and exposes the line to show at a given
/// playback position. Fetches once per track (cached, incl. negative results) and is
/// fully fail-quiet: any miss leaves the compact card unchanged.
@MainActor
final class LyricsService: ObservableObject {
    @Published private(set) var state: LyricsState = .idle

    private var currentKey: String?
    private var fetchTask: Task<Void, Never>?
    private let cache = NSCache<NSString, Box>()

    private final class Box { let state: LyricsState; init(_ s: LyricsState) { state = s } }

    init() { cache.countLimit = 200 }

    /// Non-blank lyric lines (the karaoke skips blank gap markers).
    private var displayLines: [LyricLine] {
        if case let .synced(lines) = state { return lines.filter { !$0.text.isEmpty } }
        return []
    }

    /// A 3-line karaoke window at `position` — previous / current / next (any may be nil
    /// at the start/end). nil unless we have synced lyrics. `current` is nil before the
    /// first line (intro), with the first line shown as `next`.
    func window(at position: TimeInterval) -> LyricWindow? {
        let lines = displayLines
        guard !lines.isEmpty else { return nil }
        var lo = 0, hi = lines.count - 1, active = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= position { active = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        let at: (Int) -> String? = { i in lines.indices.contains(i) ? lines[i].text : nil }
        if active < 0 { return LyricWindow(previous: nil, current: nil, next: at(0)) }
        return LyricWindow(previous: at(active - 1), current: at(active), next: at(active + 1))
    }

    /// Call on track change. Keyed by title+artist+rounded-duration; no-ops on repeats.
    func update(title: String, artist: String, album: String, duration: TimeInterval) {
        guard AppSettings.shared.showLyrics else { reset(); return }
        guard title != "—", !title.isEmpty, !artist.isEmpty else { reset(); return }

        let key = "\(title)|\(artist)|\(Int(duration.rounded()))"
            .lowercased().trimmingCharacters(in: .whitespaces)
        guard key != currentKey else { return }
        currentKey = key
        fetchTask?.cancel()

        if let cached = cache.object(forKey: key as NSString) {
            state = cached.state
            return
        }
        state = .loading
        fetchTask = Task { [weak self] in
            let result = await Self.fetch(title: title, artist: artist, album: album, duration: duration)
            guard let self, !Task.isCancelled, self.currentKey == key else { return }
            // Cache real answers (incl. genuine misses) but NOT transient network
            // failures — those should retry next time the track plays.
            if case .offline = result {} else { self.cache.setObject(Box(result), forKey: key as NSString) }
            log.debug("Lyrics for '\(title, privacy: .public)' by '\(artist, privacy: .public)': \(String(describing: result), privacy: .public)")
            self.state = result
        }
    }

    private func reset() {
        currentKey = nil
        fetchTask?.cancel()
        state = .idle
    }

    private struct Response: Decodable {
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    private enum GetOutcome { case ok(LyricsState), notFound, error }

    nonisolated private static let base = "https://lrclib.net"

    /// Exact match first (cleaned title + duration — fast when it hits), then a fuzzy
    /// search fallback (Spotify titles often carry "(Duet)"/"(From …)" suffixes that the
    /// exact endpoint misses). Short timeouts so the skeleton always resolves.
    nonisolated private static func fetch(title: String, artist: String,
                                          album: String, duration: TimeInterval) async -> LyricsState {
        let cleanTitle = clean(title)
        let cleanArtist = clean(artist)
        guard !cleanTitle.isEmpty, !cleanArtist.isEmpty else { return .none }

        switch await get(title: cleanTitle, artist: cleanArtist, album: album, duration: duration) {
        case .ok(let state): return state
        case .notFound:      return await search(title: cleanTitle, artist: cleanArtist, duration: duration)
        case .error:         return .offline
        }
    }

    nonisolated private static func get(title: String, artist: String,
                                        album: String, duration: TimeInterval) async -> GetOutcome {
        guard var comps = URLComponents(string: base) else { return .error }
        comps.path = "/api/get"
        // NB: album_name is intentionally OMITTED — Spotify's album names ("… (Deluxe)",
        // "… (OST)") rarely match LRCLIB's, turning an exact hit into a 404 → slow search.
        // Title + artist + duration is the robust exact key.
        comps.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "duration", value: String(Int(duration.rounded()))),
        ]
        guard let url = comps.url else { return .error }
        do {
            let (data, resp) = try await URLSession.shared.data(for: request(url))
            let status = (resp as? HTTPURLResponse)?.statusCode ?? -1
            if status == 404 { return .notFound }
            return .ok(map(try JSONDecoder().decode(Response.self, from: data)))
        } catch {
            return .error
        }
    }

    /// Fuzzy search → pick the candidate with synced lyrics whose duration is closest
    /// (within ~8s); else any synced; else any plain. Nothing → .none.
    nonisolated private static func search(title: String, artist: String,
                                           duration: TimeInterval) async -> LyricsState {
        guard var comps = URLComponents(string: base) else { return .none }
        comps.path = "/api/search"
        comps.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
        ]
        guard let url = comps.url else { return .none }
        do {
            let (data, _) = try await URLSession.shared.data(for: request(url))
            let results = try JSONDecoder().decode([Response].self, from: data)
            let synced = results.filter { ($0.syncedLyrics?.isEmpty == false) }
            let best = synced.min { a, b in
                abs((a.duration ?? 0) - duration) < abs((b.duration ?? 0) - duration)
            } ?? results.first { $0.plainLyrics?.isEmpty == false } ?? results.first
            return best.map(map) ?? .none
        } catch { return .offline }
    }

    nonisolated private static func map(_ r: Response) -> LyricsState {
        if r.instrumental == true { return .instrumental }
        if let synced = r.syncedLyrics, !synced.isEmpty {
            let lines = LRCParser.parse(synced)
            if !lines.isEmpty { return .synced(lines) }
        }
        if let plain = r.plainLyrics, !plain.isEmpty { return .plain(plain) }
        return .none
    }

    nonisolated private static func request(_ url: URL) -> URLRequest {
        var req = URLRequest(url: url)
        req.timeoutInterval = 15   // LRCLIB can take 6–10s under load; don't bail early
        req.setValue("Perch/\(AppVersion.current) (macOS notch app)", forHTTPHeaderField: "User-Agent")
        return req
    }

    /// Strip the suffixes that break matching: "(…)" / "[…]" groups, "- From …",
    /// "feat. …" — so "Te Amo (Duet)" → "Te Amo".
    nonisolated static func clean(_ s: String) -> String {
        var t = s
        t = t.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+-\s+.*$"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?i)\s+(feat\.?|ft\.?|featuring)\s+.*$"#, with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
