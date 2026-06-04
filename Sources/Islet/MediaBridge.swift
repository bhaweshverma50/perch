import AppKit
import Combine

/// Controls Music/Spotify via AppleScript (the only public route to other apps' media).
/// First use prompts for Automation permission per app. Polls now-playing only while
/// the media tab is visible — AppleScript round-trips aren't free.
@MainActor
final class MediaBridge: ObservableObject {
    @Published private(set) var trackTitle: String = "—"
    @Published private(set) var trackArtist: String = ""
    @Published private(set) var isPlaying = false
    @Published private(set) var sourceName: String?

    private var timer: AnyCancellable?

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

    func stopPolling() { timer = nil }

    func playPause() { run("playpause"); refresh() }
    func nextTrack() { run("next track"); refresh() }
    func previousTrack() { run("previous track"); refresh() }

    func refresh() {
        guard let player = activePlayer else {
            sourceName = nil
            trackTitle = "Nothing playing"
            trackArtist = "Open Music or Spotify"
            isPlaying = false
            return
        }
        sourceName = player.rawValue
        let script = """
        tell application "\(player.rawValue)"
            if player state is playing then
                set t to name of current track
                set a to artist of current track
                return "1|" & t & "|" & a
            else
                try
                    set t to name of current track
                    set a to artist of current track
                    return "0|" & t & "|" & a
                on error
                    return "0|—|"
                end try
            end if
        end tell
        """
        guard let out = runScript(script) else { return }
        let parts = out.components(separatedBy: "|")
        if parts.count >= 3 {
            isPlaying = parts[0] == "1"
            trackTitle = parts[1].isEmpty ? "—" : parts[1]
            trackArtist = parts[2]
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
}
