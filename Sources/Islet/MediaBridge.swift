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
    /// One poll at a time — a slow osascript round-trip must not pile up.
    private var refreshInFlight = false

    // MARK: MediaRemote stream (preferred source)

    /// Push-based now-playing from ANY app via the vendored adapter. When the
    /// entitlement probe passes, this replaces AppleScript polling entirely.
    private var stream: MediaRemoteStream?
    private(set) var streamActive = false
    private var probeFailed = false
    private var positionTicker: AnyCancellable?
    /// Elapsed-seconds anchor: live position = anchor + (now - anchorAt) while playing.
    private var anchorElapsed: Double = 0
    private var anchorAt = Date.distantPast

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
        guard !streamActive else { return }   // the stream pushes; nothing to poll
        refresh()
        timer = Timer.publish(every: interval, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.refresh() }
    }

    /// Leaving the Media tab drops back to the ambient gear (never fully stops —
    /// the collapsed wings need to know when music starts).
    func stopPolling() {
        guard !streamActive else { return }
        startAmbientPolling()
    }

    /// Prefer the MediaRemote stream (real-time, app-agnostic); AppleScript polling
    /// is the fallback when the adapter is missing or no longer entitled.
    func startAmbientPolling() {
        guard stream == nil else { return }
        guard !probeFailed else { startPolling(interval: 3.0); return }
        Task { [weak self] in
            let entitled = await MediaRemoteStream.probe()
            guard let self else { return }
            if entitled {
                self.attachStream()
            } else {
                self.probeFailed = true
                self.startPolling(interval: 3.0)
            }
        }
    }

    private func attachStream() {
        streamActive = true
        timer = nil
        let s = MediaRemoteStream()
        s.onUpdate = { [weak self] snap in self?.apply(snap) }
        s.start()
        stream = s
        // 1Hz local ticker keeps the scrubber moving between diffs — no IPC.
        positionTicker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.tickPosition() }
    }

    private func apply(_ snap: MediaRemoteStream.Snapshot) {
        guard snap.hasItem else {
            trackTitle = "Nothing playing"
            trackArtist = ""
            isPlaying = false
            artwork = nil
            durationSeconds = 0
            positionSeconds = 0
            sourceName = nil
            return
        }
        trackTitle = snap.title.isEmpty ? "—" : snap.title
        trackArtist = snap.artist
        isPlaying = snap.playing
        durationSeconds = snap.duration
        anchorElapsed = snap.elapsed
        anchorAt = snap.elapsedAt
        if let art = snap.artwork { artwork = art }
        sourceName = snap.appBundleID.flatMap {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.localizedName
        } ?? snap.appBundleID
        tickPosition()
    }

    private func tickPosition() {
        guard streamActive else { return }
        var live = isPlaying ? anchorElapsed + Date().timeIntervalSince(anchorAt) : anchorElapsed
        if durationSeconds > 0 { live = min(live, durationSeconds) }
        positionSeconds = max(0, live)
    }

    func playPause() {
        if streamActive { MediaRemoteStream.send(.togglePlayPause); return }
        run("playpause"); refresh()
    }
    func nextTrack() {
        if streamActive { MediaRemoteStream.send(.nextTrack); return }
        run("next track"); refresh()
    }
    func previousTrack() {
        if streamActive { MediaRemoteStream.send(.previousTrack); return }
        run("previous track"); refresh()
    }

    /// Scrub: jump to a fraction (0…1) of the current track.
    func seek(toFraction fraction: Double) {
        guard durationSeconds > 0 else { return }
        let seconds = max(0, min(durationSeconds, fraction * durationSeconds))
        if streamActive {
            MediaRemoteStream.seek(toSeconds: seconds)
            // Optimistic anchor — the stream's diff will true it up.
            anchorElapsed = seconds
            anchorAt = Date()
            positionSeconds = seconds
            return
        }
        run("set player position to \(seconds)")
        positionSeconds = seconds   // optimistic — the next poll corrects drift
        refresh()
    }

    func refresh() {
        guard !streamActive else { return }   // the stream is the source of truth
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
        // The poll runs every 2-3s for the life of the app — an NSAppleScript
        // round-trip here blocks the MainActor and hitches the island's springs.
        // Run it through an osascript subprocess off-main instead. (Controls and
        // the once-per-track artwork fetch stay on the quick main-thread path.)
        guard !refreshInFlight else { return }
        refreshInFlight = true
        let isSpotify = player == .spotify
        Task { [weak self] in
            let out = await Self.runOsascript(script)
            guard let self else { return }
            self.refreshInFlight = false
            guard let out,
                  let now = Self.parseNowPlaying(out, durationIsMilliseconds: isSpotify)
            else { return }
            self.isPlaying = now.playing
            self.trackTitle = now.title
            self.trackArtist = now.artist
            self.positionSeconds = now.position
            self.durationSeconds = now.duration
            self.fetchArtworkIfTrackChanged(player: player)
        }
    }

    /// Run a script via /usr/bin/osascript on a background thread. Apple Events
    /// from the subprocess attribute to Islet (the responsible parent), so the
    /// existing Automation grant covers it.
    nonisolated private static func runOsascript(_ source: String) async -> String? {
        await Task.detached(priority: .utility) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", source]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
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
            // Spotify exposes a CDN URL — fetch it off the main actor. HTTPS only,
            // and cap the payload: the URL string comes from another process.
            guard let urlString = runScript("tell application \"Spotify\" to get artwork url of current track"),
                  let url = URL(string: urlString),
                  url.scheme == "https" else { artwork = nil; return }
            Task { [weak self] in
                guard let data = try? await URLSession.shared.data(from: url).0,
                      data.count < 10_000_000 else { return }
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
