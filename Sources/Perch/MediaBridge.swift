import AppKit
import Combine
import CoreImage
import os

private let log = Logger(subsystem: "com.perch.app", category: "MediaBridge")

/// Controls Music/Spotify via AppleScript (the only public route to other apps' media).
/// First use prompts for Automation permission per app. Two polling gears: a slow
/// ambient tick that drives the compact now-playing wings whenever a player app is
/// running (the running-app check is free; the AppleScript round-trip only happens
/// when one is), and a faster gear while the Media tab is open.
@MainActor
final class MediaBridge: ObservableObject {

    /// Escape a string for safe interpolation inside an AppleScript double-quoted
    /// literal. Backslashes and double quotes are the two characters that break out
    /// of a string boundary — the same escaping rules as `NSAppleScript` itself.
    nonisolated static func escapeAS(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
         .replacingOccurrences(of: "\"", with: "\\\"")
    }
    @Published private(set) var trackTitle: String = "—"
    @Published private(set) var trackArtist: String = ""
    /// Album name — sharpens the lyrics match. Free on the stream path (the adapter
    /// emits it); left empty on the AppleScript fallback.
    @Published private(set) var trackAlbum: String = ""
    @Published private(set) var isPlaying = false
    @Published private(set) var sourceName: String?
    /// Bundle id of the app the now-playing came from (Spotify / Music / a browser) —
    /// drives the small source badge on the album art.
    @Published private(set) var sourceBundleID: String?
    @Published private(set) var artwork: NSImage? { didSet { updateTint(artwork) } }
    /// Saturation-boosted average colour of the current artwork — drives the hull's
    /// ambient glow so it matches the cover instead of a fixed accent. `nil` = no art.
    @Published private(set) var artworkTint: NSColor?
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
    /// Set synchronously BEFORE the async probe — re-entrant startAmbientPolling
    /// calls during the probe window must not spawn a second stream.
    private var isAttaching = false
    private var positionTicker: AnyCancellable?
    /// Elapsed-seconds anchor: live position = anchor + (now - anchorAt) while playing.
    private var anchorElapsed: Double = 0
    private var anchorAt = Date.distantPast
    /// "title|artist|album" of the last applied snapshot — detects a real track change
    /// so a title-only diff can't drag the scrubber with the previous track's timing.
    private var lastTrackKey: String?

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
        guard stream == nil, !isAttaching else { return }
        guard !probeFailed else { startPolling(interval: 3.0); return }
        isAttaching = true
        log.info("Probing MediaRemote stream entitlement")
        Task { [weak self] in
            let entitled = await MediaRemoteStream.probe()
            guard let self else { return }
            self.isAttaching = false
            if entitled {
                log.info("MediaRemote stream entitled — attaching")
                self.attachStream()
            } else {
                log.notice("MediaRemote probe failed — falling back to AppleScript polling")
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
        s.onUnavailable = { [weak self] in
            DispatchQueue.main.async { self?.streamFailed() }
        }
        s.start()
        stream = s
        // 1Hz local ticker keeps the scrubber moving between diffs — no IPC.
        positionTicker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.tickPosition() }
    }

    /// The stream gave up (rapid respawn failures) — drop to AppleScript polling
    /// rather than going dark.
    private func streamFailed() {
        log.warning("MediaRemote stream failed — dropping to AppleScript polling")
        stream = nil
        streamActive = false
        positionTicker = nil
        probeFailed = true
        startPolling(interval: 3.0)
    }

    /// Tear down the long-lived perl stream so it never outlives the app.
    func shutdown() {
        stream?.stop()
        stream = nil
        positionTicker = nil
        timer = nil
    }

    private func apply(_ snap: MediaRemoteStream.Snapshot) {
        guard snap.hasItem else {
            trackTitle = "Nothing playing"
            trackArtist = ""
            trackAlbum = ""
            isPlaying = false
            artwork = nil
            durationSeconds = 0
            positionSeconds = 0
            sourceName = nil
            sourceBundleID = nil
            lastTrackKey = nil
            return
        }
        trackTitle = snap.title.isEmpty ? "—" : snap.title
        trackArtist = snap.artist
        trackAlbum = snap.album
        isPlaying = snap.playing
        // Resolve scrubber timing through the track-change guard so a stale title-only
        // diff can't jump the bar forward then snap it to zero (the reported "jank").
        let key = "\(snap.title)|\(snap.artist)|\(snap.album)"
        let timing = Self.resolveTiming(trackChanged: key != lastTrackKey,
                                        snapElapsed: snap.elapsed, snapElapsedAt: snap.elapsedAt,
                                        snapDuration: snap.duration,
                                        lastDuration: durationSeconds, now: Date())
        lastTrackKey = key
        anchorElapsed = timing.elapsed
        anchorAt = timing.at
        durationSeconds = timing.duration
        // Authoritative payloads replace art even with nil (track without artwork
        // must not keep the previous cover); art-less diffs keep what's showing.
        if snap.artworkAuthoritative { artwork = snap.artwork }
        // Browser/helper players report a helper bundle — the parent app is the
        // honest display name.
        let nameSource = snap.parentBundleID ?? snap.appBundleID
        sourceName = nameSource.flatMap {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.localizedName
        } ?? nameSource
        sourceBundleID = nameSource
        tickPosition()
    }

