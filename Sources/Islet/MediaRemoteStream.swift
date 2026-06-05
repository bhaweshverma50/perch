import AppKit

/// Real-time, app-agnostic now-playing via the vendored mediaremote-adapter:
/// `/usr/bin/perl` (an entitled Apple platform binary) loads the adapter framework
/// and streams JSON lines — a full payload first, then diffs as things change.
/// Push, not poll: track changes land instantly, from ANY app (Safari included).
final class MediaRemoteStream {
    /// Value snapshot delivered on the main queue.
    struct Snapshot {
        var hasItem: Bool
        var title: String
        var artist: String
        var playing: Bool
        /// Elapsed seconds at `elapsedAt` — live position = elapsed + (now - elapsedAt)
        /// while playing.
        var elapsed: Double
        var elapsedAt: Date
        var duration: Double
        var appBundleID: String?
        /// Only set when the payload carried (new) artwork bytes.
        var artwork: NSImage?
    }

    var onUpdate: ((Snapshot) -> Void)?

    private let queue = DispatchQueue(label: "com.islet.mediaremote")
    private var process: Process?
    private var buffer = Data()
    private var payload: [String: Any] = [:]
    private var stopped = false

    // MARK: Resources

    /// Script + framework live in the app bundle's Resources (staged by
    /// scripts/run.sh). Bare `swift run` has no bundle → nil → AppleScript fallback.
    static func locateResources() -> (script: String, framework: String)? {
        guard let res = Bundle.main.resourcePath else { return nil }
        let script = res + "/mediaremote-adapter.pl"
        let framework = res + "/MediaRemoteAdapter.framework"
        guard FileManager.default.fileExists(atPath: script),
              FileManager.default.fileExists(atPath: framework + "/MediaRemoteAdapter")
        else { return nil }
        return (script, framework)
    }

    /// The adapter's own entitlement self-test: exit 0 = mediaremoted will talk to us.
    nonisolated static func probe() async -> Bool {
        guard let r = locateResources() else { return false }
        return await Task.detached(priority: .utility) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            p.arguments = [r.script, r.framework, "test"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return false }
            p.waitUntilExit()
            return p.terminationStatus == 0
        }.value
    }

    // MARK: Stream lifecycle

    func start() {
        queue.async { [weak self] in self?.spawn() }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopped = true
            self.process?.terminate()
            self.process = nil
        }
    }

    /// Must run on `queue`.
    private func spawn() {
        guard !stopped, let r = Self.locateResources() else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [r.script, r.framework, "stream"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.queue.async { self?.consume(data) }
        }
        p.terminationHandler = { [weak self] _ in
            // The perl host dying (player quit, system pressure) must not silence
            // the wings forever — respawn with a small backoff.
            pipe.fileHandleForReading.readabilityHandler = nil
            guard let self else { return }
            self.queue.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, !self.stopped else { return }
                self.spawn()
            }
        }
        do {
            try p.run()
            process = p
        } catch {
            process = nil
        }
    }

    /// Must run on `queue`: line-buffer, parse, merge, publish.
    private func consume(_ data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let parsed = Self.parseLine(line) else { continue }
            payload = Self.merge(base: payload, update: parsed.payload, isDiff: parsed.diff)
            let snap = Self.snapshot(from: payload,
                                     artworkChanged: !parsed.diff || parsed.payload["artworkData"] != nil)
            DispatchQueue.main.async { [weak self] in self?.onUpdate?(snap) }
        }
    }

    // MARK: Pure payload logic (unit-tested)

    /// One stream line → (diff, payload). Non-"data" lines are ignored.
    nonisolated static func parseLine(_ line: Data) -> (diff: Bool, payload: [String: Any])? {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              obj["type"] as? String == "data",
              let payload = obj["payload"] as? [String: Any] else { return nil }
        return (obj["diff"] as? Bool ?? false, payload)
    }

    /// Full payloads REPLACE state (an empty one means "nothing playing");
    /// diffs overlay it.
    nonisolated static func merge(base: [String: Any], update: [String: Any],
                                  isDiff: Bool) -> [String: Any] {
        guard isDiff else { return update }
        var merged = base
        for (k, v) in update { merged[k] = v }
        return merged
    }

    nonisolated static func snapshot(from payload: [String: Any],
                                     artworkChanged: Bool) -> Snapshot {
        let title = payload["title"] as? String
        var artwork: NSImage?
        if artworkChanged,
           let b64 = payload["artworkData"] as? String,
           let data = Data(base64Encoded: b64), data.count < 10_000_000 {
            artwork = NSImage(data: data)
        }
        return Snapshot(
            hasItem: title != nil,
            title: title ?? "",
            artist: payload["artist"] as? String ?? "",
            playing: payload["playing"] as? Bool ?? false,
            elapsed: payload["elapsedTime"] as? Double ?? 0,
            elapsedAt: (payload["timestamp"] as? String).flatMap(Self.isoFormatter.date(from:)) ?? Date(),
            duration: payload["duration"] as? Double ?? 0,
            appBundleID: payload["bundleIdentifier"] as? String,
            artwork: artwork)
    }

    nonisolated private static let isoFormatter = ISO8601DateFormatter()

    // MARK: Commands (fire-and-forget, short-lived perl invocations)

    enum Command: Int {
        case togglePlayPause = 2
        case nextTrack = 4
        case previousTrack = 5
    }

    nonisolated static func send(_ command: Command) {
        runDetached(args: ["send", "\(command.rawValue)"])
    }

    /// The adapter's seek takes MICROSECONDS.
    nonisolated static func seek(toSeconds seconds: Double) {
        runDetached(args: ["seek", "\(Int(seconds * 1_000_000))"])
    }

    nonisolated private static func runDetached(args: [String]) {
        guard let r = locateResources() else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            p.arguments = [r.script, r.framework] + args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
        }
    }
}
