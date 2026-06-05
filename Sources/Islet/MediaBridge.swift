import AppKit
import Combine

/// Controls Music/Spotify via AppleScript (the only public route to other apps' media).
/// First use prompts for Automation permission per app. Two polling gears: a slow
/// ambient tick that drives the compact now-playing wings whenever a player app is
/// running (the running-app check is free; the AppleScript round-trip only happens
/// when one is), and a faster gear while the Media tab is open.
@MainActor
final class MediaBridge: ObservableObject {
    @Published private(set) var trackTitle: String = "—"
    @Published private(set) var trackArtist: String = ""
    @Published private(set) var isPlaying = false
    @Published private(set) var sourceName: String?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var positionSeconds: Double = 0
    @Published private(set) var durationSeconds: Double = 0

    private var timer: AnyCancellable?
    /// "title|artist" of the artwork currently loaded — refetch only on track change.
    private var artworkKey: String?

    private enum Player: String {
        case spotify = "Spotify"
        case music = "Music"
        var bundleID: String { self == .spotify ? "com.spotify.client" : "com.apple.Music" }
    }

    private var activePlayer: Player? {
        let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        if running.contains(Player.spotify.bundleID) { return .spotify }
        if running.contains(Player.music.bundleID) { return .music }
        return nil
    }

    func startPolling(interval: TimeInterval = 2.0) {
        refresh()
        timer = Timer.publish(every: interval, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.refresh() }
    }

    /// Leaving the Media tab drops back to the ambient gear (never fully stops —
    /// the collapsed wings need to know when music starts).
    func stopPolling() { startAmbientPolling() }

    func startAmbientPolling() {
        startPolling(interval: 3.0)
    }

    func playPause() { run("playpause"); refresh() }
    func nextTrack() { run("next track"); refresh() }
    func previousTrack() { run("previous track"); refresh() }

    /// Scrub: jump to a fraction (0…1) of the current track. Both players take
    /// `player position` in seconds.
    func seek(toFraction fraction: Double) {
        guard durationSeconds > 0 else { return }
        let seconds = max(0, min(durationSeconds, fraction * durationSeconds))
        run("set player position to \(seconds)")
        positionSeconds = seconds   // optimistic — the next poll corrects drift
        refresh()
    }

    func refresh() {
        guard let player = activePlayer else {
            sourceName = nil
            trackTitle = "Nothing playing"
            trackArtist = "Open Music or Spotify"
            isPlaying = false
            artwork = nil
            artworkKey = nil
            return
        }
        sourceName = player.rawValue
        // NB: "st" is a RESERVED AppleScript token (the ordinal suffix in 1st) —
        // a variable named st fails to compile and NSAppleScript just returns nil.
        let script = """
        tell application "\(player.rawValue)"
            set playFlag to "0"
            if player state is playing then set playFlag to "1"
            try
                set t to name of current track
                set a to artist of current track
                set p to player position
                set d to duration of current track
                return playFlag & "|" & t & "|" & a & "|" & p & "|" & d
            on error
                return playFlag & "|—||0|0"
            end try
        end tell
        """
        guard let out = runScript(script),
              let now = Self.parseNowPlaying(out, durationIsMilliseconds: player == .spotify)
        else { return }
        isPlaying = now.playing
        trackTitle = now.title
        trackArtist = now.artist
        positionSeconds = now.position
        durationSeconds = now.duration
        fetchArtworkIfTrackChanged(player: player)
    }

    struct NowPlaying: Equatable {
        let playing: Bool
        let title: String
        let artist: String
        let position: Double
        let duration: Double
    }

    /// Parse the "state|title|artist|position|duration" payload. Position/duration
    /// anchor from the END so a "|" inside the ARTIST survives (a pipe inside the
    /// title still bleeds — acceptable, the fields have no escaping). Spotify
    /// reports duration in milliseconds, Music in seconds.
    nonisolated static func parseNowPlaying(_ raw: String, durationIsMilliseconds: Bool) -> NowPlaying? {
        let parts = raw.components(separatedBy: "|")
        guard parts.count >= 5,
              let position = Double(parts[parts.count - 2]),
              let rawDuration = Double(parts[parts.count - 1]) else { return nil }
        let title = parts[1].isEmpty ? "—" : parts[1]
        let artist = parts[2..<(parts.count - 2)].joined(separator: "|")
        return NowPlaying(playing: parts[0] == "1",
                          title: title,
                          artist: artist,
                          position: position,
                          duration: durationIsMilliseconds ? rawDuration / 1000 : rawDuration)
    }

    /// "m:ss" for scrubber time labels.
    nonisolated static func timeString(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: Artwork

    private func fetchArtworkIfTrackChanged(player: Player) {
        let key = "\(trackTitle)|\(trackArtist)"
        guard key != artworkKey, trackTitle != "—" else { return }
        artworkKey = key

        switch player {
        case .spotify:
            // Spotify exposes a CDN URL — fetch it off the main actor.
            guard let urlString = runScript("tell application \"Spotify\" to get artwork url of current track"),
                  let url = URL(string: urlString) else { artwork = nil; return }
            Task { [weak self] in
                guard let data = try? await URLSession.shared.data(from: url).0 else { return }
                await MainActor.run {
                    // A slow fetch must not clobber a newer track's art.
                    guard self?.artworkKey == key else { return }
                    self?.artwork = NSImage(data: data)
                }
            }
        case .music:
            // Music returns raw picture bytes in the result descriptor.
            guard let data = runScriptData("""
                tell application "Music" to get data of artwork 1 of current track
                """) else { artwork = nil; return }
            artwork = NSImage(data: data)
        }
    }

    private func run(_ command: String) {
        guard let player = activePlayer else { return }
        _ = runScript("tell application \"\(player.rawValue)\" to \(command)")
    }

    @discardableResult
    private func runScript(_ source: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if error != nil { return nil }   // most commonly: automation permission not granted yet
        return result?.stringValue
    }

    /// Like `runScript` but returns the raw descriptor bytes (Music's artwork data).
    private func runScriptData(_ source: String) -> Data? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if error != nil { return nil }
        return result?.data
    }
}