    private func tickPosition() {
        guard streamActive else { return }
        var live = isPlaying ? anchorElapsed + Date().timeIntervalSince(anchorAt) : anchorElapsed
        if durationSeconds > 0 { live = min(live, durationSeconds) }
        positionSeconds = max(0, live)
    }

    struct Timing: Equatable { let elapsed: Double; let at: Date; let duration: Double }

    /// Scrubber timing for an incoming snapshot. On a track change the adapter often
    /// re-sends the new title in a diff that STILL carries the previous track's
    /// `elapsed`/`timestamp` (and a momentarily stale or zero `duration`). Applying that
    /// verbatim makes the bar jump to the old position, then snap to zero when the real
    /// duration lands — the jank. So on a change, trust the snapshot only when its
    /// timestamp is fresh AND elapsed fits the duration; otherwise restart the track at
    /// 0 and keep the last good duration (never collapse to a 1-second stub). Same-track
    /// diffs pass straight through.
    nonisolated static func resolveTiming(trackChanged: Bool,
                                          snapElapsed: Double, snapElapsedAt: Date,
                                          snapDuration: Double, lastDuration: Double,
                                          now: Date) -> Timing {
        guard trackChanged else {
            return Timing(elapsed: snapElapsed, at: snapElapsedAt, duration: snapDuration)
        }
        let fresh = abs(now.timeIntervalSince(snapElapsedAt)) < 4
        let consistent = snapDuration > 0 && snapElapsed <= snapDuration + 1
        if fresh && consistent {
            return Timing(elapsed: snapElapsed, at: snapElapsedAt, duration: snapDuration)
        }
        return Timing(elapsed: 0, at: now, duration: snapDuration > 0 ? snapDuration : lastDuration)
    }

    func playPause() {
        if streamActive {
            MediaRemoteStream.send(.togglePlayPause)
            // Optimistic flip so the ticker pauses immediately; the stream's
            // diff confirms (or corrects) within a beat.
            anchorElapsed = positionSeconds
            anchorAt = Date()
            isPlaying.toggle()
            return
        }
        run("playpause")
    }
    func nextTrack() {
        if streamActive { MediaRemoteStream.send(.nextTrack); return }
        run("next track")
    }
    func previousTrack() {
        if streamActive { MediaRemoteStream.send(.previousTrack); return }
        run("previous track")
    }

    /// Toggle shuffle on the source app via AppleScript — MediaRemote has no shuffle
    /// send, so this runs regardless of the stream. Spotify + Music only; a no-op for
    /// browsers and other players (and silently fails without Automation consent).
    func toggleShuffle() {
        switch sourceBundleID {
        case "com.spotify.client":
            runScript("tell application \"\(Self.escapeAS(Player.spotify.rawValue))\" to set shuffling to not shuffling")
        case "com.apple.Music":
            runScript("tell application \"\(Self.escapeAS(Player.music.rawValue))\" to set shuffle enabled to not (shuffle enabled)")
        default: break
        }
    }

    /// Toggle "loved" on the current track — Music only (Spotify exposes no scripting
    /// for it). Best-effort; the heart's fill is an optimistic local hint either way.
    func toggleLike() {
        guard sourceBundleID == "com.apple.Music" else { return }
        runScript("tell application \"\(Self.escapeAS(Player.music.rawValue))\" to set loved of current track to not (loved of current track)")
    }

    /// Fire-and-forget AppleScript on a background osascript (Apple Events attribute to
    /// Perch, covered by the existing Automation grant).
    private func runScript(_ source: String) {
        Task { _ = await Self.runOsascript(source) }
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
    }

    func refresh() {
        guard !streamActive else { return }   // the stream is the source of truth
        guard let player = activePlayer else {
            sourceName = nil
            sourceBundleID = nil
            trackTitle = "Nothing playing"
            trackArtist = "Open Music or Spotify"
            isPlaying = false
            artwork = nil
            artworkKey = nil
            return
        }
        sourceName = player.rawValue
        sourceBundleID = player.bundleID
        // NB: "st" is a RESERVED AppleScript token (the ordinal suffix in 1st) —
        // a variable named st fails to compile and NSAppleScript just returns nil.
        let escapedPlayer = Self.escapeAS(player.rawValue)
        let script = """
        tell application "\(escapedPlayer)"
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
            // The stream may have attached while this poll was in flight — its
            // push data must not be clobbered by a stale AppleScript readback.
            guard !self.streamActive else { return }
            guard let out,
                  let now = Self.parseNowPlaying(out, durationIsMilliseconds: isSpotify)
            else {
                log.debug("AppleScript poll returned nil or unparseable output")
                return
            }
            self.isPlaying = now.playing
            self.trackTitle = now.title
            self.trackArtist = now.artist
            self.positionSeconds = now.position
            self.durationSeconds = now.duration
            self.fetchArtworkIfTrackChanged(player: player)
        }
    }

    /// Run a script via /usr/bin/osascript on a background thread. Apple Events
    /// from the subprocess attribute to Perch (the responsible parent), so the
    /// existing Automation grant covers it.
    nonisolated private static func runOsascript(_ source: String) async -> String? {
        await Task.detached(priority: .utility) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", source]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch {
                log.error("osascript launch failed: \(error.localizedDescription, privacy: .public)")
                return nil
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else {
                log.error("osascript exited non-zero (\(p.terminationStatus))")
                return nil
            }
            return String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }

    // MARK: - Artwork tint (ambient glow colour)

    /// Recompute the artwork tint when the cover changes. The heavy CIAreaAverage runs
    /// off the main actor; only Sendable `Data` crosses out and a Sendable RGB tuple
    /// crosses back, so no non-Sendable value escapes the actor.
    private func updateTint(_ image: NSImage?) {
        guard let image, let tiff = image.tiffRepresentation else { artworkTint = nil; return }
        Task { [weak self] in
            let rgb = await Task.detached(priority: .utility) { Self.averageRGB(fromTIFF: tiff) }.value
            self?.artworkTint = rgb.map { Self.boosted(r: $0.r, g: $0.g, b: $0.b) }
        }
    }

    /// Average RGB (0…1) of TIFF-encoded artwork via CIAreaAverage. Pure / nonisolated.
    nonisolated static func averageRGB(fromTIFF data: Data) -> (r: Double, g: Double, b: Double)? {
        guard let ci = CIImage(data: data) else { return nil }
        let extent = ci.extent
        guard extent.width > 0, extent.height > 0,
              let filter = CIFilter(name: "CIAreaAverage",
                                    parameters: [kCIInputImageKey: ci,
                                                 kCIInputExtentKey: CIVector(cgRect: extent)]),
              let out = filter.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(
            out, toBitmap: &px, rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return (Double(px[0]) / 255, Double(px[1]) / 255, Double(px[2]) / 255)
    }

    /// Saturation-boosted, brightness-floored so even a dark/muted cover glows (not mud).
    nonisolated static func boosted(r: Double, g: Double, b: Double) -> NSColor {
        let base = NSColor(deviceRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, br: CGFloat = 0, a: CGFloat = 0
        base.getHue(&h, saturation: &s, brightness: &br, alpha: &a)
        return NSColor(hue: h, saturation: min(1, s * 1.8), brightness: max(br, 0.55), alpha: 1)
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

        // Both players' artwork rides the osascript subprocess path: NSAppleScript
        // on the MainActor stalled springs for ~100ms on every track change.
        switch player {
        case .spotify:
            Task { [weak self] in
                // Spotify exposes a CDN URL. HTTPS only, capped payload: the URL
                // string comes from another process.
                guard let urlString = await Self.runOsascript(
                        "tell application \"\(Self.escapeAS(Player.spotify.rawValue))\" to get artwork url of current track"),
                      let url = URL(string: urlString),
                      url.scheme == "https",
                      let data = try? await URLSession.shared.data(from: url).0,
                      data.count < 10_000_000 else { return }
                guard let self, self.artworkKey == key else { return }   // stale fetch
                guard !self.streamActive else { return }                  // stream took over
                self.artwork = NSImage(data: data)
            }
        case .music:
            Task { [weak self] in
                // Music returns raw picture bytes; osascript prints the descriptor
                // as «data tdta4A50…» — hex-decode it back into image bytes.
                guard let out = await Self.runOsascript("""
                    tell application "\(Self.escapeAS(Player.music.rawValue))" to get data of artwork 1 of current track
                    """),
                      let data = Self.decodeDescriptorHex(out) else { return }
                guard let self, self.artworkKey == key else { return }
                guard !self.streamActive else { return }
                self.artwork = NSImage(data: data)
            }
        }
    }

    /// Parse osascript's raw-data descriptor dump («data tdta48656C6C6F») into bytes.
    nonisolated static func decodeDescriptorHex(_ raw: String) -> Data? {
        guard let start = raw.range(of: "«data "),
              let end = raw.range(of: "»", range: start.upperBound..<raw.endIndex) else { return nil }
        // Skip the 4-char type code (tdta/JPEG/…), keep the hex payload.
        let body = raw[start.upperBound..<end.lowerBound].dropFirst(4)
        guard body.count >= 2, body.count % 2 == 0 else { return nil }
        var data = Data(capacity: body.count / 2)
        var index = body.startIndex
        while index < body.endIndex {
            let next = body.index(index, offsetBy: 2)
            guard let byte = UInt8(body[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }

    /// Fire a transport command through osascript off-main, then refresh so the
    /// UI trues up without waiting for the next ambient poll.
    private func run(_ command: String) {
        guard let player = activePlayer else { return }
        let escapedPlayer = Self.escapeAS(player.rawValue)
        Task { [weak self] in
            _ = await Self.runOsascript("tell application \"\(escapedPlayer)\" to \(command)")
            self?.refresh()
        }
    }
}
